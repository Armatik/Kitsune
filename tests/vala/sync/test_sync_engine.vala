// SPDX-License-Identifier: GPL-3.0-or-later

// GMemorySettingsBackend is not bound in the glib-2.0 vapi; bind the public
// GIO constructor directly. The harness must pass -X -DG_SETTINGS_ENABLE_BACKEND.
[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

private delegate bool ConditionFunc ();

private async void wait_until (owned ConditionFunc condition) {
    while (!condition ()) {
        GLib.Timeout.add (2, () => {
            wait_until.callback ();
            return GLib.Source.REMOVE;
        });
        yield;
    }
}

private class SyncClock : Kitsune.PositionClock {
    public double time;
    public SyncClock (double time) { this.time = time; }
    public signal void observed ();
    public override double now () {
        observed ();
        return time;
    }
}

// Counts atomic snapshot saves per target basename and can inject failures
// per store, so one mark_success_many per HTTP response is observable.
private class RecordingOps : Object, Kitsune.AtomicFileOperations {
    private Kitsune.PosixAtomicFileOperations real = new Kitsune.PosixAtomicFileOperations ();
    private GLib.HashTable<string, int> counts = new GLib.HashTable<string, int> (GLib.str_hash, GLib.str_equal);
    public bool fail_queue = false;
    public bool fail_checkpoint = false;
    public bool fail_tags = false;
    public bool fail_positions = false;

    public int writes_for (string basename) {
        return counts.contains (basename) ? counts[basename] : 0;
    }

    public int create_temp (string directory, string basename, out string temp_path) throws GLib.Error {
        if ((fail_checkpoint && basename == "sync_snapshot.json") ||
            (fail_queue && basename == "pending_ops.json") ||
            (fail_tags && basename == "tags.json") ||
            (fail_positions && basename == "watch_positions.json")) {
            temp_path = "";
            throw new GLib.IOError.FAILED ("injected %s write failure".printf (basename));
        }
        counts[basename] = writes_for (basename) + 1;
        return real.create_temp (directory, basename, out temp_path);
    }
    public ssize_t write (int fd, uint8[] data) throws GLib.Error { return real.write (fd, data); }
    public void fsync_file (int fd) throws GLib.Error { real.fsync_file (fd); }
    public void close (int fd) throws GLib.Error { real.close (fd); }
    public void rename (string source, string destination) throws GLib.Error { real.rename (source, destination); }
    public void fsync_directory (string directory) throws GLib.Error { real.fsync_directory (directory); }
    public void unlink (string path) { real.unlink (path); }
}

private class WireRequest : Object {
    public string method;
    public string path;
    public string body;
    public WireRequest (string method, string path, string body) {
        this.method = method;
        this.path = path;
        this.body = body;
    }
}

// Loopback fixture server recording ordered requests with bodies. Timecode
// POSTs can be held in flight or answered from a FIFO of injected statuses.
private class SyncTestServer : Object {
    public Soup.Server server;
    public string base_url;
    public WireRequest[] requests = {};
    public uint mutation_status = 204;
    public string? membership_receipt;
    public uint[] timecode_statuses = {};
    public bool hold_timecodes = false;
    public bool stateful_favorites;
    public bool stateful_collections;
    public bool hold_favorite_receipt;
    public bool drop_favorite_response;
    public string favorites_json = "[]";
    public uint favorite_status = 200;
    public uint delayed_status = 204;
    public string collections_json = "[]";
    public string timecodes_json = "[]";
    public int rating_score = 6;
    public string[] history_pages = {"""{"data":[],"meta":{"pagination":{"current_page":1,"total_pages":1,"total":0}}}"""};
    public int[] history_requests = {};
    public int fail_history_page;
    public int limit_history_once;
    public string profile_json = "{\"id\":7,\"login\":\"u\",\"nickname\":\"Fox\"}";
    public GLib.HashTable<string, string> releases =
        new GLib.HashTable<string, string> (GLib.str_hash, GLib.str_equal);
    public GLib.HashTable<string, uint> get_status_overrides =
        new GLib.HashTable<string, uint> (GLib.str_hash, GLib.str_equal);
    public string? hold_get_path = null;
    public bool hold_logout = false;
    private Soup.ServerMessage? delayed_message;
    private Soup.ServerMessage? delayed_logout_message;

    public SyncTestServer () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Sync-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        var uri = server.get_uris ().data;
        base_url = "http://127.0.0.1:%u".printf (uri.get_port ());
    }

    ~SyncTestServer () {
        release_delayed ();
        if (delayed_logout_message != null) {
            delayed_logout_message.unpause ();
        }
        server.disconnect ();
    }

    public void release_delayed () {
        var message = delayed_message ?? delayed_logout_message;
        if (message == delayed_logout_message) {
            delayed_logout_message = null;
        } else {
            delayed_message = null;
        }
        if (message != null) {
            if (message.get_method () == "GET") {
                respond_get (message, message.get_uri ().get_path ());
            } else {
                message.set_status (delayed_status, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
            }
            message.unpause ();
        }
    }

    public int count_path (string method, string path) {
        int count = 0;
        foreach (var request in requests) {
            if (request.method == method && request.path == path) {
                count++;
            }
        }
        return count;
    }

    private static void respond (Soup.ServerMessage message, uint status, string? json) {
        if (status == 429) {
            message.get_response_headers ().append ("Retry-After", "1");
        }
        message.set_status (status, null);
        if (json != null) {
            message.set_response ("application/json", Soup.MemoryUse.COPY, json.data);
        } else {
            message.set_response (null, Soup.MemoryUse.COPY, null);
        }
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        var method = message.get_method ();
        var body = (string) message.get_request_body ().flatten ().get_data ();
        requests += new WireRequest (method, path, body);

        if (method == "GET") {
            if (hold_get_path != null && path == hold_get_path) {
                hold_get_path = null;
                delayed_message = message;
                message.pause ();
                return;
            }
            respond_get (message, path);
            return;
        }
        if (path == "/accounts/users/auth/login") {
            respond (message, 200, "{\"token\":\"fixture-token\"}");
            return;
        }
        if (path == "/accounts/users/auth/logout") {
            if (hold_logout) {
                delayed_logout_message = message;
                message.pause ();
                return;
            }
            respond (message, 204, null);
            return;
        }
        if (path == "/accounts/users/me/views/timecodes" && method == "POST") {
            if (hold_timecodes) {
                delayed_message = message;
                message.pause ();
                return;
            }
            uint status = mutation_status;
            if (timecode_statuses.length > 0) {
                status = timecode_statuses[0];
                timecode_statuses = timecode_statuses[1:timecode_statuses.length];
            }
            respond (message, status, null);
            return;
        }
        if (stateful_collections && path == "/accounts/users/me/collections") {
            try {
                var current = Json.from_string (collections_json);
                var edits = Json.from_string (body);
                var list = current.get_array ();
                foreach (var node in edits.get_array ().get_elements ()) {
                    var edit = node.get_object ();
                    int64 id = edit.get_int_member ("release_id");
                    for (uint i = 0; i < list.get_length (); i++) {
                        if (list.get_array_element (i).get_int_element (0) == id) {
                            list.remove_element (i);
                            break;
                        }
                    }
                    if (method == "POST") {
                        var pair = new Json.Array ();
                        pair.add_int_element (id);
                        pair.add_string_element (edit.get_string_member ("type_of_collection"));
                        list.add_array_element (pair);
                    } else {
                        assert (method == "DELETE" && !edit.has_member ("type_of_collection"));
                    }
                }
                collections_json = Json.to_string (current, false);
                respond (message, 200, collections_json);
            } catch (Error error) {
                Test.fail_printf ("Collection fixture failed");
                respond (message, 500, null);
            }
            return;
        }
        if (stateful_favorites && path == "/accounts/users/me/favorites") {
            try {
                var root = Json.from_string (body);
                int64 id = root.get_array ().get_object_element (0).get_int_member ("release_id");
                favorites_json = method == "POST" ? "[" + id.to_string () + "]" : "[]";
                if (hold_favorite_receipt) {
                    hold_favorite_receipt = false;
                    delayed_message = message;
                    message.pause ();
                    return;
                }
                if (drop_favorite_response) {
                    drop_favorite_response = false;
                    message.get_socket ().close ();
                    return;
                }
            } catch (Error error) {
                Test.fail_printf ("Favorite fixture: %s", error.message);
            }
        }
        if (path == "/accounts/users/me/favorites" ||
            path == "/accounts/users/me/collections") {
            respond (message, mutation_status, membership_receipt);
            return;
        }
        respond (message, 200, "{\"ok\":true}");
    }

    private void respond_get (Soup.ServerMessage message, string path) {
        if (path == "/accounts/users/me/profile") {
            respond (message, 200, profile_json);
            return;
        }
        if (get_status_overrides.contains (path)) {
            respond (message, get_status_overrides[path], null);
            return;
        }
        if (path == "/accounts/users/me/favorites/ids") {
            respond (message, favorite_status, favorites_json);
            return;
        }
        if (path == "/accounts/users/me/collections/ids") {
            respond (message, 200, collections_json);
            return;
        }
        if (path == "/accounts/users/me/views/history") {
            string query = message.get_uri ().get_query () ?? "";
            int page = query.has_prefix ("page=") ? int.parse (query.substring (5)) : 0;
            history_requests += page;
            if (page == limit_history_once && page > 0) {
                limit_history_once = 0;
                respond (message, 429, null);
                return;
            }
            if (page == fail_history_page || page < 1 || page > history_pages.length) {
                respond (message, 503, null);
            } else {
                respond (message, 200, history_pages[page - 1]);
            }
            return;
        }
        if (path == "/accounts/users/me/views/timecodes") {
            respond (message, 200, timecodes_json);
            return;
        }
        if (path.has_prefix ("/anime/releases/")) {
            var id = path.substring ("/anime/releases/".length);
            if (path.has_suffix ("/rating")) {
                respond (message, 200, """{"release_id":%d,"score":%d}""".printf (int.parse (id), rating_score));
                return;
            }
            if (releases.contains (id)) {
                respond (message, 200, releases[id]);
            } else {
                respond (message, 404, "{\"message\":\"not found\"}");
            }
            return;
        }
        respond (message, 200, "{\"ok\":true}");
    }
}

private class FakeTokens : Object, Kitsune.TokenStore {
    public string? value = null;
    public async string? load () throws Kitsune.TokenStoreError { return value; }
    public async void save (string token) throws Kitsune.TokenStoreError { value = token; }
    public async void clear () throws Kitsune.TokenStoreError { value = null; }
}

private class SyncFixture : Object {
    public string directory;
    public Kitsune.StoragePaths paths;
    public RecordingOps ops;
    public SyncClock clock;
    public SyncTestServer server;
    public Kitsune.ApiTransport transport;
    public Kitsune.ApiClient client;
    public Kitsune.Library library;
    public Kitsune.PendingQueue queue;
    public Kitsune.SyncEngine engine;
    public GLib.Settings settings;
    public Kitsune.SessionManager session;
    public int started_count = 0;
    public int complete_count = 0;
    public bool last_complete_success = false;
    public int error_count = 0;
    public int queue_changed_count = 0;

    public SyncFixture (bool watch_events = true, uint request_timeout_ms = 10000,
                        uint offline_timeout_ms = 2000, SyncTestServer? shared = null) throws GLib.Error {
        directory = GLib.DirUtils.make_tmp ("kitsune-sync-XXXXXX");
        paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-test");
        paths.data_dir.make_directory_with_parents ();
        ops = new RecordingOps ();
        var writer = new Kitsune.AtomicFileWriter (ops);
        clock = new SyncClock (1000.0);
        server = shared ?? new SyncTestServer ();
        transport = new Kitsune.ApiTransport (server.base_url, "test", request_timeout_ms, offline_timeout_ms);
        client = new Kitsune.ApiClient (transport);
        settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, new_memory_settings_backend ());
        settings.set_boolean ("auto-collections-watch-events", watch_events);
        library = new Kitsune.Library (paths, null, settings, clock, writer);
        queue = new Kitsune.PendingQueue (paths.data_dir.get_child ("pending_ops.json"), clock, writer);
        engine = new Kitsune.SyncEngine (client, library, queue, clock);
        library.writer = engine;
        session = new Kitsune.SessionManager (client, new FakeTokens (),
            paths.data_dir.get_child ("device_id"), settings, engine);
        engine.set_session (session);
        engine.sync_started.connect (() => { started_count++; });
        engine.sync_complete.connect ((success) => { complete_count++; last_complete_success = success; });
        engine.sync_error.connect ((kind, release_id, error) => { error_count++; });
        engine.queue_changed.connect ((size) => { queue_changed_count++; });
    }

    public async void login () throws GLib.Error {
        yield session.login_with_credentials ("fox", "pw");
    }

    // Stop the engine and rebuild queue + engine from disk: durable replay.
    public void recreate_engine () {
        engine.close ();
        queue = new Kitsune.PendingQueue (
            paths.data_dir.get_child ("pending_ops.json"), clock, new Kitsune.AtomicFileWriter (ops));
        engine = new Kitsune.SyncEngine (client, library, queue, clock);
        library.writer = engine;
        engine.set_session (session);
        engine.sync_complete.connect ((success) => { complete_count++; last_complete_success = success; });
    }

    public void mark_reindexed () {
        StoreTest.write_file (paths.data_dir.get_child ("reindexed_user_id"), "7");
    }

    public void cleanup () {
        engine.close ();
        session.close ();
        remove_tree (GLib.File.new_for_path (directory));
    }

    private static void remove_tree (GLib.File file) {
        try {
            if (!file.query_exists ()) {
                return;
            }
            var enumerator = file.enumerate_children (
                GLib.FileAttribute.STANDARD_NAME + "," + GLib.FileAttribute.STANDARD_TYPE,
                GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
            GLib.FileInfo info;
            while ((info = enumerator.next_file ()) != null) {
                var child = file.get_child (info.get_name ());
                if (info.get_file_type () == GLib.FileType.DIRECTORY) {
                    remove_tree (child);
                } else {
                    child.delete ();
                }
            }
            file.delete ();
        } catch (GLib.Error error) {
            GLib.warning ("Test cleanup failed: %s", error.message);
        }
    }
}

private Json.Node empty_node () {
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (new Json.Object ());
    return node;
}

private Kitsune.PendingOperationInput tc_input (string episode_id, double time, bool watched) {
    var object = new Json.Object ();
    object.set_string_member ("episode_id", episode_id);
    object.set_double_member ("time", time);
    object.set_boolean_member ("is_watched", watched);
    var node = empty_node ();
    node.set_object (object);
    return new Kitsune.PendingOperationInput ("save_timecode", 42, node);
}

private Kitsune.PendingOperationInput membership_input (string kind, int release_id, string? collection_type = null) {
    var object = new Json.Object ();
    if (collection_type != null) {
        object.set_string_member ("collection_type", collection_type);
    }
    var node = empty_node ();
    node.set_object (object);
    return new Kitsune.PendingOperationInput (kind, release_id, node);
}

private Json.Node wire_root (WireRequest request) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (request.body);
        return parser.get_root ().copy ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("bad wire body: %s", error.message);
        assert_not_reached ();
    }
}

private Kitsune.PendingOperation[] stored_ops (SyncFixture f) {
    return Kitsune.PendingQueueStore.load (
        f.paths.data_dir.get_child ("pending_ops.json")).snapshot.get_operations ();
}

private abstract class EngineCase : Object {
    public bool done = false;
    public abstract async void run () throws GLib.Error;
    public void execute () {
        run.begin ((source, result) => {
            try {
                run.end (result);
            } catch (GLib.Error error) {
                GLib.Test.fail_printf ("Unexpected test error: %s", error.message);
            }
            done = true;
        });
        var context = GLib.MainContext.default ();
        while (!done) {
            context.iteration (true);
        }
    }
}

// Two memberships plus 120 timecodes drain as 2 single POSTs and exactly
// 3 timecode POSTs of sizes 50/50/20, with one queue snapshot save per
// successful HTTP response (5 total), not one per operation.
private class DrainBatchesCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        Kitsune.PendingOperationInput[] inputs = {
            membership_input ("add_favorite", 1),
            membership_input ("add_collection", 2, "WATCHING")
        };
        for (int i = 0; i < 120; i++) {
            inputs += tc_input ("ep%03d".printf (i), 10.125 + i, false);
        }
        f.queue.enqueue_many (inputs, 7);
        int queue_before = f.ops.writes_for ("pending_ops.json");
        int positions_before = f.ops.writes_for ("watch_positions.json");

        assert (yield f.engine.drain_ready ());

        // login + profile precede the five drain requests.
        assert (f.server.requests.length == 7);
        assert (f.server.requests[2].method == "POST" &&
            f.server.requests[2].path == "/accounts/users/me/favorites");
        assert (f.server.requests[2].body.contains ("\"release_id\":1"));
        assert (f.server.requests[3].method == "POST" &&
            f.server.requests[3].path == "/accounts/users/me/collections");
        assert (f.server.requests[3].body.contains ("\"type_of_collection\":\"WATCHING\""));
        int[] expected_sizes = {50, 50, 20};
        for (int batch = 0; batch < 3; batch++) {
            var request = f.server.requests[4 + batch];
            assert (request.method == "POST" && request.path == "/accounts/users/me/views/timecodes");
            var root = wire_root (request);
            var array = root.get_array ();
            assert (array.get_length () == expected_sizes[batch]);
            for (uint i = 0; i < array.get_length (); i++) {
                var item = array.get_object_element (i);
                assert (item.has_member ("release_episode_id"));
                assert (!item.has_member ("episode_id"));
                int ordinal = batch * 50 + (int) i;
                assert (item.get_string_member ("release_episode_id") == "ep%03d".printf (ordinal));
                assert (item.get_double_member ("time") == 10.125 + ordinal);
                assert (!item.get_boolean_member ("is_watched"));
            }
        }
        // One mark_success per single op (2) + one mark_success_many per batch (3).
        assert (f.ops.writes_for ("pending_ops.json") - queue_before == 5);
        // No local entries were pushed, so the watermark must not be written.
        assert (f.ops.writes_for ("watch_positions.json") - positions_before == 0);
        assert (f.queue.size == 0);
        assert (f.engine.queue_size == 0);
        assert (!f.engine.queue_has_errors);
        assert (f.engine.last_sync == 1000.0);
        assert (f.started_count == 1 && f.complete_count == 1 && f.last_complete_success);
        assert (f.error_count == 0);
        f.cleanup ();
    }
}

// A push sends a subset of a large library. Only those UUIDs may affect
// the watermark, including when another local entry is much newer.
private class BatchTimestampCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        int size = 2000;
        var keys = new string[size];
        var entries = new Kitsune.WatchPositionEntry[size];
        for (int i = 0; i < size; i++) {
            keys[i] = "42_%d".printf (i);
            entries[i] = new Kitsune.WatchPositionEntry (42.0, "ep%d".printf (i), i + 1);
        }
        var file = f.paths.data_dir.get_child ("watch_positions.json");
        var store = new Kitsune.WatchPositionsStore (file);
        store.save (new Kitsune.WatchPositionsSnapshot (keys, entries));
        var before = f.library.positions.load ().snapshot;
        f.queue.enqueue_many ({tc_input ("ep5", 42, false), tc_input ("absent", 42, false),
                               tc_input ("ep2", 42, false)}, 7);
        assert (yield f.engine.drain_ready ());
        var after = f.library.positions.snapshot ();
        assert (before.last_push_at == 0 && after.last_push_at == 6);
        assert (after.size == size && after.get_entry (keys[size - 1]).updated_at == size);
        assert (Kitsune.WatchPositionsStore.load (file).snapshot.last_push_at == 6);
        // Ownership can change after the background encoder has started.
        int checks = 0;
        yield f.library.positions.advance_batch_watermark (17, () => ++checks == 1);
        assert (checks > 1 && Kitsune.WatchPositionsStore.load (file).snapshot.last_push_at == 6);
        // An external writer can also replace the file while staging.
        checks = 0;
        bool rejected = false;
        try {
            yield f.library.positions.advance_batch_watermark (18, () => {
                if (++checks == 2) {
                    try {
                        store.save (new Kitsune.WatchPositionsSnapshot (keys, entries, 25));
                    } catch (Error error) {
                        assert_not_reached ();
                    }
                }
                return true;
            });
        } catch (IOError.WRONG_ETAG error) {
            rejected = true;
        }
        assert (rejected && Kitsune.WatchPositionsStore.load (file).snapshot.last_push_at == 25);
        f.cleanup ();
    }
}

// Wire mapping: partial time equals the stored writer-callback value (no
// local rounding), watched and unmark both send time 0.
private class WireMappingCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        Kitsune.PendingOperationInput[] inputs = {
            tc_input ("partial", 120.456, false),
            tc_input ("watched", -1.0, true),
            tc_input ("unmark", 0.0, false)
        };
        f.queue.enqueue_many (inputs, 7);
        assert (yield f.engine.drain_ready ());
        assert (f.server.requests.length == 3); // login + profile + one batch
        var root = wire_root (f.server.requests[2]);
        var array = root.get_array ();
        assert (array.get_length () == 3);
        assert (array.get_object_element (0).get_string_member ("release_episode_id") == "partial");
        assert (array.get_object_element (0).get_double_member ("time") == 120.456);
        assert (!array.get_object_element (0).get_boolean_member ("is_watched"));
        assert (array.get_object_element (1).get_double_member ("time") == 0.0);
        assert (array.get_object_element (1).get_boolean_member ("is_watched"));
        assert (array.get_object_element (2).get_double_member ("time") == 0.0);
        assert (!array.get_object_element (2).get_boolean_member ("is_watched"));
        f.cleanup ();
    }
}

// A failed batch gets one shared mark_failure_many save per response and one
// shared backoff; retry-now preserves the attempt count.
private class FailureBackoffCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.server.timecode_statuses = {500, 500};
        Kitsune.PendingOperationInput[] inputs = {};
        for (int i = 0; i < 60; i++) {
            inputs += tc_input ("ep%02d".printf (i), 20.0 + i, false);
        }
        f.queue.enqueue_many (inputs, 7);
        int queue_before = f.ops.writes_for ("pending_ops.json");

        assert (!yield f.engine.drain_ready ());
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 2);
        // One mark_failure_many per failed response, not 60 saves.
        assert (f.ops.writes_for ("pending_ops.json") - queue_before == 2);
        var ready = f.queue.peek_ready (double.MAX);
        assert (ready.length == 60);
        foreach (var operation in ready) {
            assert (operation.attempt_count == 1);
            assert (operation.next_retry_at == 1010.0);
            assert (operation.last_error == "HTTP 500");
        }
        assert (f.engine.queue_has_errors);
        assert (f.engine.last_queue_error == "HTTP 500");
        assert (f.error_count == 60);
        assert (f.complete_count == 1 && !f.last_complete_success);
        assert (f.engine.last_sync == 0.0);

        // Backoff not elapsed: another drain attempt produces zero HTTP.
        int requests_before = f.server.requests.length;
        assert (!yield f.engine.drain_ready ());
        assert (f.server.requests.length == requests_before);

        // Single-op failure uses one mark_failure save.
        f.server.mutation_status = 500;
        f.queue.enqueue ("add_favorite", 9, 7, empty_node ());
        queue_before = f.ops.writes_for ("pending_ops.json");
        assert (!yield f.engine.drain_ready ());
        assert (f.ops.writes_for ("pending_ops.json") - queue_before == 1);

        // Elapsed backoff retries the batch; attempt counts grow, never reset.
        f.server.mutation_status = 204;
        f.clock.time = 1010.0;
        assert (yield f.engine.drain_ready ());
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

// Non-authorization 4xx quarantines permanently; force_drain (Retry now)
// resets the schedule but preserves attempt counts.
private class QuarantineCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.server.mutation_status = 400;
        f.queue.enqueue ("add_favorite", 9, 7, empty_node ());
        f.server.timecode_statuses = {400};
        f.queue.enqueue_many ({tc_input ("a", 1.0, false), tc_input ("b", 2.0, false)}, 7);
        int queue_before = f.ops.writes_for ("pending_ops.json");
        assert (!yield f.engine.drain_ready ());
        // One quarantine save for the single op + one permanent batch save.
        assert (f.ops.writes_for ("pending_ops.json") - queue_before == 2);
        assert (f.queue.peek_ready (double.MAX).length == 0);
        var all = Kitsune.PendingQueueStore.load (
            f.paths.data_dir.get_child ("pending_ops.json")).snapshot.get_operations ();
        assert (all.length == 3);
        foreach (var operation in all) {
            assert (operation.next_retry_at == double.MAX);
            assert (operation.attempt_count == 1);
        }

        // Retry now with the server still rejecting: attempt counts advance
        // from 1 to 2, proving force_drain preserved them.
        f.engine.force_drain ();
        // force_drain dispatches the single membership before the timecode
        // batch, so operations[0] can reach attempt 2 before the batch failure
        // snapshot lands. Wait until EVERY stored operation reached 2 (i.e. the
        // batch completion is persisted) before asserting, to avoid the race.
        yield wait_until (() => {
            var stored = Kitsune.PendingQueueStore.load (
                f.paths.data_dir.get_child ("pending_ops.json")).snapshot.get_operations ();
            if (stored.length != 3) {
                return false;
            }
            foreach (var operation in stored) {
                if (operation.attempt_count != 2) {
                    return false;
                }
            }
            return true;
        });
        all = Kitsune.PendingQueueStore.load (
            f.paths.data_dir.get_child ("pending_ops.json")).snapshot.get_operations ();
        foreach (var operation in all) {
            assert (operation.attempt_count == 2);
        }

        f.server.mutation_status = 204;
        f.engine.force_drain ();
        yield wait_until (() => f.queue.size == 0);
        f.cleanup ();
    }
}

// 401 marks failure (not permanent) and the expired session pauses dispatch
// until a same-user restore.
private class AuthPauseCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.server.mutation_status = 401;
        f.queue.enqueue ("add_favorite", 9, 7, empty_node ());
        f.queue.enqueue_many ({tc_input ("a", 1.0, false), tc_input ("b", 2.0, false)}, 7);
        assert (!yield f.engine.drain_ready ());
        yield wait_until (() => f.session.is_expired);
        assert (!f.engine.can_dispatch);
        // Only the first op was dispatched; the pause stopped the rest.
        assert (f.server.requests.length == 3); // login + profile + one mutation
        var stored = Kitsune.PendingQueueStore.load (
            f.paths.data_dir.get_child ("pending_ops.json")).snapshot.get_operations ();
        assert (stored.length == 3);
        assert (stored[0].attempt_count == 1 && stored[0].next_retry_at == 1010.0);

        f.clock.time = 2000.0;
        assert (!yield f.engine.drain_ready ());
        assert (f.server.requests.length == 3);

        // Same-user restore resumes dispatch of the frozen ops.
        f.server.mutation_status = 204;
        yield f.login ();
        assert (!f.session.is_expired);
        assert (f.engine.can_dispatch);
        assert (yield f.engine.drain_ready ());
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

// The watermark uses updated_at captured before the HTTP await: a local edit
// during flight must not advance it for a value that was never sent.
private class WatermarkCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        assert (f.library.save_position (42, 1.0, 120.456, "e1"));
        assert (f.queue.size == 1);
        // Local storage keeps Python-compatible rounding; the wire does not.
        assert (f.library.positions.get_position (42, 1.0) == 120.5);

        f.server.hold_timecodes = true;
        bool drain_done = false;
        bool drain_result = false;
        f.engine.drain_ready.begin ((source, result) => {
            drain_result = f.engine.drain_ready.end (result);
            drain_done = true;
        });
        yield wait_until (() => f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);

        // Newer local edit while the first value is in flight.
        f.clock.time = 2000.0;
        assert (f.library.save_position (42, 1.0, 150.0, "e1"));
        assert (f.queue.size == 2);

        // Release only the first POST; the second stays held so the drain
        // pauses after op1, letting us observe the watermark op1 advanced.
        f.server.release_delayed ();
        yield wait_until (() => f.queue.size == 1);
        var snapshot = f.library.positions.snapshot ();
        // op1 sent 120.456 captured at ts 1000; the newer local edit (ts 2000)
        // must NOT advance the watermark for a value that was never sent.
        assert (snapshot != null && snapshot.last_push_at == 1000.0);
        var root = wire_root (f.server.requests[2]);
        var array = root.get_array ();
        assert (array.get_object_element (0).get_double_member ("time") == 120.456);

        // The newer value is still queued; releasing it pushes 150 at ts 2000.
        // queue.size drops to 1 before the second POST reaches the fixture
        // handler; releasing earlier would no-op and the held POST would hit
        // the transport's 10s timeout, failing the drain.
        yield wait_until (() => f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 2);
        f.server.release_delayed ();
        yield wait_until (() => drain_done);
        assert (drain_result);
        assert (f.queue.size == 0);
        snapshot = f.library.positions.snapshot ();
        assert (snapshot != null && snapshot.last_push_at == 2000.0);
        assert (f.server.requests[3].method == "GET" && f.server.requests[3].path == PROGRESS_ENDPOINT);
        assert (f.server.requests[4].method == "POST" && f.server.requests[4].path == PROGRESS_ENDPOINT);
        root = wire_root (f.server.requests[4]);
        array = root.get_array ();
        assert (array.get_object_element (0).get_double_member ("time") == 150.0);
        f.cleanup ();
    }
}

// Unknown op kinds stay in the queue untouched and stop the drain.
private class UnknownKindCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        StoreTest.write_file (f.paths.data_dir.get_child ("pending_ops.json"),
            "{\"version\":1,\"ops\":[{\"id\":\"future\",\"op\":\"future_operation\",\"release_id\":9,\"user_id\":7,\"payload\":{},\"created_at\":1.0,\"attempt_count\":0,\"next_retry_at\":0.0,\"last_error\":null}]}");
        var rebuilt = new Kitsune.PendingQueue (
            f.paths.data_dir.get_child ("pending_ops.json"), f.clock, new Kitsune.AtomicFileWriter (f.ops));
        var engine = new Kitsune.SyncEngine (f.client, f.library, rebuilt, f.clock);
        engine.set_session (f.session);
        rebuilt.enqueue ("add_favorite", 9, 7, empty_node ());
        assert (yield engine.drain_ready ());
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 1);
        assert (rebuilt.size == 1);
        assert (rebuilt.peek_ready (double.MAX)[0].operation == "future_operation");
        assert (!rebuilt.has_dispatchable ({"add_favorite", "remove_favorite",
            "add_collection", "remove_collection", "save_timecode"}));
        engine.close ();
        f.cleanup ();
    }
}

// Logged out: writer calls and library mutations stay local, return true,
// never enqueue and never touch HTTP.
private class LoggedOutLocalCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        assert (!f.engine.can_dispatch);
        assert (f.engine.favorite_added (42));
        assert (f.engine.timecode_saved (42, "e1", 100.0, false));
        assert (f.queue.size == 0);
        assert (f.library.toggle_favorite (42));
        assert (f.library.is_favorited (42));
        assert (f.library.save_position (42, 1.0, 100.0, "e1"));
        assert (f.library.positions.get_position (42, 1.0) == 100.0);
        assert (f.queue.size == 0);
        assert (f.server.requests.length == 0);
        assert (!yield f.engine.drain_ready ());
        assert (f.server.requests.length == 0);
        f.cleanup ();
    }
}

// Expired: durable enqueue with the current UID, local mutation succeeds,
// can_dispatch stays false and no HTTP happens until same-user restore.
private class ExpiredEnqueueCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.server.mutation_status = 401;
        f.queue.enqueue ("add_favorite", 9, 7, empty_node ());
        assert (!yield f.engine.drain_ready ());
        yield wait_until (() => f.session.is_expired);
        int requests_before = f.server.requests.length;

        assert (f.library.toggle_favorite (42));
        assert (f.library.is_favorited (42));
        assert (f.library.save_position (42, 1.0, 100.0, "e1"));
        assert (f.queue.size == 3);
        foreach (var operation in f.queue.peek_ready (double.MAX)) {
            assert (operation.user_id == 7);
        }
        assert (!f.engine.can_dispatch);
        assert (!yield f.engine.drain_ready ());
        f.clock.time = 3000.0;
        assert (!yield f.engine.drain_ready ());
        assert (f.server.requests.length == requests_before);

        f.server.mutation_status = 204;
        yield f.login ();
        assert (f.engine.can_dispatch);
        assert (yield f.engine.drain_ready ());
        assert (f.queue.size == 0);
        assert (f.server.requests.length > requests_before);
        f.cleanup ();
    }
}

// Closing rejects authenticated writes; logging out rejects in-flight
// writes, then purely logged-out local behavior remains true.
private class ClosingRejectsCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.engine.close ();
        assert (!f.engine.favorite_added (42));
        assert (!f.engine.timecode_saved (42, "e1", 100.0, false));
        assert (!f.library.toggle_favorite (42));
        assert (!f.library.is_favorited (42));
        assert (f.queue.size == 0);
        f.cleanup ();

        var g = new SyncFixture ();
        yield g.login ();
        bool mid_logout = true;
        g.session.pre_logout.connect (() => {
            mid_logout = g.engine.favorite_added (42);
        });
        yield g.session.logout ();
        assert (!mid_logout);
        assert (!g.session.is_logged_in);
        assert (g.queue.size == 0);
        // Logged out after teardown: local mutations stay true, no enqueue.
        assert (g.engine.favorite_added (42));
        assert (g.library.toggle_favorite (42));
        assert (g.library.is_favorited (42));
        assert (g.queue.size == 0);
        g.cleanup ();
    }
}

// Enqueue or queue storage-gate failure returns false and blocks the local
// mutation entirely.
private class EnqueueFailureCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.ops.fail_queue = true;
        assert (!f.engine.favorite_added (42));
        assert (!f.library.toggle_favorite (42));
        assert (!f.library.is_favorited (42));
        assert (!f.library.save_position (42, 1.0, 100.0, "e1"));
        assert (f.library.positions.get_position (42, 1.0) == 0.0);
        assert (f.queue.size == 0);
        f.ops.fail_queue = false;
        f.cleanup ();

        // Blocked queue store (unknown version) is a storage gate failure.
        var g = new SyncFixture ();
        StoreTest.write_file (g.paths.data_dir.get_child ("pending_ops.json"),
            "{\"version\":999,\"ops\":[]}\n");
        var blocked = new Kitsune.PendingQueue (
            g.paths.data_dir.get_child ("pending_ops.json"), g.clock, new Kitsune.AtomicFileWriter (g.ops));
        assert (blocked.sync_blocked);
        var engine = new Kitsune.SyncEngine (g.client, g.library, blocked, g.clock);
        g.library.writer = engine;
        engine.set_session (g.session);
        yield g.login ();
        assert (!engine.favorite_added (42));
        assert (!g.library.toggle_favorite (42));
        assert (!g.library.is_favorited (42));
        engine.close ();
        g.cleanup ();
    }
}

// Logout, account switch, or close while a batch is in flight must prevent
// the late completion from rewriting state owned by the old generation.
private class LateCompletionCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        assert (f.library.save_position (42, 1.0, 100.0, "e1"));
        f.server.hold_timecodes = true;
        bool drain_done = false;
        f.engine.drain_ready.begin ((source, result) => {
            f.engine.drain_ready.end (result);
            drain_done = true;
        });
        yield wait_until (() => f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);
        yield f.session.logout ();
        assert (f.queue.size == 0);
        int queue_writes_at_logout = f.ops.writes_for ("pending_ops.json");
        f.server.release_delayed ();
        yield wait_until (() => drain_done);
        // No late mark_success/mark_failure rewrote the cleared queue.
        assert (f.ops.writes_for ("pending_ops.json") == queue_writes_at_logout);
        assert (Kitsune.PendingQueueStore.load (
            f.paths.data_dir.get_child ("pending_ops.json")).snapshot.size == 0);
        f.cleanup ();

        var switched = new SyncFixture ();
        yield switched.login ();
        switched.queue.enqueue_many ({tc_input ("old-user", 100.0, false)}, 7);
        switched.server.hold_timecodes = true;
        drain_done = false;
        switched.engine.drain_ready.begin ((source, result) => {
            switched.engine.drain_ready.end (result);
            drain_done = true;
        });
        yield wait_until (() => switched.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);
        assert (switched.engine.clear_account (7));
        switched.engine.set_user_id (8);
        int queue_writes_at_switch = switched.ops.writes_for ("pending_ops.json");
        switched.server.release_delayed ();
        yield wait_until (() => drain_done);
        assert (switched.ops.writes_for ("pending_ops.json") == queue_writes_at_switch);
        assert (switched.queue.size == 0);
        switched.cleanup ();

        var closed = new SyncFixture ();
        yield closed.login ();
        closed.queue.enqueue_many ({tc_input ("closed", 100.0, false)}, 7);
        closed.server.hold_timecodes = true;
        drain_done = false;
        closed.engine.drain_ready.begin ((source, result) => {
            closed.engine.drain_ready.end (result);
            drain_done = true;
        });
        yield wait_until (() => closed.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);
        int before_complete = closed.complete_count;
        closed.engine.close ();
        assert (!closed.engine.can_dispatch);
        assert (!yield closed.engine.drain_ready ());
        assert (closed.complete_count == before_complete);
        int queue_writes_at_close = closed.ops.writes_for ("pending_ops.json");
        closed.server.release_delayed ();
        yield wait_until (() => drain_done);
        assert (closed.ops.writes_for ("pending_ops.json") == queue_writes_at_close);
        closed.cleanup ();
    }
}

// AccountDataWiper: pause/resume gate dispatch; wipe clears synced state but
// preserves custom tags; clear_account drops queue ownership; the reindex
// flag is invalidated.
private class WiperCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        assert (f.library.toggle_favorite (42));
        assert (f.library.set_membership ("watching", 42, true));
        var custom = f.library.create_tag ("Mine", "emoji", "x");
        assert (custom != null);
        assert (f.library.set_membership (custom.id, 42, true));
        assert (f.library.save_position (42, 1.0, 100.0, "e1"));
        var flag = f.paths.data_dir.get_child ("reindexed_user_id");
        StoreTest.write_file (flag, "7");
        assert (f.queue.size > 0);

        f.engine.pause ();
        assert (!f.engine.can_dispatch);
        int requests_before = f.server.requests.length;
        assert (!yield f.engine.drain_ready ());
        assert (f.server.requests.length == requests_before);
        f.engine.resume ();
        assert (f.engine.can_dispatch);

        assert (f.engine.clear_account (7));
        assert (f.queue.size == 0);
        var tags = f.library.tags_snapshot ();
        assert (tags != null);
        assert (!tags.is_favorited (42));
        assert (tags.release_ids_for_tag ("watching").length == 0);
        assert (tags.release_ids_for_tag (custom.id).length == 1);
        assert (f.library.positions.snapshot ().size == 0);
        assert (!flag.query_exists ());

        StoreTest.write_file (flag, "7");
        assert (f.engine.invalidate_reindex ());
        assert (!flag.query_exists ());
        assert (f.engine.invalidate_reindex ());

        assert (f.library.set_membership ("watching", 50, true));
        assert (f.engine.wipe_local_synced ());
        assert (f.library.tags_snapshot ().release_ids_for_tag ("watching").length == 0);
        f.cleanup ();
    }
}

// Bulk writer methods map to exactly one enqueue_many snapshot save each and
// preserve array order; logged out they stay local, failures return false.
private class BulkWriterCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        int queue_before = f.ops.writes_for ("pending_ops.json");
        Kitsune.TimecodeMutation[] timecodes = {
            new Kitsune.TimecodeMutation (42, "e1", 10.5, false),
            new Kitsune.TimecodeMutation (42, "e2", -1.0, true)
        };
        assert (f.engine.timecodes_saved (timecodes));
        assert (f.queue.size == 2);
        assert (f.ops.writes_for ("pending_ops.json") - queue_before == 1);

        queue_before = f.ops.writes_for ("pending_ops.json");
        Kitsune.MembershipMutation[] memberships = {
            new Kitsune.MembershipMutation ("remove_collection", 5, "WATCHING"),
            new Kitsune.MembershipMutation ("add_favorite", 5)
        };
        assert (f.engine.memberships_changed (memberships));
        assert (f.ops.writes_for ("pending_ops.json") - queue_before == 1);
        var ready = f.queue.peek_ready (1000.0);
        assert (ready.length == 4);
        assert (ready[2].operation == "remove_collection");
        assert (ready[3].operation == "add_favorite");

        f.ops.fail_queue = true;
        assert (!f.engine.timecodes_saved (timecodes));
        assert (!f.engine.memberships_changed (memberships));
        f.ops.fail_queue = false;
        f.cleanup ();

        var g = new SyncFixture ();
        assert (g.engine.timecodes_saved (timecodes));
        assert (g.engine.memberships_changed (memberships));
        assert (g.queue.size == 0);
        g.cleanup ();
    }
}

// The 10-second retry timer re-dispatches a backed-off op without any
// explicit drain call, exactly once (idempotent timer).
private class RetryTimerCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.server.mutation_status = 500;
        f.queue.enqueue ("add_favorite", 9, 7, empty_node ());
        assert (!yield f.engine.drain_ready ());
        assert (f.queue.peek_ready (double.MAX)[0].next_retry_at == 1010.0);
        f.server.mutation_status = 204;
        f.clock.time = 1010.0;
        // Real-time wait for the 10s tick; no force_drain/drain_ready here.
        int64 deadline = GLib.get_monotonic_time () + 15 * GLib.TimeSpan.SECOND;
        while (f.queue.size > 0 && GLib.get_monotonic_time () < deadline) {
            GLib.MainContext.default ().iteration (true);
        }
        assert (f.queue.size == 0);
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 2);
        f.cleanup ();
    }
}

// MERGE imports server IDs locally and enqueues local-only additions as
// durable intent; no fire-and-forget ADD/DELETE during planning; a recreated
// engine + queue replays exactly the expected POSTs.
private class MergeStrategyCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        // Logged-out local setup: no queue noise.
        assert (f.library.toggle_favorite (12));
        assert (f.library.set_membership ("watching", 13, true));
        yield f.login ();
        f.mark_reindexed ();
        f.server.favorites_json = "[10,20]";
        // Both wire shapes: list-of-lists and list-of-objects.
        f.server.collections_json =
            "[[21,\"WATCHING\"],{\"release_id\":22,\"type_of_collection\":\"WATCHED\"}]";
        f.engine.pause ();
        assert (yield f.engine.initial_sync ());
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 0);
        assert (f.server.count_path ("DELETE", "/accounts/users/me/favorites") == 0);
        assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 0);
        assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 0);
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 0);
        assert (f.library.is_favorited (10) && f.library.is_favorited (12) && f.library.is_favorited (20));
        var watching = f.library.tags_snapshot ().release_ids_for_tag ("watching");
        assert (watching.length == 2 && 13 in watching && 21 in watching);
        var watched = f.library.tags_snapshot ().release_ids_for_tag ("watched");
        assert (watched.length == 1 && watched[0] == 22);
        var ops = stored_ops (f);
        assert (ops.length == 2);
        assert (ops[0].operation == "add_favorite" && ops[0].release_id == 12 && ops[0].user_id == 7);
        assert (ops[1].operation == "add_collection" && ops[1].release_id == 13);
        assert (f.engine.last_sync == 1000.0);
        assert (f.last_complete_success);

        f.recreate_engine ();
        assert (yield f.engine.drain_ready ());
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 1);
        assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 1);
        bool saw_fav = false;
        bool saw_coll = false;
        foreach (var request in f.server.requests) {
            if (request.method == "POST" && request.path == "/accounts/users/me/favorites") {
                assert (request.body.contains ("\"release_id\":12"));
                saw_fav = true;
            }
            if (request.method == "POST" && request.path == "/accounts/users/me/collections") {
                assert (request.body.contains ("\"release_id\":13"));
                assert (request.body.contains ("\"type_of_collection\":\"WATCHING\""));
                saw_coll = true;
            }
        }
        assert (saw_fav && saw_coll);
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

// PREFER_LOCAL enqueues server-only removals plus local-only additions; the
// local state itself is untouched until the durable queue replays.
private class PreferLocalCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        assert (f.library.toggle_favorite (12));
        assert (f.library.set_membership ("watching", 13, true));
        yield f.login ();
        f.mark_reindexed ();
        f.server.favorites_json = "[10,20]";
        f.server.collections_json = "[[21,\"WATCHING\"]]";
        f.engine.pause ();
        assert (yield f.engine.initial_sync (Kitsune.MergeStrategy.PREFER_LOCAL));
        assert (!f.library.is_favorited (10) && !f.library.is_favorited (20));
        assert (f.library.is_favorited (12));
        var watching = f.library.tags_snapshot ().release_ids_for_tag ("watching");
        assert (watching.length == 1 && watching[0] == 13);
        var ops = stored_ops (f);
        assert (ops.length == 5);
        assert (ops[0].operation == "add_favorite" && ops[0].release_id == 12);
        assert (ops[1].operation == "remove_favorite" && ops[1].release_id == 10);
        assert (ops[2].operation == "remove_favorite" && ops[2].release_id == 20);
        assert (ops[3].operation == "add_collection" && ops[3].release_id == 13);
        assert (ops[4].operation == "remove_collection" && ops[4].release_id == 21);
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 0);
        assert (f.server.count_path ("DELETE", "/accounts/users/me/favorites") == 0);

        f.recreate_engine ();
        assert (yield f.engine.drain_ready ());
        // login + profile + four pull GETs precede the five replayed
        // mutations. Recheck the collection immediately before DELETE.
        assert (f.server.requests.length == 12);
        assert (f.server.requests[6].method == "POST" &&
            f.server.requests[6].path == "/accounts/users/me/favorites" &&
            f.server.requests[6].body.contains ("\"release_id\":12"));
        assert (f.server.requests[7].method == "DELETE" &&
            f.server.requests[7].path == "/accounts/users/me/favorites" &&
            f.server.requests[7].body.contains ("\"release_id\":10"));
        assert (f.server.requests[8].method == "DELETE" &&
            f.server.requests[8].path == "/accounts/users/me/favorites" &&
            f.server.requests[8].body.contains ("\"release_id\":20"));
        assert (f.server.requests[9].method == "POST" &&
            f.server.requests[9].path == "/accounts/users/me/collections" &&
            f.server.requests[9].body.contains ("\"release_id\":13") &&
            f.server.requests[9].body.contains ("\"type_of_collection\":\"WATCHING\""));
        assert (f.server.requests[10].method == "GET" &&
            f.server.requests[10].path == "/accounts/users/me/collections/ids");
        assert (f.server.requests[11].method == "DELETE" &&
            f.server.requests[11].path == "/accounts/users/me/collections" &&
            f.server.requests[11].body.contains ("\"release_id\":21"));
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

// PREFER_SERVER applies writer-bypassing local state only, keeps positions,
// and never overwrites releases owned by the pre-drain queue snapshot — even
// when the drain itself empties the queue mid-sync.
private class PreferServerCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        assert (f.library.toggle_favorite (12));
        assert (f.library.set_membership ("watching", 13, true));
        assert (f.library.save_position (12, 1.0, 100.0, "e12"));
        // Seeded state already belongs to this user. No guest import.
        f.settings.set_int ("last-user-id", 7);
        yield f.login ();
        f.mark_reindexed ();
        f.queue.enqueue ("add_favorite", 12, 7, empty_node ());
        f.server.favorites_json = "[10]";
        f.server.collections_json = "[[21,\"WATCHING\"]]";
        assert (yield f.engine.pull_from_server ());
        yield wait_until (() => f.queue.size == 0);
        assert (f.library.is_favorited (10));
        assert (f.library.is_favorited (12));
        var watching = f.library.tags_snapshot ().release_ids_for_tag ("watching");
        assert (watching.length == 1 && watching[0] == 21);
        assert (f.library.positions.get_position (12, 1.0) == 100.0);
        // The only mutation HTTP was the queue replay of the pending op.
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 1);
        assert (f.server.count_path ("DELETE", "/accounts/users/me/favorites") == 0);
        assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 0);
        assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 0);
        assert (f.engine.last_sync == 1000.0);
        assert (f.last_complete_success);
        f.cleanup ();
    }
}

// An injected enqueue failure mid-planning keeps the earlier intent durable,
// stops planning (no timecode leg), and reports partial success.
private class EnqueueFailurePlanningCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        assert (f.library.toggle_favorite (12));
        assert (f.library.set_membership ("watching", 13, true));
        yield f.login ();
        f.mark_reindexed ();
        f.server.favorites_json = "[10]";
        f.server.collections_json = "[[21,\"WATCHING\"]]";
        f.engine.pause ();
        f.server.hold_get_path = "/accounts/users/me/collections/ids";
        bool done = false;
        bool result = true;
        f.engine.initial_sync.begin (Kitsune.MergeStrategy.MERGE, null, (source, async_result) => {
            result = f.engine.initial_sync.end (async_result);
            done = true;
        });
        yield wait_until (() => f.server.count_path ("GET", "/accounts/users/me/collections/ids") == 1);
        var ops = stored_ops (f);
        assert (ops.length == 1 && ops[0].operation == "add_favorite" && ops[0].release_id == 12);
        f.ops.fail_queue = true;
        f.server.release_delayed ();
        yield wait_until (() => done);
        assert (!result);
        assert (!f.last_complete_success);
        assert (f.engine.last_sync == 0.0);
        assert (f.server.count_path ("GET", "/accounts/users/me/views/timecodes") == 0);
        ops = stored_ops (f);
        assert (ops.length == 1 && ops[0].operation == "add_favorite" && ops[0].release_id == 12);
        f.ops.fail_queue = false;
        f.cleanup ();
    }
}

// A failed favorites or timecodes leg returns false, emits sync_complete(false)
// and leaves last_sync unchanged; the remaining legs still run.
private class PullLegFailureCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.get_status_overrides["/accounts/users/me/favorites/ids"] = 500;
        assert (!yield f.engine.initial_sync ());
        assert (!f.last_complete_success);
        assert (f.engine.last_sync == 0.0);
        assert (f.server.count_path ("GET", "/accounts/users/me/collections/ids") == 1);
        assert (f.server.count_path ("GET", "/accounts/users/me/views/timecodes") == 1);

        f.server.get_status_overrides.remove ("/accounts/users/me/favorites/ids");
        f.server.get_status_overrides["/accounts/users/me/views/timecodes"] = 500;
        int completes = f.complete_count;
        assert (!yield f.engine.sync_now ());
        assert (f.complete_count == completes + 1 && !f.last_complete_success);
        assert (f.engine.last_sync == 0.0);
        f.cleanup ();
    }
}

// Timecode pull: list and object forms, numeric and ISO updated_at,
// local-wins-on-tie/newer, unmapped entries, raw partials, watched 0 -> -1,
// and no echo enqueue after the watermark advances.
private class TimecodePullCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        var index = new Kitsune.EpisodeIndexSnapshot.empty ()
            .with_entry ("e1", new Kitsune.EpisodeIndexEntry (42, 1.0))
            .with_entry ("e2", new Kitsune.EpisodeIndexEntry (42, 2.0))
            .with_entry ("e4", new Kitsune.EpisodeIndexEntry (7, 1.0));
        f.library.episode_index.save (index);
        assert (f.library.save_position (42, 1.0, 50.0, "e1"));
        // Seeded state already belongs to this user. No guest import.
        f.settings.set_int ("last-user-id", 7);
        yield f.login ();
        f.mark_reindexed ();
        f.server.timecodes_json = "[" +
            "[\"e1\",999.0,false,900]," +
            "{\"release_episode_id\":\"e2\",\"time\":123.456789,\"is_watched\":false,\"updated_at\":1500}," +
            "[\"e4\",0,true,\"1970-01-01T00:33:20Z\"]," +
            "[\"ghost\",10.0,false,3000]]";
        assert (yield f.engine.pull_from_server ());
        assert (f.library.positions.get_position (42, 1.0) == 50.0);
        assert (f.library.positions.get_position (42, 2.0) == 123.456789);
        assert (f.library.positions.get_position (7, 1.0) == -1.0);
        assert (f.library.positions.get_updated_at (7, 1.0) == 2000.0);
        assert (f.library.positions.snapshot ().last_push_at == 2000.0);
        assert (f.queue.size == 0);
        assert (!yield f.engine.drain_ready ());
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 0);
        assert (f.engine.last_sync == 1000.0);
        f.cleanup ();
    }
}

// Watermark regression: applied server entries 100/250/200 advance
// last_push_at to 250 through the injected writer (one snapshot save), and a
// storage-blocked batch leaves the old watermark and reports partial.
private class PullWatermarkCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        var index = new Kitsune.EpisodeIndexSnapshot.empty ()
            .with_entry ("e1", new Kitsune.EpisodeIndexEntry (42, 1.0))
            .with_entry ("e2", new Kitsune.EpisodeIndexEntry (42, 2.0))
            .with_entry ("e3", new Kitsune.EpisodeIndexEntry (42, 3.0));
        f.library.episode_index.save (index);
        yield f.login ();
        f.mark_reindexed ();
        f.server.timecodes_json = "[" +
            "[\"e1\",10.0,false,100]," +
            "[\"e2\",20.0,false,250]," +
            "[\"e3\",30.0,false,200]]";
        int positions_before = f.ops.writes_for ("watch_positions.json");
        assert (yield f.engine.pull_from_server ());
        assert (f.library.positions.snapshot ().last_push_at == 250.0);
        assert (f.ops.writes_for ("watch_positions.json") - positions_before == 1);
        assert (f.queue.size == 0);
        assert (!yield f.engine.drain_ready ());
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 0);

        // Blocked batch: newer server timestamps must not advance the watermark.
        f.server.timecodes_json = "[[\"e1\",99.0,false,500]]";
        f.ops.fail_positions = true;
        assert (!yield f.engine.pull_from_server ());
        assert (!f.last_complete_success);
        assert (f.library.positions.snapshot ().last_push_at == 250.0);
        assert (f.library.positions.get_position (42, 1.0) == 10.0);
        f.ops.fail_positions = false;
        f.cleanup ();
    }
}

// Malformed timecode entries count as partial failure but never throw away
// the valid entries in the same payload.
private class MalformedTimecodeCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        var index = new Kitsune.EpisodeIndexSnapshot.empty ()
            .with_entry ("e1", new Kitsune.EpisodeIndexEntry (42, 1.0));
        f.library.episode_index.save (index);
        yield f.login ();
        f.mark_reindexed ();
        f.server.timecodes_json = "[" +
            "{\"time\":5}," +
            "[123,5,false]," +
            "[\"e1\",10.0,false,1500]," +
            "\"garbage\"]";
        assert (!yield f.engine.pull_from_server ());
        assert (!f.last_complete_success);
        assert (f.engine.last_sync == 0.0);
        assert (f.library.positions.get_position (42, 1.0) == 10.0);
        f.cleanup ();
    }
}

// Reindex: a fresh empty index leaves the first pull unmapped; reindex GETs
// the unique favorite/collection releases, saves raw cache (populating the
// index) and re-pulls so the second apply lands. The marker uses the data-dir
// text contract through the injected AtomicFileWriter.
private class ReindexCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.server.favorites_json = "[10]";
        f.server.collections_json = "[[10,\"WATCHING\"],[20,\"WATCHED\"]]";
        f.server.releases["10"] =
            "{\"id\":10,\"episodes\":[{\"id\":\"ep10\",\"ordinal\":1.0}]}";
        f.server.releases["20"] =
            "{\"id\":20,\"episodes\":[{\"id\":\"ep20\",\"ordinal\":1.0}]}";
        f.server.timecodes_json = "[[\"ep10\",42.5,false,1500]]";
        assert (f.engine.needs_reindex);
        assert (yield f.engine.initial_sync ());
        // First pull was unmapped; the auto-reindex fetched and re-pulled.
        assert (f.library.positions.get_position (10, 1.0) == 42.5);
        assert (f.server.count_path ("GET", "/anime/releases/10") == 1);
        assert (f.server.count_path ("GET", "/anime/releases/20") == 1);
        assert (f.server.count_path ("GET", "/accounts/users/me/views/timecodes") == 2);
        assert (!f.engine.needs_reindex);
        var flag = f.paths.data_dir.get_child ("reindexed_user_id");
        assert (StoreTest.read_file (flag) == "7");
        assert (f.library.release_cache.get (10) != null);

        // Explicit login invalidates the marker.
        yield f.login ();
        assert (f.engine.needs_reindex);
        f.cleanup ();
    }
}

// A 404 release during reindex does not loop forever: the marker is still
// written, but the overall sync result stays partial.
private class Reindex404Case : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.server.favorites_json = "[999]";
        assert (!yield f.engine.initial_sync ());
        assert (!f.last_complete_success);
        assert (f.engine.last_sync == 0.0);
        assert (f.server.count_path ("GET", "/anime/releases/999") == 1);
        assert (!f.engine.needs_reindex);
        assert (StoreTest.read_file (f.paths.data_dir.get_child ("reindexed_user_id")) == "7");
        // A second sync does not re-trigger the fetch.
        assert (yield f.engine.sync_now ());
        assert (f.server.count_path ("GET", "/anime/releases/999") == 1);
        f.cleanup ();
    }
}

// RESET_TO_SERVER wipes the queue and synced builtins but preserves custom
// tags and caches. A failed preflight must not discard unsent user data.
private class ResetToServerCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        assert (f.library.toggle_favorite (12));
        assert (f.library.set_membership ("watching", 13, true));
        var custom = f.library.create_tag ("Mine", "emoji", "x");
        assert (custom != null);
        assert (f.library.set_membership (custom.id, 12, true));
        assert (f.library.save_position (12, 1.0, 100.0, "e12"));
        var cached_raw = new Json.Parser ();
        cached_raw.load_from_data ("{\"id\":77,\"episodes\":[]}");
        f.library.release_cache.save (77, cached_raw.get_root ());
        yield f.login ();
        f.queue.enqueue ("add_favorite", 12, 7, empty_node ());
        f.server.favorites_json = "[10]";
        f.server.collections_json = "[[21,\"WATCHING\"]]";
        // Episode-less releases: the post-reset auto-reindex caches them
        // without repopulating the wiped episode index.
        f.server.releases["10"] = "{\"id\":10,\"episodes\":[]}";
        f.server.releases["21"] = "{\"id\":21,\"episodes\":[]}";
        f.engine.pause ();
        assert (yield f.engine.reset_local_data ());
        assert (f.queue.size == 0);
        assert (f.library.is_favorited (10) && !f.library.is_favorited (12));
        var watching = f.library.tags_snapshot ().release_ids_for_tag ("watching");
        assert (watching.length == 1 && watching[0] == 21);
        assert (f.library.tags_snapshot ().release_ids_for_tag (custom.id).length == 1);
        assert (f.library.positions.snapshot ().size == 0);
        assert (f.library.episode_index.snapshot_size () == 0);
        // Release cache survives the wipe.
        assert (f.library.release_cache.get (77) != null);
        // Reindex must use the exact validated reset snapshot.
        assert (f.server.count_path ("GET", "/accounts/users/me/favorites/ids") == 1);
        assert (f.last_complete_success);

        // Validation precedes destructive writes. A local write failure must
        // not discard a previously durable queue.
        var g = new SyncFixture (false);
        yield g.login ();
        g.engine.pause ();
        g.queue.enqueue ("add_favorite", 11, 7, empty_node ());
        g.ops.fail_tags = true;
        int requests_before = g.server.requests.length;
        assert (!yield g.engine.reset_local_data ());
        assert (!g.last_complete_success);
        assert (g.engine.last_sync == 0.0);
        assert (g.server.requests.length == requests_before + 4);
        assert (g.queue.size == 1);
        g.ops.fail_tags = false;
        g.cleanup ();
        f.cleanup ();
    }
}

// fetch_server_counts reports favorites plus per-collection counts keyed by
// tag id; a failed leg propagates as null instead of zeroed counts.
private class ServerCountsCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.server.favorites_json = "[1,2,3]";
        f.server.collections_json =
            "[[1,\"WATCHING\"],[2,\"WATCHING\"],[3,\"WATCHED\"],[4,\"BOGUS\"]]";
        var counts = yield f.engine.fetch_server_counts ();
        assert (counts != null);
        assert (counts.favorites == 3);
        assert (counts.collections["watching"] == 2);
        assert (counts.collections["watched"] == 1);
        assert (!counts.collections.contains ("planned"));

        f.server.get_status_overrides["/accounts/users/me/collections/ids"] = 500;
        var failed = yield f.engine.fetch_server_counts ();
        assert (failed == null);
        f.cleanup ();
    }
}

// The push watermark goes through library.positions' injected writer: an
// injected failure leaves the old watermark on disk and in memory.
private class PushWatermarkWriterCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        assert (f.library.save_position (42, 1.0, 120.456, "e1"));
        f.ops.fail_positions = true;
        assert (yield f.engine.drain_ready ());
        assert (f.queue.size == 0);
        var snapshot = f.library.positions.snapshot ();
        assert (snapshot != null && snapshot.last_push_at == 0.0);
        var on_disk = Kitsune.WatchPositionsStore.load (
            f.paths.data_dir.get_child ("watch_positions.json")).snapshot;
        assert (on_disk != null && on_disk.last_push_at == 0.0);
        f.ops.fail_positions = false;
        f.cleanup ();
    }
}

// Logout while a pull GET is in flight: the late completion must not apply
// the old account's server state into the freshly wiped store, must not
// report success, and must not run the remaining legs.
private class LogoutMidPullCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.favorites_json = "[10]";
        f.server.collections_json = "[[21,\"WATCHING\"]]";
        f.server.hold_get_path = "/accounts/users/me/favorites/ids";
        bool done = false;
        bool result = true;
        f.engine.initial_sync.begin (Kitsune.MergeStrategy.MERGE, null, (source, async_result) => {
            result = f.engine.initial_sync.end (async_result);
            done = true;
        });
        yield wait_until (() => f.server.count_path ("GET", "/accounts/users/me/favorites/ids") == 1);
        yield f.session.logout ();
        assert (!f.session.is_logged_in);
        f.server.release_delayed ();
        yield wait_until (() => done);
        assert (!result);
        assert (!f.last_complete_success);
        assert (f.engine.last_sync == 0.0);
        assert (!f.library.is_favorited (10));
        assert (f.library.tags_snapshot ().release_ids_for_tag ("watching").length == 0);
        assert (f.queue.size == 0);
        assert (f.server.count_path ("GET", "/accounts/users/me/collections/ids") == 0);
        assert (f.server.count_path ("GET", "/accounts/users/me/views/timecodes") == 0);
        assert (f.started_count == 1 && f.complete_count == 1 && !f.last_complete_success);
        f.cleanup ();
    }
}

// The pre-logout guard rejects a completion before logout advances the epoch.
private class PreLogoutMidPullCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.favorites_json = "[10]";
        f.server.collections_json = "[[21,\"WATCHING\"]]";
        f.server.hold_get_path = "/accounts/users/me/favorites/ids";
        bool done = false;
        bool result = true;
        f.engine.initial_sync.begin (Kitsune.MergeStrategy.MERGE, null, (source, async_result) => {
            result = f.engine.initial_sync.end (async_result);
            done = true;
        });
        yield wait_until (() => f.server.count_path ("GET", "/accounts/users/me/favorites/ids") == 1);
        f.session.pre_logout.emit ();
        f.server.release_delayed ();
        yield wait_until (() => done);
        assert (!result);
        assert (f.engine.last_sync == 0.0);
        assert (!f.library.is_favorited (10));
        assert (f.library.tags_snapshot ().release_ids_for_tag ("watching").length == 0);
        assert (f.server.count_path ("GET", "/accounts/users/me/collections/ids") == 0);
        assert (f.server.count_path ("GET", "/accounts/users/me/views/timecodes") == 0);
        assert (f.started_count == 1 && f.complete_count == 1 && !f.last_complete_success);
        f.cleanup ();
    }
}

// A timecode POST completing while server logout is suspended (pre_logout
// emitted, epoch not yet advanced) must be stale: no queue snapshot save,
// no watermark advance, no recreated watch_positions.json.
private class PreLogoutMidDrainCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        assert (f.library.save_position (42, 1.0, 100.0, "e1"));
        f.server.hold_timecodes = true;
        bool drain_done = false;
        f.engine.drain_ready.begin ((source, result) => {
            f.engine.drain_ready.end (result);
            drain_done = true;
        });
        yield wait_until (() => f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);
        var snapshot_before = f.library.positions.snapshot ();
        // Suspend the server logout response: SessionManager has emitted
        // pre_logout, cleared the queue and wiped local data, but the epoch
        // has not advanced. The held timecode response completes in this
        // window.
        f.server.hold_logout = true;
        bool logout_done = false;
        f.session.logout.begin (null, (source, result) => {
            f.session.logout.end (result);
            logout_done = true;
        });
        yield wait_until (() => f.queue.size == 0 &&
            f.server.count_path ("POST", "/accounts/users/auth/logout") == 1);
        // Captured AFTER the logout's own queue clear, so only the held
        // timecode completion can add writes.
        int queue_writes_before = f.ops.writes_for ("pending_ops.json");
        int positions_writes_before = f.ops.writes_for ("watch_positions.json");
        // Release only the held timecode response; the suspended logout
        // keeps the engine in the pre-logout window.
        f.server.release_delayed ();
        yield wait_until (() => drain_done);
        assert (f.ops.writes_for ("pending_ops.json") == queue_writes_before);
        assert (f.ops.writes_for ("watch_positions.json") == positions_writes_before);
        assert (Kitsune.PendingQueueStore.load (
            f.paths.data_dir.get_child ("pending_ops.json")).snapshot.size == 0);
        var snapshot_after = f.library.positions.snapshot ();
        assert (snapshot_after == null ||
            (snapshot_before != null && snapshot_after.last_push_at == snapshot_before.last_push_at));
        // Finish the suspended logout so cleanup runs normally.
        f.server.release_delayed ();
        yield wait_until (() => logout_done);
        f.cleanup ();
    }
}

// Account switch (expired re-login as a different user) while a pull GET is
// in flight: the late completion must not apply or enqueue the old account's
// data into the new account's wiped state, and must not report success.
private class SwitchMidPullCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.favorites_json = "[10]";
        f.server.collections_json = "[[21,\"WATCHING\"]]";
        f.server.hold_get_path = "/accounts/users/me/favorites/ids";
        bool done = false;
        bool result = true;
        f.engine.initial_sync.begin (Kitsune.MergeStrategy.MERGE, null, (source, async_result) => {
            result = f.engine.initial_sync.end (async_result);
            done = true;
        });
        yield wait_until (() => f.server.count_path ("GET", "/accounts/users/me/favorites/ids") == 1);
        // A drain must not race the pull. An independent API call can still
        // expire the session, followed by a switch to another account.
        f.server.mutation_status = 401;
        f.queue.enqueue ("add_favorite", 9, 7, empty_node ());
        assert (!yield f.engine.drain_ready ());
        assert (!yield f.engine.sync_now ());
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 0);
        try {
            yield f.client.add_favorites ({9});
            assert_not_reached ();
        } catch (Kitsune.ApiError.AUTHORIZATION error) {
        }
        yield wait_until (() => f.session.is_expired);
        f.server.mutation_status = 204;
        f.server.profile_json = "{\"id\":8,\"login\":\"u8\",\"nickname\":\"Eight\"}";
        yield f.login ();
        assert (f.session.user.id == 8);
        assert (f.queue.size == 0);
        f.server.release_delayed ();
        yield wait_until (() => done);
        assert (!result);
        assert (!f.last_complete_success);
        assert (f.engine.last_sync == 0.0);
        assert (!f.library.is_favorited (10));
        assert (f.library.tags_snapshot ().release_ids_for_tag ("watching").length == 0);
        assert (f.queue.size == 0);
        assert (f.server.count_path ("GET", "/accounts/users/me/collections/ids") == 0);
        assert (f.server.count_path ("GET", "/accounts/users/me/views/timecodes") == 0);
        f.cleanup ();
    }
}

// Account switch while a reindex release fetch is in flight: the late
// completion must not cache/index the old account's release, must not write
// the reindex marker for the new account, and must not report success.
private class SwitchMidReindexCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.server.favorites_json = "[10]";
        f.server.releases["10"] =
            "{\"id\":10,\"episodes\":[{\"id\":\"ep10\",\"ordinal\":1.0}]}";
        f.server.hold_get_path = "/anime/releases/10";
        bool done = false;
        bool result = true;
        f.engine.initial_sync.begin (Kitsune.MergeStrategy.MERGE, null, (source, async_result) => {
            result = f.engine.initial_sync.end (async_result);
            done = true;
        });
        yield wait_until (() => f.server.count_path ("GET", "/anime/releases/10") == 1);
        // The wiper path SessionManager uses on an account switch.
        assert (f.engine.clear_account (7));
        f.engine.set_user_id (8);
        f.server.release_delayed ();
        yield wait_until (() => done);
        assert (!result);
        assert (!f.last_complete_success);
        assert (f.engine.last_sync == 0.0);
        assert (f.library.release_cache.get (10) == null);
        assert (f.library.episode_index.snapshot_size () == 0);
        assert (f.engine.needs_reindex);
        assert (!f.library.is_favorited (10));
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

private class FlushTimecodesCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false);
        yield f.login ();
        assert (f.library.positions.save_position (42, 1.0, 240.25, "e-dirty"));
        assert (f.library.positions.save_position (42, 2.0, 100.0, null));
        f.library.positions.mark_completed (42, 3.0, "e-watched");
        f.library.positions.save_position (7, 1.0, 50.0, "other");
        f.engine.flush_timecodes (42);
        assert (f.engine.queue_size == 2);
        var op = f.queue.peek_ready (double.MAX)[0];
        assert (op.operation == "save_timecode");
        assert (op.release_id == 42);
        f.engine.flush_timecodes (42);
        assert (f.engine.queue_size == 2);
        f.engine.flush_timecodes (999);
        assert (f.engine.queue_size == 2);
        assert (yield f.engine.drain_ready ());
        assert (f.engine.queue_size == 0);
        f.cleanup ();
    }
}

private class FlushTimecodesLoggedOutCase : EngineCase {
    public override async void run () throws GLib.Error {
        var logged_out = new SyncFixture ();
        logged_out.library.save_position (42, 1.0, 240.25, "e-dirty");
        logged_out.engine.flush_timecodes ();
        assert (logged_out.engine.queue_size == 0);
        assert (logged_out.queue.peek_ready (double.MAX).length == 0);
        logged_out.cleanup ();
    }
}

private class DrainQuiescentActiveCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.server.hold_timecodes = true;
        f.library.save_position (42, 1.0, 240.25, "e-active");
        f.engine.flush_timecodes (42);
        yield wait_until (() => f.engine.is_syncing &&
            f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);
        bool done = false;
        bool success = false;
        f.engine.drain_quiescent.begin ((obj, res) => {
            success = f.engine.drain_quiescent.end (res);
            done = true;
        });
        assert (!done);
        f.server.hold_timecodes = false;
        f.server.release_delayed ();
        yield wait_until (() => done);
        assert (success);
        assert (f.engine.queue_size == 0);
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);
        f.cleanup ();
    }
}

private class DrainQuiescentScheduledCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.library.save_position (42, 1.0, 240.25, "e-scheduled");
        f.engine.flush_timecodes (42);
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 0);
        bool done = false;
        bool success = false;
        f.engine.drain_quiescent.begin ((obj, res) => {
            success = f.engine.drain_quiescent.end (res);
            done = true;
        });
        yield wait_until (() => done);
        assert (success);
        assert (f.engine.queue_size == 0);
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);
        f.cleanup ();
    }
}

private class DrainQuiescentBackoffCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.server.mutation_status = 500;
        f.queue.enqueue ("add_favorite", 9, 7, empty_node ());
        assert (!yield f.engine.drain_ready ());
        assert (f.queue.peek_ready (f.clock.now ()).length == 0);
        assert (f.queue.peek_ready (double.MAX).length == 1);
        bool quiescent = yield f.engine.drain_quiescent ();
        assert (!quiescent);
        assert (f.engine.queue_size == 1);
        f.cleanup ();
    }
}

private class OfflineMutationCase : EngineCase {
    public override async void run () throws GLib.Error {
        var f = new SyncFixture (false, 40, 20);
        assert (f.library.toggle_favorite (12));
        assert (f.library.save_position (12, 1.0, 100.0, "e12"));
        var existing_custom = f.library.create_tag ("Existing", "emoji", "x");
        assert (existing_custom != null);
        assert (f.library.set_membership (existing_custom.id, 12, true));
        // Seeded state already belongs to this user. No guest import.
        f.settings.set_int ("last-user-id", 7);
        yield f.login ();
        f.queue.enqueue_many ({
            membership_input ("add_favorite", 12),
            tc_input ("e12", 100.0, false)
        }, 7);

        f.server.hold_get_path = "/accounts/users/me/profile";
        bool timed_out = false;
        try {
            yield f.client.get_profile ();
        } catch (Kitsune.ApiError error) {
            timed_out = error.code == Kitsune.ApiError.TIMEOUT;
        }
        assert (timed_out && f.transport.offline);
        int requests_before = f.server.requests.length;
        int queue_writes_before = f.ops.writes_for ("pending_ops.json");

        assert (!f.engine.favorite_added (42));
        assert (!f.engine.collection_added (42, "WATCHING"));
        assert (!f.engine.timecode_saved (42, "e42", 20.0, false));
        assert (!f.library.toggle_favorite (42));
        assert (!f.library.is_favorited (42));
        assert (!f.library.save_position (42, 1.0, 20.0, "e42"));
        // Unmapped episodes, EOS and a delayed idle scan must pass the same
        // preflight even when there would be no network operation to enqueue.
        assert (!f.library.save_position (42, 1.0, 20.0));
        assert (!f.library.mark_completed (42, 1.0));
        assert (!f.library.mark_completed (42, 1.0, "e42"));
        var release = new Kitsune.Release () { id = 42 };
        release.episodes = { new Kitsune.Episode () { id = "e42", ordinal = 1.0 } };
        assert (!f.library.mark_all_watched (release));
        assert (!f.library.unmark_all (release));
        assert (!f.library.clear_all_positions ());
        f.settings.set_boolean ("auto-collections-idle-scan", true);
        assert (f.library.run_idle_scan (86400.0 * 200).length == 0);
        assert (f.library.scan_store.get_last_scan_time () == 0.0);
        f.engine.force_drain ();
        f.engine.flush_timecodes ();
        assert (f.library.positions.get_position (42, 1.0) == 0.0);
        assert (f.queue.size == 2);
        assert (!yield f.engine.drain_ready ());
        assert (f.queue.size == 2);
        assert (f.server.requests.length == requests_before);
        assert (f.ops.writes_for ("pending_ops.json") == queue_writes_before);

        assert (!yield f.engine.reset_local_data ());
        assert (f.queue.size == 2);
        assert (f.library.is_favorited (12));
        assert (f.library.positions.get_position (12, 1.0) == 100.0);
        assert (f.library.tags_snapshot ().release_ids_for_tag (existing_custom.id).length == 1);
        assert (f.server.requests.length == requests_before);

        var local_custom = f.library.create_tag ("Offline", "emoji", "o");
        assert (local_custom != null);
        assert (f.library.set_membership (local_custom.id, 42, true));
        assert (f.library.tags_snapshot ().release_ids_for_tag (local_custom.id).length == 1);
        assert (f.queue.size == 2);

        var profile = yield f.client.get_profile ();
        yield wait_until (() => !f.transport.offline);
        assert (profile.id == 7);
        assert (yield f.engine.drain_ready ());
        assert (f.queue.size == 0);
        assert (f.library.tags_snapshot ().release_ids_for_tag (local_custom.id).length == 1);
        f.cleanup ();
    }
}

public int main (string[] args) {
    Test.init (ref args);
    register_net_sync_cases ();
    register_reconciliation_cases ();
    register_recovery_cases ();
    register_membership_cases ();
    register_auto_collection_cases ();
    register_history_cases ();
    register_rating_checkpoint_cases ();
    Test.add_func ("/sync-engine/drain-batches", () => { new DrainBatchesCase ().execute (); });
    Test.add_func ("/sync-engine/wire-mapping", () => { new WireMappingCase ().execute (); });
    Test.add_func ("/sync-engine/failure-backoff", () => { new FailureBackoffCase ().execute (); });
    Test.add_func ("/sync-engine/quarantine", () => { new QuarantineCase ().execute (); });
    Test.add_func ("/sync-engine/auth-pause", () => { new AuthPauseCase ().execute (); });
    Test.add_func ("/sync-engine/batch-timestamp", () => { new BatchTimestampCase ().execute (); });
    Test.add_func ("/sync-engine/watermark", () => { new WatermarkCase ().execute (); });
    Test.add_func ("/sync-engine/unknown-kind", () => { new UnknownKindCase ().execute (); });
    Test.add_func ("/sync-engine/logged-out-local", () => { new LoggedOutLocalCase ().execute (); });
    Test.add_func ("/sync-engine/expired-enqueue", () => { new ExpiredEnqueueCase ().execute (); });
    Test.add_func ("/sync-engine/closing-rejects", () => { new ClosingRejectsCase ().execute (); });
    Test.add_func ("/sync-engine/enqueue-failure", () => { new EnqueueFailureCase ().execute (); });
    Test.add_func ("/sync-engine/late-completion", () => { new LateCompletionCase ().execute (); });
    Test.add_func ("/sync-engine/wiper", () => { new WiperCase ().execute (); });
    Test.add_func ("/sync-engine/bulk-writer", () => { new BulkWriterCase ().execute (); });
    Test.add_func ("/sync-engine/retry-timer", () => { new RetryTimerCase ().execute (); });
    Test.add_func ("/sync-engine/merge-strategy", () => { new MergeStrategyCase ().execute (); });
    Test.add_func ("/sync-engine/prefer-local", () => { new PreferLocalCase ().execute (); });
    Test.add_func ("/sync-engine/prefer-server", () => { new PreferServerCase ().execute (); });
    Test.add_func ("/sync-engine/enqueue-failure-planning", () => { new EnqueueFailurePlanningCase ().execute (); });
    Test.add_func ("/sync-engine/pull-leg-failure", () => { new PullLegFailureCase ().execute (); });
    Test.add_func ("/sync-engine/timecode-pull", () => { new TimecodePullCase ().execute (); });
    Test.add_func ("/sync-engine/pull-watermark", () => { new PullWatermarkCase ().execute (); });
    Test.add_func ("/sync-engine/malformed-timecode", () => { new MalformedTimecodeCase ().execute (); });
    Test.add_func ("/sync-engine/reindex", () => { new ReindexCase ().execute (); });
    Test.add_func ("/sync-engine/reindex-404", () => { new Reindex404Case ().execute (); });
    Test.add_func ("/sync-engine/reset-to-server", () => { new ResetToServerCase ().execute (); });
    Test.add_func ("/sync-engine/server-counts", () => { new ServerCountsCase ().execute (); });
    Test.add_func ("/sync-engine/push-watermark-writer", () => { new PushWatermarkWriterCase ().execute (); });
    Test.add_func ("/sync-engine/logout-mid-pull", () => { new LogoutMidPullCase ().execute (); });
    Test.add_func ("/sync-engine/pre-logout-mid-pull", () => { new PreLogoutMidPullCase ().execute (); });
    Test.add_func ("/sync-engine/pre-logout-mid-drain", () => { new PreLogoutMidDrainCase ().execute (); });
    Test.add_func ("/sync-engine/switch-mid-pull", () => { new SwitchMidPullCase ().execute (); });
    Test.add_func ("/sync-engine/switch-mid-reindex", () => { new SwitchMidReindexCase ().execute (); });
    Test.add_func ("/sync-engine/flush-timecodes", () => { new FlushTimecodesCase ().execute (); });
    Test.add_func ("/sync-engine/flush-timecodes-logged-out", () => { new FlushTimecodesLoggedOutCase ().execute (); });
    Test.add_func ("/sync-engine/drain-quiescent-active", () => { new DrainQuiescentActiveCase ().execute (); });
    Test.add_func ("/sync-engine/drain-quiescent-scheduled", () => { new DrainQuiescentScheduledCase ().execute (); });
    Test.add_func ("/sync-engine/drain-quiescent-backoff", () => { new DrainQuiescentBackoffCase ().execute (); });
    Test.add_func ("/sync-engine/offline-mutations", () => { new OfflineMutationCase ().execute (); });
    return Test.run ();
}
