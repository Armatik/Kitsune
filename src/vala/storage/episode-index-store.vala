// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class EpisodeIndexEntry : Object {
        public int release_id { get; construct; }
        public double ordinal { get; construct; }

        public EpisodeIndexEntry (int release_id, double ordinal) {
            Object (release_id: release_id, ordinal: ordinal);
        }

        internal Json.Object to_json () {
            var object = new Json.Object ();
            object.set_int_member ("release_id", release_id);
            // set_double_member keeps integral ordinals as "1.0" in the JSON
            // text; Python parses that back as float and builds "42_1.0" keys.
            object.set_double_member ("ordinal", ordinal);
            return object;
        }
    }

    public class EpisodeIndexSnapshot : Object {
        private HashTable<string, EpisodeIndexEntry> entries;

        public EpisodeIndexSnapshot (string[] episode_ids, EpisodeIndexEntry[] values) {
            entries = new HashTable<string, EpisodeIndexEntry> (str_hash, str_equal);
            var count = int.min (episode_ids.length, values.length);
            for (int index = 0; index < count; index++) {
                entries.insert (episode_ids[index], values[index]);
            }
        }

        public EpisodeIndexSnapshot.empty () {
            this (new string[0], new EpisodeIndexEntry[0]);
        }

        public int size { get { return (int) entries.size (); } }

        public string[] keys {
            owned get {
                string[] result = {};
                foreach (var key in entries.get_keys ()) {
                    result += key;
                }
                return result;
            }
        }

        public EpisodeIndexEntry? get_entry (string episode_id) {
            return entries.lookup (episode_id);
        }

        // A loaded snapshot can be shared by the read cache and a worker.
        // Entries are immutable, so the builder needs its own table only.
        internal EpisodeIndexSnapshot copy_for_update () {
            var result = new EpisodeIndexSnapshot.empty ();
            entries.foreach ((key, entry) => { result.entries[key] = entry; });
            return result;
        }

        // Mutate only the private batch snapshot.
        internal bool put (string episode_id, EpisodeIndexEntry entry) {
            var old = entries.lookup (episode_id);
            if (old != null && old.release_id == entry.release_id && old.ordinal == entry.ordinal) {
                return false;
            }
            entries[episode_id] = entry;
            return true;
        }

        public EpisodeIndexSnapshot with_entry (string episode_id, EpisodeIndexEntry entry) {
            string[] ids = {};
            EpisodeIndexEntry[] values = {};
            foreach (var key in entries.get_keys ()) {
                if (key == episode_id) {
                    continue;
                }
                ids += key;
                values += entries.lookup (key);
            }
            ids += episode_id;
            values += entry;
            return new EpisodeIndexSnapshot (ids, values);
        }

        internal Json.Object to_json () {
            var root = new Json.Object ();
            root.set_int_member ("version", 1);
            var index = new Json.Object ();
            entries.foreach ((key, entry) => {
                index.set_object_member (key, entry.to_json ());
            });
            root.set_object_member ("index", index);
            return root;
        }
    }

    public class EpisodeIndexLoadResult : Object {
        public EpisodeIndexSnapshot? snapshot { get; construct; }
        public StorageStatus status { get; construct; }
        public bool can_write { get; construct; }
        public bool sync_blocked { get; construct; }
        public string? warning { get; construct; }

        internal EpisodeIndexLoadResult (EpisodeIndexSnapshot? snapshot, StorageStatus status,
                                         bool can_write, bool sync_blocked, string? warning = null) {
            Object (snapshot: snapshot, status: status, can_write: can_write,
                    sync_blocked: sync_blocked, warning: warning);
        }
    }

    public class EpisodeIndexStore : Object {
        private GLib.File target;
        private AtomicFileWriter writer;
        private VerifiedSnapshot<EpisodeIndexSnapshot> verified = new VerifiedSnapshot<EpisodeIndexSnapshot> ();

        public EpisodeIndexStore (GLib.File target, AtomicFileWriter? writer = null) {
            this.target = target;
            this.writer = writer ?? new AtomicFileWriter ();
        }

        public static EpisodeIndexLoadResult load (GLib.File target) {
            return new EpisodeIndexStore (target).load_store ();
        }

        private EpisodeIndexLoadResult recover_corrupt (string detail) {
            try {
                var preserved = CorruptionQuarantine.preserve (target);
                return new EpisodeIndexLoadResult (
                    new EpisodeIndexSnapshot.empty (), StorageStatus.CORRUPT, false, true,
                    _("Corrupt episode index was preserved as %s: %s").printf (preserved.get_path (), detail));
            } catch (GLib.Error error) {
                return new EpisodeIndexLoadResult (
                    null, StorageStatus.IO_ERROR, false, true,
                    _("Could not quarantine corrupt episode index: %s").printf (error.message));
            }
        }

        internal EpisodeIndexLoadResult load_store () {
            try {
                target.query_info (GLib.FileAttribute.STANDARD_TYPE, GLib.FileQueryInfoFlags.NONE);
            } catch (GLib.Error error) {
                bool missing = error is GLib.IOError && error.code == GLib.IOError.NOT_FOUND;
                if (!missing) {
                    return new EpisodeIndexLoadResult (
                        null, StorageStatus.IO_ERROR, false, true, error.message);
                }
                try {
                    if (CorruptionQuarantine.exists (target)) {
                        return new EpisodeIndexLoadResult (
                            new EpisodeIndexSnapshot.empty (), StorageStatus.CORRUPT, false, true,
                            _("Episode index remains blocked until it is rebuilt after corruption"));
                    }
                } catch (GLib.Error quarantine_error) {
                    return new EpisodeIndexLoadResult (
                        null, StorageStatus.IO_ERROR, false, true, quarantine_error.message);
                }
                return new EpisodeIndexLoadResult (
                    new EpisodeIndexSnapshot.empty (), StorageStatus.MISSING, true, false);
            }

            uint8[] contents;
            string etag;
            try {
                target.load_contents (null, out contents, out etag);
            } catch (GLib.Error error) {
                return new EpisodeIndexLoadResult (
                    null, StorageStatus.IO_ERROR, false, true, error.message);
            }
            var known = verified.lookup (contents);
            if (known != null) {
                return new EpisodeIndexLoadResult (known, StorageStatus.READY, true, false);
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
            int version;
            if (!StorageJson.integer_member (object, "version", out version)) {
                return recover_corrupt ("Missing or invalid version");
            }
            if (version != 1) {
                return new EpisodeIndexLoadResult (
                    null, StorageStatus.UNKNOWN_VERSION, false, true,
                    _("Episode index uses an unknown persistent version"));
            }
            var index_node = object.has_member ("index") ? object.get_member ("index") : null;
            if (index_node == null || index_node.get_node_type () != Json.NodeType.OBJECT) {
                return recover_corrupt ("Missing or invalid index object");
            }
            string[] ids = {};
            EpisodeIndexEntry[] values = {};
            bool valid = true;
            index_node.get_object ().foreach_member ((obj, key, node) => {
                if (!valid) {
                    return;
                }
                if (node.get_node_type () != Json.NodeType.OBJECT) {
                    valid = false;
                    return;
                }
                var entry = node.get_object ();
                int release_id = 0;
                double ordinal = 0.0;
                if (!StorageJson.integer_member (entry, "release_id", out release_id) ||
                    !StorageJson.number_member (entry, "ordinal", out ordinal)) {
                    valid = false;
                    return;
                }
                ids += key;
                values += new EpisodeIndexEntry (release_id, ordinal);
            });
            if (!valid) {
                return recover_corrupt ("Invalid episode index entry");
            }
            var snapshot = new EpisodeIndexSnapshot (ids, values);
            verified.remember (new Bytes.take ((owned) contents), snapshot);
            return new EpisodeIndexLoadResult (snapshot, StorageStatus.READY, true, false);
        }

        public void save (EpisodeIndexSnapshot snapshot) throws GLib.Error {
            var state = load_store ();
            if (!state.can_write) {
                throw new GLib.IOError.PERMISSION_DENIED (
                    state.warning ?? _("Episode index is read-only"));
            }
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (snapshot.to_json ());
            var generator = new Json.Generator ();
            generator.set_root (node);
            generator.set_pretty (true);
            size_t length;
            var data = generator.to_data (out length);
            var bytes = new Bytes (data.data[0:length]);
            writer.write_bytes (target, bytes);
            verified.remember (bytes, snapshot);
        }

        // Explicit caller-confirmed recovery: the index is rebuildable from
        // the release cache. Only when the corrupt bytes are quarantined and
        // no live file exists; the quarantine file is preserved.
        public void recover_empty () throws GLib.Error {
            if (!CorruptionQuarantine.target_is_missing (target)) {
                throw new GLib.IOError.FAILED ("Episode index file exists; nothing to recover");
            }
            if (!CorruptionQuarantine.exists (target)) {
                throw new GLib.IOError.FAILED ("No quarantined episode index to recover from");
            }
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (new EpisodeIndexSnapshot.empty ().to_json ());
            var generator = new Json.Generator ();
            generator.set_root (node);
            generator.set_pretty (true);
            size_t length;
            var data = generator.to_data (out length);
            writer.write_bytes (target, new GLib.Bytes (data.data[0:length]));
        }

        internal void add_batch (HashTable<string, EpisodeIndexEntry> entries) throws Error {
            if (entries.size () == 0) {
                return;
            }
            var state = load_store ();
            if (!state.can_write || state.snapshot == null) {
                throw new IOError.PERMISSION_DENIED ("Episode index is read-only");
            }
            var updated = state.snapshot.copy_for_update ();
            bool changed = false;
            entries.foreach ((key, entry) => {
                changed = updated.put (key, entry) || changed;
            });
            if (changed) {
                save (updated);
            }
        }

        public bool add_from_release_data (int release_id, Json.Node raw_release) throws GLib.Error {
            var state = load_store ();
            if (!state.can_write) {
                throw new GLib.IOError.PERMISSION_DENIED (
                    state.warning ?? _("Episode index is read-only"));
            }
            if (raw_release == null || raw_release.get_node_type () != Json.NodeType.OBJECT) {
                return false;
            }
            var episodes = JsonUtils.array_member (raw_release.get_object (), "episodes");
            if (episodes == null || episodes.get_length () == 0) {
                return false;
            }
            var snapshot = state.snapshot.copy_for_update ();
            bool changed = false;
            for (uint index = 0; index < episodes.get_length (); index++) {
                var element = episodes.get_element (index);
                if (element.get_node_type () != Json.NodeType.OBJECT) {
                    continue;
                }
                var episode = element.get_object ();
                var episode_id = JsonUtils.string_member (episode, "id");
                double? ordinal = JsonUtils.nullable_double_member (episode, "ordinal");
                if (episode_id.length == 0 || ordinal == null) {
                    continue;
                }
                changed = snapshot.put (episode_id, new EpisodeIndexEntry (release_id, ordinal)) || changed;
            }
            if (!changed) {
                return false;
            }
            save (snapshot);
            return true;
        }

        public bool lookup (string episode_id, out int release_id, out double ordinal) {
            release_id = 0;
            ordinal = 0.0;
            var state = load_store ();
            if (state.snapshot == null) {
                return false;
            }
            var entry = state.snapshot.get_entry (episode_id);
            if (entry == null) {
                return false;
            }
            release_id = entry.release_id;
            ordinal = entry.ordinal;
            return true;
        }

        public int snapshot_size () {
            var state = load_store ();
            return state.snapshot == null ? 0 : state.snapshot.size;
        }

        public void clear () throws GLib.Error {
            var state = load_store ();
            if (!state.can_write) {
                throw new GLib.IOError.PERMISSION_DENIED (
                    state.warning ?? _("Episode index is read-only"));
            }
            if (target.query_exists ()) {
                target.delete ();
            }
        }
    }
}