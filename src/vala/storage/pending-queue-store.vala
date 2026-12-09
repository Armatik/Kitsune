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

        public Json.Node payload {
            owned get { return StorageJson.deep_copy (payload_node); }
        }

        public Json.Node extra_fields {
            owned get { return StorageJson.deep_copy (extra_node); }
        }

        public PendingOperation (string id, string operation, int release_id, int user_id,
                                 Json.Node payload, double created_at, int attempt_count = 0,
                                 double next_retry_at = 0.0, string? last_error = null,
                                 Json.Node? extra_fields = null) {
            Object (id: id, operation: operation, release_id: release_id, user_id: user_id,
                    created_at: created_at, attempt_count: attempt_count,
                    next_retry_at: next_retry_at, last_error: last_error);
            payload_node = StorageJson.deep_copy (payload);
            if (extra_fields == null) {
                extra_node = new Json.Node (Json.NodeType.OBJECT);
                extra_node.set_object (new Json.Object ());
            } else {
                extra_node = StorageJson.deep_copy (extra_fields);
            }
        }

        internal PendingOperation copy () {
            return new PendingOperation (id, operation, release_id, user_id, payload_node,
                                         created_at, attempt_count, next_retry_at, last_error,
                                         extra_node);
        }

        internal Json.Object to_json () {
            var object = StorageJson.deep_copy (extra_node).get_object ();
            object.set_string_member ("id", id);
            object.set_string_member ("op", operation);
            object.set_int_member ("release_id", release_id);
            object.set_int_member ("user_id", user_id);
            object.set_member ("payload", StorageJson.deep_copy (payload_node));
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
            stored_operations = new PendingOperation[0];
            foreach (var operation in operations) {
                stored_operations += operation.copy ();
            }
        }

        public PendingQueueSnapshot.empty () {
            this (new PendingOperation[0]);
        }

        public int size {
            get { return stored_operations.length; }
        }

        public PendingOperation[] get_operations () {
            var result = new PendingOperation[0];
            foreach (var operation in stored_operations) {
                result += operation.copy ();
            }
            return result;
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

        public PendingQueueStore (GLib.File target, AtomicFileWriter? writer = null) {
            this.target = target;
            this.writer = writer ?? new AtomicFileWriter ();
        }

        public static PendingQueueLoadResult load (GLib.File target) {
            return new PendingQueueStore (target).load_store ();
        }

        private static bool number_member (Json.Object object, string name, out double value) {
            value = 0.0;
            if (!object.has_member (name)) {
                return false;
            }
            var node = object.get_member (name);
            if (node.get_node_type () != Json.NodeType.VALUE) {
                return false;
            }
            if (node.get_value_type () == typeof (double)) {
                value = object.get_double_member (name);
                return true;
            }
            if (node.get_value_type () == typeof (int64)) {
                value = (double) object.get_int_member (name);
                return true;
            }
            return false;
        }

        private static bool integer_member (Json.Object object, string name, out int value) {
            double number;
            value = 0;
            if (!number_member (object, name, out number) || !number.is_finite () ||
                number < int.MIN || number > int.MAX) {
                return false;
            }
            value = (int) number;
            return number == (double) value;
        }

        private PendingQueueLoadResult recover_corrupt (string detail) {
            try {
                var preserved = CorruptionQuarantine.preserve (target);
                return new PendingQueueLoadResult (
                    new PendingQueueSnapshot.empty (), StorageStatus.CORRUPT, true, true,
                    "Corrupt pending queue was preserved as %s: %s".printf (preserved.get_path (), detail));
            } catch (GLib.Error error) {
                return new PendingQueueLoadResult (
                    null, StorageStatus.IO_ERROR, false, true,
                    "Could not quarantine corrupt pending queue: %s".printf (error.message));
            }
        }

        internal PendingQueueLoadResult load_store () {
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
                            "Pending queue remains blocked until explicit recovery after corruption");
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

            Json.Node root;
            try {
                var parser = new Json.Parser ();
                parser.load_from_data (((string) contents).substring (0, contents.length));
                root = parser.get_root ().copy ();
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
                    "Pending queue uses an unknown persistent version");
            }
            var version_node = object.get_member ("version");
            if (version_node.get_node_type () != Json.NodeType.VALUE ||
                version_node.get_value_type () != typeof (int64) ||
                object.get_int_member ("version") != 1) {
                return new PendingQueueLoadResult (
                    null, StorageStatus.UNKNOWN_VERSION, false, true,
                    "Pending queue uses an unknown persistent version");
            }
            var operations_node = object.get_member ("ops");
            if (operations_node == null || operations_node.get_node_type () != Json.NodeType.ARRAY) {
                return recover_corrupt ("Missing or invalid ops array");
            }
            return parse_operations (operations_node.get_array ());
        }

        private PendingQueueLoadResult parse_operations (Json.Array array) {
            PendingOperation[] operations = {};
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
                    !integer_member (object, "release_id", out release_id) ||
                    !integer_member (object, "user_id", out user_id) ||
                    !object.has_member ("payload") || object.get_member ("payload").get_node_type () != Json.NodeType.OBJECT ||
                    !number_member (object, "created_at", out created_at) ||
                    !integer_member (object, "attempt_count", out attempt_count) ||
                    !number_member (object, "next_retry_at", out next_retry_at) ||
                    !object.has_member ("last_error")) {
                    return recover_corrupt ("Pending operation is missing a required field");
                }
                string? last_error = null;
                var error_node = object.get_member ("last_error");
                if (error_node.get_node_type () == Json.NodeType.VALUE &&
                    error_node.get_value_type () == typeof (string)) {
                    last_error = object.get_string_member ("last_error");
                } else if (error_node.get_node_type () != Json.NodeType.NULL) {
                    return recover_corrupt ("Invalid last_error");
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
                        extra_object.set_member (field, StorageJson.deep_copy (value));
                    }
                });
                operations += new PendingOperation (
                    object.get_string_member ("id"), object.get_string_member ("op"),
                    release_id, user_id, object.get_member ("payload"), created_at,
                    attempt_count, next_retry_at, last_error, extra);
            }
            return new PendingQueueLoadResult (
                new PendingQueueSnapshot (operations), StorageStatus.READY, true, false);
        }

        public void save (PendingQueueSnapshot snapshot) throws GLib.Error {
            var state = load_store ();
            if (!state.can_write) {
                throw new GLib.IOError.PERMISSION_DENIED (
                    state.warning ?? "Pending queue is read-only");
            }
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (snapshot.to_json ());
            var generator = new Json.Generator ();
            generator.set_root (node);
            generator.set_pretty (true);
            size_t length;
            var data = generator.to_data (out length);
            writer.write_bytes (target, new GLib.Bytes (data.data[0:length]));
        }
    }
}
