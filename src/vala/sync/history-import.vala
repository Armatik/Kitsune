// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // Normalize only the public episode coordinates and the small release
    // summary needed by the rating editor. Never cache the whole account page.
    internal class HistoryIndexJob : BackgroundJob {
        private ViewHistoryEntry[] entries;
        private int uid;
        internal HashTable<string, EpisodeIndexEntry> mapped =
            new HashTable<string, EpisodeIndexEntry> (str_hash, str_equal);
        internal Json.Object titles = new Json.Object ();
        internal Json.Object progress = new Json.Object ();

        internal HistoryIndexJob (ViewHistoryEntry[] entries, int uid) {
            this.entries = entries;
            this.uid = uid;
        }

        protected override void compute (Cancellable? cancel) throws Error {
            foreach (var item in entries) {
                if (cancel != null) {
                    cancel.set_error_if_cancelled ();
                }
                if (item.user_id != 0 && item.user_id != uid) {
                    throw new ApiError.DECODE ("History owner mismatch");
                }
                var date = item.updated_at.length > 0 ? new DateTime.from_iso8601 (item.updated_at, null) : null;
                double updated = date != null ? date.to_unix () + date.get_microsecond () / 1000000.0 : 0;
                // The episode's details may be omitted. An existing reverse
                // index can still resolve the UUID and the progress itself.
                if (item.has_progress) {
                    var value = new Json.Object ();
                    value.set_double_member ("time", item.time);
                    value.set_boolean_member ("watched", item.is_watched);
                    value.set_double_member ("updated", updated);
                    merge_observation (progress, item.release_episode_id, value);
                }
                var episode = item.release_episode;
                if (episode == null || episode.release_id <= 0) {
                    continue;
                }
                if (episode.has_indexable_ordinal) {
                    add_mapping (mapped, item.release_episode_id,
                        new EpisodeIndexEntry (episode.release_id, episode.ordinal));
                }
                var release = episode.release;
                var summary = new Json.Object ();
                summary.set_double_member ("updated", updated);
                summary.set_boolean_member ("watched", item.is_watched);
                if (release != null) {
                    describe_title (summary, release);
                }
                merge_observation (titles, episode.release_id.to_string (), summary);
            }
        }

        internal static void add_mapping (HashTable<string, EpisodeIndexEntry> target,
                                          string id, EpisodeIndexEntry entry) throws Error {
            var old = target.lookup (id);
            if (old != null && (old.release_id != entry.release_id || old.ordinal != entry.ordinal)) {
                throw new ApiError.DECODE ("Ambiguous history episode");
            }
            target[id] = entry;
        }

        internal static void describe_title (Json.Object summary, Release release) {
            summary.set_string_member ("name", release.name.main);
            summary.set_string_member ("alias", release.alias);
            summary.set_int_member ("year", release.year);
            summary.set_string_member ("type", release.type);
            JsonUtils.set_nullable_string (summary, "poster", MediaUrl.persistent_url (release.poster));
        }

        // Page order is unspecified. Compare timestamps for duplicates in
        // the same page and across pages, preserving available title details.
        internal static void merge_observation (Json.Object map, string id, Json.Object value) {
            var old = JsonUtils.object_member (map, id);
            if (old != null) {
                double previous = JsonUtils.double_member (old, "updated");
                double incoming = JsonUtils.double_member (value, "updated");
                if (incoming < previous || (incoming == previous &&
                    (old.has_member ("name") || !value.has_member ("name")))) {
                    return;
                }
                if (old.has_member ("name") && !value.has_member ("name")) {
                    old.set_double_member ("updated", incoming);
                    old.set_boolean_member ("watched", JsonUtils.bool_member (value, "watched"));
                    return;
                }
            }
            map.set_object_member (id, value);
        }
    }

    internal enum HistoryMode { FULL, MANUAL, LIGHT }

    internal class HistoryImport : Object {
        private HistoryMode mode;
        internal bool full { get { return mode == HistoryMode.FULL; } }

        private int requested_page;
        private const int PAGE_SIZE = 50;
        private const int CHECKPOINT_PAGES = 10;
        private const int LIGHT_PAGE_LIMIT = 3;
        private unowned SyncEngine engine;
        private ApiClient reader;
        private SyncCheckpoint state;
        private uint64 epoch;
        private uint64 generation;
        private HashTable<string, EpisodeIndexEntry> mapped =
            new HashTable<string, EpisodeIndexEntry> (str_hash, str_equal);

        internal HistoryImport (SyncEngine engine, ApiClient reader, SyncCheckpoint state, HistoryMode mode) {
            this.mode = mode;
            this.engine = engine;
            this.reader = reader;
            this.state = state;
            epoch = engine.epoch;
            generation = reader.transport.token_generation;
        }

        private bool stale (Cancellable? cancel) {
            return engine.stale_pull (epoch, state.uid) || reader.transport.token_generation != generation ||
                (cancel != null && cancel.is_cancelled ());
        }

        private static string anchor (ViewHistoryEntry item) {
            return item.release_episode_id + "/" + item.updated_at;
        }

        private void rewind () {
            state.history_page = 1;
            state.history_rows = 0;
            state.history_pages = 0;
            state.history_total = -1;
            state.history_progress = new Json.Object ();
            state.history_anchor = "";
            mapped.remove_all ();
        }

        internal async bool fetch (bool reset, Cancellable? cancel) {
            bool resume = full && !reset && state.history_page > 1;
            // Older checkpoints have no row count. Replay them once rather
            // than treating an unverified tail as a complete snapshot.
            if (resume && (state.history_pages < state.history_page || state.history_rows < state.history_page - 1)) {
                rewind ();
                resume = false;
            }
            while (!stale (cancel)) {
                try {
                    return yield fetch_pages (reset, cancel);
                } catch (Error error) {
                    if (stale (cancel)) {
                        return false;
                    }
                    // A saved cursor may now point beyond the last page, or
                    // a new watch may have shifted rows ahead of the cursor.
                    if (resume && (error is ApiError.DECODE || ApiErrors.has_status (error, 404))) {
                        debug ("Restarting history at page 1 after cursor invalidation");
                        rewind ();
                        resume = false;
                        continue;
                    }
                    SyncEngine.report_failure ("history page %d".printf (requested_page), error);
                    if (full && !reset && state.history_page > 1) {
                        try {
                            commit ();
                            yield state.save_async (engine, cancel);
                        } catch (Error persist_error) {
                            message ("Unable to checkpoint history import");
                        }
                    }
                    return false;
                }
            }
            return false;
        }

        private async bool fetch_pages (bool reset, Cancellable? cancel) throws Error {
            string previous_anchor = state.history_anchor;
            int page = full ? state.history_page : 1;
            int rows = page == 1 ? 0 : state.history_rows;
            int pages = state.history_pages;
            int total = state.history_total;
            bool changed_size = false;
            // A new view can move a row across the cursor without changing
            // pagination totals. A repeated row from the saved prefix means
            // the next page is no longer a safe continuation.
            var prefix = new HashTable<string, bool> (str_hash, str_equal);
            if (page > 1) {
                foreach (var id in state.history_progress.get_members ()) {
                    prefix[id] = true;
                }
            }
            while (!stale (cancel)) {
                requested_page = page;
                var history = yield reader.get_view_history (page, PAGE_SIZE, cancel);
                if (stale (cancel)) {
                    return false;
                }
                int last = int.max (1, history.meta.last_page);
                int reported = history.has_total ? history.meta.total : -1;
                if (prefix.size () > 0) {
                    foreach (var item in history.entries) {
                        if (prefix.contains (item.release_episode_id)) {
                            throw new ApiError.DECODE ("History shifted across saved pages");
                        }
                    }
                }
                if (page == 1) {
                    changed_size = (pages > 0 && pages != last) || (total >= 0 && reported >= 0 && total != reported);
                    if (mode == HistoryMode.MANUAL) {
                        // Only reuse a recent, complete import with matching
                        // pagination and a dated first row. If it changed,
                        // continue from this response without refetching it.
                        bool unchanged = pages == last && total >= 0 && total == reported &&
                            history.entries.length > 0 && history.entries[0].updated_at.length > 0 &&
                            anchor (history.entries[0]) == previous_anchor;
                        mode = unchanged ? HistoryMode.LIGHT : HistoryMode.FULL;
                    }
                    pages = last;
                    total = reported;
                } else if (pages != last || (total >= 0 && reported >= 0 && total != reported)) {
                    throw new ApiError.DECODE ("History changed during import");
                } else if (total < 0) {
                    total = reported;
                }
                if (history.entries.length > int.MAX - rows) {
                    throw new ApiError.DECODE ("History row count overflow");
                }
                rows += history.entries.length;
                if (total >= 0 && (page == pages ? rows != total : rows >= total)) {
                    throw new ApiError.DECODE ("Incomplete history snapshot");
                }
                var job = new HistoryIndexJob (history.entries, state.uid);
                yield job.run (cancel);
                if (stale (cancel)) {
                    return false;
                }
                foreach (var id in job.mapped.get_keys ()) {
                    HistoryIndexJob.add_mapping (mapped, id, job.mapped[id]);
                }
                foreach (var id in job.progress.get_members ()) {
                    HistoryIndexJob.merge_observation (state.history_progress, id, job.progress.get_object_member (id));
                }
                foreach (var id in job.titles.get_members ()) {
                    var title = job.titles.get_object_member (id);
                    if (JsonUtils.string_member (title, "name").strip () == "") {
                        var local = engine.library.search_index.summary (int.parse (id));
                        if (local != null) {
                            HistoryIndexJob.describe_title (title, local);
                        }
                    }
                    HistoryIndexJob.merge_observation (state.titles, id, title);
                }
                bool found_anchor = false;
                if (!full && !changed_size) {
                    foreach (var entry in history.entries) {
                        if (anchor (entry) == previous_anchor) {
                            found_anchor = true;
                            break;
                        }
                    }
                }
                if (page == 1) {
                    state.history_anchor = history.entries.length == 0 ? "" : anchor (history.entries[0]);
                }
                engine.import_progress (page, pages);
                // Emitting a signal can synchronously close or switch accounts.
                if (stale (cancel)) {
                    return false;
                }
                state.history_pages = pages;
                state.history_total = total;
                if (page == pages || (!full && (found_anchor || page >= LIGHT_PAGE_LIMIT))) {
                    state.history_page = 1;
                    state.history_rows = 0;
                    return true;
                }
                page++;
                if (full && !reset) {
                    state.history_page = page;
                    state.history_rows = rows;
                    if ((page - 1) % CHECKPOINT_PAGES == 0) {
                        commit ();
                        yield state.save_async (engine, cancel);
                    }
                }
            }
            return false;
        }

        // The bulk endpoint is authoritative for UUIDs present in both
        // responses. History can supply missing observations and dates.
        internal ServerTimecodeEntry[] supplement (ServerTimecodeEntry[] items) {
            if (state.history_progress.get_size () == 0) {
                return items;
            }
            var seen = new HashTable<string, bool> (str_hash, str_equal);
            ServerTimecodeEntry[] result = {};
            foreach (var item in items) {
                seen[item.episode_id] = true;
                var entry = JsonUtils.object_member (state.history_progress, item.episode_id);
                if (entry != null && item.updated_at == 0 && item.time == JsonUtils.double_member (entry, "time") &&
                    item.is_watched == JsonUtils.bool_member (entry, "watched")) {
                    result += new ServerTimecodeEntry (item.episode_id, item.time, item.is_watched,
                        JsonUtils.double_member (entry, "updated"));
                } else {
                    result += item;
                }
            }
            foreach (var id in state.history_progress.get_members ()) {
                var value = JsonUtils.object_member (state.history_progress, id);
                if (!seen.contains (id) && value != null) {
                    result += new ServerTimecodeEntry (id, JsonUtils.double_member (value, "time"),
                        JsonUtils.bool_member (value, "watched"), JsonUtils.double_member (value, "updated"));
                }
            }
            return result;
        }

        // An older history row can contain only the episode UUID. Prefer
        // existing public coordinates, including when a reset is about to
        // clear the old index. Never fan out across the entire bulk list.
        internal async void resolve_sparse (ServerTimecodeEntry[] items, bool reset,
                                            Cancellable? cancel) throws Error {
            if (items.length == 0 || (!reset && state.history_progress.get_size () == 0)) {
                return;
            }
            var previous = engine.library.episode_index.load_store ().snapshot;
            var local = new HashTable<string, EpisodeIndexEntry> (str_hash, str_equal);
            if (reset) {
                foreach (var item in engine.library.positions.identified_positions (false)) {
                    local[item.entry.episode_id] = new EpisodeIndexEntry (item.release_id, item.ordinal);
                }
            }
            int budget = full ? 8 : 2;
            foreach (var item in items) {
                string id = item.episode_id;
                if (mapped.contains (id)) {
                    continue;
                }
                var existing = previous == null ? null : previous.get_entry (id);
                existing = existing ?? local.lookup (id);
                if (existing != null && existing.release_id > 0 && existing.ordinal.is_finite () &&
                    existing.ordinal >= 0) {
                    if (reset) {
                        mapped[id] = existing;
                    }
                    continue;
                }
                if (budget == 0 || !state.history_progress.has_member (id) ||
                    (!full && state.progress.has_member (id)) || !Uuid.string_is_valid (id)) {
                    continue;
                }
                budget--;
                ViewHistoryEpisode episode;
                try {
                    episode = yield reader.get_episode (id, cancel);
                } catch (ApiError error) {
                    if (ApiErrors.has_status (error, 404) || ApiErrors.has_status (error, 410)) {
                        continue;
                    }
                    throw error;
                }
                if (stale (cancel)) {
                    throw new IOError.CANCELLED ("History owner changed");
                }
                if (episode.release_id <= 0 || !episode.has_indexable_ordinal) {
                    throw new ApiError.DECODE ("Missing episode coordinates");
                }
                mapped[id] = new EpisodeIndexEntry (episode.release_id, episode.ordinal);
                var title = new Json.Object ();
                title.set_double_member ("updated", item.updated_at);
                title.set_boolean_member ("watched", item.is_watched);
                var release = episode.release ?? engine.library.search_index.summary (episode.release_id);
                if (release != null) {
                    HistoryIndexJob.describe_title (title, release);
                }
                HistoryIndexJob.merge_observation (state.titles, episode.release_id.to_string (), title);
            }
        }

        internal void commit () throws Error {
            engine.library.episode_index.add_batch (mapped);
            mapped.remove_all ();
        }
    }
}
