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
        public Json.Node payload { owned get { return PendingOperation.copy_json (payload_node); } }
        private Json.Node payload_node;

        public PendingOperationInput (string kind, int release_id, Json.Node payload) {
            Object (kind: kind, release_id: release_id);
            payload_node = PendingOperation.copy_json (payload);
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
        // The v1 queue has no durable in-flight bit. A restored intent
        // might have reached the server just before the process stopped.
        private HashTable<string, bool> uncertain = new HashTable<string, bool> (str_hash, str_equal);
        private bool blocked;
        internal uint64 revision { get; private set; }

        public PendingQueue (GLib.File target, PositionClock? clock = null, AtomicFileWriter? writer = null) {
            this.target = target;
            this.clock = clock ?? new PositionClock ();
            store = new PendingQueueStore (target, writer);
            reload ();
        }

        internal void reload () {
            revision++;
            var loaded = store.load_store ();
            blocked = loaded.sync_blocked;
            operations = loaded.snapshot != null
                ? loaded.snapshot.get_operations ()
                : new PendingOperation[0];
            in_flight.remove_all ();
            uncertain.remove_all ();
            collapse_chains ();
        }

        // A session-bound replay starts with a GET. A standalone v1 queue
        // has no server and retains the original inverse-edit semantics.
        internal bool resume_account (int uid) {
            bool pending = false;
            foreach (var op in operations) {
                if (op.user_id == uid && replay_key (op) != null) {
                    pending = true;
                    if (op.operation != "save_timecode") {
                        uncertain[op.id] = true;
                    }
                }
            }
            if (pending) {
                collapse_chains ();
            }
            return pending;
        }

        // Preserve unknown operations and distinct legacy collection types.
        private static string? replay_key (PendingOperation op) {
            string? key = change_key (op.operation, op.release_id, op.read_payload ());
            if (key == null || key.has_prefix ("legacy/")) {
                return null;
            }
            return "%d/%s".printf (op.user_id, key);
        }

        // A pending successor can outlive an in-flight write after a crash
        // or a failed receipt. Replay only the user's most recent intent.
        private void collapse_chains () {
            var latest = new HashTable<string, PendingOperation> (str_hash, str_equal);
            bool duplicate = false;
            foreach (var op in operations) {
                if (in_flight.contains (op.id)) {
                    continue;
                }
                var key = replay_key (op);
                if (key == null) {
                    continue;
                }
                if (latest.contains (key)) {
                    duplicate = true;
                } else if (op.operation != "save_timecode" && !uncertain.contains (op.id)) {
                    continue;
                }
                latest[key] = op;
            }
            if (!duplicate) {
                return;
            }
            PendingOperation[] kept = {};
            foreach (var op in operations) {
                var key = replay_key (op);
                var successor = key != null ? latest.lookup (key) : null;
                if (successor != null && successor != op && !in_flight.contains (op.id)) {
                    if (uncertain.remove (op.id)) {
                        uncertain[successor.id] = true;
                    }
                    continue;
                }
                kept += op;
            }
            operations = (owned) kept;
            revision++;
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

        internal class Summary : Object {
            internal int? uid;
            internal uint64 revision;
            internal int size;
            internal bool has_errors;
            internal string? last_error;
        }

        private Summary? cached_summary;

        internal Summary summarize (int? uid = null) {
            if (cached_summary != null && cached_summary.revision == revision && cached_summary.uid == uid) {
                return cached_summary;
            }
            var result = new Summary ();
            result.uid = uid;
            result.revision = revision;
            double latest = 0;
            foreach (var op in operations) {
                if (uid != null && op.user_id != uid) {
                    continue;
                }
                result.size++;
                result.has_errors = result.has_errors || op.attempt_count > 0;
                if (op.last_error != null && (result.last_error == null || op.next_retry_at >= latest)) {
                    result.last_error = op.last_error;
                    latest = op.next_retry_at;
                }
            }
            cached_summary = result;
            return result;
        }

        public bool has_errors { get { return summarize ().has_errors; } }
        public string? last_error { owned get { return summarize ().last_error; } }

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

        private void save (PendingOperation[] next) throws GLib.Error {
            if (blocked) {
                throw new GLib.IOError.PERMISSION_DENIED (_("Pending queue is blocked pending explicit recovery"));
            }
            try {
                store.save (new PendingQueueSnapshot (next));
                revision++;
            } catch (IOError.PERMISSION_DENIED error) {
                blocked = store.load_store ().sync_blocked;
                throw error;
            }
        }

        private void persist (PendingQueueSnapshot before, string[] flight_before) throws GLib.Error {
            try {
                save (operations);
            } catch (GLib.Error error) {
                restore (before, flight_before);
                throw error;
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

        private static string? change_key (string kind, int release_id, Json.Node payload) {
            switch (kind) {
                case "add_favorite":
                case "remove_favorite":
                    return "favorite/%d".printf (release_id);
                case "add_collection":
                case "remove_collection":
                    string? type = string_member (payload, "collection_type");
                    if (type != null && CollectionRegistry.find_by_type (type) != null) {
                        return "status/%d".printf (release_id);
                    }
                    // Older queue files may contain lowercase or unknown types.
                    return "legacy/%d".printf (release_id) + (type == null ? "" : "/" + type);
                case "save_timecode":
                    string? episode = string_member (payload, "episode_id");
                    return "episode/%d".printf (release_id) + (episode == null ? "" : "/" + episode);
                default:
                    return null;
            }
        }

        private void record_status_results (HashTable<string, bool> ids, CollectionIntent.Outcome result) {
            var sent = new HashTable<string, PendingOperation> (str_hash, str_equal);
            for (int i = 0; i < operations.length; i++) {
                var op = operations[i];
                if (op.operation != "add_collection" && op.operation != "remove_collection") {
                    continue;
                }
                bool target = ids.contains (op.id);
                if (!target && sent.size () == 0) {
                    continue;
                }
                string? key = replay_key (op);
                if (key == null) {
                    continue;
                }
                if (target) {
                    if (result == CollectionIntent.Outcome.UNCERTAIN && op.operation == "add_collection") {
                        operations[i] = CollectionIntent.after_request (op, op, result);
                    } else if (result != CollectionIntent.Outcome.CONFIRMED || in_flight.contains (op.id)) {
                        sent[key] = op;
                    }
                } else if (sent.contains (key)) {
                    operations[i] = CollectionIntent.after_request (op, sent[key], result);
                }
            }
        }

        // Slot numbers remain stable throughout the transaction. Unsent edits
        // share a chain per resource and user, while the FIFO determines order.
        private class Chain : Object {
            internal Queue<int> pending = new Queue<int> ();
            internal PendingOperation? sending;
            internal bool status;
            internal bool uncertain;
        }

        private class Batch : Object {
            private int user_id;
            private PositionClock clock;
            private PendingOperation?[] slots;
            private int used;
            private HashTable<string, Chain> chains = new HashTable<string, Chain> (str_hash, str_equal);
            internal HashTable<string, bool> uncertain = new HashTable<string, bool> (str_hash, str_equal);

            internal Batch (PendingQueue queue, int user_id, int count) {
                this.user_id = user_id;
                clock = queue.clock;
                slots = new PendingOperation[queue.operations.length + count];
                foreach (var op in queue.operations) {
                    int index = used++;
                    slots[index] = op;
                    if (queue.uncertain.contains (op.id)) {
                        uncertain[op.id] = true;
                    }
                    if (op.user_id != user_id) {
                        continue;
                    }
                    var chain = lookup_chain (op.operation, op.release_id, op.read_payload ());
                    if (chain == null) {
                        continue;
                    }
                    if (queue.in_flight.contains (op.id)) {
                        chain.sending = op;
                    } else {
                        chain.uncertain |= op.attempt_count > 0 || uncertain.contains (op.id);
                        chain.pending.push_tail (index);
                    }
                }
            }

            private Chain? lookup_chain (string kind, int release_id, Json.Node payload) {
                string? key = change_key (kind, release_id, payload);
                if (key == null) {
                    return null;
                }
                var chain = chains.lookup (key);
                if (chain == null) {
                    chain = new Chain ();
                    chain.status = key.has_prefix ("status/");
                    chains[key] = chain;
                }
                return chain;
            }

            // Canonical collections are a single status. Keep only the most
            // recent unsent destination, even when the user switches back.
            private bool update_status (Chain chain, string kind, Json.Node payload) {
                string? destination = string_member (payload, "collection_type");
                PendingOperation? previous = null;
                unowned var pending = chain.pending;
                for (uint remaining = pending.get_length (); remaining > 0; remaining--) {
                    int index = pending.pop_head ();
                    var op = slots[index];
                    string? type = string_member (op.read_payload (), "collection_type");
                    // Preserve distinct legacy removals for older clients.
                    if (op.operation == "remove_collection" && kind == op.operation && type != destination) {
                        pending.push_tail (index);
                        continue;
                    }
                    previous = previous ?? op;
                    uncertain.remove (op.id);
                    slots[index] = null;
                }
                if (previous == null) {
                    if (chain.sending != null) {
                        CollectionIntent.carry (chain.sending, payload, true);
                    }
                    return false;
                }
                bool has_source = CollectionIntent.carry (previous, payload, false);
                return !has_source && previous.operation == "add_collection" && kind == "remove_collection" &&
                    string_member (previous.read_payload (), "collection_type") == destination;
            }

            private bool coalesce (Chain chain, string kind, Json.Node payload) {
                if (chain.status) {
                    return update_status (chain, kind, payload) && !chain.uncertain;
                }
                // Compare with a queued successor first. A user can reverse
                // the same action twice while the first request is in flight.
                if (chain.pending.is_empty ()) {
                    return kind != "save_timecode" && chain.sending != null && chain.sending.operation == kind;
                }
                int index = chain.pending.peek_head ();
                var existing = slots[index];
                if (kind == "save_timecode") {
                    // A queued timecode keeps its ID when coalesced. A receipt
                    // for the original value must never clear a later edit,
                    // even when a user explicitly re-enters the same position.
                    unowned var prior = existing.read_payload ().get_object ();
                    string id = existing.id;
                    if (payload.get_object ().has_member ("edit_revision") || prior.has_member ("edit_revision")) {
                        int revision = JsonUtils.int_member (prior, "edit_revision");
                        if (revision == int.MAX) {
                            id = Uuid.string_random ();
                            revision = -1;
                        }
                        payload.get_object ().set_int_member ("edit_revision", revision + 1);
                    }
                    slots[index] = new PendingOperation.take (
                        id, kind, existing.release_id, user_id, payload.copy (),
                        existing.created_at, 0, 0.0, null, existing.extra_fields);
                } else if (existing.operation != kind) {
                    if (chain.uncertain) {
                        // The server might already have applied this intent.
                        uncertain.remove (existing.id);
                        slots[index] = new PendingOperation.take (
                            Uuid.string_random (), kind, existing.release_id, user_id, payload.copy (), clock.now ());
                        uncertain[slots[index].id] = true;
                    } else {
                        chain.pending.pop_head ();
                        slots[index] = null;
                    }
                }
                return true;
            }

            internal string? append (PendingOperationInput input) throws Error {
                var payload = input.payload;
                if (!PendingQueueStore.valid_operation (input.kind, input.release_id, user_id, payload)) {
                    throw new IOError.INVALID_ARGUMENT ("Invalid pending operation");
                }
                var chain = lookup_chain (input.kind, input.release_id, payload);
                if (chain != null) {
                    if (coalesce (chain, input.kind, payload)) {
                        return null;
                    }
                    chain.pending.push_tail (used);
                }
                var op = new PendingOperation.take (Uuid.string_random (), input.kind,
                    input.release_id, user_id, (owned) payload, clock.now ());
                if (chain != null && !chain.status && chain.uncertain) {
                    uncertain[op.id] = true;
                }
                slots[used++] = op;
                return op.id;
            }

            internal PendingOperation[] finish () {
                PendingOperation[] result = {};
                for (int i = 0; i < used; i++) {
                    if (slots[i] != null) {
                        result += (owned) slots[i];
                    }
                }
                return result;
            }
        }

        public string? enqueue (string kind, int release_id, int user_id, Json.Node payload) throws GLib.Error {
            var ids = enqueue_many ({new PendingOperationInput (kind, release_id, payload)}, user_id);
            return ids[0];
        }

        public string[] enqueue_many (PendingOperationInput[] inputs, int user_id) throws GLib.Error {
            var batch = new Batch (this, user_id, inputs.length);
            var ids = new string[inputs.length];
            for (int i = 0; i < inputs.length; i++) {
                ids[i] = batch.append (inputs[i]);
            }
            var next = batch.finish ();
            save (next);
            operations = (owned) next;
            uncertain = (owned) batch.uncertain;
            return ids;
        }

        internal bool has_manual_collection (int uid, int release_id) {
            foreach (var op in operations) {
                if (op.user_id == uid && op.release_id == release_id &&
                    (op.operation == "remove_collection" ||
                     (op.operation == "add_collection" && !CollectionIntent.automatic (op)))) {
                    return true;
                }
            }
            return false;
        }

        internal PendingOperation[] for_user (int uid) {
            PendingOperation[] result = {};
            foreach (var op in operations) {
                if (op.user_id == uid) {
                    result += op;
                }
            }
            return result;
        }

        public PendingOperation[] peek_ready (double now) {
            PendingOperation[] ready = {};
            foreach (var operation in operations) {
                if (!in_flight.contains (operation.id) && operation.next_retry_at != double.MAX &&
                    operation.next_retry_at <= now) {
                    ready += operation;
                }
            }
            return ready;
        }

        internal void release_in_flight (string[] ids, bool uncertain_write = true) {
            var released = new HashTable<string, bool> (str_hash, str_equal);
            foreach (var id in ids) {
                in_flight.remove (id);
                uncertain[id] = true;
                released[id] = true;
            }
            // The queue save failed. Carry the attempt into the next
            // successful save if the user edits again before reconciliation.
            record_status_results (released, uncertain_write ? CollectionIntent.Outcome.UNCERTAIN : CollectionIntent.Outcome.REJECTED);
            collapse_chains ();
        }

        internal bool is_in_flight (string id) {
            return in_flight.contains (id);
        }

        internal bool is_latest (PendingOperation op) {
            string? key = resource_key (op);
            for (int i = operations.length - 1; i >= 0; i--) {
                var existing = operations[i];
                if (existing.user_id == op.user_id && existing.release_id == op.release_id &&
                    resource_key (existing) == key) {
                    return existing.id == op.id;
                }
            }
            return false;
        }

        public void mark_in_flight (string id) {
            in_flight[id] = true;
        }

        internal static string? resource_key (PendingOperation op) {
            var key = change_key (op.operation, op.release_id, op.read_payload ());
            return key == null ? null : "%d/%s".printf (op.user_id, key);
        }

        public void mark_success (string id) throws GLib.Error {
            mark_success_many ({id});
        }

        public void mark_success_many (string[] ids) throws GLib.Error {
            var before = new PendingQueueSnapshot (operations);
            string[] flight_before = flight_ids ();
            var remove_ids = new HashTable<string, bool> (str_hash, str_equal);
            foreach (var id in ids) {
                remove_ids[id] = true;
            }
            record_status_results (remove_ids, CollectionIntent.Outcome.CONFIRMED);
            foreach (var id in ids) {
                in_flight.remove (id);
            }
            PendingOperation[] retained = {};
            foreach (var op in operations) {
                if (!remove_ids.contains (op.id)) {
                    retained += op;
                }
            }
            operations = retained;
            persist (before, flight_before);
            foreach (var id in ids) {
                uncertain.remove (id);
            }
        }

        private static string truncate_error (string error) {
            if (error.char_count () <= MAX_ERROR_LEN) {
                return error;
            }
            return error.substring (0, error.index_of_nth_char (MAX_ERROR_LEN));
        }

        public void mark_failure (string id, string error, bool uncertain_write = false) throws GLib.Error {
            mark_failure_many ({id}, error, false, uncertain_write);
        }

        public void mark_failure_many (string[] ids, string error, bool permanent = false,
                                       bool uncertain_write = false) throws GLib.Error {
            var before = new PendingQueueSnapshot (operations);
            string[] flight_before = flight_ids ();
            var failed = new HashTable<string, bool> (str_hash, str_equal);
            var latest = new HashTable<string, string> (str_hash, str_equal);
            foreach (var id in ids) {
                failed[id] = true;
                in_flight.remove (id);
            }
            record_status_results (failed, uncertain_write && !permanent ?
                CollectionIntent.Outcome.UNCERTAIN : CollectionIntent.Outcome.REJECTED);
            foreach (var op in operations) {
                string? key = resource_key (op);
                if (key != null) {
                    latest[key] = op.id;
                }
            }
            PendingOperation[] retained = {};
            foreach (var existing in operations) {
                if (!failed.contains (existing.id)) {
                    retained += existing;
                    continue;
                }
                // A failed in-flight operation can already have a durable
                // successor. Never let a delayed retry undo the user's edit.
                string? key = resource_key (existing);
                if (key != null && latest[key] != existing.id) {
                    continue;
                }
                int attempts = existing.attempt_count == int.MAX ? int.MAX : existing.attempt_count + 1;
                int step = int.min (attempts - 1, BACKOFF_STEPS.length - 1);
                double retry = permanent ? double.MAX : clock.now () + BACKOFF_STEPS[step];
                retained += existing.with_retry (attempts, retry, truncate_error (error));
            }
            operations = retained;
            persist (before, flight_before);
        }

        public void quarantine (string id, string error) throws GLib.Error {
            mark_failure_many ({id}, error, true);
        }

        public int[] release_ids () {
            int[] result = {};
            var seen = new GenericSet<int> (direct_hash, direct_equal);
            foreach (var operation in operations) {
                if (seen.add (operation.release_id)) {
                    result += operation.release_id;
                }
            }
            return result;
        }

        // Cheap readiness check for scheduling. A quarantined operation,
        // a future format or another account must never keep a timer alive.
        internal bool has_pending_for (int user_id, double now, string[] known_kinds) {
            foreach (var op in operations) {
                if (op.user_id == user_id && op.next_retry_at != double.MAX && op.next_retry_at <= now &&
                    !in_flight.contains (op.id) && op.operation in known_kinds) {
                    return true;
                }
            }
            return false;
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
            reset_retries_for (null, null);
        }

        internal void reset_retries_for (int? user_id, string[]? known_kinds) throws Error {
            var before = new PendingQueueSnapshot (operations);
            string[] flight_before = flight_ids ();
            for (int index = 0; index < operations.length; index++) {
                var existing = operations[index];
                if ((user_id != null && existing.user_id != user_id) ||
                    (known_kinds != null && !(existing.operation in known_kinds))) {
                    continue;
                }
                operations[index] = existing.with_retry (existing.attempt_count, 0.0, existing.last_error);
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
            uncertain.remove_all ();
        }
    }
}
