// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public enum MergeStrategy {
        MERGE,
        PREFER_LOCAL,
        PREFER_SERVER,
        RESET_TO_SERVER
    }

    public class ServerCounts : Object {
        public int favorites = 0;
        public HashTable<string, int> collections;

        public ServerCounts () {
            collections = new HashTable<string, int> (str_hash, str_equal);
        }
    }

    // Queue-backed library writer and bounded drain. Every authenticated or
    // expired mutation is persisted as durable intent before Library writes
    // local state; logged-out mutations stay purely local. Dispatch mirrors
    // the Python SyncManager: non-timecode ops one at a time, then ready
    // timecodes in batches of at most 50, one queue snapshot save per HTTP
    // response, exponential backoff owned by PendingQueue.
    public class SyncEngine : Object, LibraryWriter, AccountDataWiper {
        private const int TIMECODE_BATCH_CAP = 50;
        private const uint RETRY_INTERVAL_SECONDS = 10;
        private static string[] known_kinds = {
            "add_favorite", "remove_favorite", "add_collection",
            "remove_collection", "save_timecode"
        };

        private ApiClient client;
        private Library library;
        private PendingQueue queue;
        private PositionClock clock;
        private SessionManager? session;
        private ulong[] session_handlers = {};

        private int user_id = 0;
        private bool closed = false;
        private bool logging_out = false;
        private bool paused = false;
        private bool draining = false;
        private bool pull_running = false;
        private bool drain_scheduled = false;
        private bool auth_failed = false;
        private uint retry_timer_id = 0;
        // Bumped on logout/close/account cleanup so a late HTTP completion
        // can never rewrite state that was cleared while it was in flight.
        private uint64 epoch = 0;

        public bool can_dispatch {
            get {
                return !closed && !logging_out && !paused &&
                    session != null && session.is_logged_in && !session.is_expired &&
                    !queue.sync_blocked;
            }
        }
        public int queue_size { get { return queue.size; } }
        public bool queue_has_errors { get { return queue.has_errors; } }
        public string? last_queue_error { owned get { return queue.last_error; } }
        public bool is_syncing { get { return draining || pull_running; } }
        public double last_sync { get; private set; }

        public bool needs_reindex {
            get {
                int stored = 0;
                try {
                    uint8[] contents;
                    string etag;
                    reindex_flag ().load_contents (null, out contents, out etag);
                    stored = int.parse (((string) contents).substring (0, contents.length).strip ());
                } catch (GLib.Error error) {
                    stored = 0;
                }
                return stored == 0 || stored != current_uid ();
            }
        }

        public signal void queue_changed (int size);
        public signal void sync_started ();
        public signal void sync_complete (bool success);
        public signal void sync_error (string kind, int release_id, string error);

        public SyncEngine (ApiClient client, Library library, PendingQueue queue,
                           PositionClock? clock = null) {
            this.client = client;
            this.library = library;
            this.queue = queue;
            this.clock = clock ?? new PositionClock ();
        }

        public void set_session (SessionManager session) {
            disconnect_session ();
            this.session = session;
            session_handlers += session.logged_in.connect ((user) => { schedule_drain (); });
            session_handlers += session.pre_logout.connect (() => {
                logging_out = true;
                stop_retry_timer ();
            });
            session_handlers += session.logged_out.connect (() => {
                logging_out = false;
                epoch++;
                stop_retry_timer ();
                queue_changed (queue.size);
            });
            session_handlers += session.session_expired.connect (() => { stop_retry_timer (); });
            session_handlers += session.session_restored.connect (() => { schedule_drain (); });
        }

        private void disconnect_session () {
            if (session != null) {
                foreach (var handler in session_handlers) {
                    GLib.SignalHandler.disconnect (session, handler);
                }
            }
            session_handlers = {};
        }

        public void close () {
            if (closed) {
                return;
            }
            closed = true;
            epoch++;
            stop_retry_timer ();
            disconnect_session ();
        }

        // --- LibraryWriter: queue-first durable intent ---

        private int current_uid () {
            if (user_id != 0) {
                return user_id;
            }
            return session != null && session.user != null ? session.user.id : 0;
        }

        private bool logged_out_local () {
            return session == null || !session.is_logged_in;
        }

        private bool rejected () {
            return !logged_out_local () && (closed || logging_out);
        }

        private bool enqueue_intent (PendingOperationInput[] inputs) {
            if (rejected ()) {
                return false;
            }
            if (logged_out_local ()) {
                return true;
            }
            if (inputs.length == 0) {
                return true;
            }
            if (queue.sync_blocked) {
                return false;
            }
            int uid = current_uid ();
            if (uid == 0) {
                return false;
            }
            try {
                queue.enqueue_many (inputs, uid);
            } catch (GLib.Error error) {
                message ("Could not persist pending intent: %s", error.message);
                return false;
            }
            queue_changed (queue.size);
            schedule_drain ();
            return true;
        }

        private static Json.Node empty_payload () {
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (new Json.Object ());
            return node;
        }

        private static Json.Node collection_payload (string collection_type) {
            var object = new Json.Object ();
            object.set_string_member ("collection_type", collection_type);
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (object);
            return node;
        }

        private static Json.Node timecode_payload (string episode_id, double position, bool is_watched) {
            var object = new Json.Object ();
            object.set_string_member ("episode_id", episode_id);
            object.set_double_member ("time", position);
            object.set_boolean_member ("is_watched", is_watched);
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (object);
            return node;
        }

        public bool favorite_added (int release_id) {
            return enqueue_intent ({new PendingOperationInput ("add_favorite", release_id, empty_payload ())});
        }

        public bool favorite_removed (int release_id) {
            return enqueue_intent ({new PendingOperationInput ("remove_favorite", release_id, empty_payload ())});
        }

        public bool collection_added (int release_id, string api_type) {
            return enqueue_intent ({new PendingOperationInput ("add_collection", release_id, collection_payload (api_type))});
        }

        public bool collection_removed (int release_id, string api_type) {
            return enqueue_intent ({new PendingOperationInput ("remove_collection", release_id, collection_payload (api_type))});
        }

        public bool collection_moved (int release_id, string from_api_type, string to_api_type) {
            // The server move is expressed by the destination ADD alone.
            return enqueue_intent ({new PendingOperationInput ("add_collection", release_id, collection_payload (to_api_type))});
        }

        public bool timecode_saved (int release_id, string episode_id, double position, bool is_watched) {
            return enqueue_intent ({new PendingOperationInput ("save_timecode", release_id,
                timecode_payload (episode_id, position, is_watched))});
        }

        public bool timecodes_saved (TimecodeMutation[] items) {
            PendingOperationInput[] inputs = {};
            foreach (var item in items) {
                inputs += new PendingOperationInput ("save_timecode", item.release_id,
                    timecode_payload (item.episode_id, item.position, item.is_watched));
            }
            return enqueue_intent (inputs);
        }

        public bool memberships_changed (MembershipMutation[] items) {
            PendingOperationInput[] inputs = {};
            foreach (var item in items) {
                inputs += new PendingOperationInput (item.operation, item.release_id,
                    item.collection_type != null ? collection_payload (item.collection_type) : empty_payload ());
            }
            return enqueue_intent (inputs);
        }

        // --- AccountDataWiper ---

        public void pause () {
            paused = true;
            stop_retry_timer ();
        }

        public void resume () {
            paused = false;
            schedule_drain ();
        }

        public bool clear_queue_on_logout () {
            try {
                queue.clear ();
            } catch (GLib.Error error) {
                message ("Logout queue cleanup failed: %s", error.message);
                return false;
            }
            queue_changed (queue.size);
            return true;
        }

        public bool clear_account (int old_user_id) {
            bool ok = true;
            try {
                queue.clear_for_user (old_user_id);
                queue_changed (queue.size);
            } catch (GLib.Error error) {
                message ("Account queue cleanup failed: %s", error.message);
                ok = false;
            }
            epoch++;
            return wipe_local_synced () && ok;
        }

        public bool wipe_local_synced () {
            bool ok = library.clear_synced_local ();
            return invalidate_reindex () && ok;
        }

        public bool invalidate_reindex () {
            var flag = library.paths.data_dir.get_child ("reindexed_user_id");
            try {
                if (flag.query_exists ()) {
                    flag.delete ();
                }
                return true;
            } catch (GLib.Error error) {
                message ("Could not invalidate reindex flag: %s", error.message);
                return false;
            }
        }

        public void set_user_id (int user_id) {
            this.user_id = user_id;
        }

        // --- Drain ---

        public async bool drain_ready () {
            if (draining || !can_dispatch) {
                return false;
            }
            draining = true;
            sync_started ();
            bool success = true;
            bool dispatched_any = false;
            while (can_dispatch) {
                var ready = queue.peek_ready (clock.now ());
                PendingOperation? single = null;
                foreach (var operation in ready) {
                    if (operation.operation != "save_timecode" && operation.operation in known_kinds) {
                        single = operation;
                        break;
                    }
                }
                bool dispatched;
                if (single != null) {
                    dispatched_any = true;
                    dispatched = yield dispatch_single (single);
                } else {
                    PendingOperation[] batch = {};
                    foreach (var operation in ready) {
                        if (operation.operation == "save_timecode") {
                            batch += operation;
                            if (batch.length == TIMECODE_BATCH_CAP) {
                                break;
                            }
                        }
                    }
                    if (batch.length == 0) {
                        // Nothing dispatchable left (empty or unknown-only).
                        break;
                    }
                    dispatched_any = true;
                    dispatched = yield dispatch_batch (batch);
                }
                if (!dispatched) {
                    success = false;
                    // token_rejected may arrive only after the error unwinds,
                    // so stop on the authorization failure itself rather than
                    // waiting for the expired flag; the session pause then
                    // prevents any automatic redispatch.
                    if (auth_failed || (session != null && session.is_expired)) {
                        break;
                    }
                }
            }
            draining = false;
            stop_timer_if_idle ();
            sync_complete (success);
            // True only when at least one operation was dispatched and every
            // dispatch succeeded; an idle or blocked drain reports false.
            return success && dispatched_any;
        }

        public void flush_timecodes (int? release_id = null) {
            if (session == null || !session.is_logged_in) {
                return;
            }
            PendingOperationInput[] inputs = {};
            foreach (var item in library.positions.iter_pushable ()) {
                if (release_id != null && item.release_id != release_id) {
                    continue;
                }
                bool is_watched = item.entry.position == -1.0;
                inputs += new PendingOperationInput ("save_timecode", item.release_id,
                    timecode_payload (item.entry.episode_id, item.entry.position, is_watched));
            }
            if (inputs.length == 0) {
                return;
            }
            enqueue_intent (inputs);
            schedule_drain ();
        }

        // Close/flush-only quiescence. drain_ready() keeps its existing
        // immediate-return/retry semantics for profile and Retry now.
        public async bool drain_quiescent () {
            bool success = true;
            while (draining || drain_scheduled) {
                bool completed_success = false;
                ulong handler = sync_complete.connect ((ok) => {
                    completed_success = ok;
                    drain_quiescent.callback ();
                });
                if (draining || drain_scheduled) {
                    yield;
                }
                GLib.SignalHandler.disconnect (this, handler);
                success = success && completed_success;
            }
            if (can_dispatch && queue.peek_ready (clock.now ()).length > 0) {
                bool final_success = yield drain_ready ();
                success = success && final_success;
            }
            return success && queue.peek_ready (double.MAX).length == 0;
        }

        public void force_drain () {
            // Retry now: reset the schedule (including permanent quarantine)
            // but preserve attempt counts and last_error.
            try {
                queue.reset_all_retries ();
            } catch (GLib.Error error) {
                message ("Could not reset retries: %s", error.message);
            }
            drain_scheduled = false;
            schedule_drain ();
        }

        private static string payload_string (PendingOperation operation, string member) {
            var node = operation.payload;
            var object = node.get_object ();
            if (object == null || !object.has_member (member) ||
                object.get_member (member).get_value_type () != typeof (string)) {
                return "";
            }
            return object.get_string_member (member);
        }

        private static double payload_double (PendingOperation operation, string member) {
            var node = operation.payload;
            var object = node.get_object ();
            if (object == null || !object.has_member (member)) {
                return 0.0;
            }
            var value = object.get_member (member);
            if (value.get_value_type () == typeof (double)) {
                return value.get_double ();
            }
            if (value.get_value_type () == typeof (int64)) {
                return (double) value.get_int ();
            }
            return 0.0;
        }

        private static bool payload_bool (PendingOperation operation, string member) {
            var node = operation.payload;
            var object = node.get_object ();
            if (object == null || !object.has_member (member) ||
                object.get_member (member).get_value_type () != typeof (bool)) {
                return false;
            }
            return object.get_boolean_member (member);
        }

        private bool late_completion (uint64 captured_epoch, int captured_uid) {
            return captured_epoch != epoch || captured_uid != current_uid ();
        }

        // Pull/reindex legs use the same late-completion guard as drain, plus
        // the pre-logout window: once logout/switch/close has begun, a late
        // HTTP completion must never apply server state into wiped or
        // new-account storage.
        private bool stale_pull (uint64 captured_epoch, int captured_uid) {
            return closed || logging_out || late_completion (captured_epoch, captured_uid);
        }

        private async bool dispatch_single (PendingOperation operation) {
            auth_failed = false;
            queue.mark_in_flight (operation.id);
            uint64 captured_epoch = epoch;
            int captured_uid = operation.user_id;
            try {
                switch (operation.operation) {
                    case "add_favorite":
                        yield client.add_favorites ({operation.release_id});
                        break;
                    case "remove_favorite":
                        yield client.remove_favorites ({operation.release_id});
                        break;
                    case "add_collection":
                        yield client.add_to_collection (operation.release_id,
                            payload_string (operation, "collection_type"));
                        break;
                    case "remove_collection":
                        yield client.remove_from_collection ({operation.release_id});
                        break;
                }
            } catch (GLib.Error error) {
                if (late_completion (captured_epoch, captured_uid)) {
                    return false;
                }
                bool permanent = error is ApiError.HTTP_CLIENT;
                bool authorization = error is ApiError.AUTHORIZATION;
                auth_failed = authorization;
                try {
                    if (permanent) {
                        queue.quarantine (operation.id, error.message);
                    } else {
                        queue.mark_failure (operation.id, error.message);
                    }
                } catch (GLib.Error persist_error) {
                    message ("Could not persist failure: %s", persist_error.message);
                }
                queue_changed (queue.size);
                sync_error (operation.operation, operation.release_id, error.message);
                if (!permanent && !authorization) {
                    start_retry_timer ();
                }
                return false;
            }
            if (late_completion (captured_epoch, captured_uid)) {
                return true;
            }
            try {
                queue.mark_success (operation.id);
            } catch (GLib.Error error) {
                message ("Could not persist success: %s", error.message);
                return false;
            }
            last_sync = clock.now ();
            queue_changed (queue.size);
            return true;
        }

        private async bool dispatch_batch (PendingOperation[] batch) {
            auth_failed = false;
            string[] ids = {};
            double[] captured_timestamps = {};
            var snapshot = library.positions.snapshot ();
            foreach (var operation in batch) {
                queue.mark_in_flight (operation.id);
                ids += operation.id;
                // Capture the local updated_at BEFORE awaiting HTTP: a later
                // local edit must not advance the watermark for a value that
                // was never sent.
                string episode_id = payload_string (operation, "episode_id");
                double timestamp = 0.0;
                if (snapshot != null) {
                    foreach (var key in snapshot.keys) {
                        var entry = snapshot.get_entry (key);
                        if (entry.episode_id == episode_id) {
                            timestamp = entry.updated_at;
                            break;
                        }
                    }
                }
                captured_timestamps += timestamp;
            }
            uint64 captured_epoch = epoch;
            int captured_uid = batch[0].user_id;
            Timecode[] wire = {};
            foreach (var operation in batch) {
                var timecode = new Timecode ();
                timecode.episode_id = payload_string (operation, "episode_id");
                bool watched = payload_bool (operation, "is_watched");
                // Watched and unmark both travel as time 0; partials keep the
                // exact writer-callback value (no local rounding).
                timecode.time = watched ? 0.0 : payload_double (operation, "time");
                timecode.is_watched = watched;
                wire += timecode;
            }
            try {
                yield client.save_timecodes (wire);
            } catch (GLib.Error error) {
                if (late_completion (captured_epoch, captured_uid)) {
                    return false;
                }
                bool permanent = error is ApiError.HTTP_CLIENT;
                bool authorization = error is ApiError.AUTHORIZATION;
                auth_failed = authorization;
                try {
                    // One shared backoff (or permanent quarantine) per response.
                    queue.mark_failure_many (ids, error.message, permanent);
                } catch (GLib.Error persist_error) {
                    message ("Could not persist batch failure: %s", persist_error.message);
                }
                queue_changed (queue.size);
                foreach (var operation in batch) {
                    sync_error (operation.operation, operation.release_id, error.message);
                }
                if (!permanent && !authorization) {
                    start_retry_timer ();
                }
                return false;
            }
            if (late_completion (captured_epoch, captured_uid)) {
                return true;
            }
            try {
                queue.mark_success_many (ids);
            } catch (GLib.Error error) {
                message ("Could not persist batch success: %s", error.message);
                return false;
            }
            advance_watermark (captured_timestamps);
            last_sync = clock.now ();
            queue_changed (queue.size);
            return true;
        }

        private void advance_watermark (double[] captured_timestamps) {
            double pushed = 0.0;
            foreach (var timestamp in captured_timestamps) {
                pushed = double.max (pushed, timestamp);
            }
            if (pushed <= 0.0) {
                return;
            }
            try {
                library.positions.advance_push_watermark (pushed);
            } catch (GLib.Error error) {
                message ("Could not advance push watermark: %s", error.message);
            }
        }

        // --- Pull / merge / reindex ---

        private GLib.File reindex_flag () {
            return library.paths.data_dir.get_child ("reindexed_user_id");
        }

        private void mark_reindexed () {
            int uid = current_uid ();
            if (uid == 0) {
                return;
            }
            try {
                library.file_writer.write_bytes (reindex_flag (), new GLib.Bytes ("%d".printf (uid).data));
            } catch (GLib.Error error) {
                message ("Could not persist reindex flag: %s", error.message);
            }
        }

        public async bool sync_now () {
            return yield initial_sync (MergeStrategy.MERGE);
        }

        public async bool pull_from_server () {
            return yield initial_sync (MergeStrategy.PREFER_SERVER);
        }

        public async bool reset_local_data () {
            return yield initial_sync (MergeStrategy.RESET_TO_SERVER);
        }

        // Full sync with the chosen strategy. MERGE/PREFER_LOCAL differences
        // become durable queue intent (never fire-and-forget HTTP); only
        // PREFER_SERVER applies server state locally without the writer.
        public async bool initial_sync (MergeStrategy strategy = MergeStrategy.MERGE,
                                        GLib.Cancellable? cancellable = null) {
            if (pull_running) {
                return false;
            }
            if (strategy == MergeStrategy.RESET_TO_SERVER) {
                // Wipe FIRST so nothing local survives the pull; a failed
                // wipe or queue clear stops here without pulling.
                bool queue_ok = true;
                try {
                    queue.clear ();
                    queue_changed (queue.size);
                } catch (GLib.Error error) {
                    message ("Reset queue cleanup failed: %s", error.message);
                    queue_ok = false;
                }
                if (!wipe_local_synced () || !queue_ok) {
                    sync_complete (false);
                    return false;
                }
                strategy = MergeStrategy.PREFER_SERVER;
            }
            if (session == null || !session.is_logged_in) {
                return false;
            }
            pull_running = true;
            sync_started ();
            uint64 captured_epoch = epoch;
            int captured_uid = current_uid ();
            // Capture pending release IDs BEFORE the drain kick: even ops
            // drained during this sync stay protected against server
            // read-after-write replication lag.
            int[] protected_ids = queue.release_ids ();
            schedule_drain ();
            bool success = true;
            bool planning_stopped = false;
            int uid = current_uid ();

            try {
                var server_ids = yield client.get_favorite_ids (cancellable);
                if (stale_pull (captured_epoch, captured_uid)) {
                    return abort_pull ();
                }
                var local_snapshot = library.tags_snapshot ();
                int[] local_ids = local_snapshot != null
                    ? local_snapshot.release_ids_for_tag ("favorites") : new int[0];
                if (strategy != MergeStrategy.PREFER_LOCAL) {
                    foreach (var id in server_ids) {
                        if (!(id in local_ids) && !(id in protected_ids) &&
                            !library.apply_server_membership ("favorites", id, true)) {
                            success = false;
                        }
                    }
                    if (strategy == MergeStrategy.PREFER_SERVER) {
                        foreach (var id in local_ids) {
                            if (!(id in server_ids) && !(id in protected_ids) &&
                                !library.apply_server_membership ("favorites", id, false)) {
                                success = false;
                            }
                        }
                    }
                }
                if (strategy == MergeStrategy.MERGE || strategy == MergeStrategy.PREFER_LOCAL) {
                    PendingOperationInput[] inputs = {};
                    foreach (var id in local_ids) {
                        if (!(id in server_ids) && !(id in protected_ids)) {
                            inputs += new PendingOperationInput ("add_favorite", id, empty_payload ());
                        }
                    }
                    if (strategy == MergeStrategy.PREFER_LOCAL) {
                        foreach (var id in server_ids) {
                            if (!(id in local_ids) && !(id in protected_ids)) {
                                inputs += new PendingOperationInput ("remove_favorite", id, empty_payload ());
                            }
                        }
                    }
                    if (!persist_plan (inputs, uid)) {
                        success = false;
                        planning_stopped = true;
                    }
                }
            } catch (GLib.Error error) {
                message ("Favorites sync failed: %s", error.message);
                success = false;
            }

            if (!planning_stopped) {
                try {
                    var entries = yield client.get_collection_ids (cancellable);
                    if (stale_pull (captured_epoch, captured_uid)) {
                        return abort_pull ();
                    }
                    PendingOperationInput[] inputs = {};
                    foreach (unowned var definition in CollectionRegistry.all ()) {
                        int[] server_ids = {};
                        foreach (var entry in entries) {
                            if (entry.type_of_collection == definition.api_type &&
                                !(entry.release_id in server_ids)) {
                                server_ids += entry.release_id;
                            }
                        }
                        var local_snapshot = library.tags_snapshot ();
                        int[] local_ids = local_snapshot != null
                            ? local_snapshot.release_ids_for_tag (definition.tag_id) : new int[0];
                        if (strategy != MergeStrategy.PREFER_LOCAL) {
                            foreach (var id in server_ids) {
                                if (!(id in local_ids) && !(id in protected_ids) &&
                                    !library.apply_server_membership (definition.tag_id, id, true)) {
                                    success = false;
                                }
                            }
                            if (strategy == MergeStrategy.PREFER_SERVER) {
                                foreach (var id in local_ids) {
                                    if (!(id in server_ids) && !(id in protected_ids) &&
                                        !library.apply_server_membership (definition.tag_id, id, false)) {
                                        success = false;
                                    }
                                }
                            }
                        }
                        if (strategy == MergeStrategy.MERGE || strategy == MergeStrategy.PREFER_LOCAL) {
                            foreach (var id in local_ids) {
                                if (!(id in server_ids) && !(id in protected_ids)) {
                                    inputs += new PendingOperationInput ("add_collection", id,
                                        collection_payload (definition.api_type));
                                }
                            }
                            if (strategy == MergeStrategy.PREFER_LOCAL) {
                                foreach (var id in server_ids) {
                                    if (!(id in local_ids) && !(id in protected_ids)) {
                                        inputs += new PendingOperationInput ("remove_collection", id,
                                            collection_payload (definition.api_type));
                                    }
                                }
                            }
                        }
                    }
                    if (strategy != MergeStrategy.PREFER_SERVER) {
                        if (!persist_plan (inputs, uid)) {
                            success = false;
                            planning_stopped = true;
                        }
                    }
                } catch (GLib.Error error) {
                    message ("Collections sync failed: %s", error.message);
                    success = false;
                }
            }

            if (!planning_stopped) {
                if (!yield pull_timecodes (cancellable, captured_epoch, captured_uid)) {
                    success = false;
                }
            }

            if (success && needs_reindex) {
                success = yield run_reindex (cancellable);
            }
            pull_running = false;
            if (success && !stale_pull (captured_epoch, captured_uid)) {
                last_sync = clock.now ();
            } else {
                success = false;
            }
            sync_complete (success);
            return success;
        }

        // A superseded pull ends inert: no local apply, no enqueue, no
        // watermark, no last_sync and no success signal.
        private bool abort_pull () {
            pull_running = false;
            sync_complete (false);
            return false;
        }

        private bool persist_plan (PendingOperationInput[] inputs, int uid) {
            if (inputs.length == 0) {
                return true;
            }
            if (queue.sync_blocked || uid == 0) {
                return false;
            }
            try {
                queue.enqueue_many (inputs, uid);
            } catch (GLib.Error error) {
                message ("Could not persist merge plan: %s", error.message);
                return false;
            }
            queue_changed (queue.size);
            return true;
        }

        private async bool pull_timecodes (GLib.Cancellable? cancellable,
                                           uint64 captured_epoch, int captured_uid) {
            try {
                var body = yield client.get_timecodes (cancellable);
                if (stale_pull (captured_epoch, captured_uid)) {
                    return false;
                }
                ServerTimecodeEntry[] items;
                bool valid = parse_server_timecodes (body, out items);
                var summary = library.apply_server_timecodes (items);
                return valid && summary.blocked == 0;
            } catch (GLib.Error error) {
                message ("Timecodes pull failed: %s", error.message);
                return false;
            }
        }

        private static bool json_number (Json.Node node, out double value) {
            value = 0.0;
            if (node.get_node_type () != Json.NodeType.VALUE) {
                return false;
            }
            if (node.get_value_type () == typeof (double)) {
                value = node.get_double ();
                return true;
            }
            if (node.get_value_type () == typeof (int64)) {
                value = (double) node.get_int ();
                return true;
            }
            return false;
        }

        // Numeric timestamps pass through; ISO-8601 strings are parsed;
        // anything else degrades to 0.0 (local-wins) instead of throwing.
        private static double coerce_timestamp (Json.Node node) {
            double numeric;
            if (json_number (node, out numeric)) {
                return numeric;
            }
            if (node.get_node_type () == Json.NodeType.VALUE &&
                node.get_value_type () == typeof (string)) {
                GLib.DateTime? parsed = new GLib.DateTime.from_iso8601 (
                    node.get_string ().replace ("Z", "+00:00"), null);
                if (parsed != null) {
                    return (double) parsed.to_unix () + parsed.get_microsecond () / 1000000.0;
                }
            }
            return 0.0;
        }

        // Accepts [episode_id, time, is_watched, updated_at?] tuples and
        // object aliases episode_id/release_episode_id/id. Malformed entries
        // are reported (partial failure) without discarding the valid ones.
        private static bool parse_server_timecodes (Json.Node body, out ServerTimecodeEntry[] items) {
            ServerTimecodeEntry[] parsed = {};
            items = parsed;
            if (body.get_node_type () != Json.NodeType.ARRAY) {
                return false;
            }
            bool valid = true;
            foreach (var element in body.get_array ().get_elements ()) {
                if (element.get_node_type () == Json.NodeType.ARRAY) {
                    var array = element.get_array ();
                    double time = 0.0;
                    if (array.get_length () < 3 ||
                        array.get_element (0).get_node_type () != Json.NodeType.VALUE ||
                        array.get_element (0).get_value_type () != typeof (string) ||
                        !json_number (array.get_element (1), out time) ||
                        array.get_element (2).get_node_type () != Json.NodeType.VALUE ||
                        array.get_element (2).get_value_type () != typeof (bool)) {
                        valid = false;
                        continue;
                    }
                    double updated = 0.0;
                    if (array.get_length () >= 4 &&
                        array.get_element (3).get_node_type () != Json.NodeType.NULL) {
                        updated = coerce_timestamp (array.get_element (3));
                    }
                    parsed += new ServerTimecodeEntry (
                        array.get_element (0).get_string (), time,
                        array.get_element (2).get_boolean (), updated);
                } else if (element.get_node_type () == Json.NodeType.OBJECT) {
                    var object = element.get_object ();
                    string episode_id = "";
                    string[] aliases = {"episode_id", "release_episode_id", "id"};
                    foreach (var alias in aliases) {
                        if (object.has_member (alias) &&
                            object.get_member (alias).get_node_type () == Json.NodeType.VALUE &&
                            object.get_member (alias).get_value_type () == typeof (string) &&
                            object.get_string_member (alias).length > 0) {
                            episode_id = object.get_string_member (alias);
                            break;
                        }
                    }
                    if (episode_id.length == 0) {
                        valid = false;
                        continue;
                    }
                    double time = 0.0;
                    if (object.has_member ("time")) {
                        json_number (object.get_member ("time"), out time);
                    }
                    bool watched = object.has_member ("is_watched") &&
                        object.get_member ("is_watched").get_node_type () == Json.NodeType.VALUE &&
                        object.get_member ("is_watched").get_value_type () == typeof (bool) &&
                        object.get_boolean_member ("is_watched");
                    double updated = 0.0;
                    if (object.has_member ("updated_at") &&
                        object.get_member ("updated_at").get_node_type () != Json.NodeType.NULL) {
                        updated = coerce_timestamp (object.get_member ("updated_at"));
                    }
                    parsed += new ServerTimecodeEntry (episode_id, time, watched, updated);
                } else {
                    valid = false;
                }
            }
            items = parsed;
            return valid;
        }

        public async bool reindex_library () {
            if (session == null || !session.is_logged_in) {
                return false;
            }
            sync_started ();
            bool ok = yield run_reindex (null);
            sync_complete (ok);
            return ok;
        }

        // Sequentially fetch the unique favorite/collection releases into the
        // raw cache (populating the episode index), then re-pull timecodes.
        // The marker is written even on partial failures so a deleted/404
        // release cannot re-trigger the full reindex on every start.
        private async bool run_reindex (GLib.Cancellable? cancellable) {
            uint64 captured_epoch = epoch;
            int captured_uid = current_uid ();
            var ids = new HashTable<int, bool> (GLib.direct_hash, GLib.direct_equal);
            bool ok = true;
            try {
                foreach (var id in yield client.get_favorite_ids (cancellable)) {
                    ids[id] = true;
                }
            } catch (GLib.Error error) {
                message ("Reindex favorites fetch failed: %s", error.message);
                ok = false;
            }
            if (stale_pull (captured_epoch, captured_uid)) {
                return false;
            }
            try {
                foreach (var entry in yield client.get_collection_ids (cancellable)) {
                    if (entry.release_id != 0) {
                        ids[entry.release_id] = true;
                    }
                }
            } catch (GLib.Error error) {
                message ("Reindex collections fetch failed: %s", error.message);
                ok = false;
            }
            if (stale_pull (captured_epoch, captured_uid)) {
                return false;
            }
            foreach (var id in ids.get_keys ()) {
                try {
                    var raw = yield client.get_release_raw (id.to_string (), cancellable);
                    if (stale_pull (captured_epoch, captured_uid)) {
                        return false;
                    }
                    library.release_cache.save (id, raw);
                } catch (GLib.Error error) {
                    message ("Reindex release %d fetch failed: %s", id, error.message);
                    ok = false;
                }
            }
            if (!yield pull_timecodes (cancellable, captured_epoch, captured_uid)) {
                ok = false;
            }
            if (stale_pull (captured_epoch, captured_uid)) {
                return false;
            }
            mark_reindexed ();
            return ok;
        }

        public async ServerCounts? fetch_server_counts () {
            var counts = new ServerCounts ();
            try {
                counts.favorites = (yield client.get_favorite_ids ()).length;
                var entries = yield client.get_collection_ids ();
                foreach (var entry in entries) {
                    unowned var definition = CollectionRegistry.find_by_type (entry.type_of_collection);
                    if (definition != null) {
                        int existing = counts.collections.contains (definition.tag_id)
                            ? counts.collections[definition.tag_id] : 0;
                        counts.collections[definition.tag_id] = existing + 1;
                    }
                }
            } catch (GLib.Error error) {
                message ("Server counts fetch failed: %s", error.message);
                return null;
            }
            return counts;
        }

        // --- Scheduling ---

        private void schedule_drain () {
            if (!can_dispatch || !queue.has_dispatchable (known_kinds)) {
                return;
            }
            start_retry_timer ();
            if (drain_scheduled || draining) {
                return;
            }
            drain_scheduled = true;
            GLib.Idle.add (() => {
                drain_scheduled = false;
                drain_ready.begin ();
                return GLib.Source.REMOVE;
            });
        }

        private void start_retry_timer () {
            if (retry_timer_id != 0 || !can_dispatch || !queue.has_dispatchable (known_kinds)) {
                return;
            }
            retry_timer_id = GLib.Timeout.add_seconds (RETRY_INTERVAL_SECONDS, on_retry_tick);
        }

        private bool on_retry_tick () {
            if (!can_dispatch || !queue.has_dispatchable (known_kinds)) {
                retry_timer_id = 0;
                return GLib.Source.REMOVE;
            }
            if (queue.peek_ready (clock.now ()).length > 0) {
                schedule_drain ();
            }
            return GLib.Source.CONTINUE;
        }

        private void stop_retry_timer () {
            if (retry_timer_id != 0) {
                GLib.Source.remove (retry_timer_id);
                retry_timer_id = 0;
            }
        }

        private void stop_timer_if_idle () {
            if (!queue.has_dispatchable (known_kinds)) {
                stop_retry_timer ();
            }
        }
    }
}