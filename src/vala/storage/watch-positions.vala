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

        public ServerTimecodeEntry (string episode_id, double time, bool is_watched, double updated_at) {
            Object (episode_id: episode_id, time: time, is_watched: is_watched, updated_at: updated_at);
        }
    }

    public class ServerTimecodeApplySummary : Object {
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
                entries += snapshot.get_entry (existing_key);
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
                entries += snapshot.get_entry (existing_key);
            }
            return new WatchPositionsSnapshot (keys, entries, snapshot.last_push_at);
        }

        public bool save_position (int release_id, double ordinal, double position,
                                   string? episode_id = null) throws GLib.Error {
            var snapshot = require_writable ();
            var key = PositionKey.make (release_id, ordinal);
            var existing = snapshot.get_entry (key);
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
            var existing = snapshot.get_entry (key);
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
                var existing = snapshot.get_entry (key);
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
                entries += snapshot.get_entry (key);
            }
            persist (new WatchPositionsSnapshot (keys, entries, snapshot.last_push_at));
        }

        public bool remove_position (int release_id, double ordinal) throws GLib.Error {
            var snapshot = require_writable ();
            var key = PositionKey.make (release_id, ordinal);
            if (snapshot.get_entry (key) == null) {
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
                if (snapshot.get_entry (key) != null) {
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
                entries += snapshot.get_entry (key);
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
                var candidate = snapshot.get_entry (existing_key);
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
                existing = snapshot.get_entry (key);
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

        private static WatchPositionsSnapshot with_watermark (WatchPositionsSnapshot snapshot, double watermark) {
            string[] keys = {};
            WatchPositionEntry[] entries = {};
            foreach (var key in snapshot.keys) {
                keys += key;
                entries += snapshot.get_entry (key);
            }
            return new WatchPositionsSnapshot (keys, entries, watermark);
        }

        // Batch server apply: one positions snapshot save for the whole batch,
        // advancing last_push_at to the maximum updated_at among successfully
        // applied entries in that same write. Skipped/unmapped entries never
        // raise the watermark; a storage-blocked write reports the intended
        // applications as blocked and leaves state and watermark untouched.
        public ServerTimecodeApplySummary apply_server_entries (ServerTimecodeEntry[] items,
                                                                EpisodeIndexStore index) {
            var summary = new ServerTimecodeApplySummary ();
            var state = store.load_store ();
            if (!state.can_write || state.snapshot == null) {
                summary.blocked = items.length;
                return summary;
            }
            var snapshot = state.snapshot;
            var index_state = index.load_store ();
            var working = snapshot;
            double watermark = snapshot.last_push_at;
            foreach (var item in items) {
                string? key = null;
                WatchPositionEntry? existing = null;
                foreach (var existing_key in working.keys) {
                    var candidate = working.get_entry (existing_key);
                    if (candidate.episode_id == item.episode_id) {
                        key = existing_key;
                        existing = candidate;
                        break;
                    }
                }
                if (key == null) {
                    if (!index_state.can_write || index_state.snapshot == null) {
                        summary.blocked++;
                        continue;
                    }
                    var mapped = index_state.snapshot.get_entry (item.episode_id);
                    if (mapped == null) {
                        summary.unmapped++;
                        continue;
                    }
                    key = PositionKey.make (mapped.release_id, mapped.ordinal);
                    existing = working.get_entry (key);
                }
                if (existing != null && existing.updated_at >= item.updated_at) {
                    summary.skipped++;
                    continue;
                }
                // Server partials stay raw: no local rounding on this path.
                working = with_entry (working, key, new WatchPositionEntry (
                    item.is_watched ? -1.0 : item.time, item.episode_id, item.updated_at));
                summary.applied++;
                watermark = double.max (watermark, item.updated_at);
            }
            if (summary.applied == 0) {
                cached = snapshot;
                return summary;
            }
            try {
                persist (with_watermark (working, watermark));
            } catch (GLib.Error error) {
                summary.blocked += summary.applied;
                summary.applied = 0;
                cached = snapshot;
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
            persist (with_watermark (snapshot, pushed_at));
            return true;
        }

        public PushablePosition[] iter_pushable () {
            PushablePosition[] result = {};
            var snap = snapshot ();
            if (snap == null) {
                return result;
            }
            foreach (var key in snap.keys) {
                var entry = snap.get_entry (key);
                if (entry == null || entry.episode_id == null || entry.episode_id.length == 0) {
                    continue;
                }
                if (entry.updated_at <= snap.last_push_at) {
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
            var entry = snapshot.get_entry (PositionKey.make (release_id, ordinal));
            return entry == null ? 0.0 : entry.position;
        }

        public string? get_episode_id (int release_id, double ordinal) {
            var snapshot = current ();
            if (snapshot == null) {
                return null;
            }
            var entry = snapshot.get_entry (PositionKey.make (release_id, ordinal));
            return entry == null ? null : entry.episode_id;
        }

        public double? get_updated_at (int release_id, double ordinal) {
            var snapshot = current ();
            if (snapshot == null) {
                return null;
            }
            var entry = snapshot.get_entry (PositionKey.make (release_id, ordinal));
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
                result += new OrdinalPosition (ordinal, snapshot.get_entry (key).position);
            }
            return result;
        }

        public int get_completed_count () {
            var snapshot = current ();
            if (snapshot == null) {
                return 0;
            }
            int count = 0;
            foreach (var key in snapshot.keys) {
                if (snapshot.get_entry (key).position == -1.0) {
                    count++;
                }
            }
            return count;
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
                double timestamp = source.get_entry (key).updated_at;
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
