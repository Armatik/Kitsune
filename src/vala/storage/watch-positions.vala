// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public enum ServerTimecodeResult {
        APPLIED,
        SKIPPED,
        UNMAPPED,
        BLOCKED
    }

    public class ServerTimecodeEntry : Object {
        public string episode_id { get; construct; }
        public double time { get; construct; }
        public bool is_watched { get; construct; }
        public double updated_at { get; construct; }

        internal bool replace_existing;

        internal ServerTimecodeEntry authoritative () {
            var copy = new ServerTimecodeEntry (episode_id, time, is_watched, updated_at);
            copy.replace_existing = true;
            return copy;
        }

        public ServerTimecodeEntry (string episode_id, double time, bool is_watched, double updated_at) {
            Object (episode_id: episode_id, time: time, is_watched: is_watched, updated_at: updated_at);
        }
    }

    public class ServerTimecodeApplySummary : Object {
        internal HashTable<int, bool> changed = new HashTable<int, bool> (direct_hash, direct_equal);
        public int applied = 0;
        public int skipped = 0;
        public int unmapped = 0;
        public int blocked = 0;
    }

    public class EpisodeMark : Object {
        public double ordinal { get; construct; }
        public string? episode_id { get; construct; }

        public EpisodeMark (double ordinal, string? episode_id) {
            Object (ordinal: ordinal, episode_id: episode_id);
        }
    }

    public class OrdinalPosition : Object {
        public double ordinal { get; construct; }
        public double position { get; construct; }

        public OrdinalPosition (double ordinal, double position) {
            Object (ordinal: ordinal, position: position);
        }
    }

    public class PushablePosition : Object {
        public int release_id { get; construct; }
        public double ordinal { get; construct; }
        public WatchPositionEntry entry { get; construct; }

        public PushablePosition (int release_id, double ordinal, WatchPositionEntry entry) {
            Object (release_id: release_id, ordinal: ordinal, entry: entry);
        }
    }

    public class WatchPositions : Object {
        private GLib.File target;
        private WatchPositionsStore store;
        private PositionClock clock;
        private WatchPositionsSnapshot? cached;

        public WatchPositions (GLib.File target, AtomicFileWriter? writer = null,
                               PositionClock? clock = null) {
            this.target = target;
            this.store = new WatchPositionsStore (target, writer);
            this.clock = clock ?? new PositionClock ();
        }

        public WatchPositionsLoadResult load () {
            var result = store.load_store ();
            cached = result.snapshot;
            return result;
        }

        public void recover_fresh () throws GLib.Error {
            store.recover_empty ();
            cached = new WatchPositionsSnapshot.empty ();
        }

        private WatchPositionsSnapshot require_writable () throws GLib.Error {
            var state = store.load_store ();
            if (!state.can_write) {
                throw new GLib.IOError.PERMISSION_DENIED (
                    state.warning ?? _("Watch positions are read-only"));
            }
            cached = state.snapshot;
            return state.snapshot;
        }

        private void persist (WatchPositionsSnapshot snapshot) throws GLib.Error {
            store.save (snapshot);
            cached = snapshot;
        }

        private WatchPositionsSnapshot? current () {
            if (cached == null) {
                cached = store.load_store ().snapshot;
            }
            return cached;
        }

        private static WatchPositionsSnapshot with_entry (WatchPositionsSnapshot snapshot,
                                                          string key, WatchPositionEntry entry) {
            string[] keys = {};
            WatchPositionEntry[] entries = {};
            foreach (var existing_key in snapshot.keys) {
                if (existing_key == key) {
                    continue;
                }
                keys += existing_key;
                entries += snapshot.lookup (existing_key);
            }
            keys += key;
            entries += entry;
            return new WatchPositionsSnapshot (keys, entries, snapshot.last_push_at);
        }

        private static WatchPositionsSnapshot without_key (WatchPositionsSnapshot snapshot, string key) {
            string[] keys = {};
            WatchPositionEntry[] entries = {};
            foreach (var existing_key in snapshot.keys) {
                if (existing_key == key) {
                    continue;
                }
                keys += existing_key;
                entries += snapshot.lookup (existing_key);
            }
            return new WatchPositionsSnapshot (keys, entries, snapshot.last_push_at);
        }

        public bool save_position (int release_id, double ordinal, double position,
                                   string? episode_id = null) throws GLib.Error {
            var snapshot = require_writable ();
            var key = PositionKey.make (release_id, ordinal);
            var existing = snapshot.lookup (key);
            if (position > 5.0) {
                var entry = new WatchPositionEntry (
                    PositionKey.round_position (position),
                    episode_id ?? (existing == null ? null : existing.episode_id),
                    clock.now ());
                persist (with_entry (snapshot, key, entry));
                return true;
            }
            if (existing != null) {
                persist (without_key (snapshot, key));
                return true;
            }
            return false;
        }

        public void mark_completed (int release_id, double ordinal,
                                    string? episode_id = null) throws GLib.Error {
            var snapshot = require_writable ();
            var key = PositionKey.make (release_id, ordinal);
            var existing = snapshot.lookup (key);
            persist (with_entry (snapshot, key, new WatchPositionEntry (
                -1.0, episode_id ?? (existing == null ? null : existing.episode_id), clock.now ())));
        }

        public void mark_completed_many (int release_id, EpisodeMark[] marks) throws GLib.Error {
            var snapshot = require_writable ();
            double now = clock.now ();
            var replaced = new HashTable<string, bool> (str_hash, str_equal);
            string[] keys = {};
            WatchPositionEntry[] entries = {};
            foreach (var mark in marks) {
                var key = PositionKey.make (release_id, mark.ordinal);
                var existing = snapshot.lookup (key);
                keys += key;
                entries += new WatchPositionEntry (
                    -1.0, mark.episode_id ?? (existing == null ? null : existing.episode_id), now);
                replaced.insert (key, true);
            }
            foreach (var key in snapshot.keys) {
                if (replaced.contains (key)) {
                    continue;
                }
                keys += key;
                entries += snapshot.lookup (key);
            }
            persist (new WatchPositionsSnapshot (keys, entries, snapshot.last_push_at));
        }

        public bool remove_position (int release_id, double ordinal) throws GLib.Error {
            var snapshot = require_writable ();
            var key = PositionKey.make (release_id, ordinal);
            if (snapshot.lookup (key) == null) {
                return false;
            }
            persist (without_key (snapshot, key));
            return true;
        }

        public bool remove_positions (int release_id, double[] ordinals) throws GLib.Error {
            var snapshot = require_writable ();
            var removed = new HashTable<string, bool> (str_hash, str_equal);
            bool changed = false;
            foreach (var ordinal in ordinals) {
                var key = PositionKey.make (release_id, ordinal);
                if (snapshot.lookup (key) != null) {
                    removed.insert (key, true);
                    changed = true;
                }
            }
            if (!changed) {
                return false;
            }
            string[] keys = {};
            WatchPositionEntry[] entries = {};
            foreach (var key in snapshot.keys) {
                if (removed.contains (key)) {
                    continue;
                }
                keys += key;
                entries += snapshot.lookup (key);
            }
            persist (new WatchPositionsSnapshot (keys, entries, snapshot.last_push_at));
            return true;
        }

        public ServerTimecodeResult apply_server_entry (string episode_id, double position,
                                                         bool is_watched, double updated_at,
                                                         EpisodeIndexStore index) {
            var state = store.load_store ();
            if (!state.can_write || state.snapshot == null) {
                return ServerTimecodeResult.BLOCKED;
            }
            var snapshot = state.snapshot;
            string? key = null;
            WatchPositionEntry? existing = null;
            foreach (var existing_key in snapshot.keys) {
                var candidate = snapshot.lookup (existing_key);
                if (candidate.episode_id == episode_id) {
                    key = existing_key;
                    existing = candidate;
                    break;
                }
            }
            if (key == null) {
                var index_state = index.load_store ();
                if (!index_state.can_write || index_state.snapshot == null) {
                    return ServerTimecodeResult.BLOCKED;
                }
                var mapped = index_state.snapshot.get_entry (episode_id);
                if (mapped == null) {
                    return ServerTimecodeResult.UNMAPPED;
                }
                key = PositionKey.make (mapped.release_id, mapped.ordinal);
                existing = snapshot.lookup (key);
            }
            if (existing != null && existing.updated_at >= updated_at) {
                cached = snapshot;
                return ServerTimecodeResult.SKIPPED;
            }
            var entry = new WatchPositionEntry (
                is_watched ? -1.0 : position, episode_id, updated_at);
            try {
                persist (with_entry (snapshot, key, entry));
            } catch (GLib.Error error) {
                return ServerTimecodeResult.BLOCKED;
            }
            return ServerTimecodeResult.APPLIED;
        }

        // Batch server apply: one positions snapshot save for the whole batch,
        // advancing last_push_at to the maximum updated_at among successfully
        // applied entries in that same write. Skipped/unmapped entries never
        // raise the watermark; a storage-blocked write reports the intended
        // applications as blocked and leaves state and watermark untouched.
        public ServerTimecodeApplySummary apply_server_entries (ServerTimecodeEntry[] items,
                                                                EpisodeIndexStore index) {
            var update = begin_update (index);
            update.prepare (items);
            return commit_update (update);
        }

        internal PositionUpdate begin_update (EpisodeIndexStore index) {
            var before = store.load_store (true);
            cached = before.snapshot;
            return new PositionUpdate (before, index.load_store ());
        }

        internal ServerTimecodeApplySummary commit_update (PositionUpdate update) {
            var summary = update.summary;
            if (update.after == null) {
                return summary;
            }
            try {
                // A replacement with the same mtime can have the same GIO ETag.
                var current = store.load_store (true);
                var original = update.before.source_bytes;
                bool unchanged = original == null ? current.source_bytes == null :
                    current.source_bytes != null && original.compare (current.source_bytes) == 0;
                if (!unchanged || !current.can_write || current.status != update.before.status ||
                    current.etag != update.before.etag || cached != update.before.snapshot) {
                    throw new IOError.BUSY ("Watch positions changed during synchronization");
                }
                store.write_validated (update.after, update.encoded);
                cached = update.after;
            } catch (GLib.Error error) {
                summary.blocked += summary.applied;
                summary.applied = 0;
                summary.changed.remove_all ();
            }
            return summary;
        }

        // Monotonic push-watermark advance in one snapshot write that keeps
        // every entry; lower or equal values are no-ops. Throws when the store
        // is read-only or the injected writer fails, leaving the old watermark.
        public bool advance_push_watermark (double pushed_at) throws GLib.Error {
            var snapshot = require_writable ();
            if (pushed_at <= snapshot.last_push_at) {
                return false;
            }
            persist (snapshot.with_watermark (pushed_at));
            return true;
        }

        private class WatermarkEncoding : BackgroundJob {
            internal WatchPositionsSnapshot snapshot;
            internal Bytes encoded;

            internal WatermarkEncoding (WatchPositionsSnapshot snapshot) {
                this.snapshot = snapshot;
            }

            protected override void compute (Cancellable? cancel) throws Error {
                encoded = WatchPositionsStore.encode (snapshot);
            }
        }

        public async void advance_batch_watermark (double pushed_at, owned SourceFunc active) throws Error {
            if (!active ()) {
                return;
            }
            if (cached == null || cached.size < 512) {
                advance_push_watermark (pushed_at);
                return;
            }
            var before = store.load_store (true);
            cached = before.snapshot;
            if (!before.can_write || before.snapshot == null) {
                throw new IOError.PERMISSION_DENIED ("Watch positions are read-only");
            }
            if (pushed_at <= before.snapshot.last_push_at) {
                return;
            }
            var job = new WatermarkEncoding (before.snapshot.with_watermark (pushed_at));
            yield job.run ();
            if (!active () || cached != before.snapshot) {
                return;
            }
            var replacement = yield store.stage (job.encoded);
            if (!active () || cached != before.snapshot) {
                return;
            }
            // A concurrent edit wins. The watermark is a hint, so leaving
            // it unchanged is safe and never overwrites newer positions.
            StorageJson.check_revision (target, before.source_bytes);
            store.publish (replacement, job.snapshot, job.encoded);
            cached = job.snapshot;
        }

        public PushablePosition[] iter_pushable () {
            return identified_positions (true);
        }

        internal PushablePosition[] identified_positions (bool since_last_push) {
            PushablePosition[] result = {};
            var snap = snapshot ();
            if (snap == null) {
                return result;
            }
            foreach (var key in snap.keys) {
                var entry = snap.lookup (key);
                if (entry == null || entry.episode_id == null || entry.episode_id.length == 0) {
                    continue;
                }
                if (since_last_push && entry.updated_at <= snap.last_push_at) {
                    continue;
                }
                int split = key.last_index_of ("_");
                if (split <= 0 || split == key.length - 1) {
                    GLib.warning ("Skipping malformed watch_positions key %s in iter_pushable", key);
                    continue;
                }
                int release_id = 0;
                double ordinal = 0.0;
                if (!int.try_parse (key.substring (0, split), out release_id) ||
                    !double.try_parse (key.substring (split + 1), out ordinal)) {
                    GLib.warning ("Skipping malformed watch_positions key %s in iter_pushable", key);
                    continue;
                }
                result += new PushablePosition (release_id, ordinal, entry);
            }
            return result;
        }

        public double get_position (int release_id, double ordinal) {
            var snapshot = current ();
            if (snapshot == null) {
                return 0.0;
            }
            var entry = snapshot.lookup (PositionKey.make (release_id, ordinal));
            return entry == null ? 0.0 : entry.position;
        }

        public string? get_episode_id (int release_id, double ordinal) {
            var snapshot = current ();
            if (snapshot == null) {
                return null;
            }
            var entry = snapshot.lookup (PositionKey.make (release_id, ordinal));
            return entry == null ? null : entry.episode_id;
        }

        public double? get_updated_at (int release_id, double ordinal) {
            var snapshot = current ();
            if (snapshot == null) {
                return null;
            }
            var entry = snapshot.lookup (PositionKey.make (release_id, ordinal));
            return entry == null ? null : (double?) entry.updated_at;
        }

        public OrdinalPosition[] get_all_for_release (int release_id) {
            var result = new OrdinalPosition[0];
            var snapshot = current ();
            if (snapshot == null) {
                return result;
            }
            var prefix = "%d_".printf (release_id);
            foreach (var key in snapshot.keys) {
                if (!key.has_prefix (prefix)) {
                    continue;
                }
                double ordinal;
                if (!PositionKey.parse_ordinal (key.substring (prefix.length), out ordinal)) {
                    continue;
                }
                result += new OrdinalPosition (ordinal, snapshot.lookup (key).position);
            }
            return result;
        }

        public int get_completed_count () {
            var snapshot = current ();
            if (snapshot == null) {
                return 0;
            }
            return snapshot.count_completed ();
        }

        public static bool is_completed (double pos, double duration = 0.0) {
            if (pos == -1.0) {
                return true;
            }
            return pos > 0.0 && duration > 0.0 && pos >= duration * 0.9;
        }

        public double? get_last_activity (int release_id, WatchPositionsSnapshot? snapshot = null) {
            var source = snapshot ?? current ();
            if (source == null) {
                return null;
            }
            var prefix = "%d_".printf (release_id);
            double best = 0.0;
            foreach (var key in source.keys) {
                if (!key.has_prefix (prefix)) {
                    continue;
                }
                double timestamp = source.lookup (key).updated_at;
                if (timestamp > best) {
                    best = timestamp;
                }
            }
            return best > 0.0 ? (double?) best : null;
        }

        public WatchPositionsSnapshot? snapshot () {
            return current ();
        }

        public void clear_all () throws GLib.Error {
            require_writable ();
            if (target.query_exists ()) {
                target.delete ();
            }
            cached = new WatchPositionsSnapshot.empty ();
        }
    }
}
