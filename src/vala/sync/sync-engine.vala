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
        public const int FULL_INTERVAL_SECONDS = 24 * 60 * 60;
        private const uint RETRY_INTERVAL_SECONDS = 10;
        internal static string[] known_kinds = {
            "add_favorite", "remove_favorite", "add_collection",
            "remove_collection", "save_timecode"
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
        private bool drain_scheduled = false;
        internal bool auth_failed = false;
        private uint retry_timer_id = 0;
        // Bumped on logout/close/account cleanup so a late HTTP completion
        // can never rewrite state that was cleared while it was in flight.
        internal uint64 epoch = 0;
        private SyncDrainDispatcher drain_dispatcher;
        private SyncPullMerger pull_merger;

        public ApiTransport transport { get { return client.transport; } }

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
        public double last_sync { get; internal set; }

        public PendingQueueLoadResult queue_status () {
            return queue.load_status ();
        }

        public void recover_queue () throws GLib.Error {
            queue.recover_empty ();
            queue_changed (queue.size);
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

        internal int current_uid () {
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
            return yield drain_dispatcher.drain_ready ();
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
            return late_completion (captured_epoch, captured_uid);
        }

        // --- Pull / merge / reindex ---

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
            bool success = yield pull_merger.pull_merge (
                strategy, cancellable, captured_epoch, captured_uid, protected_ids);
            if (success && needs_reindex) {
                success = yield pull_merger.run_reindex (cancellable);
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

        public async bool reindex_library () {
            if (session == null || !session.is_logged_in) {
                return false;
            }
            sync_started ();
            bool ok = yield pull_merger.run_reindex (null);
            sync_complete (ok);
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

        internal void start_retry_timer () {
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

        internal void stop_retry_timer () {
            if (retry_timer_id != 0) {
                GLib.Source.remove (retry_timer_id);
                retry_timer_id = 0;
            }
        }
    }
}