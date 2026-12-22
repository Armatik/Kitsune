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
    // local state; offline authenticated mutations are rejected, logged-out
    // mutations stay purely local. Dispatch mirrors
    // the Python SyncManager: non-timecode ops one at a time, then ready
    // timecodes in batches of at most 50, one queue snapshot save per HTTP
    // response, exponential backoff owned by PendingQueue.
    public class SyncEngine : Object, LibraryWriter, AccountDataWiper {
        public const int FULL_INTERVAL_SECONDS = 24 * 60 * 60;
        private const uint RETRY_INTERVAL_SECONDS = 10;
        internal static string[] known_kinds = {
            "add_favorite", "remove_favorite", "add_collection",
            "remove_collection", "save_timecode"
        };
        private static string[] independent_kinds = {
            "add_favorite", "remove_favorite", "save_timecode"
        };

        internal ApiClient client;
        internal Library library;
        internal PendingQueue queue;
        internal PositionClock clock;
        internal SessionManager? session;
        private ulong[] session_handlers = {};

        private int user_id = 0;
        private bool closed = false;
        private bool logging_out = false;
        private bool paused = false;
        internal bool draining = false;
        private bool pull_running = false;
        private Cancellable? pull_cancel;
        private ulong token_handler;
        private ulong pending_handler;
        private bool resetting;
        private ulong offline_handler;
        private ulong limit_handler;
        internal bool reconcile_before_drain;
        internal Json.Object collection_activity = new Json.Object ();
        public bool awaiting_import { get; private set; }
        public bool collections_paused { get; internal set; }
        public double last_full { get; private set; }
        public double last_light { get; private set; }
        public uint conflicts { get; private set; }
        private bool drain_scheduled = false;
        internal bool auth_failed = false;
        private uint retry_timer_id = 0;
        // Bumped on logout/close/account cleanup so a late HTTP completion
        // can never rewrite state that was cleared while it was in flight.
        internal uint64 epoch = 0;
        private SyncDrainDispatcher drain_dispatcher;
        private SyncPullMerger pull_merger;
        private RatingSync ratings;

        private bool verified_account () {
            return !transport.account_pending && session != null && session.is_logged_in &&
                session.user != null && session.user.id > 0 && session.user.id == current_uid () &&
                !session.is_expired;
        }

        public bool can_dispatch {
            get {
                return !closed && !logging_out && !paused && !pull_running && !awaiting_import && !transport.offline &&
                    transport.retry_after_seconds == 0 && verified_account () && !queue.sync_blocked;
            }
        }
        public int queue_size { get { return queue.summarize (current_uid ()).size; } }
        public bool queue_has_errors { get { return queue.summarize (current_uid ()).has_errors; } }
        public string? last_queue_error { owned get { return queue.summarize (current_uid ()).last_error; } }
        public bool recovering { get { return reconcile_before_drain && pull_running; } }
        public bool is_syncing { get { return draining || pull_running; } }
        public double last_sync { get; internal set; }

        public PendingQueueLoadResult queue_status () {
            return queue.load_status ();
        }

        public void recover_queue () throws GLib.Error {
            queue.recover_empty ();
            queue_changed (queue_size);
            schedule_drain ();
        }

        public bool needs_reindex {
            get {
                int stored = 0;
                try {
                    uint8[] contents;
                    string etag;
                    library.paths.data_dir.get_child ("reindexed_user_id").load_contents (null, out contents, out etag);
                    stored = int.parse (((string) contents).substring (0, contents.length).strip ());
                } catch (GLib.Error error) {
                    stored = 0;
                }
                return stored == 0 || stored != current_uid ();
            }
        }

        public signal void queue_changed (int size);
        public signal void sync_started ();
        public signal void import_progress (int page, int total);
        public signal void sync_complete (bool success);
        public signal void sync_error (string kind, int release_id, string error);

        public SyncEngine (ApiClient client, Library library, PendingQueue queue,
                           PositionClock? clock = null) {
            this.client = client;
            this.library = library;
            this.queue = queue;
            this.clock = clock ?? new PositionClock ();
            drain_dispatcher = new SyncDrainDispatcher (this);
            pull_merger = new SyncPullMerger (this);
            ratings = new RatingSync (client, library.rating_history);
            offline_handler = transport.notify["offline"].connect (on_network_change);
            limit_handler = transport.rate_limit_ended.connect (schedule_drain);
            token_handler = transport.notify["token-generation"].connect (cancel_background);
            pending_handler = transport.notify["account-pending"].connect (() => {
                if (transport.account_pending) {
                    cancel_background ();
                }
            });
        }

        private void on_network_change () {
            if (transport.offline) {
                ratings.cancel ();
                reconcile_before_drain = true;
                stop_retry_timer ();
            } else if (session != null && session.user != null) {
                schedule_drain ();
            }
        }

        public void set_session (SessionManager session) {
            disconnect_session ();
            this.session = session;
            // The import decision must survive closing a window immediately
            // after login, including a login that restores a saved secret.
            session_handlers += session.guest_library_claimed.connect (() => prepare_initial_import (true));
            session_handlers += session.logged_in.connect ((user) => { schedule_drain (); });
            session_handlers += session.pre_logout.connect (() => {
                logging_out = true;
                cancel_background ();
                stop_retry_timer ();
            });
            session_handlers += session.logged_out.connect (() => {
                logging_out = false;
                paused = false;
                reconcile_before_drain = false;
                epoch++;
                stop_retry_timer ();
                queue_changed (queue_size);
            });
            session_handlers += session.session_expired.connect (() => { cancel_background (); stop_retry_timer (); });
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

        public void cancel_background () {
            ratings.cancel ();
            if (pull_cancel != null) {
                pull_cancel.cancel ();
            }
        }

        public void close () {
            if (closed) {
                return;
            }
            closed = true;
            cancel_background ();
            SignalHandler.disconnect (transport, offline_handler);
            SignalHandler.disconnect (transport, limit_handler);
            SignalHandler.disconnect (transport, token_handler);
            SignalHandler.disconnect (transport, pending_handler);
            epoch++;
            stop_retry_timer ();
            disconnect_session ();
            session = null;
            if (library.writer == this) {
                library.writer = new LocalLibraryWriter.closed ();
            }
        }

        // --- LibraryWriter: queue-first durable intent ---

        internal int current_uid () {
            if (user_id != 0) {
                return user_id;
            }
            return session != null && session.user != null ? session.user.id : 0;
        }

        private bool logged_out_local () {
            return session == null || !session.is_logged_in;
        }

        public ApiTransport transport { get { return client.transport; } }

        // Consult the current account's committed map without reading
        // or reparsing a checkpoint for each release in a daily scan.
        public double collection_changed_at (int release_id) {
            if (logged_out_local ()) {
                return 0;
            }
            double time = JsonUtils.double_member (collection_activity, release_id.to_string ());
            return time.is_finite () && time > 0 ? time : 0;
        }

        public bool allows_synced_writes () {
            if (transport.account_pending || (session != null && session.credentials_unavailable && current_uid () > 0)) {
                return false;
            }
            return !closed && !logging_out && !resetting && (logged_out_local () ||
                (!transport.offline && !queue.sync_blocked && current_uid () > 0));
        }

        private bool enqueue_intent (PendingOperationInput[] inputs) {
            if (!allows_synced_writes ()) {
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
                message ("Could not persist pending intent (%s:%d)", error.domain.to_string (), error.code);
                return false;
            }
            queue_changed (queue_size);
            schedule_drain ();
            return true;
        }

        internal static Json.Node empty_payload () {
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (new Json.Object ());
            return node;
        }

        internal static Json.Node collection_payload (string collection_type) {
            var object = new Json.Object ();
            object.set_string_member ("collection_type", collection_type);
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (object);
            return node;
        }

        internal static Json.Node timecode_payload (string episode_id, double position, bool is_watched) {
            var object = new Json.Object ();
            object.set_string_member ("episode_id", episode_id);
            // Queue-local identity, excluded from the three-field wire body.
            object.set_int_member ("edit_revision", 0);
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

        private bool enqueue_collection (int release_id, string? from_type, string to_type, bool automatic) {
            // A heuristic must never displace a user's choice in the queue,
            // even while its request is in flight.
            if (automatic && !logged_out_local () && queue.has_manual_collection (current_uid (), release_id)) {
                return false;
            }
            var payload = collection_payload (to_type);
            if (from_type != null) {
                payload.get_object ().set_string_member ("from_collection", from_type);
            }
            if (automatic) {
                payload.get_object ().set_boolean_member ("automatic", true);
            }
            return enqueue_intent ({new PendingOperationInput ("add_collection", release_id, payload)});
        }

        public bool automatic_collection (int release_id, string? from_api_type, string to_api_type) {
            return enqueue_collection (release_id, from_api_type, to_api_type, true);
        }

        public bool collection_added (int release_id, string api_type) {
            return enqueue_collection (release_id, null, api_type, false);
        }

        public bool collection_removed (int release_id, string api_type) {
            return enqueue_intent ({new PendingOperationInput ("remove_collection", release_id, collection_payload (api_type))});
        }

        public bool collection_moved (int release_id, string from_api_type, string to_api_type) {
            // Send only the destination ADD. Remember the old server status
            // locally so removing the destination before dispatch still clears it.
            return enqueue_collection (release_id, from_api_type, to_api_type, false);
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
            ratings.cancel ();
            paused = true;
            stop_retry_timer ();
        }

        public void resume () {
            paused = false;
            schedule_drain ();
        }

        public bool clear_queue_on_logout () {
            try {
                int uid = current_uid ();
                // A standalone profile wipe has no account context. A live
                // session may only discard its own operations, even at logout.
                if (session == null && uid == 0) {
                    queue.clear ();
                } else {
                    queue.clear_for_user (uid);
                }
            } catch (GLib.Error error) {
                message ("Logout queue cleanup failed (%s:%d)", error.domain.to_string (), error.code);
                return false;
            }
            queue_changed (queue_size);
            return true;
        }

        public bool clear_account (int old_user_id) {
            cancel_background ();
            bool ok = true;
            try {
                queue.clear_for_user (old_user_id);
                queue_changed (queue_size);
            } catch (GLib.Error error) {
                message ("Account queue cleanup failed (%s:%d)", error.domain.to_string (), error.code);
                ok = false;
            }
            epoch++;
            return wipe_local_synced () && ok;
        }

        public bool wipe_local_synced () {
            ratings.cancel ();
            bool ok = library.clear_synced_local ();
            bool cleared = SyncCheckpoint.clear (library, current_uid ());
            if (!resetting) {
                collection_activity = new Json.Object ();
                awaiting_import = false;
                last_full = last_light = last_sync = 0;
                conflicts = 0;
            }
            return invalidate_reindex () && cleared && ok;
        }

        public bool invalidate_reindex () {
            var flag = library.paths.data_dir.get_child ("reindexed_user_id");
            try {
                if (flag.query_exists ()) {
                    flag.delete ();
                }
                return true;
            } catch (GLib.Error error) {
                message ("Could not invalidate reindex flag (%s:%d)", error.domain.to_string (), error.code);
                return false;
            }
        }

        public void set_user_id (int user_id) {
            if (this.user_id != user_id) {
                cancel_background ();
                epoch++;
                this.user_id = user_id;
                collection_activity = new Json.Object ();
                collections_paused = false;
                reconcile_before_drain = user_id > 0 && queue.resume_account (user_id);
                awaiting_import = false;
                last_full = last_light = last_sync = 0;
                conflicts = 0;
                if (user_id > 0) {
                    try {
                        library.rating_history.bind_account (user_id);
                    } catch (Error error) {
                        message ("Unable to load previous ratings");
                    }
                    try {
                        var state = SyncCheckpoint.load (library, user_id);
                        collection_activity = state.collection_activity;
                        awaiting_import = state.awaiting_import;
                        last_full = state.last_full;
                        last_light = state.last_light;
                        last_sync = double.max (last_full, last_light);
                        conflicts = state.conflicts.get_size ();
                    } catch (Error error) {
                        message ("Unable to load previous synchronization time");
                    }
                }
            }
        }

        // --- Drain ---

        // A collection DELETE addresses the entire release. If the server
        // reports two statuses, hold all collection edits until a validated
        // pull reconciles them. Favorites and playback remain independent.
        internal unowned string[] dispatchable_kinds (bool defer_collections = false) {
            if (collections_paused || defer_collections) {
                return independent_kinds;
            }
            return known_kinds;
        }

        internal bool has_dispatchable_work (double now) {
            return queue.has_pending_for (current_uid (), now, dispatchable_kinds ());
        }

        public async bool drain_ready () {
            if (is_syncing || !can_dispatch) {
                return false;
            }
            if (!has_dispatchable_work (clock.now ())) {
                return false;
            }
            if (reconcile_before_drain) {
                if (!yield pull_from_server ()) {
                    return false;
                }
                if (!has_dispatchable_work (clock.now ())) {
                    return true;
                }
            }
            return yield drain_dispatcher.drain_ready ();
        }

        // Complete the second half of a queue acknowledgement after an
        // interrupted save. Never clear a newer value with the same queue ID.
        internal bool clear_applied_operations (SyncCheckpoint state) throws Error {
            if (state.applied_operations.get_size () == 0) {
                return false;
            }
            string[] finished = {};
            foreach (var op in queue.for_user (state.uid)) {
                if (!state.applied_operations.has_member (op.id) || !(op.operation in known_kinds)) {
                    continue;
                }
                int revision = op.operation == "save_timecode" ?
                    JsonUtils.int_member (op.read_payload ().get_object (), "edit_revision") : 0;
                if (state.applied_operations.get_int_member (op.id) == revision) {
                    if (op.operation != "save_timecode" && !drain_dispatcher.mirror_receipt (op, state)) {
                        throw new IOError.FAILED ("Could not recover membership mirror");
                    }
                    finished += op.id;
                }
            }
            if (finished.length > 0) {
                queue.mark_success_many (finished);
                queue_changed (queue_size);
            }
            state.applied_operations = new Json.Object ();
            return finished.length > 0;
        }

        internal async bool check_advances (SyncCheckpoint state, HashTable<string, double?> desired) {
            // Draining and pulling are exclusive. Use the same cancellation
            // boundary for an account change or closing during a preflight.
            var cancel = new Cancellable ();
            pull_cancel = cancel;
            try {
                if (!(yield pull_merger.check_advances (state, desired, cancel)) || !can_dispatch ||
                    cancel.is_cancelled ()) {
                    return false;
                }
                conflicts = state.conflicts.get_size ();
                return true;
            } catch (Error error) {
                return false;
            } finally {
                pull_cancel = null;
            }
        }

        public void flush_timecodes (int? release_id = null) {
            if (awaiting_import || session == null || !session.is_logged_in) {
                return;
            }
            if (!allows_synced_writes ()) {
                return;
            }
            SyncCheckpoint state;
            try {
                state = SyncCheckpoint.load (library, current_uid ());
            } catch (Error error) {
                return;
            }
            var pending = new HashTable<string, PendingOperation> (str_hash, str_equal);
            foreach (var op in queue.for_user (current_uid ())) {
                if (op.operation == "save_timecode") {
                    pending[JsonUtils.string_member (op.payload.get_object (), "episode_id")] = op;
                }
            }
            PendingOperationInput[] inputs = {};
            foreach (var item in library.positions.iter_pushable ()) {
                if (release_id != null && item.release_id != release_id) {
                    continue;
                }
                double previous;
                var existing = pending.lookup (item.entry.episode_id);
                if (existing != null) {
                    // A final flush uses the persisted, rounded value. Never
                    // replace a distinct intent, an in-flight write or a retry.
                    var payload = existing.payload;
                    double sent = JsonUtils.double_member (payload.get_object (), "time");
                    if (existing.attempt_count != 0 || queue.is_in_flight (existing.id) ||
                        JsonUtils.bool_member (payload.get_object (), "is_watched") ||
                        sent == item.entry.position || PositionKey.round_position (sent) != item.entry.position) {
                        continue;
                    }
                }
                if (StorageJson.number_member (state.progress, item.entry.episode_id, out previous) &&
                     (previous == item.entry.position || PositionKey.round_position (previous) == item.entry.position)) {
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
            if (!draining && !pull_running && !can_dispatch) {
                return queue_size == 0;
            }
            while (draining || pull_running) {
                bool completed_success = false;
                ulong handler = sync_complete.connect ((ok) => {
                    completed_success = ok;
                    drain_quiescent.callback ();
                });
                if (draining || pull_running) {
                    yield;
                }
                GLib.SignalHandler.disconnect (this, handler);
                success = success && completed_success;
            }
            if (can_dispatch && has_dispatchable_work (clock.now ())) {
                bool final_success = yield drain_ready ();
                success = success && final_success;
            }
            return success && !queue.has_pending_for (current_uid (), double.MAX, known_kinds);
        }

        public void force_drain () {
            if (!can_dispatch) {
                return;
            }
            // Retry now: reset the schedule (including permanent quarantine)
            // but preserve attempt counts and last_error.
            try {
                queue.reset_retries_for (current_uid (), dispatchable_kinds ());
            } catch (GLib.Error error) {
                message ("Could not reset retries (%s:%d)", error.domain.to_string (), error.code);
            }
            drain_scheduled = false;
            if (collections_paused && !is_syncing) {
                pull_from_server.begin ();
                return;
            }
            schedule_drain ();
        }

        // Late-completion guard for drain and pull legs: epoch/uid mismatch,
        // or the pre-logout window where local data is already wiped but the
        // epoch has not advanced yet. A late HTTP completion must never
        // rewrite cleared queue, advance the watermark or apply server state.
        internal bool late_completion (uint64 captured_epoch, int captured_uid) {
            if (logging_out) {
                return true;
            }
            return closed ||
                captured_epoch != epoch || captured_uid != current_uid ();
        }

        // Pull/reindex legs share the drain late-completion guard.
        internal bool stale_pull (uint64 captured_epoch, int captured_uid) {
            return late_completion (captured_epoch, captured_uid) || !verified_account () ||
                (pull_cancel != null && pull_cancel.is_cancelled ());
        }

        // --- Pull / merge / reindex ---

        // Never log server bodies, URLs, account identifiers or error text.
        // A transport-wide status may belong to a different concurrent request.
        internal static void report_failure (string stage, Error error) {
            uint status = 0;
            if (error.message.has_prefix ("HTTP ") && uint.try_parse (error.message.substring (5), out status) &&
                status >= 400 && status <= 599 && ApiErrors.has_status (error, status)) {
                message ("Sync failed at %s (HTTP %u)", stage, status);
            } else if (error is ApiError.RATE_LIMIT) {
                message ("Sync deferred at %s: API rate limit", stage);
            } else if (error is ApiError.DNS) {
                message ("Sync failed at %s: DNS resolution failed", stage);
            } else if (error is ApiError.TLS) {
                message ("Sync failed at %s: TLS connection failed", stage);
            } else if (error is ApiError.TRANSPORT) {
                message ("Sync failed at %s: network error", stage);
            } else if (error is ApiError.DECODE) {
                message ("Sync failed at %s: invalid response", stage);
            } else if (error is ApiError.TIMEOUT || error is IOError.TIMED_OUT) {
                message ("Sync failed at %s: timeout", stage);
            } else if (error is ApiError.CANCELLED || error is IOError.CANCELLED) {
                message ("Sync cancelled at %s", stage);
            } else {
                message ("Sync failed at %s (%s:%d)", stage, error.domain.to_string (), error.code);
            }
        }

        public async bool sync_now () {
            bool ok = yield run_cycle (MergeStrategy.PREFER_SERVER, null, HistoryMode.MANUAL);
            message ("Manual sync %s", ok ? "completed" : "failed");
            return ok;
        }

        public async bool pull_from_server () {
            return yield run_cycle (MergeStrategy.PREFER_SERVER, null, HistoryMode.LIGHT);
        }

        public async bool reset_local_data () {
            return yield initial_sync (MergeStrategy.RESET_TO_SERVER);
        }

        internal bool commit_reset () {
            if (!resetting || !wipe_local_synced ()) {
                return false;
            }
            return clear_queue_on_logout ();
        }

        // The first-login dialog can be cancelled or outlive the process.
        // Leave local guest data untouched until the user chooses a strategy.
        internal void prepare_initial_import (bool from_guest = false) {
            // A previous snapshot for this UID cannot authorize later guest edits.
            if (!verified_account () || (last_full > 0 && !from_guest) || awaiting_import) {
                return;
            }
            var tags = library.tags_snapshot ();
            var positions = library.positions.snapshot ();
            bool needs_choice = tags == null || positions == null || positions.size > 0 ||
                MembershipPlan.local_map (tags, true).get_size () > 0 ||
                MembershipPlan.local_map (tags, false).get_size () > 0;
            if (!needs_choice && !from_guest) {
                return;
            }
            awaiting_import = needs_choice;
            try {
                var state = SyncCheckpoint.load (library, current_uid ());
                if (!needs_choice && !state.exists) {
                    return;
                }
                if (from_guest) {
                    state = state.for_guest (needs_choice);
                    last_full = last_light = last_sync = 0;
                    conflicts = 0;
                } else {
                    state.awaiting_import = true;
                }
                state.save (library);
                collection_activity = state.collection_activity;
            } catch (Error error) {
                awaiting_import = true;
                message ("Could not save guest import decision (%s:%d)", error.domain.to_string (), error.code);
            }
        }

        public async bool initial_sync (MergeStrategy strategy = MergeStrategy.MERGE,
                                        Cancellable? cancellable = null) {
            return yield run_cycle (strategy, cancellable, HistoryMode.FULL);
        }

        private string? cycle_blocker (MergeStrategy strategy, Cancellable? cancel) {
            if (is_syncing) { return "busy"; }
            if (closed || logging_out) { return "closing"; }
            if (transport.offline) { return "offline"; }
            if (transport.retry_after_seconds > 0) { return "rate limited"; }
            if (awaiting_import && strategy == MergeStrategy.PREFER_SERVER) { return "awaiting import"; }
            if (!verified_account ()) { return "account not verified"; }
            if (queue.sync_blocked) { return "queue blocked"; }
            if (cancel != null && cancel.is_cancelled ()) { return "cancelled"; }
            return null;
        }

        private async bool run_cycle (MergeStrategy strategy, Cancellable? cancellable, HistoryMode mode) {
            string? blocker = cycle_blocker (strategy, cancellable);
            if (blocker != null) {
                message ("Sync skipped: %s", blocker);
                return false;
            }
            pull_running = true;
            var cycle = new Cancellable ();
            pull_cancel = cycle;
            ulong handler = 0;
            if (cancellable != null) {
                handler = cancellable.cancelled.connect (cycle.cancel);
                if (cancellable.is_cancelled ()) { cycle.cancel (); }
            }
            resetting = strategy == MergeStrategy.RESET_TO_SERVER;
            uint64 captured_epoch = epoch;
            int captured_uid = current_uid ();
            uint64 generation = transport.token_generation;
            sync_started ();
            bool success = false;
            try {
                var state = yield SyncCheckpoint.load_async (library, captured_uid, cycle);
                if (stale_pull (captured_epoch, captured_uid) || generation != transport.token_generation ||
                    cycle.is_cancelled ()) {
                    throw new IOError.CANCELLED ("Synchronization cancelled");
                }
                if (resetting) {
                    state = new SyncCheckpoint (captured_uid);
                } else {
                    clear_applied_operations (state);
                }
                double now = clock.now ();
                if (state.history_page > 1 || state.last_full <= 0 || now < state.last_full ||
                    now - state.last_full >= FULL_INTERVAL_SECONDS) {
                    mode = HistoryMode.FULL;
                }
                var history = new HistoryImport (this, pull_merger.reader, state, mode);
                success = yield pull_merger.pull_merge (strategy, cycle, captured_epoch, captured_uid, state, history);
                if (success && needs_reindex && !stale_pull (captured_epoch, captured_uid)) {
                    success = yield pull_merger.run_reindex (cycle, state, true);
                }
                if (stale_pull (captured_epoch, captured_uid) || generation != transport.token_generation ||
                    cycle.is_cancelled ()) {
                    success = false;
                } else if (success) {
                    if (history.full) {
                        state.last_full = clock.now ();
                    } else {
                        state.last_light = clock.now ();
                    }
                    state.awaiting_import = false;
                    yield state.save_async (this, cycle);
                    if (stale_pull (captured_epoch, captured_uid) || generation != transport.token_generation) {
                        throw new IOError.CANCELLED ("Synchronization cancelled");
                    }
                    awaiting_import = false;
                    last_full = state.last_full;
                    last_light = state.last_light;
                    last_sync = clock.now ();
                    conflicts = state.conflicts.get_size ();
                    reconcile_before_drain = false;
                    if (!paused && !cycle.is_cancelled () && verified_account ()) {
                        ratings.from_checkpoint (state, library.search_index, history.full);
                    }
                }
            } catch (Error error) {
                message ("Sync checkpoint unavailable (%s:%d)", error.domain.to_string (), error.code);
                success = false;
            }
            if (handler != 0) {
                SignalHandler.disconnect (cancellable, handler);
            }
            pull_cancel = null;
            resetting = false;
            pull_running = false;
            sync_complete (success);
            if (success) {
                schedule_drain ();
            } else if (can_dispatch && has_dispatchable_work (double.MAX)) {
                start_retry_timer ();
            }
            return success;
        }

        public async bool reindex_library () {
            if (!verified_account () || is_syncing || closed || logging_out || transport.offline) {
                return false;
            }
            pull_running = true;
            pull_cancel = new Cancellable ();
            sync_started ();
            bool ok = false;
            try {
                int uid = current_uid ();
                var state = yield SyncCheckpoint.load_async (library, uid, pull_cancel);
                if (!verified_account () || uid != current_uid () || pull_cancel.is_cancelled ()) {
                    throw new IOError.CANCELLED ("Reindex cancelled");
                }
                clear_applied_operations (state);
                ok = yield pull_merger.run_reindex (pull_cancel, state);
                if (ok) {
                    yield state.save_async (this, pull_cancel);
                }
            } catch (Error error) {
                ok = false;
            }
            pull_cancel = null;
            pull_running = false;
            sync_complete (ok);
            schedule_drain ();
            return ok;
        }

        internal async Json.Object read_collections (ApiClient reader, Cancellable? cancel,
                                                     bool counts_only = false) throws ApiError {
            int uid = current_uid ();
            uint64 original_epoch = epoch;
            uint64 generation = transport.token_generation;
            try {
                var entries = yield reader.get_collection_ids (cancel);
                if (late_completion (original_epoch, uid) || !verified_account () ||
                    generation != transport.token_generation || (cancel != null && cancel.is_cancelled ())) {
                    throw new ApiError.CANCELLED ("Collection owner changed");
                }
                bool unsupported;
                var map = MembershipResponse.collection_map (entries, out unsupported);
                if (unsupported) {
                    // Counts may show recognized types, but this snapshot
                    // cannot establish which memberships were removed.
                    if (!counts_only) {
                        throw new ApiError.DECODE ("Unknown collection status");
                    }
                    collections_paused = true;
                }
                return map;
            } catch (ApiError error) {
                if ((error is ApiError.DECODE || error is ApiError.SIZE) &&
                    !late_completion (original_epoch, uid) && generation == transport.token_generation &&
                    verified_account () && (cancel == null || !cancel.is_cancelled ())) {
                    collections_paused = true;
                }
                throw error;
            }
        }

        // The endpoints have no conditional status or revision. Recheck
        // removals and automatic transitions against the latest snapshot.
        internal bool check_collection_changes (SyncCheckpoint checkpoint, Json.Object current,
                                                 GenericSet<string> candidates) {
            if (!can_dispatch || collections_paused || reconcile_before_drain) {
                return false;
            }
            var snapshot = library.tags_snapshot ();
            if (snapshot == null) {
                return false;
            }
            var plan = new MembershipPlan.collection_check (checkpoint, snapshot, current,
                queue.for_user (checkpoint.uid), candidates, clock.now ());
            if (plan.confirmed.length == 0) {
                return true;
            }
            if (!pull_merger.commit_memberships (checkpoint, plan, false)) {
                return false;
            }
            conflicts = checkpoint.conflicts.get_size ();
            return true;
        }

        public async ServerCounts? fetch_server_counts () {
            if (!verified_account ()) {
                return null;
            }
            var counts = new ServerCounts ();
            uint64 generation = transport.token_generation;
            int uid = current_uid ();
            uint64 original_epoch = epoch;
            try {
                var favorites = yield client.get_favorite_ids ();
                if (late_completion (original_epoch, uid) || !verified_account () ||
                    generation != transport.token_generation) {
                    return null;
                }
                counts.favorites = (int) MembershipPlan.favorite_map (favorites).get_size ();
                var collections = yield read_collections (client, null, true);
                foreach (var key in collections.get_members ()) {
                    string tag = collections.get_string_member (key);
                    counts.collections[tag] = counts.collections[tag] + 1;
                }
            } catch (GLib.Error error) {
                message ("Server counts fetch failed (%s:%d)", error.domain.to_string (), error.code);
                return null;
            }
            return counts;
        }

        // --- Scheduling ---

        private void schedule_drain () {
            if (!can_dispatch || !has_dispatchable_work (double.MAX)) {
                return;
            }
            start_retry_timer ();
            if (drain_scheduled || draining || !has_dispatchable_work (clock.now ())) {
                return;
            }
            drain_scheduled = true;
            GLib.Idle.add (() => {
                drain_scheduled = false;
                drain_ready.begin ();
                return GLib.Source.REMOVE;
            });
        }

        internal void start_retry_timer () {
            if (retry_timer_id != 0 || !can_dispatch || !has_dispatchable_work (double.MAX)) {
                return;
            }
            retry_timer_id = GLib.Timeout.add_seconds (RETRY_INTERVAL_SECONDS, on_retry_tick);
        }

        private bool on_retry_tick () {
            if (!can_dispatch || !has_dispatchable_work (double.MAX)) {
                retry_timer_id = 0;
                return GLib.Source.REMOVE;
            }
            if (has_dispatchable_work (clock.now ())) {
                schedule_drain ();
            }
            return GLib.Source.CONTINUE;
        }

        internal void stop_retry_timer () {
            if (retry_timer_id != 0) {
                GLib.Source.remove (retry_timer_id);
                retry_timer_id = 0;
            }
        }
    }
}
