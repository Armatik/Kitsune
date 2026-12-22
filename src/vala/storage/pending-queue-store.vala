// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class PendingOperation : Object {
        private Json.Node payload_node;
        private Json.Node extra_node;

        public string id { get; construct; }
        public string operation { get; construct; }
        public int release_id { get; construct; }
        public int user_id { get; construct; }
        public double created_at { get; construct; }
        public int attempt_count { get; construct; }
        public double next_retry_at { get; construct; }
        public string? last_error { get; construct; }

        // A node copy alone shares object, array and scalar storage. Detach
        // the graph at public boundaries without encoding and parsing JSON.
        internal static Json.Node copy_json (Json.Node source) {
            var result = new Json.Node (source.get_node_type ());
            switch (source.get_node_type ()) {
                case Json.NodeType.OBJECT:
                    var object = new Json.Object ();
                    source.get_object ().foreach_member ((owner, name, child) => {
                        object.set_member (name, copy_json (child));
                    });
                    result.take_object ((owned) object);
                    break;
                case Json.NodeType.ARRAY:
                    var array = new Json.Array ();
                    unowned var children = source.get_array ();
                    for (uint i = 0; i < children.get_length (); i++) {
                        array.add_element (copy_json (children.get_element (i)));
                    }
                    result.take_array ((owned) array);
                    break;
                case Json.NodeType.VALUE:
                    result.set_value (source.get_value ());
                    break;
                case Json.NodeType.NULL:
                    break;
            }
            return result;
        }

        public Json.Node payload {
            owned get { return copy_json (payload_node); }
        }

        public Json.Node extra_fields {
            owned get { return copy_json (extra_node); }
        }

        public PendingOperation (string id, string operation, int release_id, int user_id,
                                 Json.Node payload, double created_at, int attempt_count = 0,
                                 double next_retry_at = 0.0, string? last_error = null,
                                 Json.Node? extra_fields = null) {
            this.take (id, operation, release_id, user_id, copy_json (payload), created_at,
                       attempt_count, next_retry_at, last_error,
                       extra_fields == null ? null : copy_json (extra_fields));
        }

        internal PendingOperation.take (string id, string operation, int release_id, int user_id,
                                        owned Json.Node payload, double created_at, int attempt_count = 0,
                                        double next_retry_at = 0.0, string? last_error = null,
                                        owned Json.Node? extra_fields = null) {
            Object (id: id, operation: operation, release_id: release_id, user_id: user_id,
                    created_at: created_at, attempt_count: attempt_count,
                    next_retry_at: next_retry_at, last_error: last_error);
            payload_node = (owned) payload;
            payload_node.seal ();
            extra_node = (owned) extra_fields ?? JsonUtils.node_from_object (new Json.Object ());
        }

        internal unowned Json.Node read_payload () {
            return payload_node;
        }

        internal PendingOperation with_retry (int attempts, double retry, string? error) {
            return new PendingOperation.take (id, operation, release_id, user_id, payload_node.copy (),
                                              created_at, attempts, retry, error, extra_node.copy ());
        }

        internal Json.Object to_json () {
            var object = new Json.Object ();
            extra_node.get_object ().foreach_member ((owner, name, value) => {
                object.set_member (name, value.copy ());
            });
            object.set_string_member ("id", id);
            object.set_string_member ("op", operation);
            object.set_int_member ("release_id", release_id);
            object.set_int_member ("user_id", user_id);
            object.set_member ("payload", payload_node.copy ());
            object.set_double_member ("created_at", created_at);
            object.set_int_member ("attempt_count", attempt_count);
            object.set_double_member ("next_retry_at", next_retry_at);
            if (last_error == null) {
                object.set_null_member ("last_error");
            } else {
                object.set_string_member ("last_error", last_error);
            }
            return object;
        }
    }

    public class PendingQueueSnapshot : Object {
        private PendingOperation[] stored_operations;

        public PendingQueueSnapshot (PendingOperation[] operations) {
            // The array is detached. Each operation is immutable and shared.
            stored_operations = operations;
        }

        public PendingQueueSnapshot.empty () {
            this (new PendingOperation[0]);
        }

        public int size {
            get { return stored_operations.length; }
        }

        public PendingOperation[] get_operations () {
            return stored_operations;
        }

        internal Json.Object to_json () {
            var root = new Json.Object ();
            root.set_int_member ("version", 1);
            var array = new Json.Array ();
            foreach (var operation in stored_operations) {
                array.add_object_element (operation.to_json ());
            }
            root.set_array_member ("ops", array);
            return root;
        }
    }

    public class PendingQueueLoadResult : Object {
        public PendingQueueSnapshot? snapshot { get; construct; }
        public StorageStatus status { get; construct; }
        public bool can_write { get; construct; }
        public bool sync_blocked { get; construct; }
        public string? warning { get; construct; }

        internal PendingQueueLoadResult (PendingQueueSnapshot? snapshot, StorageStatus status,
                                         bool can_write, bool sync_blocked, string? warning = null) {
            Object (snapshot: snapshot, status: status, can_write: can_write,
                    sync_blocked: sync_blocked, warning: warning);
        }
    }

    public class PendingQueueStore : Object {
        private GLib.File target;
        private AtomicFileWriter writer;
        // A successful write can serve as the next validation result only
        // after comparing the entire file. Bound retained memory per queue.
        private const size_t CACHE_LIMIT = 4 * 1024 * 1024;
        private Bytes? last_written;

        public PendingQueueStore (GLib.File target, AtomicFileWriter? writer = null) {
            this.target = target;
            this.writer = writer ?? new AtomicFileWriter ();
        }

        public static PendingQueueLoadResult load (GLib.File target) {
            return new PendingQueueStore (target).load_store ();
        }

        private PendingQueueLoadResult recover_corrupt (string detail) {
            try {
                var preserved = CorruptionQuarantine.preserve (target);
                return new PendingQueueLoadResult (
                    new PendingQueueSnapshot.empty (), StorageStatus.CORRUPT, true, true,
                    _("Corrupt pending queue was preserved as %s: %s").printf (preserved.get_path (), detail));
            } catch (GLib.Error error) {
                return new PendingQueueLoadResult (
                    null, StorageStatus.IO_ERROR, false, true,
                    _("Could not quarantine corrupt pending queue: %s").printf (error.message));
            }
        }

        internal PendingQueueLoadResult load_store () {
            return read_store (true);
        }

        private PendingQueueLoadResult read_store (bool materialize) {
            try {
                target.query_info (GLib.FileAttribute.STANDARD_TYPE, GLib.FileQueryInfoFlags.NONE);
            } catch (GLib.Error error) {
                bool missing = error is GLib.IOError && error.code == GLib.IOError.NOT_FOUND;
                if (!missing) {
                    return new PendingQueueLoadResult (
                        null, StorageStatus.IO_ERROR, false, true, error.message);
                }
                try {
                    if (CorruptionQuarantine.exists (target)) {
                        return new PendingQueueLoadResult (
                            new PendingQueueSnapshot.empty (), StorageStatus.CORRUPT, true, true,
                            _("Pending queue remains blocked until explicit recovery after corruption"));
                    }
                } catch (GLib.Error quarantine_error) {
                    return new PendingQueueLoadResult (
                        null, StorageStatus.IO_ERROR, false, true, quarantine_error.message);
                }
                return new PendingQueueLoadResult (
                    new PendingQueueSnapshot.empty (), StorageStatus.MISSING, true, false);
            }

            uint8[] contents;
            string etag;
            try {
                target.load_contents (null, out contents, out etag);
            } catch (GLib.Error error) {
                return new PendingQueueLoadResult (
                    null, StorageStatus.IO_ERROR, false, true, error.message);
            }

            if (!materialize && last_written != null && contents.length == last_written.get_size () &&
                Memory.cmp (contents, last_written.get_data (), contents.length) == 0) {
                return new PendingQueueLoadResult (null, StorageStatus.READY, true, false);
            }
            Json.Node? root;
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
                return new PendingQueueLoadResult (
                    null, StorageStatus.UNKNOWN_VERSION, false, true,
                    _("Pending queue uses an unknown persistent version"));
            }
            var version_node = object.get_member ("version");
            if (version_node.get_node_type () != Json.NodeType.VALUE ||
                version_node.get_value_type () != typeof (int64) ||
                object.get_int_member ("version") != 1) {
                return new PendingQueueLoadResult (
                    null, StorageStatus.UNKNOWN_VERSION, false, true,
                    _("Pending queue uses an unknown persistent version"));
            }
            var operations_node = object.get_member ("ops");
            if (operations_node == null || operations_node.get_node_type () != Json.NodeType.ARRAY) {
                return recover_corrupt ("Missing or invalid ops array");
            }
            return parse_operations (operations_node.get_array (), materialize);
        }

        internal static bool valid_operation (string kind, int release_id, int user_id, Json.Node payload) {
            if (kind.strip () == "" || release_id <= 0 || user_id <= 0 ||
                payload.get_node_type () != Json.NodeType.OBJECT) {
                return false;
            }
            unowned var data = payload.get_object ();
            if (kind == "save_timecode") {
                if (data.has_member ("edit_revision") &&
                    (!JsonUtils.has_type (data, "edit_revision", typeof (int64)) ||
                     data.get_int_member ("edit_revision") < 0 || data.get_int_member ("edit_revision") > int.MAX)) {
                    return false;
                }
                double position = 0;
                return JsonUtils.string_member (data, "episode_id").strip () != "" &&
                    JsonUtils.has_type (data, "is_watched", typeof (bool)) &&
                    StorageJson.number_member (data, "time", out position) && position.is_finite () &&
                    (position >= 0 || (position == -1 && data.get_boolean_member ("is_watched")));
            }
            if (kind == "add_collection") {
                return JsonUtils.string_member (data, "collection_type").strip () != "";
            }
            // Preserve the payload of operations from a newer client.
            return true;
        }

        private PendingQueueLoadResult parse_operations (Json.Array array, bool materialize) {
            PendingOperation[] operations = {};
            var ids = new GenericSet<string> (str_hash, str_equal);
            for (uint index = 0; index < array.get_length (); index++) {
                var node = array.get_element (index);
                if (node.get_node_type () != Json.NodeType.OBJECT) {
                    return recover_corrupt ("Pending operation is not an object");
                }
                var object = node.get_object ();
                int release_id = 0;
                int user_id = 0;
                int attempt_count = 0;
                double created_at = 0.0;
                double next_retry_at = 0.0;
                if (!object.has_member ("id") || object.get_member ("id").get_value_type () != typeof (string) ||
                    !object.has_member ("op") || object.get_member ("op").get_value_type () != typeof (string) ||
                    !StorageJson.integer_member (object, "release_id", out release_id) ||
                    !StorageJson.integer_member (object, "user_id", out user_id) ||
                    !object.has_member ("payload") || object.get_member ("payload").get_node_type () != Json.NodeType.OBJECT ||
                    !StorageJson.number_member (object, "created_at", out created_at) ||
                    !StorageJson.integer_member (object, "attempt_count", out attempt_count) ||
                    !StorageJson.number_member (object, "next_retry_at", out next_retry_at) ||
                    !object.has_member ("last_error")) {
                    return recover_corrupt ("Pending operation is missing a required field");
                }
                string id = object.get_string_member ("id");
                string kind = object.get_string_member ("op");
                if (id.strip () == "" || !ids.add (id) || attempt_count < 0 ||
                    !created_at.is_finite () || !next_retry_at.is_finite () ||
                    !valid_operation (kind, release_id, user_id, object.get_member ("payload"))) {
                    return recover_corrupt ("Invalid or ambiguous pending operation");
                }
                string? last_error = null;
                var error_node = object.get_member ("last_error");
                if (error_node.get_node_type () == Json.NodeType.VALUE &&
                    error_node.get_value_type () == typeof (string)) {
                    last_error = object.get_string_member ("last_error");
                } else if (error_node.get_node_type () != Json.NodeType.NULL) {
                    return recover_corrupt ("Invalid last_error");
                }
                // Saving still validates the current file, but does not need
                // another in-memory copy of all previous operations.
                if (!materialize) {
                    continue;
                }
                var extra = new Json.Node (Json.NodeType.OBJECT);
                var extra_object = new Json.Object ();
                extra.set_object (extra_object);
                string[] standard_fields = {
                    "id", "op", "release_id", "user_id", "payload", "created_at",
                    "attempt_count", "next_retry_at", "last_error"
                };
                object.foreach_member ((obj, field, value) => {
                    if (!(field in standard_fields)) {
                        extra_object.set_member (field, value.copy ());
                    }
                });
                operations += new PendingOperation.take (
                    id, kind,
                    release_id, user_id, object.get_member ("payload").copy (), created_at,
                    attempt_count, next_retry_at, last_error, (owned) extra);
            }
            return new PendingQueueLoadResult (
                materialize ? new PendingQueueSnapshot (operations) : null, StorageStatus.READY, true, false);
        }

        public void recover_empty () throws GLib.Error {
            if (!CorruptionQuarantine.target_is_missing (target) || !CorruptionQuarantine.exists (target)) {
                throw new GLib.IOError.PERMISSION_DENIED (
                    "Pending queue recovery requires a missing live file and an existing quarantine");
            }
            write_snapshot (new PendingQueueSnapshot.empty ());
        }

        public void save (PendingQueueSnapshot snapshot) throws GLib.Error {
            var state = read_store (false);
            if (!state.can_write || state.sync_blocked) {
                throw new GLib.IOError.PERMISSION_DENIED (
                    state.warning ?? _("Pending queue is read-only"));
            }
            write_snapshot (snapshot);
        }

        private void write_snapshot (PendingQueueSnapshot snapshot) throws GLib.Error {
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (snapshot.to_json ());
            var generator = new Json.Generator ();
            generator.set_root (node);
            generator.set_pretty (true);
            size_t length;
            var data = generator.to_data (out length);
            var bytes = new GLib.Bytes (data.data[0:length]);
            writer.write_bytes (target, bytes);
            last_written = length <= CACHE_LIMIT ? bytes : null;
        }
    }
}
