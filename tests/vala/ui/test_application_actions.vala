// SPDX-License-Identifier: GPL-3.0-or-later

[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend actions_memory_settings_backend ();


private bool actions_spin_until (owned GLib.SourceFunc condition, int timeout_ms = 5000) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (!condition ()) {
        if (timer.elapsed () * 1000 > timeout_ms) {
            return false;
        }
        while (GLib.MainContext.default ().iteration (false)) {}
        GLib.Thread.usleep (2000);
    }
    return true;
}

private Gtk.Widget? actions_find_in (Gtk.Widget root, GLib.Type type) {
    if (root.get_type ().is_a (type)) {
        return root;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = actions_find_in (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Widget? actions_find (Gtk.Widget host, GLib.Type type) {
    var found = actions_find_in (host, type);
    if (found != null) {
        return found;
    }
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        found = actions_find_in (toplevel, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Widget? actions_link_in (Gtk.Widget root, string label, string uri) {
    var row = root as Adw.ActionRow;
    if (row != null && row.title == label && root.get_class ().find_property ("uri") != null) {
        var value = GLib.Value (typeof (string));
        root.get_property ("uri", ref value);
        if (value.get_string () == uri) {
            return root;
        }
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = actions_link_in (child, label, uri);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Widget? actions_link (Adw.AboutDialog dialog, string label, string uri) {
    return actions_link_in (dialog, label, uri);
}

private string actions_roster (Gtk.Widget widget) {
    string result = "";
    var group = widget as Adw.PreferencesGroup;
    var row = widget as Adw.ActionRow;
    if (group != null && (group.title == "AniLiberty team"
        || group.title == "I League — Council" || group.title == "Academy")) {
        result = "/" + group.title;
    } else if (row != null && (row.title == "First — Actor, Lead"
        || row.title == "Second" || row.title == "Third — Designer")) {
        result = "/" + row.title;
    }
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        result += actions_roster (child);
    }
    return result;
}

private bool actions_open_about_page_in (Gtk.Widget root, string page) {
    var actionable = root as Gtk.Actionable;
    if (actionable != null && actionable.action_name == "navigation.push" &&
        actionable.action_target != null && actionable.action_target.is_of_type (GLib.VariantType.STRING) &&
        actionable.action_target.get_string (null) == page) {
        GLib.Signal.emit_by_name (root, "activated");
        return true;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (actions_open_about_page_in (child, page)) {
            return true;
        }
    }
    return false;
}

private Kitsune.ValaApplication actions_make_application (ApiTestServer server) {
    GLib.Environment.set_variable ("KITSUNE_API_BASE_URL", server.base_url, true);
    return new Kitsune.ValaApplication ();
}

private Gtk.Shortcut? actions_shortcut (Gtk.Widget root, string trigger) {
    var controllers = root.observe_controllers ();
    for (uint index = 0; index < controllers.get_n_items (); index++) {
        var shortcuts = controllers.get_item (index) as Gtk.ShortcutController;
        if (shortcuts == null) {
            continue;
        }
        var model = shortcuts as GLib.ListModel;
        for (uint item = 0; item < model.get_n_items (); item++) {
            var shortcut = model.get_item (item) as Gtk.Shortcut;
            if (shortcut != null && shortcut.get_trigger () != null &&
                shortcut.get_trigger ().to_string ().down () == trigger.down ()) {
                return shortcut;
            }
        }
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = actions_shortcut (child, trigger);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.MenuButton? actions_main_menu (Gtk.Widget root) {
    var button = root as Gtk.MenuButton;
    if (button != null && button.tooltip_text == "Main Menu") {
        return button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = actions_main_menu (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private bool actions_menu_model_has_action (GLib.MenuModel model, string action_name) {
    int items = model.get_n_items ();
    for (int index = 0; index < items; index++) {
        var action = model.get_item_attribute_value (index, GLib.Menu.ATTRIBUTE_ACTION,
            GLib.VariantType.STRING);
        if (action != null && action.get_string (null) == action_name) {
            return true;
        }
        var section = model.get_item_link (index, GLib.Menu.LINK_SECTION);
        if (section != null && actions_menu_model_has_action (section, action_name)) {
            return true;
        }
        var submenu = model.get_item_link (index, GLib.Menu.LINK_SUBMENU);
        if (submenu != null && actions_menu_model_has_action (submenu, action_name)) {
            return true;
        }
    }
    return false;
}

private void exercise_application (Kitsune.ValaApplication app) {
    var window = app.active_window as Kitsune.Window;
    assert (window != null);
    assert (app.lookup_action ("preferences") != null);
    assert (app.lookup_action ("about") != null);
    assert (app.lookup_action ("quit") != null);
    assert (window.lookup_action ("preferences") != null);

    string cache_base = GLib.Path.build_filename (
        GLib.Environment.get_user_cache_dir (), Kitsune.ApplicationProfile.STORAGE);
    var posters = GLib.File.new_build_filename (cache_base, "posters");
    var previews = GLib.File.new_build_filename (cache_base, "previews");
    try {
        posters.make_directory_with_parents ();
        previews.make_directory_with_parents ();
        // The loader manages files named after the first 16 hex digest digits.
        posters.get_child ("0000000000000001.jpg").replace_contents ("poster".data, null, false,
            GLib.FileCreateFlags.REPLACE_DESTINATION, null);
        previews.get_child ("0000000000000002.jpg").replace_contents ("one".data, null, false,
            GLib.FileCreateFlags.REPLACE_DESTINATION, null);
        previews.get_child ("0000000000000003.jpg").replace_contents ("two".data, null, false,
            GLib.FileCreateFlags.REPLACE_DESTINATION, null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("cache fixture failed: %s", error.message);
    }

    var menu = actions_main_menu (window);
    if (menu == null) {
        assert (window.get_width () > 0 && window.get_width () < 600);
    } else {
        assert (menu.menu_model != null);
        assert (actions_menu_model_has_action (menu.menu_model, "win.preferences"));
    }
    window.activate_action ("preferences", null);
    var first_preferences = actions_find (window, typeof (Kitsune.PreferencesWindow)) as Kitsune.PreferencesWindow;
    assert (first_preferences != null);
    var poster_row = first_preferences.get_template_child (typeof (Kitsune.PreferencesWindow),
        "cache_size_row") as Adw.ActionRow;
    var preview_row = first_preferences.get_template_child (typeof (Kitsune.PreferencesWindow),
        "preview_size_row") as Adw.ActionRow;
    assert (poster_row.subtitle.has_prefix ("1 — "));
    assert (preview_row.subtitle.has_prefix ("2 — "));
    app.activate_action ("preferences", null);
    assert (actions_find (window, typeof (Kitsune.PreferencesWindow)) == first_preferences);
    first_preferences.close ();
    assert (actions_spin_until (() => actions_find (window, typeof (Kitsune.PreferencesWindow)) == null));

    app.activate_action ("about", null);
    var about = actions_find (window, typeof (Adw.AboutDialog)) as Adw.AboutDialog;
    assert (about != null);
    app.activate_action ("about", null);
    assert (actions_find (window, typeof (Adw.AboutDialog)) == about);
    assert (about.application_name == "Kitsune");
    assert (about.application_icon == Kitsune.ApplicationProfile.ID);
    assert (about.version == "2.0.0");
    assert (about.developer_name == "Armatik");
    assert (about.license_type == Gtk.License.GPL_3_0);
    assert (about.website == "https://altlinux.space/armatik/Kitsune");
    assert (about.issue_url == "https://altlinux.space/armatik/Kitsune/issues");
    assert (about.comments == "Libadwaita client for watching anime from AniLiberty");
    assert (actions_open_about_page_in (about, "details"));
    assert (actions_spin_until (() =>
        actions_link (about, "Telegram Channel", "https://t.me/kitsune_linux") != null));
    assert (actions_link (about, "Telegram Channel", "https://t.me/kitsune_linux") != null);
    assert (about.support_url == "https://t.me/kitsune_linux_chat");
    var about_navigation = actions_find_in (about, typeof (Adw.NavigationView)) as Adw.NavigationView;
    assert (about_navigation != null);
    about_navigation.pop ();
    assert (actions_open_about_page_in (about, "acknowledgements"));
    assert (actions_spin_until (() =>
        actions_link (about, "AniLiberty API", "https://aniliberty.top/api/docs/v1") != null));
    assert (actions_link (about, "AniLiberty Website", "https://aniliberty.top") != null);
    assert (actions_link (about, "Telegram", "https://t.me/aniliberty_tv") != null);
    assert (actions_link (about, "VK", "https://vk.com/aniliberty") != null);
    assert (actions_link (about, "More about the team", "https://anilibria.tv/pages/team.php") != null);
    assert (actions_link (about, "Technical support", "https://t.me/Libria911Bot") != null);
    assert (actions_link (about, "Support AniLiberty", "https://aniliberty.top/support") != null);
    string expected_roster = "/AniLiberty team/I League — Council/First — Actor, Lead/Second/Academy/Third — Designer";
    assert (actions_spin_until (() => actions_roster (about) == expected_roster));
    assert (actions_link (about, "Fake", "https://example.invalid") == null);
    about_navigation.pop ();
    assert (actions_open_about_page_in (about, "legal"));
    about.close ();
    assert (actions_spin_until (() => actions_find (window, typeof (Adw.AboutDialog)) == null));
    app.activate_action ("about", null);
    var reopened = actions_find (window, typeof (Adw.AboutDialog)) as Adw.AboutDialog;
    assert (reopened != null && reopened != about);
    assert (actions_roster (reopened) == expected_roster);
    reopened.close ();
    assert (actions_spin_until (() => actions_find (window, typeof (Adw.AboutDialog)) == null));

    assert (window.image_loader.cache_root.get_path () == GLib.Path.build_filename (cache_base, "posters"));
    var release = new Kitsune.Release ();
    release.id = 42;
    release.name.main = "Cache scopes";
    window.show_release (release);
    var release_view = actions_find (window, typeof (Kitsune.ReleaseView)) as Kitsune.ReleaseView;
    assert (release_view != null);
    assert (release_view.image_loader.cache_root.get_path () == GLib.Path.build_filename (cache_base, "posters"));
    assert (release_view.preview_image_loader.cache_root.get_path () == GLib.Path.build_filename (cache_base, "previews"));
    assert (cache_base.has_suffix (Kitsune.ApplicationProfile.STORAGE));

    string[] accels = app.get_accels_for_action ("app.quit");
    assert (accels.length == 1 && accels[0].down () == "<control>q");
    var shortcut = actions_shortcut (window, "<control>q");
    assert (shortcut != null);
    var named = shortcut.get_action () as Gtk.NamedAction;
    assert (named != null && named.action_name == "app.quit");
    assert (named.activate ((Gtk.ShortcutActionFlags) 0, window, null));
    assert (actions_spin_until (() => app.active_window == null));
    assert (app.active_window == null);
}

private void test_application_preferences_about_and_cache_scopes () {
    var server = new ApiTestServer ();
    var app = actions_make_application (server);
    ulong startup = app.startup.connect (() => {
        app.activate_action ("preferences", null);
        app.activate_action ("quit", null);
        assert (app.active_window == null);
    });
    var window = GLib.WeakRef (null);
    GLib.Idle.add (() => {
        window.set (app.active_window);
        exercise_application (app);
        app.quit ();
        return GLib.Source.REMOVE;
    });
    assert (app.run ({}) == 0);
    app.disconnect (startup);
    assert (actions_count_path (server, "GET", "/teams/users") == 1);
    assert (actions_spin_until (() => window.get () == null));
    server.server.remove_handler (null);
}

private class ActionsTokenStore : Object, Kitsune.TokenStore {
    public string? value = null;
    public async string? load () throws Kitsune.TokenStoreError { return value; }
    public async void save (string token) throws Kitsune.TokenStoreError { value = token; }
    public async void clear () throws Kitsune.TokenStoreError { value = null; }
}

private class ActionsFakeBackend : Object, Kitsune.PlayerBackend {
    public string[] calls = {};
    public double position = 240.25;
    public double duration = 1440.0;
    public double volume = 1.0;
    public bool playing = false;
    public GLib.SourceFunc? cleanup_hook = null;
    public Gdk.Paintable? paintable { get { return null; } }
    public bool is_playing { get { return playing; } }
    public void play_uri (string uri) { calls += "play_uri"; playing = true; }
    public void play () { calls += "play"; playing = true; }
    public void pause () { calls += "pause"; playing = false; }
    public void stop () { calls += "stop"; playing = false; }
    public void toggle_play_pause () { playing = !playing; }
    public void seek (double value) { position = value; }
    public double get_position () { return position; }
    public double get_duration () { return duration; }
    public double get_buffered_end () { return -1.0; }
    public double get_volume () { return volume; }
    public void set_volume (double value) { volume = value; }
    public void set_rate (double value) {}
    public void reset_pipeline () {}
    public void cleanup () {
        calls += "cleanup";
        if (cleanup_hook != null) {
            cleanup_hook ();
        }
    }
    public void emit_position () { position_updated ((int) position, (int) duration); }
}

private class ActionsDelayedServer : Object {
    public Soup.Server server;
    public string base_url;
    public int timecode_posts = 0;
    public GLib.SourceFunc? on_timecode = null;
    private Soup.ServerMessage? pending_timecode = null;

    public ActionsDelayedServer () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Delayed-Actions");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~ActionsDelayedServer () {
        release_timecode ();
        server.disconnect ();
    }

    public void release_timecode () {
        if (pending_timecode == null) {
            return;
        }
        var message = pending_timecode;
        pending_timecode = null;
        message.set_status (204, null);
        message.set_response (null, Soup.MemoryUse.COPY, null);
        message.unpause ();
    }

    private static void json (Soup.ServerMessage message, string body) {
        message.set_status (200, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
                                 string path, GLib.HashTable? query) {
        string method = message.get_method ();
        if (path == "/accounts/users/auth/login") {
            json (message, "{\"token\":\"fixture-token\"}");
        } else if (path == "/accounts/users/me/profile") {
            json (message, "{\"id\":7,\"login\":\"fox\",\"nickname\":\"Fox\"}");
        } else if (path == "/accounts/users/me/favorites/ids" ||
                   path == "/accounts/users/me/collections/ids" ||
                   (path == "/accounts/users/me/views/timecodes" && method == "GET")) {
            json (message, "[]");
        } else if (path == "/accounts/users/me/views/timecodes" && method == "POST") {
            timecode_posts++;
            pending_timecode = message;
            if (on_timecode != null) {
                on_timecode ();
            }
            message.pause ();
        } else {
            message.set_status (204, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
        }
    }
}

private int actions_count_path (ApiTestServer server, string method, string path) {
    int count = 0;
    foreach (var request in server.requests) {
        if (request == "%s %s".printf (method, path)) {
            count++;
        }
    }
    return count;
}

private class ActionsWindowFixture : Object {
    public ApiTestServer? server;
    public ActionsDelayedServer? delayed_server;
    public Kitsune.Library library;
    public Kitsune.SyncEngine sync;
    public Kitsune.SessionManager session;
    public Kitsune.Window window;
    public ActionsFakeBackend? backend;
    private string directory;

    public ActionsWindowFixture (ActionsFakeBackend? backend = null, bool delayed = false) {
        try {
            string base_url;
            if (delayed) {
                delayed_server = new ActionsDelayedServer ();
                base_url = delayed_server.base_url;
            } else {
                server = new ApiTestServer ();
                base_url = server.base_url;
            }
            this.backend = backend;
            var transport = new Kitsune.ApiTransport (base_url, "test");
            var client = new Kitsune.ApiClient (transport);
            directory = GLib.DirUtils.make_tmp ("kitsune-actions-XXXXXX");
            var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
                actions_memory_settings_backend ());
            settings.set_boolean ("auto-collections-watch-events", false);
            settings.set_boolean ("auto-collections-idle-scan", false);
            var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-devel");
            if (!paths.data_dir.query_exists ()) {
                paths.data_dir.make_directory_with_parents ();
            }
            if (!paths.cache_dir.query_exists ()) {
                paths.cache_dir.make_directory_with_parents ();
            }
            library = new Kitsune.Library (paths, null, settings);
            var queue = new Kitsune.PendingQueue (paths.data_dir.get_child ("pending_ops.json"));
            sync = new Kitsune.SyncEngine (client, library, queue);
            library.writer = sync;
            session = new Kitsune.SessionManager (client, new ActionsTokenStore (),
                paths.data_dir.get_child ("device_id"), settings, sync);
            sync.set_session (session);
            window = new Kitsune.Window (client,
                new Kitsune.ImageLoader (paths.cache_dir.get_child ("posters")),
                library, settings, session, sync, null, backend) { visible = true };
            bool logged_in = false;
            session.login_with_credentials.begin ("fox", "pw", null, (obj, res) => {
                try {
                    session.login_with_credentials.end (res);
                } catch (GLib.Error error) {
                    GLib.Test.fail_printf ("login failed: %s", error.message);
                }
                logged_in = true;
            });
            assert (actions_spin_until (() => logged_in));
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("fixture setup failed: %s", error.message);
            assert_not_reached ();
        }
    }

    public void cleanup () {
        var reference = GLib.WeakRef (window);
        window = null;
        assert (actions_spin_until (() => reference.get () == null));
        session.close ();
        sync.close ();
        if (delayed_server != null) {
            delayed_server.server.remove_handler (null);
        } else {
            server.server.remove_handler (null);
        }
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    }
}

private bool actions_window_listed (Kitsune.Window window) {
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        if (toplevel == window) {
            return true;
        }
    }
    return false;
}

private Kitsune.Release actions_playable_release () {
    var release = new Kitsune.Release ();
    release.id = 42;
    release.name.main = "Close player";
    var episode = new Kitsune.Episode ();
    episode.id = "episode-42-1";
    episode.ordinal = 1.0;
    episode.duration = 1440;
    episode.hls_720 = "http://127.0.0.1/720.m3u8";
    release.episodes = { episode };
    return release;
}

private void test_window_close_has_one_drain_and_closes_session_sync () {
    var backend = new ActionsFakeBackend ();
    var fixture = new ActionsWindowFixture (backend);
    bool cleanup_before_close = false;
    backend.cleanup_hook = () => {
        cleanup_before_close = fixture.sync.can_dispatch && fixture.session.is_logged_in;
        return false;
    };
    var release = actions_playable_release ();
    fixture.window.play_episode (release, release.episodes[0]);
    backend.emit_position ();
    fixture.window.close ();
    fixture.window.close ();
    assert (actions_spin_until (() =>
        actions_count_path (fixture.server, "POST", "/accounts/users/me/views/timecodes") == 1 &&
        fixture.sync.queue_size == 0 && !fixture.sync.can_dispatch));
    assert (cleanup_before_close);
    assert (fixture.library.positions.get_position (42, 1.0) == 240.2);
    bool cleaned_up = false;
    foreach (var call in backend.calls) {
        if (call == "cleanup") {
            cleaned_up = true;
        }
    }
    assert (cleaned_up);
    assert (!fixture.sync.favorite_added (9));
    backend.cleanup_hook = null;
    fixture.cleanup ();
}

private void test_repeated_close_while_paused_does_not_start_second_flush () {
    var fixture = new ActionsWindowFixture (null, true);
    fixture.delayed_server.on_timecode = () => {
        fixture.sync.pause ();
        return false;
    };
    fixture.sync.pause ();
    assert (fixture.library.save_position (42, 1.0, 240.0, "episode-42-1"));
    fixture.sync.resume ();
    fixture.window.close ();
    assert (actions_spin_until (() => fixture.delayed_server.timecode_posts == 1));
    assert (!fixture.sync.can_dispatch);
    fixture.window.close ();
    actions_spin_until (() => false, 100);
    assert (fixture.delayed_server.timecode_posts == 1);
    assert (actions_window_listed (fixture.window));
    assert (fixture.sync.queue_size == 1);

    fixture.delayed_server.release_timecode ();
    assert (actions_spin_until (() => !actions_window_listed (fixture.window)));
    assert (fixture.delayed_server.timecode_posts == 1);
    assert (!fixture.sync.can_dispatch);
    fixture.delayed_server.on_timecode = null;
    fixture.cleanup ();
}

public int run_tests (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    Adw.init ();

    Test.add_func ("/application/actions-about-preferences-caches",
        test_application_preferences_about_and_cache_scopes);
    Test.add_func ("/window/action-close-one-drain", test_window_close_has_one_drain_and_closes_session_sync);
    Test.add_func ("/window/action-close-paused-guard", test_repeated_close_while_paused_does_not_start_second_flush);
    return Test.run ();
}
