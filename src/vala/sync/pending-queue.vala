// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public enum PendingOpKind {
        ADD_FAVORITE,
        REMOVE_FAVORITE,
        ADD_COLLECTION,
        REMOVE_COLLECTION,
        SAVE_TIMECODE
    }

    public class PendingOperationInput : Object {
        public string kind { get; construct; }
        public int release_id { get; construct; }
        public Json.Node payload { owned get { return StorageJson.deep_copy (payload_node); } }
        private Json.Node payload_node;

        public PendingOperationInput (string kind, int release_id, Json.Node payload) {
            Object (kind: kind, release_id: release_id);
            payload_node = StorageJson.deep_copy (payload);
        }
    }

    public class PendingQueue : Object {
        public const double[] BACKOFF_STEPS = {10.0, 30.0, 60.0, 120.0, 300.0, 600.0};
        private const int MAX_ERROR_LEN = 200;

        private GLib.File target;
        private PositionClock clock;
        private PendingQueueStore store;
        private PendingOperation[] operations = {};
        private GLib.HashTable<string, bool> in_flight = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
        private bool blocked;

        public PendingQueue (GLib.File target, PositionClock? clock = null, AtomicFileWriter? writer = null) {
            this.target = target;
            this.clock = clock ?? new PositionClock ();
            store = new PendingQueueStore (target, writer);
            reload ();
        }

        private void reload () {
            var loaded = store.load_store ();
            blocked = loaded.sync_blocked;
            operations = loaded.snapshot != null
                ? loaded.snapshot.get_operations ()
                : new PendingOperation[0];
            in_flight.remove_all ();
        }

        public PendingQueueLoadResult load_status () {
            return store.load_store ();
        }

        public void recover_empty () throws GLib.Error {
            if (store.load_store ().status != StorageStatus.CORRUPT) {
                throw new GLib.IOError.PERMISSION_DENIED (
                    "Pending queue recovery requires quarantined corruption");
            }
            store.recover_empty ();
            reload ();
        }

        public bool sync_blocked {
            get { return blocked; }
        }

        public int size {
            get { return operations.length; }
        }

        public bool has_errors {
            get {
                foreach (var operation in operations) {
                    if (operation.attempt_count > 0) {
                        return true;
                    }
                }
                return false;
            }
        }

        public string? last_error {
            owned get {
                string? result = null;
                double latest = 0.0;
                foreach (var operation in operations) {
                    if (operation.last_error != null && (result == null || operation.next_retry_at >= latest)) {
                        result = operation.last_error;
                        latest = operation.next_retry_at;
                    }
                }
                return (owned) result;
            }
        }

        private string[] flight_ids () {
            string[] ids = {};
            foreach (var id in in_flight.get_keys ()) {
                ids += id;
            }
            return ids;
        }

        private void restore (PendingQueueSnapshot snapshot, string[] flight_ids) {
            operations = snapshot.get_operations ();
            in_flight.remove_all ();
            foreach (var id in flight_ids) {
                in_flight[id] = true;
            }
        }

        private void persist (PendingQueueSnapshot before, string[] flight_before) throws GLib.Error {
            if (blocked) {
                restore (before, flight_before);
                throw new GLib.IOError.PERMISSION_DENIED (_("Pending queue is blocked pending explicit recovery"));
            }
            try {
                store.save (new PendingQueueSnapshot (operations));
            } catch (GLib.Error error) {
                restore (before, flight_before);
                throw error;
            }
        }

        private static string? opposite (string kind) {
            switch (kind) {
                case "add_favorite": return "remove_favorite";
                case "remove_favorite": return "add_favorite";
                case "add_collection": return "remove_collection";
                case "remove_collection": return "add_collection";
                default: return null;
            }
        }

        private static string? string_member (Json.Node payload, string name) {
            var object = payload.get_object ();
            if (object == null || !object.has_member (name)) {
                return null;
            }
            var member = object.get_member (name);
            if (member.get_node_type () != Json.NodeType.VALUE || member.get_value_type () != typeof (string)) {
                return null;
            }
            return object.get_string_member (name);
        }

        private bool coalesce (string kind, int release_id, int user_id, Json.Node payload) {
            if (kind == "save_timecode") {
                string? episode_id = string_member (payload, "episode_id");
                for (int index = 0; index < operations.length; index++) {
                    var existing = operations[index];
                    if (in_flight.contains (existing.id) || existing.operation != kind ||
                        existing.release_id != release_id || existing.user_id != user_id ||
                        string_member (existing.payload, "episode_id") != episode_id) {
                        continue;
                    }
                    operations[index] = new PendingOperation (
                        existing.id, existing.operation, existing.release_id, existing.user_id,
                        payload, existing.created_at, 0, 0.0, null, existing.extra_fields);
                    return true;
                }
                return false;
            }

            string? reverse = opposite (kind);
            if (reverse == null) {
                return false;
            }
            bool collection = kind == "add_collection" || kind == "remove_collection";
            string? collection_type = collection ? string_member (payload, "collection_type") : null;

            foreach (var existing in operations) {
                if (!in_flight.contains (existing.id) || existing.release_id != release_id ||
                    existing.user_id != user_id) {
                    continue;
                }
                if (collection) {
                    if ((existing.operation != "add_collection" && existing.operation != "remove_collection") ||
                        string_member (existing.payload, "collection_type") != collection_type) {
                        continue;
                    }
                } else if (existing.operation != kind && existing.operation != reverse) {
                    continue;
                }
                return existing.operation == kind;
            }

            for (int index = 0; index < operations.length; index++) {
                var existing = operations[index];
                if (in_flight.contains (existing.id) || existing.release_id != release_id ||
                    existing.user_id != user_id) {
                    continue;
                }
                if (collection) {
                    if ((existing.operation != "add_collection" && existing.operation != "remove_collection") ||
                        string_member (existing.payload, "collection_type") != collection_type) {
                        continue;
                    }
                }
                if (existing.operation == reverse) {
                    var shortened = new PendingOperation[operations.length - 1];
                    for (int source = 0, destination = 0; source < operations.length; source++) {
                        if (source != index) {
                            shortened[destination++] = operations[source];
                        }
                    }
                    operations = shortened;
                    return true;
                }
                if (existing.operation == kind) {
                    return true;
                }
            }
            return false;
        }

        private string? enqueue_one (string kind, int release_id, int user_id, Json.Node payload) {
            if (coalesce (kind, release_id, user_id, payload)) {
                return null;
            }
            var operation = new PendingOperation (
                GLib.Uuid.string_random (), kind, release_id, user_id, payload, clock.now ());
            operations += operation;
            return operation.id;
        }

        public string? enqueue (string kind, int release_id, int user_id, Json.Node payload) throws GLib.Error {
            var before = new PendingQueueSnapshot (operations);
            string[] flight_before = flight_ids ();
            string? id = enqueue_one (kind, release_id, user_id, payload);
            persist (before, flight_before);
            return id;
        }

        public string[] enqueue_many (PendingOperationInput[] inputs, int user_id) throws GLib.Error {
            var before = new PendingQueueSnapshot (operations);
            string[] flight_before = flight_ids ();
            string[] ids = {};
            foreach (var input in inputs) {
                ids += enqueue_one (input.kind, input.release_id, user_id, input.payload);
            }
            persist (before, flight_before);
            return ids;
        }

        public PendingOperation[] peek_ready (double now) {
            PendingOperation[] ready = {};
            foreach (var operation in operations) {
                if (!in_flight.contains (operation.id) && operation.next_retry_at != double.MAX &&
                    operation.next_retry_at <= now) {
                    ready += operation.copy ();
                }
            }
            return ready;
        }

        public void mark_in_flight (string id) {
            in_flight[id] = true;
        }

        private static PendingOperation[] without (PendingOperation[] source, string id) {
            PendingOperation[] result = {};
            foreach (var operation in source) {
                if (operation.id != id) {
                    result += operation;
                }
            }
            return result;
        }

        public void mark_success (string id) throws GLib.Error {
            mark_success_many ({id});
        }

        public void mark_success_many (string[] ids) throws GLib.Error {
            var before = new PendingQueueSnapshot (operations);
            string[] flight_before = flight_ids ();
            foreach (var id in ids) {
                operations = without (operations, id);
                in_flight.remove (id);
            }
            persist (before, flight_before);
        }

        private static string truncate_error (string error) {
            if (error.char_count () <= MAX_ERROR_LEN) {
                return error;
            }
            return error.substring (0, error.index_of_nth_char (MAX_ERROR_LEN));
        }

        public void mark_failure (string id, string error) throws GLib.Error {
            mark_failure_many ({id}, error);
        }

        public void mark_failure_many (string[] ids, string error, bool permanent = false) throws GLib.Error {
            var before = new PendingQueueSnapshot (operations);
            string[] flight_before = flight_ids ();
            foreach (var id in ids) {
                in_flight.remove (id);
                for (int index = 0; index < operations.length; index++) {
                    var existing = operations[index];
                    if (existing.id != id) {
                        continue;
                    }
                    int attempts = existing.attempt_count + 1;
                    int step = int.min (attempts - 1, BACKOFF_STEPS.length - 1);
                    double retry = permanent ? double.MAX : clock.now () + BACKOFF_STEPS[step];
                    operations[index] = new PendingOperation (
                        existing.id, existing.operation, existing.release_id, existing.user_id,
                        existing.payload, existing.created_at, attempts, retry,
                        truncate_error (error), existing.extra_fields);
                    break;
                }
            }
            persist (before, flight_before);
        }

        public void quarantine (string id, string error) throws GLib.Error {
            mark_failure_many ({id}, error, true);
        }

        public int[] release_ids () {
            int[] result = {};
            foreach (var operation in operations) {
                if (!(operation.release_id in result)) {
                    result += operation.release_id;
                }
            }
            return result;
        }

        public bool has_dispatchable (string[] known_kinds) {
            foreach (var operation in operations) {
                if (operation.operation in known_kinds) {
                    return true;
                }
            }
            return false;
        }

        public void reset_all_retries () throws GLib.Error {
            var before = new PendingQueueSnapshot (operations);
            string[] flight_before = flight_ids ();
            for (int index = 0; index < operations.length; index++) {
                var existing = operations[index];
                operations[index] = new PendingOperation (
                    existing.id, existing.operation, existing.release_id, existing.user_id,
                    existing.payload, existing.created_at, existing.attempt_count, 0.0,
                    existing.last_error, existing.extra_fields);
            }
            persist (before, flight_before);
        }

        public int clear_for_user (int user_id) throws GLib.Error {
            var before = new PendingQueueSnapshot (operations);
            string[] flight_before = flight_ids ();
            PendingOperation[] retained = {};
            foreach (var operation in operations) {
                if (operation.user_id == user_id) {
                    in_flight.remove (operation.id);
                } else {
                    retained += operation;
                }
            }
            int removed = operations.length - retained.length;
            operations = retained;
            persist (before, flight_before);
            return removed;
        }

        public void clear () throws GLib.Error {
            var before = new PendingQueueSnapshot (operations);
            string[] flight_before = flight_ids ();
            operations = {};
            in_flight.remove_all ();
            persist (before, flight_before);
        }
    }
}
