// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class WatchPositionEntry : Object {
        public double position { get; construct; }
        public string? episode_id { get; construct; }
        public double updated_at { get; construct; }

        public WatchPositionEntry (double position, string? episode_id, double updated_at) {
            Object (position: position, episode_id: episode_id, updated_at: updated_at);
        }

        internal WatchPositionEntry copy () {
            return new WatchPositionEntry (position, episode_id, updated_at);
        }

        internal Json.Object to_json () {
            var object = new Json.Object ();
            object.set_double_member ("pos", position);
            if (episode_id == null) {
                object.set_null_member ("episode_id");
            } else {
                object.set_string_member ("episode_id", episode_id);
            }
            object.set_double_member ("updated_at", updated_at);
            return object;
        }
    }

    public class WatchPositionsSnapshot : Object {
        private HashTable<string, WatchPositionEntry> entries;
        public double last_push_at { get; construct; }

        public WatchPositionsSnapshot (string[] keys, WatchPositionEntry[] entries,
                                       double last_push_at = 0.0) {
            Object (last_push_at: last_push_at);
            this.entries = new HashTable<string, WatchPositionEntry> (str_hash, str_equal);
            var count = int.min (keys.length, entries.length);
            for (int index = 0; index < count; index++) {
                this.entries.insert (keys[index], entries[index].copy ());
            }
        }

        internal WatchPositionsSnapshot.take (owned HashTable<string, WatchPositionEntry> entries,
                                               double last_push_at) {
            Object (last_push_at: last_push_at);
            this.entries = (owned) entries;
        }

        public WatchPositionsSnapshot.empty () {
            this (new string[0], new WatchPositionEntry[0]);
        }

        public int size {
            get { return (int) entries.size (); }
        }

        public string[] keys {
            owned get {
                string[] result = {};
                foreach (var key in entries.get_keys ()) {
                    result += key;
                }
                return result;
            }
        }

        // The table and its construct-only entries are immutable after publication.
        internal WatchPositionsSnapshot with_watermark (double watermark) {
            return new WatchPositionsSnapshot.take (entries, watermark);
        }

        // Match the first occurrence of each UUID in snapshot key order,
        // including legacy snapshots containing duplicate episode IDs.
        internal double batch_watermark (GenericSet<string> remaining) {
            double latest = 0.0;
            foreach (unowned string key in entries.get_keys ()) {
                unowned var entry = entries.lookup (key);
                if (entry.episode_id != null && remaining.remove (entry.episode_id)) {
                    latest = double.max (latest, entry.updated_at);
                    if (remaining.length == 0) {
                        break;
                    }
                }
            }
            return latest;
        }

        internal int count_completed () {
            int count = 0;
            entries.foreach ((key, entry) => {
                if (entry.position == -1.0) {
                    count++;
                }
            });
            return count;
        }

        // The entries are construct-only. Internal readers may retain a
        // reference without allocating another object for every lookup.
        internal WatchPositionEntry? lookup (string key) {
            return entries.lookup (key);
        }

        public WatchPositionEntry? get_entry (string key) {
            var entry = entries.lookup (key);
            return entry == null ? null : entry.copy ();
        }

        internal Json.Object to_json () {
            var root = new Json.Object ();
            root.set_int_member ("version", 2);
            var json_entries = new Json.Object ();
            entries.foreach ((key, entry) => {
                json_entries.set_object_member (key, entry.to_json ());
            });
            root.set_object_member ("entries", json_entries);
            if (last_push_at != 0.0) {
                root.set_double_member ("last_push_at", last_push_at);
            }
            return root;
        }
    }

    public class WatchPositionsLoadResult : Object {
        public WatchPositionsSnapshot? snapshot { get; construct; }
        internal string? etag;
        internal Bytes? source_bytes;
        public StorageStatus status { get; construct; }
        public bool can_write { get; construct; }
        public bool sync_blocked { get; construct; }
        public string? warning { get; construct; }

        internal WatchPositionsLoadResult (WatchPositionsSnapshot? snapshot, StorageStatus status,
                                           bool can_write, bool sync_blocked, string? warning = null) {
            Object (snapshot: snapshot, status: status, can_write: can_write,
                    sync_blocked: sync_blocked, warning: warning);
        }
    }

    public class WatchPositionsStore : Object {
        private GLib.File target;
        private AtomicFileWriter writer;
        private VerifiedSnapshot<WatchPositionsSnapshot> verified = new VerifiedSnapshot<WatchPositionsSnapshot> ();

        public WatchPositionsStore (GLib.File target, AtomicFileWriter? writer = null) {
            this.target = target;
            this.writer = writer ?? new AtomicFileWriter ();
        }

        public static WatchPositionsLoadResult load (GLib.File target) {
            return new WatchPositionsStore (target).load_store ();
        }

        private WatchPositionsLoadResult recover_corrupt (string detail) {
            try {
                var preserved = CorruptionQuarantine.preserve (target);
                return new WatchPositionsLoadResult (
                    new WatchPositionsSnapshot.empty (), StorageStatus.CORRUPT, false, true,
                    _("Corrupt watch positions were preserved as %s: %s").printf (preserved.get_path (), detail));
            } catch (GLib.Error error) {
                return new WatchPositionsLoadResult (
                    null, StorageStatus.IO_ERROR, false, true,
                    _("Could not quarantine corrupt watch positions: %s").printf (error.message));
            }
        }

        internal WatchPositionsLoadResult load_store (bool capture_source = false) {
            try {
                target.query_info (GLib.FileAttribute.STANDARD_TYPE, GLib.FileQueryInfoFlags.NONE);
            } catch (GLib.Error error) {
                bool missing = error is GLib.IOError && error.code == GLib.IOError.NOT_FOUND;
                if (!missing) {
                    return new WatchPositionsLoadResult (
                        null, StorageStatus.IO_ERROR, false, true, error.message);
                }
                try {
                    if (CorruptionQuarantine.exists (target)) {
                        return new WatchPositionsLoadResult (
                            new WatchPositionsSnapshot.empty (), StorageStatus.CORRUPT, false, true,
                            _("Watch positions remain blocked until explicit recovery after corruption"));
                    }
                } catch (GLib.Error quarantine_error) {
                    return new WatchPositionsLoadResult (
                        null, StorageStatus.IO_ERROR, false, true, quarantine_error.message);
                }
                return new WatchPositionsLoadResult (
                    new WatchPositionsSnapshot.empty (), StorageStatus.MISSING, true, false);
            }

            uint8[] contents;
            string etag;
            try {
                target.load_contents (null, out contents, out etag);
            } catch (GLib.Error error) {
                return new WatchPositionsLoadResult (
                    null, StorageStatus.IO_ERROR, false, true, error.message);
            }

            var known = verified.lookup (contents);
            if (known != null) {
                var cached = new WatchPositionsLoadResult (known, StorageStatus.READY, true, false);
                cached.etag = etag;
                if (capture_source) {
                    cached.source_bytes = new Bytes.take ((owned) contents);
                }
                return cached;
            }
            Json.Node root;
            try {
                root = JsonUtils.parse_document (contents);
            } catch (GLib.Error error) {
                return recover_corrupt (error.message);
            }
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                return recover_corrupt ("Expected a JSON object");
            }
            var object = root.get_object ();
            if (!object.has_member ("version")) {
                var legacy = load_v1 (object);
                legacy.etag = etag;
                if (capture_source) {
                    legacy.source_bytes = new Bytes.take ((owned) contents);
                }
                return legacy;
            }
            var version_node = object.get_member ("version");
            if (version_node.get_node_type () != Json.NodeType.VALUE ||
                version_node.get_value_type () != typeof (int64) ||
                object.get_int_member ("version") != 2) {
                return new WatchPositionsLoadResult (
                    null, StorageStatus.UNKNOWN_VERSION, false, true,
                    _("Watch positions use an unknown persistent version"));
            }
            var state = load_v2 (object);
            state.etag = etag;
            if (state.can_write && state.snapshot != null) {
                var bytes = new Bytes.take ((owned) contents);
                verified.remember (bytes, state.snapshot);
                if (capture_source) {
                    state.source_bytes = bytes;
                }
            }
            return state;
        }

        private WatchPositionsLoadResult load_v1 (Json.Object object) {
            double modified = new GLib.DateTime.now_utc ().to_unix ();
            try {
                modified = (double) target.query_info (
                    GLib.FileAttribute.TIME_MODIFIED, GLib.FileQueryInfoFlags.NONE
                ).get_attribute_uint64 (GLib.FileAttribute.TIME_MODIFIED);
            } catch (GLib.Error error) {
            }
            var migrated = new Json.Object ();
            bool valid = true;
            object.foreach_member ((obj, key, node) => {
                if (node.get_node_type () != Json.NodeType.VALUE) {
                    valid = false;
                    return;
                }
                double position;
                if (node.get_value_type () == typeof (double)) {
                    position = node.get_double ();
                } else if (node.get_value_type () == typeof (int64)) {
                    position = (double) node.get_int ();
                } else {
                    valid = false;
                    return;
                }
                migrated.set_object_member (key, new WatchPositionEntry (position, null, modified).to_json ());
            });
            if (!valid) {
                return recover_corrupt ("Invalid v1 watch position entry");
            }
            return snapshot_result (migrated, 0.0, StorageStatus.MIGRATED);
        }

        private WatchPositionsLoadResult load_v2 (Json.Object object) {
            var entries_node = object.get_member ("entries");
            if (entries_node == null || entries_node.get_node_type () != Json.NodeType.OBJECT) {
                return recover_corrupt ("Missing or invalid entries object");
            }
            double watermark = 0.0;
            if (object.has_member ("last_push_at")) {
                if (!StorageJson.number_member (object, "last_push_at", out watermark)) {
                    return recover_corrupt ("Invalid last_push_at");
                }
            }
            return snapshot_result (entries_node.get_object (), watermark, StorageStatus.READY);
        }

        private WatchPositionsLoadResult snapshot_result (Json.Object entries, double watermark,
                                                           StorageStatus status) {
            var decoded = new HashTable<string, WatchPositionEntry> (str_hash, str_equal);
            bool valid = true;
            entries.foreach_member ((obj, key, node) => {
                if (!valid) {
                    return;
                }
                if (node.get_node_type () != Json.NodeType.OBJECT) {
                    valid = false;
                    return;
                }
                var entry = node.get_object ();
                double position = 0.0;
                double updated_at = 0.0;
                if (!StorageJson.number_member (entry, "pos", out position) ||
                    !StorageJson.number_member (entry, "updated_at", out updated_at)) {
                    valid = false;
                    return;
                }
                string? episode_id = null;
                if (entry.has_member ("episode_id")) {
                    var episode_node = entry.get_member ("episode_id");
                    if (episode_node.get_node_type () == Json.NodeType.VALUE &&
                        episode_node.get_value_type () == typeof (string)) {
                        episode_id = entry.get_string_member ("episode_id");
                    } else if (episode_node.get_node_type () != Json.NodeType.NULL) {
                        valid = false;
                        return;
                    }
                }
                decoded[key] = new WatchPositionEntry (position, episode_id, updated_at);
            });
            if (!valid) {
                return recover_corrupt ("Invalid watch position entry");
            }
            return new WatchPositionsLoadResult (
                new WatchPositionsSnapshot.take ((owned) decoded, watermark), status, true,
                status == StorageStatus.CORRUPT);
        }

        public void save (WatchPositionsSnapshot snapshot) throws GLib.Error {
            var state = load_store ();
            if (!state.can_write) {
                throw new GLib.IOError.PERMISSION_DENIED (
                    state.warning ?? _("Watch positions are read-only"));
            }
            write_snapshot (snapshot);
        }

        // Explicit caller-confirmed recovery: only when the corrupt bytes are
        // already quarantined and no live file exists. The quarantine file is
        // preserved; ordinary save() stays blocked until this is called.
        public void recover_empty () throws GLib.Error {
            if (!CorruptionQuarantine.target_is_missing (target)) {
                throw new GLib.IOError.FAILED ("Watch positions file exists; nothing to recover");
            }
            if (!CorruptionQuarantine.exists (target)) {
                throw new GLib.IOError.FAILED ("No quarantined watch positions to recover from");
            }
            write_snapshot (new WatchPositionsSnapshot.empty ());
        }

        internal async AtomicReplacement stage (Bytes bytes) throws Error {
            return yield writer.prepare_async (target, bytes, null);
        }

        internal void publish (AtomicReplacement replacement, WatchPositionsSnapshot snapshot, Bytes bytes) throws Error {
            replacement.commit ();
            verified.remember (bytes, snapshot);
        }

        private void write_snapshot (WatchPositionsSnapshot snapshot) throws GLib.Error {
            write_validated (snapshot, encode (snapshot));
        }

        internal void write_validated (WatchPositionsSnapshot snapshot, Bytes bytes) throws Error {
            writer.write_bytes (target, bytes);
            verified.remember (bytes, snapshot);
        }

        internal static Bytes encode (WatchPositionsSnapshot snapshot) {
            var root = snapshot.to_json ();
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (root);
            var generator = new Json.Generator ();
            generator.set_root (node);
            generator.set_pretty (true);
            size_t length;
            var data = generator.to_data (out length);
            return new Bytes (data.data[0:length]);
        }
    }
}
