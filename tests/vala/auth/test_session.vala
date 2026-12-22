// SPDX-License-Identifier: GPL-3.0-or-later

// GMemorySettingsBackend is not bound in the glib-2.0 vapi; bind the public
// GIO constructor directly. The harness must pass -X -DG_SETTINGS_ENABLE_BACKEND
// for the gsettingsbackend.h declaration.
[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

private class FakeTokenStore : Object, Kitsune.TokenStore {
    public string? value = null;
    public bool fail_load = false;
    public bool fail_save = false;
    public bool fail_clear = false;
    public int load_count = 0;
    public int save_count = 0;
    public int clear_count = 0;
    public string? saved_token = null;
    public string? journal_entry = null;
    public SessionJournal? journal = null;

    public async string? load () throws Kitsune.TokenStoreError {
        load_count++;
        if (fail_load) {
            throw new Kitsune.TokenStoreError.BACKEND ("injected backend load failure");
        }
        return value;
    }

    public async void save (string token) throws Kitsune.TokenStoreError {
        if (fail_save) {
            throw new Kitsune.TokenStoreError.BACKEND ("injected backend save failure");
        }
        save_count++;
        saved_token = token;
        value = token;
    }

    public async void clear () throws Kitsune.TokenStoreError {
        if (journal != null && journal_entry != null) {
            journal.add (journal_entry);
        }
        if (fail_clear) {
            throw new Kitsune.TokenStoreError.BACKEND ("injected backend clear failure");
        }
        clear_count++;
        value = null;
    }
}

private class GatedTokenStore : Object, Kitsune.TokenStore {
    public string? value = null;
    public bool load_started = false;
    public bool release_load = false;

    public async string? load () throws Kitsune.TokenStoreError {
        load_started = true;
        while (!release_load) {
            GLib.Timeout.add (2, () => {
                load.callback ();
                return GLib.Source.REMOVE;
            });
            yield;
        }
        return value;
    }

    public async void save (string token) throws Kitsune.TokenStoreError {
        value = token;
    }

    public async void clear () throws Kitsune.TokenStoreError {
        value = null;
    }
}

// A store whose clear suspends like a real async backend (libsecret), so a
// second login can complete while a failed login's rollback clear is held.
private class GatedClearTokenStore : Object, Kitsune.TokenStore {
    public string? value = null;
    public int save_count = 0;
    public int clear_count = 0;
    public bool clear_started = false;
    public bool release_clear = false;

    public async string? load () throws Kitsune.TokenStoreError {
        return value;
    }

    public async void save (string token) throws Kitsune.TokenStoreError {
        save_count++;
        value = token;
    }

    public async void clear () throws Kitsune.TokenStoreError {
        clear_started = true;
        while (!release_clear) {
            GLib.Timeout.add (2, () => {
                clear.callback ();
                return GLib.Source.REMOVE;
            });
            yield;
        }
        clear_count++;
        value = null;
    }
}

// A store whose first save suspends like a real async backend (libsecret),
// so a logout or a second login can complete while that save is held. Later
// saves (a newer login, reconciliation writes) complete without the gate.
private class GatedSaveTokenStore : Object, Kitsune.TokenStore {
    public string? value = null;
    public int save_count = 0;
    public int clear_count = 0;
    public bool save_started = false;
    public bool release_save = false;
    public bool fail_repair = false;

    public async string? load () throws Kitsune.TokenStoreError {
        return value;
    }

    public async void save (string token) throws Kitsune.TokenStoreError {
        if (fail_repair && save_count >= 2) {
            throw new Kitsune.TokenStoreError.BACKEND ("injected keyring repair failure");
        }
        if (!save_started) {
            save_started = true;
            while (!release_save) {
                GLib.Timeout.add (2, () => {
                    save.callback ();
                    return GLib.Source.REMOVE;
                });
                yield;
            }
        }
        save_count++;
        value = token;
    }

    public async void clear () throws Kitsune.TokenStoreError {
        clear_count++;
        value = null;
    }
}

private class SessionJournal : Object {
    public string[] entries = {};

    public void add (string entry) {
        entries += entry;
    }

    public int index_of (string entry) {
        for (int i = 0; i < entries.length; i++) {
            if (entries[i] == entry) {
                return i;
            }
        }
        return -1;
    }
}

private class FakeWiper : Object, Kitsune.AccountDataWiper {
    public SessionJournal journal;
    public int uid = -1;
    public bool clear_queue_result = true;
    public bool clear_account_result = true;
    public bool wipe_result = true;
    public bool reindex_result = true;
    public int pause_count = 0;
    public int resume_count = 0;
    public int cleared_old_uid = -1;

    public FakeWiper (SessionJournal journal) {
        this.journal = journal;
    }

    public void pause () {
        pause_count++;
        journal.add ("pause");
    }

    public void resume () {
        resume_count++;
        journal.add ("resume");
    }

    public bool clear_queue_on_logout () {
        journal.add ("clear-queue");
        return clear_queue_result;
    }

    public bool clear_account (int old_user_id) {
        cleared_old_uid = old_user_id;
        journal.add ("clear-account:%d".printf (old_user_id));
        return clear_account_result;
    }

    public bool wipe_local_synced () {
        journal.add ("wipe");
        return wipe_result;
    }

    public bool invalidate_reindex () {
        journal.add ("reindex");
        return reindex_result;
    }

    public void set_user_id (int user_id) {
        uid = user_id;
        journal.add ("uid:%d".printf (user_id));
    }
}

private class SessionTestServer : Object {
    internal Soup.Server server;
    internal string base_url;
    internal SessionJournal journal;
    internal string[] requests = {};
    internal string token_response = "{\"token\":\"fixture-token\"}";
    internal string otp_response = "{\"otp\":{\"code\":\"058701\"},\"remaining_time\":120}";
    internal string profile_response = "{\"id\":7,\"login\":\"u\",\"nickname\":\"Fox\"}";
    internal uint profile_status = 200;
    internal uint logout_status = 204;
    internal uint otp_login_status = 200;
    internal bool hold_login = false;
    internal bool login_arrived = false;
    internal bool hold_profile = false;
    internal bool profile_arrived = false;
    internal bool hold_otp = false;
    internal bool otp_arrived = false;
    internal bool slow_arrived = false;
    internal string last_login_body = "";
    internal string last_otp_device = "";
    internal string last_otp_code = "";
    internal int otp_get_requests = 0;

    private Soup.ServerMessage? delayed_login;
    private Soup.ServerMessage? delayed_profile;
    private Soup.ServerMessage? delayed_otp;
    private Soup.ServerMessage? delayed_slow;

    internal SessionTestServer (SessionJournal journal) throws GLib.Error {
        this.journal = journal;
        server = new Soup.Server ("server-header", "Kitsune-Session-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        var uri = server.get_uris ().data;
        base_url = "http://127.0.0.1:%u".printf (uri.get_port ());
    }

    ~SessionTestServer () {
        release_login ("fixture-token");
        release_profile ();
        release_otp ();
        release_slow (200);
        server.disconnect ();
    }

    internal void release_login (string token) {
        if (delayed_login != null) {
            var message = delayed_login;
            delayed_login = null;
            respond_json (message, 200, "{\"token\":\"%s\"}".printf (token));
            message.unpause ();
        }
    }

    internal void release_profile () {
        if (delayed_profile != null) {
            var message = delayed_profile;
            delayed_profile = null;
            if (profile_status == 200) {
                respond_json (message, 200, profile_response);
            } else {
                message.set_status (profile_status, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
            }
            message.unpause ();
        }
    }

    internal void release_otp () {
        if (delayed_otp != null) {
            var message = delayed_otp;
            delayed_otp = null;
            respond_json (message, 200, otp_response);
            message.unpause ();
        }
    }

    internal void release_slow (uint status) {
        if (delayed_slow != null) {
            var message = delayed_slow;
            delayed_slow = null;
            message.set_status (status, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            message.unpause ();
        }
    }

    private static void respond_json (Soup.ServerMessage message, uint status, string body) {
        message.set_status (status, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
    }

    private static Json.Object? body_object (Soup.ServerMessage message) {
        var data = message.get_request_body ().flatten ().get_data ();
        if (data.length == 0) {
            return null;
        }
        var parser = new Json.Parser ();
        try {
            parser.load_from_data ((string) data, data.length);
        } catch (GLib.Error error) {
            return null;
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
            return null;
        }
        return root.get_object ();
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        var method = message.get_method ();
        requests += "%s %s".printf (method, path);

        if (path == "/accounts/users/auth/login") {
            last_login_body = (string) message.get_request_body ().flatten ().get_data ();
            if (hold_login) {
                login_arrived = true;
                delayed_login = message;
                message.pause ();
                return;
            }
            respond_json (message, 200, token_response);
            return;
        }
        if (path == "/accounts/otp/login") {
            var object = body_object (message);
            if (object != null) {
                last_otp_code = object.get_string_member ("code");
                last_otp_device = object.get_string_member ("device_id");
            }
            respond_json (message, otp_login_status, token_response);
            return;
        }
        if (path == "/accounts/otp/get") {
            otp_get_requests++;
            var object = body_object (message);
            if (object != null) {
                last_otp_device = object.get_string_member ("device_id");
            }
            if (hold_otp) {
                otp_arrived = true;
                delayed_otp = message;
                message.pause ();
                return;
            }
            respond_json (message, 200, otp_response);
            return;
        }
        if (path == "/accounts/users/me/profile") {
            if (hold_profile) {
                profile_arrived = true;
                delayed_profile = message;
                message.pause ();
                return;
            }
            if (profile_status == 200) {
                respond_json (message, 200, profile_response);
            } else {
                message.set_status (profile_status, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
            }
            return;
        }
        if (path == "/accounts/users/auth/logout") {
            journal.add ("http:logout");
            message.set_status (logout_status, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            return;
        }
        if (path == "/accounts/slow") {
            slow_arrived = true;
            delayed_slow = message;
            message.pause ();
            return;
        }
        respond_json (message, 200, "{\"ok\":true}");
    }
}

private class SessionFixture : Object {
    public string directory;
    public SessionJournal journal;
    public SessionTestServer server;
    public Kitsune.ApiTransport transport;
    public Kitsune.ApiClient client;
    public FakeTokenStore store;
    public FakeWiper wiper;
    public GLib.Settings settings;
    public GLib.File device_path;
    public Kitsune.SessionManager session;
    public int logged_in_count = 0;
    public int logged_out_count = 0;
    public int pre_logout_count = 0;
    public int expired_count = 0;
    public int restored_count = 0;

    public SessionFixture (Kitsune.TokenStore? store_override = null,
                           GLib.File? device_path_override = null) throws GLib.Error {
        directory = GLib.DirUtils.make_tmp ("kitsune-session-XXXXXX");
        journal = new SessionJournal ();
        server = new SessionTestServer (journal);
        transport = new Kitsune.ApiTransport (server.base_url, "test");
        client = new Kitsune.ApiClient (transport);
        store = store_override as FakeTokenStore;
        if (store == null) {
            store = new FakeTokenStore ();
        }
        store.journal = journal;
        store.journal_entry = "store-clear";
        settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
            new_memory_settings_backend ());
        device_path = device_path_override ??
            GLib.File.new_for_path (directory).get_child ("data").get_child ("device_id");
        wiper = new FakeWiper (journal);
        session = new Kitsune.SessionManager (client, store_override ?? store, device_path, settings, wiper);
        session.logged_in.connect ((user) => { logged_in_count++; });
        session.logged_out.connect (() => { logged_out_count++; journal.add ("logged-out"); });
        session.pre_logout.connect (() => { pre_logout_count++; journal.add ("pre-logout"); });
        session.session_expired.connect (() => { expired_count++; });
        session.session_restored.connect (() => { restored_count++; journal.add ("restored"); });
    }

    ~SessionFixture () {
        session.close ();
        remove_tree (GLib.File.new_for_path (directory));
    }

    public async Kitsune.User login (string name = "fox", string password = "pw") throws GLib.Error {
        return yield session.login_with_credentials (name, password);
    }

    public async void make_expired () throws GLib.Error {
        server.profile_status = 401;
        try {
            yield session.validate_session ();
        } catch (GLib.Error error) {
            // The AUTHORIZATION error is expected; the expired signal is what matters.
        }
        server.profile_status = 200;
        // token_rejected is emitted after the request coroutine unwinds, so
        // hand control back to the main loop before asserting.
        yield wait_until (() => session.is_expired);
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

private abstract class SessionCase : Object {
    private bool done = false;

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

private class InitializeLoggedOutCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        assert (!f.session.is_logged_in);
        assert (f.session.user == null);
        assert (f.transport.token == null);
        assert (!f.session.is_expired);
        assert (f.session.device_id.length > 0);

        var broken = new SessionFixture ();
        broken.store.fail_load = true;
        yield broken.session.initialize ();
        assert (!broken.session.is_logged_in);
        assert (broken.transport.token == null);
        assert (!broken.transport.offline);
        broken.settings.set_int ("last-user-id", 7);
        broken.server.profile_response = """{"id":8,"login":"other","nickname":"Other"}""";
        yield broken.login ();
        assert (broken.wiper.cleared_old_uid == 7);
        assert (broken.wiper.uid == 8);

        var stored = new SessionFixture ();
        stored.store.value = "stored-token";
        yield stored.session.initialize ();
        assert (stored.session.is_logged_in);
        assert (stored.transport.token == "stored-token");
        assert (stored.session.user == null);
        assert (stored.logged_in_count == 0);
    }
}

private class BackendLogProbeCase : SessionCase {
    public override async void run () throws GLib.Error {
        var fixture = new SessionFixture ();
        fixture.store.fail_load = true;
        yield fixture.session.initialize ();
        assert (!fixture.session.is_logged_in);
    }
}

private void test_backend_load_has_no_warning () {
    try {
        string executable = GLib.FileUtils.read_link ("/proc/self/exe");
        string standard_output = "";
        string standard_error = "";
        int status = 0;
        GLib.Process.spawn_sync (null,
            { executable, "-p", "/session/backend-log-probe" }, null,
            (GLib.SpawnFlags) 0, null, out standard_output, out standard_error, out status);
        assert (status == 0);
        assert (!standard_output.contains ("WARNING"));
        assert (!standard_error.contains ("WARNING"));
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private class DeviceIdCase : SessionCase {
    public override async void run () throws GLib.Error {
        // The device ID is read synchronously in the constructor, so a stored
        // ID must be in place before the fixture creates its session.
        var stable_dir = GLib.File.new_for_path (
            GLib.DirUtils.make_tmp ("kitsune-session-stable-XXXXXX"));
        var stable_path = stable_dir.get_child ("device_id");
        stable_path.replace_contents ("stable-device\n".data, null, false,
            GLib.FileCreateFlags.NONE, null);
        var f = new SessionFixture (null, stable_path);
        yield f.session.initialize ();
        assert (f.session.device_id == "stable-device");
        uint8[] contents;
        string etag;
        assert (stable_path.load_contents (null, out contents, out etag));
        assert ((string) contents == "stable-device\n");

        var fresh_dir = GLib.File.new_for_path (
            GLib.DirUtils.make_tmp ("kitsune-session-fresh-XXXXXX"));
        var fresh_path = fresh_dir.get_child ("device_id");
        var fresh = new SessionFixture (null, fresh_path);
        yield fresh.session.initialize ();
        assert (fresh.session.device_id.length == 36);
        assert (fresh_path.query_exists ());
        assert (fresh_path.load_contents (null, out contents, out etag));
        assert ((string) contents == fresh.session.device_id);

        var second = new Kitsune.SessionManager (fresh.client, fresh.store, fresh_path,
            fresh.settings, fresh.wiper);
        yield second.initialize ();
        assert (second.device_id == fresh.session.device_id);
        second.close ();

        var empty_dir = GLib.File.new_for_path (
            GLib.DirUtils.make_tmp ("kitsune-session-empty-XXXXXX"));
        var empty_path = empty_dir.get_child ("device_id");
        empty_path.replace_contents ("  \n".data, null, false, GLib.FileCreateFlags.NONE, null);
        var empty = new SessionFixture (null, empty_path);
        yield empty.session.initialize ();
        assert (empty.session.device_id.length == 36);
    }
}

private class LoginSuccessCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        var user = yield f.login ();
        assert (user.id == 7);
        assert (f.session.user != null && f.session.user.id == 7);
        assert (f.session.is_logged_in);
        assert (!f.session.is_expired);
        assert (f.store.save_count == 1);
        assert (f.store.saved_token == "fixture-token");
        assert (f.transport.token == "fixture-token");
        assert (f.logged_in_count == 1);
        assert (f.restored_count == 0);
        assert (f.settings.get_int ("last-user-id") == 7);
        assert (f.wiper.uid == 7);
        assert (f.journal.index_of ("reindex") >= 0);
        assert (f.server.last_login_body.contains ("\"login\":\"fox\""));
        assert (f.server.last_login_body.contains ("\"password\":\"pw\""));
    }
}

private class LoginSaveErrorCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        f.store.fail_save = true;
        bool failed = false;
        try {
            yield f.login ();
        } catch (Kitsune.TokenStoreError error) {
            failed = true;
            assert (error.code == Kitsune.TokenStoreError.BACKEND);
        }
        assert (failed);
        assert (!f.session.is_logged_in);
        assert (f.transport.token == null);
        assert (f.session.user == null);
        assert (f.logged_in_count == 0);
        assert (f.restored_count == 0);
        assert (f.settings.get_int ("last-user-id") == 0);
        assert (f.wiper.uid == 0);
    }
}

private class LoginProfileErrorCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        f.server.profile_status = 500;
        bool failed = false;
        try {
            yield f.login ();
        } catch (Kitsune.ApiError error) {
            failed = true;
            assert (error.code == Kitsune.ApiError.HTTP_SERVER);
        }
        assert (failed);
        assert (!f.session.is_logged_in);
        assert (f.transport.token == null);
        assert (f.logged_in_count == 0);
        assert (f.settings.get_int ("last-user-id") == 0);
    }
}

private class LoginReindexFalseCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        f.wiper.reindex_result = false;
        bool failed = false;
        try {
            yield f.login ();
        } catch (GLib.Error error) {
            failed = true;
        }
        assert (failed);
        assert (!f.session.is_logged_in);
        assert (f.logged_in_count == 0);
        assert (f.restored_count == 0);
        assert (f.settings.get_int ("last-user-id") == 0);
        assert (f.wiper.uid == 0);
    }
}

private class ExpiredOnceCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        yield f.login ();
        yield f.make_expired ();
        assert (f.expired_count == 1);
        assert (f.session.is_expired);
        assert (f.session.is_logged_in);
        assert (f.transport.token == "fixture-token");
        assert (f.store.value == "fixture-token");

        f.server.profile_status = 401;
        try {
            yield f.session.validate_session ();
        } catch (GLib.Error error) {
        }
        assert (f.expired_count == 1);
        assert (f.session.is_expired);
    }
}

private class SameUserReloginCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        yield f.login ();
        yield f.make_expired ();
        var user = yield f.login ();
        assert (user.id == 7);
        assert (!f.session.is_expired);
        assert (f.restored_count == 1);
        assert (f.logged_in_count == 1);
        assert (f.wiper.resume_count == 1);
        assert (f.wiper.cleared_old_uid == -1);
        assert (f.settings.get_int ("last-user-id") == 7);
        assert (f.journal.index_of ("restored") > f.journal.index_of ("uid:7"));
    }
}

private class DifferentUserReloginCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        yield f.login ();
        yield f.make_expired ();
        f.server.profile_response = "{\"id\":8,\"login\":\"other\",\"nickname\":\"Other\"}";
        var user = yield f.login ();
        assert (user.id == 8);
        assert (f.session.user.id == 8);
        assert (f.wiper.cleared_old_uid == 7);
        assert (f.settings.get_int ("last-user-id") == 8);
        assert (f.wiper.uid == 8);
        assert (f.restored_count == 1);
        assert (f.logged_in_count == 1);
        assert (!f.session.is_expired);
        var clear_index = f.journal.index_of ("clear-account:7");
        var uid_index = f.journal.index_of ("uid:8");
        var restored_index = f.journal.index_of ("restored");
        assert (clear_index >= 0 && uid_index > clear_index && restored_index > uid_index);
    }
}

private class AccountSwitchFailureCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        f.store.value = "old-token";
        f.settings.set_int ("last-user-id", 7);
        yield f.session.initialize ();
        yield f.make_expired ();
        assert (f.logged_in_count == 0);
        f.server.profile_response = "{\"id\":8,\"login\":\"other\",\"nickname\":\"Other\"}";
        f.wiper.clear_account_result = false;
        bool failed = false;
        try {
            yield f.login ();
        } catch (GLib.Error error) {
            failed = true;
            assert (error is Kitsune.SessionError.CLEANUP);
        }
        assert (failed);
        assert (!f.session.is_logged_in);
        assert (f.transport.token == null);
        assert (f.restored_count == 0);
        assert (f.logged_in_count == 0);
        assert (f.settings.get_int ("last-user-id") == 7);
        assert (f.wiper.uid == 7);
        assert (f.wiper.resume_count == 0);
        assert (f.session.user == null);
    }
}

private class LogoutOrderCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        yield f.login ();
        f.journal.entries = {};
        yield f.session.logout ();
        assert (f.pre_logout_count == 1);
        assert (f.logged_out_count == 1);
        assert (!f.session.is_logged_in);
        assert (f.session.user == null);
        assert (!f.session.is_expired);
        assert (f.transport.token == null);
        assert (f.store.clear_count == 1);
        assert (f.settings.get_int ("last-user-id") == 0);
        int pre = f.journal.index_of ("pre-logout");
        int pause = f.journal.index_of ("pause");
        int queue = f.journal.index_of ("clear-queue");
        int wipe = f.journal.index_of ("wipe");
        int http = f.journal.index_of ("http:logout");
        int clear = f.journal.index_of ("store-clear");
        int out = f.journal.index_of ("logged-out");
        assert (pre >= 0 && pre < pause);
        assert (pause < queue && queue < wipe && wipe < http && http < clear && clear < out);

        var again = new SessionFixture ();
        yield again.session.initialize ();
        yield again.login ();
        yield again.session.logout ();
        yield again.session.logout ();
        assert (again.logged_out_count == 1);
    }
}

private class LogoutBestEffortCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        yield f.login ();
        f.wiper.wipe_result = false;
        f.wiper.clear_queue_result = false;
        f.server.logout_status = 500;
        f.store.fail_clear = true;
        yield f.session.logout ();
        assert (f.logged_out_count == 1);
        assert (!f.session.is_logged_in);
        assert (f.transport.token == null);
        assert (f.settings.get_int ("last-user-id") == 0);
        assert (f.expired_count == 0);

        var rejected = new SessionFixture ();
        yield rejected.session.initialize ();
        yield rejected.login ();
        rejected.server.logout_status = 401;
        yield rejected.session.logout ();
        assert (rejected.logged_out_count == 1);
        assert (!rejected.session.is_logged_in);
        assert (rejected.expired_count == 0);
        assert (!rejected.session.is_expired);
    }
}

private class InitializeUidCase : SessionCase {
    public override async void run () throws GLib.Error {
        var gated = new GatedTokenStore ();
        gated.value = "stored-token";
        var f = new SessionFixture (gated);
        f.settings.set_int ("last-user-id", 7);
        bool init_done = false;
        f.session.initialize.begin ((source, result) => {
            f.session.initialize.end (result);
            init_done = true;
        });
        assert (f.wiper.uid == 7);
        assert (gated.load_started);
        assert (f.journal.index_of ("uid:7") == 0);
        gated.release_load = true;
        yield wait_until (() => init_done);
        assert (f.session.is_logged_in);

        f.server.hold_profile = true;
        Kitsune.User? validated = null;
        bool validate_done = false;
        f.session.validate_session.begin (null, (source, result) => {
            try {
                validated = f.session.validate_session.end (result);
            } catch (GLib.Error error) {
                GLib.Test.fail_printf ("validate failed: %s", error.message);
            }
            validate_done = true;
        });
        yield wait_until (() => f.server.profile_arrived);
        // Restart-before-profile: the queue owner must already be UID 7, never 0.
        assert (f.wiper.uid == 7);
        assert (f.settings.get_int ("last-user-id") == 7);
        f.server.release_profile ();
        yield wait_until (() => validate_done);
        assert (validated != null && validated.id == 7);
        assert (f.session.user.id == 7);
        assert (f.settings.get_int ("last-user-id") == 7);
        assert (f.wiper.uid == 7);
        assert (f.wiper.cleared_old_uid == -1);
    }
}

private class ValidateMismatchCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        f.store.value = "stored-token";
        f.settings.set_int ("last-user-id", 7);
        yield f.session.initialize ();
        f.server.profile_response = "{\"id\":8,\"login\":\"other\",\"nickname\":\"Other\"}";
        var user = yield f.session.validate_session ();
        assert (user != null && user.id == 8);
        assert (f.session.user.id == 8);
        assert (f.settings.get_int ("last-user-id") == 8);
        assert (f.wiper.uid == 8);
        assert (f.wiper.cleared_old_uid == 7);
        var pause = f.journal.index_of ("pause");
        var clear = f.journal.index_of ("clear-account:7");
        var uid = f.journal.index_of ("uid:8");
        assert (pause >= 0 && pause < clear && clear < uid);

        var failing = new SessionFixture ();
        failing.store.value = "stored-token";
        failing.settings.set_int ("last-user-id", 7);
        yield failing.session.initialize ();
        failing.server.profile_response = "{\"id\":8,\"login\":\"other\",\"nickname\":\"Other\"}";
        failing.wiper.clear_account_result = false;
        bool failed = false;
        try {
            yield failing.session.validate_session ();
        } catch (GLib.Error error) {
            failed = true;
            assert (error is Kitsune.SessionError.CLEANUP);
        }
        assert (failed);
        assert (failing.session.user == null);
        assert (failing.settings.get_int ("last-user-id") == 7);
        assert (failing.wiper.uid == 7);
        assert (failing.wiper.resume_count == 0);
        assert (failing.restored_count == 0);
        assert (failing.session.is_logged_in);
    }
}

private class ValidateNoTokenCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        var user = yield f.session.validate_session ();
        assert (user == null);
        assert (f.server.requests.length == 0);

        f.store.value = "stored-token";
        yield f.session.initialize ();
        f.server.profile_status = 500;
        bool failed = false;
        try {
            yield f.session.validate_session ();
        } catch (Kitsune.ApiError error) {
            failed = true;
            assert (error.code == Kitsune.ApiError.HTTP_SERVER);
        }
        assert (failed);
        assert (!f.session.is_expired);
        assert (f.session.is_logged_in);
        assert (f.transport.token == "stored-token");
    }
}

private class LateLoginCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        f.server.hold_login = true;
        bool login_completed = false;
        f.session.login_with_credentials.begin ("slow", "pw", null, (source, result) => {
            try {
                f.session.login_with_credentials.end (result);
            } catch (GLib.Error error) {
            }
            login_completed = true;
        });
        yield wait_until (() => f.server.login_arrived);
        yield f.session.logout ();
        f.server.release_login ("late-token");
        yield wait_until (() => login_completed);
        assert (!f.session.is_logged_in);
        assert (f.store.save_count == 0);
        assert (f.restored_count == 0 && f.logged_in_count == 0);
        assert (f.transport.token == null);
        assert (f.settings.get_int ("last-user-id") == 0);
    }
}

private class LateRejectionCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        yield f.login ();
        bool slow_done = false;
        f.transport.request_json.begin ("GET", "/accounts/slow", null, null, (source, result) => {
            try {
                f.transport.request_json.end (result);
            } catch (GLib.Error error) {
            }
            slow_done = true;
        });
        yield wait_until (() => f.server.slow_arrived);
        yield f.session.logout ();
        yield f.login ();
        int pause_before = f.wiper.pause_count;
        int expired_before = f.expired_count;
        f.server.release_slow (401);
        yield wait_until (() => slow_done);
        assert (f.expired_count == expired_before);
        assert (!f.session.is_expired);
        assert (f.session.is_logged_in);
        assert (f.wiper.pause_count == pause_before);

        var closed = new SessionFixture ();
        yield closed.session.initialize ();
        yield closed.login ();
        bool closed_slow_done = false;
        closed.transport.request_json.begin ("GET", "/accounts/slow", null, null, (source, result) => {
            try {
                closed.transport.request_json.end (result);
            } catch (GLib.Error error) {
            }
            closed_slow_done = true;
        });
        yield wait_until (() => closed.server.slow_arrived);
        closed.session.close ();
        closed.server.release_slow (401);
        yield wait_until (() => closed_slow_done);
        assert (closed.expired_count == 0);
        assert (!closed.session.is_expired);

        var logged_out = new SessionFixture ();
        yield logged_out.session.initialize ();
        yield logged_out.login ();
        bool out_slow_done = false;
        logged_out.transport.request_json.begin ("GET", "/accounts/slow", null, null, (source, result) => {
            try {
                logged_out.transport.request_json.end (result);
            } catch (GLib.Error error) {
            }
            out_slow_done = true;
        });
        yield wait_until (() => logged_out.server.slow_arrived);
        yield logged_out.session.logout ();
        logged_out.server.release_slow (401);
        yield wait_until (() => out_slow_done);
        assert (logged_out.expired_count == 0);
        assert (!logged_out.session.is_expired);
    }
}

private class ClosePendingCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        f.store.value = "stored-token";
        yield f.session.initialize ();
        f.server.hold_otp = true;
        bool otp_done = false;
        GLib.Error? otp_error = null;
        f.session.start_otp.begin (null, (source, result) => {
            try {
                f.session.start_otp.end (result);
            } catch (GLib.Error error) {
                otp_error = error;
            }
            otp_done = true;
        });
        yield wait_until (() => f.server.otp_arrived);
        f.session.close ();
        f.server.release_otp ();
        yield wait_until (() => otp_done);
        assert (otp_error != null);

        var late = new SessionFixture ();
        late.store.value = "stored-token";
        yield late.session.initialize ();
        late.server.hold_profile = true;
        bool validate_done = false;
        Kitsune.User? validated = null;
        GLib.Error? validate_error = null;
        late.session.validate_session.begin (null, (source, result) => {
            try {
                validated = late.session.validate_session.end (result);
            } catch (GLib.Error error) {
                validate_error = error;
            }
            validate_done = true;
        });
        yield wait_until (() => late.server.profile_arrived);
        late.session.close ();
        late.server.release_profile ();
        yield wait_until (() => validate_done);
        assert (validate_error != null || validated == null);
        assert (late.session.user == null);
        assert (late.expired_count == 0);
        assert (late.logged_in_count == 0);
    }
}

// B12/A18: the device ID is created synchronously in the constructor, so an
// OTP requested while the async token load is still suspended carries a
// nonempty stable ID, and closing before the load resolves leaves no
// post-close side effects.
private class EarlyOtpWhileLoadingCase : SessionCase {
    public override async void run () throws GLib.Error {
        var gated = new GatedTokenStore ();
        gated.value = "stored-token";
        var f = new SessionFixture (gated);
        bool init_done = false;
        f.session.initialize.begin ((source, result) => {
            f.session.initialize.end (result);
            init_done = true;
        });
        assert (gated.load_started);
        assert (!init_done);
        // Device ID exists before any await: synchronous, like the Python oracle.
        assert (f.session.device_id.length == 36);
        var challenge = yield f.session.start_otp ();
        assert (challenge.code == "058701");
        assert (f.server.otp_get_requests == 1);
        assert (f.server.last_otp_device == f.session.device_id);
        assert (f.server.last_otp_device.length == 36);
        gated.release_load = true;
        yield wait_until (() => init_done);
        assert (f.session.is_logged_in);
        assert (f.session.device_id.length == 36);

        var late = new SessionFixture (gated);
        bool late_init_done = false;
        late.session.initialize.begin ((source, result) => {
            late.session.initialize.end (result);
            late_init_done = true;
        });
        assert (gated.load_started);
        late.session.close ();
        gated.release_load = true;
        yield wait_until (() => late_init_done);
        assert (!late.session.is_logged_in);
        assert (late.logged_in_count == 0);
        assert (late.journal.index_of ("store-clear") == -1);
        assert (late.journal.index_of ("http:logout") == -1);
    }
}

private class OtpFlowCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        var challenge = yield f.session.start_otp ();
        assert (challenge.code == "058701");
        assert (challenge.remaining_time == 120.0);
        assert (f.server.last_otp_device == f.session.device_id);
        var user = yield f.session.login_with_otp ("058701");
        assert (user.id == 7);
        assert (f.server.last_otp_code == "058701");
        assert (f.server.last_otp_device == f.session.device_id);
        assert (f.store.save_count == 1);
        assert (f.logged_in_count == 1);
        assert (f.session.is_logged_in);

        var malformed = new SessionFixture ();
        yield malformed.session.initialize ();
        malformed.server.otp_response = "{\"remaining_time\":120}";
        bool failed = false;
        try {
            yield malformed.session.start_otp ();
        } catch (Kitsune.ApiError error) {
            failed = true;
            assert (error.code == Kitsune.ApiError.DECODE);
        }
        assert (failed);
    }
}

private class OtpStatusCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        f.server.otp_login_status = 401;
        try {
            yield f.session.login_with_otp ("058701");
            assert_not_reached ();
        } catch (Kitsune.SessionError error) {
            assert (error is Kitsune.SessionError.OTP_PENDING);
        }
        f.server.otp_login_status = 404;
        try {
            yield f.session.login_with_otp ("058701");
            assert_not_reached ();
        } catch (Kitsune.SessionError error) {
            assert (error is Kitsune.SessionError.OTP_EXPIRED);
        }
        assert (f.store.save_count == 0 && !f.session.is_expired);
        f.server.otp_login_status = 200;
        f.server.profile_status = 401;
        try {
            yield f.session.login_with_otp ("058701");
            assert_not_reached ();
        } catch (Kitsune.ApiError error) {
            assert (error is Kitsune.ApiError.AUTHORIZATION);
        }
        assert (!f.session.is_expired && f.store.value == null);
        assert (!f.session.is_logged_in && f.logged_in_count == 0);
    }
}

private class NewLoginSupersedesCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        f.server.hold_login = true;
        bool first_done = false;
        GLib.Error? first_error = null;
        f.session.login_with_credentials.begin ("slow", "pw", null, (source, result) => {
            try {
                f.session.login_with_credentials.end (result);
            } catch (GLib.Error error) {
                first_error = error;
            }
            first_done = true;
        });
        yield wait_until (() => f.server.login_arrived);
        f.server.hold_login = false;
        f.server.token_response = "{\"token\":\"second-token\"}";
        var user = yield f.login ("second", "pw2");
        assert (user.id == 7);
        assert (f.transport.token == "second-token");
        f.server.release_login ("late-token");
        yield wait_until (() => first_done);
        assert (first_error != null);
        assert (f.transport.token == "second-token");
        assert (f.store.saved_token == "second-token");
        assert (f.logged_in_count == 1);
        assert (f.session.is_logged_in);
    }
}

private class RollbackClearSupersededCase : SessionCase {
    public override async void run () throws GLib.Error {
        var gated = new GatedClearTokenStore ();
        var f = new SessionFixture (gated);
        yield f.session.initialize ();
        // Login A saves its token, then fails at the profile fetch, entering
        // rollback whose async clear suspends in the store.
        f.server.profile_status = 500;
        bool first_done = false;
        GLib.Error? first_error = null;
        f.session.login_with_credentials.begin ("first", "pw", null, (source, result) => {
            try {
                f.session.login_with_credentials.end (result);
            } catch (GLib.Error error) {
                first_error = error;
            }
            first_done = true;
        });
        yield wait_until (() => gated.clear_started);
        assert (!f.session.is_logged_in);
        assert (f.transport.token == null);
        // Login B completes fully while A's rollback clear is suspended.
        f.server.profile_status = 200;
        f.server.token_response = "{\"token\":\"second-token\"}";
        var user = yield f.login ("second", "pw2");
        assert (user.id == 7);
        assert (f.session.is_logged_in);
        assert (f.transport.token == "second-token");
        assert (gated.value == "second-token");
        // Release the late clear: it must not wipe B's stored token.
        gated.release_clear = true;
        yield wait_until (() => first_done);
        assert (first_error != null);
        assert (f.session.is_logged_in);
        assert (f.session.user != null && f.session.user.id == 7);
        assert (f.transport.token == "second-token");
        assert (gated.value == "second-token");
        assert (f.logged_in_count == 1);
        assert (f.restored_count == 0);
        assert (f.settings.get_int ("last-user-id") == 7);
        assert (f.wiper.uid == 7);
        // A fresh manager over the same store must still find B's token.
        var restarted = new Kitsune.SessionManager (f.client, gated, f.device_path,
            f.settings, f.wiper);
        yield restarted.initialize ();
        assert (restarted.is_logged_in);
        assert (f.transport.token == "second-token");
        restarted.close ();
    }
}

private class LateSaveAfterLogoutCase : SessionCase {
    public override async void run () throws GLib.Error {
        var gated = new GatedSaveTokenStore ();
        var f = new SessionFixture (gated);
        yield f.session.initialize ();
        // Login A's save suspends in the store; logout completes meanwhile
        // and clears the store before the late save lands.
        bool login_done = false;
        GLib.Error? login_error = null;
        f.session.login_with_credentials.begin ("first", "pw", null, (source, result) => {
            try {
                f.session.login_with_credentials.end (result);
            } catch (GLib.Error error) {
                login_error = error;
            }
            login_done = true;
        });
        yield wait_until (() => gated.save_started);
        yield f.session.logout ();
        assert (gated.value == null);
        assert (gated.clear_count == 1);
        // Release the late save: it must not resurrect the logged-out token.
        gated.release_save = true;
        yield wait_until (() => login_done);
        assert (login_error != null);
        assert (!f.session.is_logged_in);
        assert (f.session.user == null);
        assert (f.transport.token == null);
        assert (gated.value == null);
        assert (gated.save_count == 1);
        assert (gated.clear_count == 2);
        assert (f.logged_in_count == 0);
        assert (f.restored_count == 0);
        assert (f.settings.get_int ("last-user-id") == 0);
        // A fresh manager over the same store must stay logged out.
        var restarted = new Kitsune.SessionManager (f.client, gated, f.device_path,
            f.settings, f.wiper);
        yield restarted.initialize ();
        assert (!restarted.is_logged_in);
        assert (restarted.user == null);
        assert (f.transport.token == null);
        restarted.close ();
    }
}

private class LateSaveSupersededLoginCase : SessionCase {
    public override async void run () throws GLib.Error {
        var gated = new GatedSaveTokenStore ();
        var f = new SessionFixture (gated);
        yield f.session.initialize ();
        // Login A's save suspends; login B completes fully meanwhile.
        bool first_done = false;
        GLib.Error? first_error = null;
        f.session.login_with_credentials.begin ("first", "pw", null, (source, result) => {
            try {
                f.session.login_with_credentials.end (result);
            } catch (GLib.Error error) {
                first_error = error;
            }
            first_done = true;
        });
        yield wait_until (() => gated.save_started);
        f.server.token_response = "{\"token\":\"second-token\"}";
        var user = yield f.login ("second", "pw2");
        assert (user.id == 7);
        assert (f.session.is_logged_in);
        assert (f.transport.token == "second-token");
        assert (gated.value == "second-token");
        // Release the late save: it lands after B's save and must not leave
        // the older token on disk.
        gated.release_save = true;
        yield wait_until (() => first_done);
        assert (first_error != null);
        assert (f.session.is_logged_in);
        assert (f.session.user != null && f.session.user.id == 7);
        assert (f.transport.token == "second-token");
        assert (gated.value == "second-token");
        assert (gated.save_count == 3);
        assert (f.logged_in_count == 1);
        assert (f.restored_count == 0);
        assert (f.settings.get_int ("last-user-id") == 7);
        // A fresh manager over the same store must find B's token, not A's.
        var restarted = new Kitsune.SessionManager (f.client, gated, f.device_path,
            f.settings, f.wiper);
        yield restarted.initialize ();
        assert (restarted.is_logged_in);
        assert (f.transport.token == "second-token");
        restarted.close ();
    }
}

private class OperationLifetimeCase : SessionCase {
    private static void assert_disconnected (GLib.Cancellable parent) {
        uint signal_id = Signal.lookup ("cancelled", typeof (Cancellable));
        assert (signal_id != 0);
        assert (SignalHandler.find (parent, SignalMatchType.ID, signal_id, 0, null, null, null) == 0);
    }

    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        var caller = new Cancellable ();
        Kitsune.SessionManager? manager = new Kitsune.SessionManager (
            f.client, f.store, f.device_path, f.settings, f.wiper);
        var reference = WeakRef (manager);
        yield manager.initialize ();
        yield manager.start_otp (caller);
        assert_disconnected (caller);
        f.store.fail_save = true;
        try {
            yield manager.login_with_credentials ("first", "pw", caller);
            assert_not_reached ();
        } catch (Kitsune.TokenStoreError error) {
            assert (error is Kitsune.TokenStoreError.BACKEND);
        }
        assert_disconnected (caller);
        f.store.fail_save = false;
        yield manager.login_with_otp ("058701", caller);
        assert_disconnected (caller);
        f.server.profile_status = 500;
        try {
            yield manager.validate_session (caller);
            assert_not_reached ();
        } catch (Kitsune.ApiError error) {
            assert (error is Kitsune.ApiError.HTTP_SERVER);
        }
        assert_disconnected (caller);
        yield manager.logout (caller);
        assert_disconnected (caller);
        manager.close ();
        manager = null;
        Idle.add (() => { run.callback (); return Source.REMOVE; });
        yield;
        assert (reference.get () == null);
        assert (!caller.is_cancelled ());
    }
}

private class ProvisionalLoginCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        f.server.hold_profile = true;
        bool done = false;
        GLib.Error? failure = null;
        f.session.login_with_credentials.begin ("first", "pw", null, (source, result) => {
            try {
                f.session.login_with_credentials.end (result);
            } catch (GLib.Error error) {
                failure = error;
            }
            done = true;
        });
        yield wait_until (() => f.server.profile_arrived);
        assert (f.transport.account_pending && f.session.is_logged_in);
        assert (f.session.user == null && f.logged_in_count == 0);
        assert ((yield f.session.validate_session ()) == null);
        assert (f.server.requests.length == 2);
        f.server.profile_status = 401;
        f.server.release_profile ();
        yield wait_until (() => done);
        assert (failure is Kitsune.ApiError.AUTHORIZATION);
        assert (f.expired_count == 0 && !f.session.is_expired);
        assert (!f.transport.account_pending && !f.session.is_logged_in);
        assert (f.transport.token == null && f.store.value == null);
    }
}

private class SupersededProfileCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        f.server.hold_profile = true;
        bool first_done = false;
        GLib.Error? failure = null;
        f.session.login_with_credentials.begin ("first", "pw", null, (source, result) => {
            try {
                f.session.login_with_credentials.end (result);
            } catch (GLib.Error error) {
                failure = error;
            }
            first_done = true;
        });
        yield wait_until (() => f.server.profile_arrived);
        f.store.fail_save = true;
        try {
            yield f.session.login_with_otp ("058701");
            assert_not_reached ();
        } catch (Kitsune.TokenStoreError error) {
            assert (error is Kitsune.TokenStoreError.BACKEND);
        }
        f.server.release_profile ();
        yield wait_until (() => first_done);
        assert (failure is Kitsune.ApiError.CANCELLED);
        assert (!f.session.is_logged_in && f.session.user == null && !f.transport.account_pending);
        assert (f.transport.token == null && f.store.value == null && f.logged_in_count == 0);
        f.store.fail_save = false;
        f.server.hold_profile = false;
        assert ((yield f.login ()).id == 7);
        assert (f.logged_in_count == 1 && !f.transport.account_pending);
    }
}

private class FailedRollbackCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        f.store.fail_clear = true;
        f.server.profile_status = 500;
        try {
            yield f.login ();
            assert_not_reached ();
        } catch (Kitsune.ApiError error) {
            assert (error is Kitsune.ApiError.HTTP_SERVER);
        }
        assert (f.store.value != null && !f.session.is_logged_in);
        f.session.close ();
        var restarted = new Kitsune.SessionManager (f.client, f.store, f.device_path, f.settings, f.wiper);
        yield restarted.initialize ();
        assert (!restarted.is_logged_in && f.transport.token == null);
        f.server.profile_status = 200;
        var user = yield restarted.login_with_credentials ("another", "pw");
        assert (user.id == 7 && restarted.is_logged_in && !f.transport.account_pending);
        assert (!f.settings.get_boolean ("session-logged-out"));
        restarted.close ();
    }
}

private class LogoutCancelledCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.login ();
        var cancel = new Cancellable ();
        cancel.cancel ();
        yield f.session.logout (cancel);
        assert (f.journal.index_of ("http:logout") == -1);
        assert (!f.session.is_logged_in && f.store.value == null);
        assert (!f.transport.account_pending && f.logged_out_count == 1);
    }
}

private class StaleValidationCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.login ();
        f.wiper.clear_account_result = false;
        f.server.profile_response = """{"id":8,"login":"other","nickname":"Other"}""";
        try {
            yield f.session.validate_session ();
            assert_not_reached ();
        } catch (Kitsune.SessionError error) {
            assert (error is Kitsune.SessionError.CLEANUP);
        }
        assert (f.transport.account_pending && f.session.user == null);
        assert (f.wiper.uid == 7 && f.settings.get_int ("last-user-id") == 7);
        f.wiper.clear_account_result = true;
        f.server.profile_response = """{"id":7,"login":"fox","nickname":"Fox"}""";
        var user = yield f.session.validate_session ();
        assert (user != null && user.id == 7 && !f.transport.account_pending);
        assert (f.wiper.resume_count == 1);
    }
}

private class LateLoadFailureCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        f.settings.set_int ("last-user-id", 7);
        yield f.session.initialize ();
        assert (f.transport.account_pending && !f.session.is_logged_in);
        assert (!f.session.credentials_unavailable && !f.transport.offline);
        f.server.profile_response = """{"id":8,"login":"other","nickname":"Other"}""";
        yield f.login ();
        assert (f.wiper.cleared_old_uid == 7 && f.wiper.uid == 8);
        assert (!f.transport.account_pending && f.session.user.id == 8);
    }
}

private class GuestLogoutCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.session.initialize ();
        yield f.session.logout ();
        assert (f.pre_logout_count == 0 && f.logged_out_count == 0);
        assert (f.wiper.pause_count == 0 && f.journal.index_of ("wipe") == -1);
        assert (f.journal.index_of ("http:logout") == -1);
        assert (!f.transport.account_pending);
        assert ((yield f.login ()).id == 7);
    }
}

private class CloseProfileCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        f.server.hold_profile = true;
        bool done = false;
        GLib.Error? failure = null;
        f.session.login_with_credentials.begin ("first", "pw", null, (source, result) => {
            try {
                f.session.login_with_credentials.end (result);
            } catch (GLib.Error error) {
                failure = error;
            }
            done = true;
        });
        yield wait_until (() => f.server.profile_arrived);
        f.session.close ();
        f.server.release_profile ();
        yield wait_until (() => done);
        assert (failure is Kitsune.ApiError.CANCELLED);
        assert (!f.session.is_logged_in && f.store.value == null);
        assert (f.transport.token == null && f.logged_in_count == 0);
    }
}

private class BackendRedactionCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        yield f.login ();
        f.store.fail_clear = true;
        Test.expect_message (null, LogLevelFlags.LEVEL_WARNING, "*token backend clear failed (0)");
        yield f.session.logout ();
        Test.assert_expected_messages ();
        assert (!f.transport.account_pending && !f.session.is_logged_in);
        f.session.close ();
        var restarted = new Kitsune.SessionManager (f.client, f.store, f.device_path, f.settings, f.wiper);
        yield restarted.initialize ();
        assert (!restarted.is_logged_in && !f.transport.account_pending);
        assert (!restarted.credentials_unavailable);
        restarted.close ();
    }
}

private class FailedReconciliationCase : SessionCase {
    public bool delay_profile;

    public override async void run () throws GLib.Error {
        var gated = new GatedSaveTokenStore ();
        var f = new SessionFixture (gated);
        yield f.session.initialize ();
        bool first_done = false;
        GLib.Error? failure = null;
        f.session.login_with_credentials.begin ("first", "pw", null, (source, result) => {
            try {
                f.session.login_with_credentials.end (result);
            } catch (GLib.Error error) {
                failure = error;
            }
            first_done = true;
        });
        yield wait_until (() => gated.save_started);
        f.server.token_response = """{"token":"newer-token"}""";
        f.server.hold_profile = delay_profile;
        bool second_done = false;
        f.login.begin ("second", "pw", (source, result) => {
            try {
                assert (f.login.end (result).id == 7);
            } catch (GLib.Error error) {
                Test.fail_printf ("New login failed (%d)", error.code);
            }
            second_done = true;
        });
        yield wait_until (() => delay_profile ? f.server.profile_arrived : second_done);
        gated.fail_repair = true;
        gated.release_save = true;
        yield wait_until (() => first_done);
        assert (failure is Kitsune.ApiError.CANCELLED);
        f.server.hold_profile = false;
        f.server.release_profile ();
        yield wait_until (() => second_done);
        assert (gated.value != f.transport.token);
        assert (f.session.is_logged_in && f.transport.token == "newer-token");
        // Validating the live token cannot prove the identity of the
        // different value left behind in the keyring.
        yield f.session.validate_session ();
        f.session.close ();
        var restarted = new Kitsune.SessionManager (f.client, gated, f.device_path, f.settings, f.wiper);
        yield restarted.initialize ();
        assert (!restarted.is_logged_in && f.transport.account_pending);
        assert (f.transport.token == null);
        restarted.close ();
    }
}

private class TransientStoreFailureCase : SessionCase {
    public override async void run () throws GLib.Error {
        var f = new SessionFixture ();
        f.settings.set_int ("last-user-id", 7);
        f.store.value = "previous-token";
        f.store.fail_load = true;
        yield f.session.initialize ();
        f.store.fail_save = true;
        try {
            yield f.login ();
            assert_not_reached ();
        } catch (Kitsune.TokenStoreError error) {
            assert (error is Kitsune.TokenStoreError.BACKEND);
        }
        f.session.close ();
        f.store.fail_load = false;
        var restarted = new Kitsune.SessionManager (f.client, f.store, f.device_path, f.settings, f.wiper);
        yield restarted.initialize ();
        assert (restarted.is_logged_in && f.transport.account_pending);
        assert (f.transport.token == "previous-token");
        yield restarted.validate_session ();
        assert (!f.transport.account_pending && restarted.user.id == 7);
        restarted.close ();
    }
}

public int main (string[] args) {
    Test.init (ref args);
    // Injected backend/cleanup failures are logged as warnings by design.
    GLib.Log.set_always_fatal (0);
    Test.add_func ("/session/initialize-logged-out", () => { new InitializeLoggedOutCase ().execute (); });
    Test.add_func ("/session/backend-log-probe", () => { new BackendLogProbeCase ().execute (); });
    Test.add_func ("/session/backend-load-no-warning", test_backend_load_has_no_warning);
    Test.add_func ("/session/device-id-stable-atomic", () => { new DeviceIdCase ().execute (); });
    Test.add_func ("/session/login-success", () => { new LoginSuccessCase ().execute (); });
    Test.add_func ("/session/login-save-error", () => { new LoginSaveErrorCase ().execute (); });
    Test.add_func ("/session/login-profile-error", () => { new LoginProfileErrorCase ().execute (); });
    Test.add_func ("/session/login-reindex-false", () => { new LoginReindexFalseCase ().execute (); });
    Test.add_func ("/session/expired-once", () => { new ExpiredOnceCase ().execute (); });
    Test.add_func ("/session/same-user-relogin-restored", () => { new SameUserReloginCase ().execute (); });
    Test.add_func ("/session/different-user-relogin", () => { new DifferentUserReloginCase ().execute (); });
    Test.add_func ("/session/account-switch-failure", () => { new AccountSwitchFailureCase ().execute (); });
    Test.add_func ("/session/logout-order", () => { new LogoutOrderCase ().execute (); });
    Test.add_func ("/session/logout-best-effort", () => { new LogoutBestEffortCase ().execute (); });
    Test.add_func ("/session/initialize-uid-before-await", () => { new InitializeUidCase ().execute (); });
    Test.add_func ("/session/validate-mismatch", () => { new ValidateMismatchCase ().execute (); });
    Test.add_func ("/session/validate-no-token-network-error", () => { new ValidateNoTokenCase ().execute (); });
    Test.add_func ("/session/late-login-after-logout", () => { new LateLoginCase ().execute (); });
    Test.add_func ("/session/late-rejection", () => { new LateRejectionCase ().execute (); });
    Test.add_func ("/session/close-pending", () => { new ClosePendingCase ().execute (); });
    Test.add_func ("/session/otp-status", () => { new OtpStatusCase ().execute (); });
    Test.add_func ("/session/otp-flow", () => { new OtpFlowCase ().execute (); });
    Test.add_func ("/session/early-otp-while-token-load-pending",
        () => { new EarlyOtpWhileLoadingCase ().execute (); });
    Test.add_func ("/session/new-login-supersedes", () => { new NewLoginSupersedesCase ().execute (); });
    Test.add_func ("/session/rollback-clear-superseded", () => { new RollbackClearSupersededCase ().execute (); });
    Test.add_func ("/session/late-save-after-logout", () => { new LateSaveAfterLogoutCase ().execute (); });
    Test.add_func ("/session/late-save-superseded-login", () => { new LateSaveSupersededLoginCase ().execute (); });
    Test.add_func ("/session/operation-lifetime", () => { new OperationLifetimeCase ().execute (); });
    Test.add_func ("/session/provisional-login", () => { new ProvisionalLoginCase ().execute (); });
    Test.add_func ("/session/superseded-profile", () => { new SupersededProfileCase ().execute (); });
    Test.add_func ("/session/failed-rollback", () => { new FailedRollbackCase ().execute (); });
    Test.add_func ("/session/logout-cancelled", () => { new LogoutCancelledCase ().execute (); });
    Test.add_func ("/session/stale-validation", () => { new StaleValidationCase ().execute (); });
    Test.add_func ("/session/late-load-failure", () => { new LateLoadFailureCase ().execute (); });
    Test.add_func ("/session/guest-logout", () => { new GuestLogoutCase ().execute (); });
    Test.add_func ("/session/close-profile", () => { new CloseProfileCase ().execute (); });
    Test.add_func ("/session/backend-redaction", () => { new BackendRedactionCase ().execute (); });
    Test.add_func ("/session/failed-reconciliation", () => { new FailedReconciliationCase ().execute (); });
    Test.add_func ("/session/failed-reconciliation-during-profile", () => {
        var scenario = new FailedReconciliationCase ();
        scenario.delay_profile = true;
        scenario.execute ();
    });
    Test.add_func ("/session/transient-store-failure", () => { new TransientStoreFailureCase ().execute (); });
    return Test.run ();
}