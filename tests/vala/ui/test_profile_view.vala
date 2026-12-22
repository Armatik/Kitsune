// SPDX-License-Identifier: GPL-3.0-or-later

// GMemorySettingsBackend is not bound in the glib-2.0 vapi; bind the public
// GIO constructor directly. The harness must pass -X -DG_SETTINGS_ENABLE_BACKEND.
[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

private class FakeTokenStore : Object, Kitsune.TokenStore {
    public string? value = null;

    public async string? load () throws Kitsune.TokenStoreError {
        return value;
    }

    public async void save (string token) throws Kitsune.TokenStoreError {
        value = token;
    }

    public async void clear () throws Kitsune.TokenStoreError {
        value = null;
    }
}

private uint8[] avatar_png_bytes () {
    return GLib.Base64.decode ("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==");
}

private class ProfileEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal string[] requests = {};
    internal string favorites_json = "[]";
    internal string timecodes_json = "[]";
    internal string collections_json = "[]";
    internal string profile_json =
        "{\"id\":7,\"login\":\"fox\",\"nickname\":\"Fox\",\"email\":\"fox@example.com\",\"created_at\":\"2020-05-15T10:00:00Z\"}";
    internal bool fail_mutations = false;
    internal bool fail_gets = false;
    internal bool hold_avatar = false;
    private Soup.ServerMessage? pending_avatar = null;

    internal ProfileEndpoints () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Profile-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~ProfileEndpoints () {
        server.disconnect ();
    }

    internal void release_avatar () {
        if (pending_avatar != null) {
            var message = pending_avatar;
            pending_avatar = null;
            message.set_status (200, null);
            message.set_response ("image/png", Soup.MemoryUse.COPY, avatar_png_bytes ());
            server.unpause_message (message);
        }
    }

    internal bool throttle_history;

    internal int count_path (string method, string path) {
        int count = 0;
        foreach (var request in requests) {
            if (request == "%s %s".printf (method, path)) {
                count++;
            }
        }
        return count;
    }

    internal int non_get_count () {
        int count = 0;
        foreach (var request in requests) {
            if (!request.has_prefix ("GET ")) {
                count++;
            }
        }
        return count;
    }

    private static void respond (Soup.ServerMessage message, uint status, string body) {
        message.set_status (status, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        var method = message.get_method ();
        requests += "%s %s".printf (method, path);
        if (path == "/avatar.png" || path == "/slow-avatar.png") {
            if (hold_avatar) {
                server.pause_message (message);
                pending_avatar = message;
                return;
            }
            message.set_status (200, null);
            message.set_response ("image/png", Soup.MemoryUse.COPY, avatar_png_bytes ());
            return;
        }
        if (method != "GET" && fail_mutations) {
            message.set_status (500, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            return;
        }
        if (method == "GET" && fail_gets && path.has_prefix ("/accounts/")) {
            message.set_status (500, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            return;
        }
        if (throttle_history && path == "/accounts/users/me/views/history") {
            throttle_history = false;
            message.get_response_headers ().replace ("Retry-After", "2");
            respond (message, 429, "{}");
            return;
        }
        if (path == "/accounts/users/auth/login") {
            respond (message, 200, "{\"token\":\"fixture-token\"}");
            return;
        }
        if (path == "/accounts/users/auth/logout") {
            message.set_status (204, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            return;
        }
        if (path == "/accounts/users/me/profile") {
            respond (message, 200, profile_json);
            return;
        }
        if (path == "/accounts/users/me/favorites/ids") {
            respond (message, 200, favorites_json);
            return;
        }
        if (path == "/accounts/users/me/collections/ids") {
            respond (message, 200, collections_json);
            return;
        }
        if (path == "/accounts/users/me/views/history") {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                """{"data":[],"meta":{"pagination":{"current_page":1,"total_pages":1,"total":0}}}""".data);
            return;
        }
        if (path == "/accounts/users/me/views/timecodes") {
            respond (message, 200, timecodes_json);
            return;
        }
        if (path.has_prefix ("/anime/releases/")) {
            int id = int.parse (path.substring ("/anime/releases/".length));
            string body = """{"id":%d,"alias":"release-%d","name":{"main":"Fixture"},"episodes":[],"members":[],"torrents":[]}""".printf (id, id);
            respond (message, 200, body);
            return;
        }
        if (method == "POST" || method == "DELETE") {
            message.set_status (204, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            return;
        }
        message.set_status (404, null);
    }
}

private class ProfileFixture : Object {
    public string directory;
    public ProfileEndpoints endpoints;
    public Kitsune.ApiTransport transport;
    public Kitsune.ApiClient client;
    public Kitsune.Library library;
    public Kitsune.PendingQueue queue;
    public Kitsune.SyncEngine engine;
    public Kitsune.SessionManager session;
    public Kitsune.ImageLoader image_loader;
    public FakeTokenStore store;
    public GLib.Settings settings;

    public ProfileFixture () {
        try {
            directory = GLib.DirUtils.make_tmp ("kitsune-profile-XXXXXX");
            endpoints = new ProfileEndpoints ();
            transport = new Kitsune.ApiTransport (endpoints.base_url, "test");
            client = new Kitsune.ApiClient (transport);
            settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, new_memory_settings_backend ());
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
            queue = new Kitsune.PendingQueue (paths.data_dir.get_child ("pending_ops.json"));
            engine = new Kitsune.SyncEngine (client, library, queue);
            image_loader = new Kitsune.ImageLoader (paths.cache_dir.get_child ("images"));
            library.writer = engine;
            store = new FakeTokenStore ();
            session = new Kitsune.SessionManager (client, store,
                paths.data_dir.get_child ("device_id"), settings, engine);
            engine.set_session (session);
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("fixture setup failed: %s", error.message);
            assert_not_reached ();
        }
    }

    ~ProfileFixture () {
        session.close ();
        engine.close ();
        remove_tree (GLib.File.new_for_path (directory));
    }

    public void login () {
        bool done = false;
        session.login_with_credentials.begin ("fox", "pw", null, (obj, res) => {
            try {
                session.login_with_credentials.end (res);
            } catch (GLib.Error error) {
                GLib.Test.fail_printf ("login failed: %s", error.message);
            }
            done = true;
        });
        assert (spin_until (() => done));
        assert (session.is_logged_in);
    }
}

private void remove_tree (GLib.File file) {
    if (!file.query_exists ()) {
        return;
    }
    if (file.query_file_type (GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS) == GLib.FileType.DIRECTORY) {
        try {
            var enumerator = file.enumerate_children ("standard::name", GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
            GLib.FileInfo? info;
            while ((info = enumerator.next_file (null)) != null) {
                remove_tree (file.get_child (info.get_name ()));
            }
        } catch (GLib.Error error) {
        }
    }
    try {
        file.delete ();
    } catch (GLib.Error error) {
    }
}

private int critical_count = 0;

private void count_critical (string? domain, GLib.LogLevelFlags level, string message) {
    if ((level & (GLib.LogLevelFlags.LEVEL_CRITICAL | GLib.LogLevelFlags.LEVEL_ERROR)) != 0) {
        critical_count++;
    }
    GLib.Log.default_handler (domain, level, message);
}

private bool spin_until (owned GLib.SourceFunc condition, int timeout_ms = 8000) {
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

private Gtk.Widget? find_descendant (Gtk.Widget root, GLib.Type type) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type) {
            return child;
        }
        var found = find_descendant (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Label? find_label (Gtk.Widget root, string text) {
    var label = root as Gtk.Label;
    if (label != null && label.label == text) {
        return label;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_label (child, text);
        if (found != null) {
            return found;
        }
    }
    return null;
}

// FlowBox wraps appended widgets into FlowBoxChild cells.
private Gtk.Button? flowbox_button (Gtk.Widget cell) {
    var wrap = cell as Gtk.FlowBoxChild;
    return (wrap != null ? wrap.child : cell) as Gtk.Button;
}

private Gtk.FlowBox? collections_flow (Kitsune.ProfileView view) {
    return find_descendant (view, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
}

// Each collection card is Button -> Box[icon, count_label, title_label].
// The title carries caption+dim-label; the count is its previous sibling.
private Gtk.Label? card_count_label (Kitsune.ProfileView view, string tag_id) {
    var flow = collections_flow (view);
    for (var child = flow.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = flowbox_button (child);
        if (button == null) {
            continue;
        }
        var box = button.child as Gtk.Box;
        if (box == null) {
            continue;
        }
        for (var item = box.get_first_child (); item != null; item = item.get_next_sibling ()) {
            var title = item as Gtk.Label;
            if (title != null && title.has_css_class ("caption") && title.has_css_class ("dim-label")) {
                var tag = Kitsune.TagStyle.collection_name (tag_id);
                if (tag_id == "favorites") {
                    tag = "Favorites";
                }
                if (title.label == tag) {
                    return item.get_prev_sibling () as Gtk.Label;
                }
            }
        }
    }
    return null;
}

private Gtk.Box[] total_cards (Gtk.Widget root) {
    Gtk.Box[] cards = {};
    var box = root as Gtk.Box;
    if (box != null && box.has_css_class ("total-card")) {
        cards += box;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        foreach (var found in total_cards (child)) {
            cards += found;
        }
    }
    return cards;
}

private Gtk.Button? button_by_tooltip (Gtk.Widget root, string tooltip) {
    var button = root as Gtk.Button;
    if (button != null && button.tooltip_text == tooltip) {
        return button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = button_by_tooltip (child, tooltip);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? button_by_label (Gtk.Widget root, string label) {
    var button = root as Gtk.Button;
    if (button != null && button.get_label () == label) {
        return button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = button_by_label (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Adw.AlertDialog? find_alert_dialog (Gtk.Widget host) {
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        var dialog = find_descendant (toplevel, typeof (Adw.AlertDialog)) as Adw.AlertDialog;
        if (dialog != null) {
            return dialog;
        }
    }
    return find_descendant (host, typeof (Adw.AlertDialog)) as Adw.AlertDialog;
}

private Gtk.Window host_view (Gtk.Widget view, int width = 800, int height = 900) {
    var window = new Gtk.Window () { default_width = width, default_height = height };
    window.child = view;
    window.present ();
    return window;
}

private Kitsune.User fixture_user () {
    var user = new Kitsune.User ();
    user.id = 7;
    user.login = "fox";
    user.nickname = "Fox";
    user.email = "fox@example.com";
    user.created_at = "2020-05-15T10:00:00Z";
    return user;
}

private void test_template_binds_and_user_labels () {
    critical_count = 0;
    var f = new ProfileFixture ();
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);
    assert (spin_until (() => view.get_realized ()));

    view.update_profile (fixture_user ());
    assert (find_label (view, "Fox") != null);
    assert (find_label (view, "fox@example.com") != null);
    assert (find_label (view, "Member since May 2020") != null);
    assert (find_descendant (view, typeof (Adw.Avatar)) != null);
    assert (find_descendant (view, typeof (Gtk.Overlay)) == null);
    assert (find_descendant (view, typeof (Gtk.Picture)) == null);
    assert (find_css_box (view, "profile-card") == null);
    var clamp = find_descendant (view, typeof (Adw.Clamp)) as Adw.Clamp;
    assert (clamp.child is Gtk.Box);
    assert (clamp.child.get_parent () == clamp);

    view.update_profile (null);
    assert (find_label (view, "Fox") == null);
    assert (find_label (view, "fox@example.com") == null);
    assert (find_label (view, "Member since May 2020") == null);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_profile_avatar_loads_and_ignores_late_results () {
    critical_count = 0;
    var f = new ProfileFixture ();
    GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", f.endpoints.base_url, true);
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);
    var avatar = find_descendant (view, typeof (Adw.Avatar)) as Adw.Avatar;
    assert (avatar != null);

    var first = fixture_user ();
    first.avatar = f.endpoints.base_url + "/avatar.png";
    view.update_profile (first);
    assert (spin_until (() => avatar.custom_image != null));
    assert (avatar.text == "Fox");
    // A personal avatar must not become a poster cache entry. The same
    // path can identify a different image in a subsequent account.
    assert (f.image_loader.memory_bytes == 0);
    assert (!f.image_loader.cache_root.query_exists ());
    var another = fixture_user ();
    another.id = 8;
    another.avatar = first.avatar;
    view.update_profile (another);
    assert (spin_until (() => avatar.custom_image != null));
    assert (f.endpoints.count_path ("GET", "/avatar.png") == 2);

    f.endpoints.hold_avatar = true;
    first.avatar = f.endpoints.base_url + "/slow-avatar.png";
    view.update_profile (first);
    assert (avatar.custom_image == null);
    assert (spin_until (() => f.endpoints.count_path ("GET", "/slow-avatar.png") == 1));
    var second = fixture_user ();
    second.nickname = "Raccoon";
    view.update_profile (second);
    f.endpoints.hold_avatar = false;
    f.endpoints.release_avatar ();
    spin_until (() => false, 100);
    assert (avatar.custom_image == null);
    assert (avatar.text == "Raccoon");

    f.endpoints.hold_avatar = true;
    first.avatar = f.endpoints.base_url + "/slow-avatar.png";
    view.update_profile (first);
    assert (spin_until (() => f.endpoints.count_path ("GET", "/slow-avatar.png") == 2));
    window.child = null;
    view.dispose ();
    f.endpoints.hold_avatar = false;
    f.endpoints.release_avatar ();
    spin_until (() => false, 100);
    GLib.Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
    assert (critical_count == 0);
    window.destroy ();
}

private void test_collection_counts_total_and_completed () {
    critical_count = 0;
    var f = new ProfileFixture ();
    assert (f.library.set_membership ("favorites", 1, true));
    assert (f.library.set_membership ("favorites", 2, true));
    assert (f.library.set_membership ("watching", 3, true));
    assert (f.library.set_membership ("watched", 4, true));
    assert (f.library.set_membership ("watched", 5, true));
    assert (f.library.set_membership ("watched", 6, true));
    assert (f.library.mark_completed (7, 1.0, "episode-7"));
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);
    view.refresh_counts ();

    var flow = collections_flow (view);
    assert (flow != null);
    int cards = 0;
    for (var child = flow.get_first_child (); child != null; child = child.get_next_sibling ()) {
        cards++;
    }
    assert (cards == 6);
    assert (card_count_label (view, "favorites").get_text () == "2");
    assert (card_count_label (view, "watching").get_text () == "1");
    assert (card_count_label (view, "watched").get_text () == "3");
    assert (card_count_label (view, "planned").get_text () == "0");
    assert (card_count_label (view, "postponed").get_text () == "0");
    assert (card_count_label (view, "abandoned").get_text () == "0");

    var totals = total_cards (view);
    assert (totals.length == 2);
    var total_value = totals[0].get_first_child () as Gtk.Label;
    var episodes_value = totals[1].get_first_child () as Gtk.Label;
    assert (total_value.get_text () == "6");
    assert (episodes_value.get_text () == "1");
    assert (critical_count == 0);
    window.destroy ();
}

private void test_collection_click_emits_navigate_tag () {
    critical_count = 0;
    var f = new ProfileFixture ();
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);
    Kitsune.Tag? navigated = null;
    view.navigate_tag.connect ((tag) => { navigated = tag; });
    var flow = collections_flow (view);
    Gtk.Button? favorites_button = null;
    for (var child = flow.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = flowbox_button (child);
        if (button != null && find_label (button, "Favorites") != null) {
            favorites_button = button;
        }
    }
    assert (favorites_button != null);
    favorites_button.clicked ();
    assert (navigated != null && navigated.id == "favorites");
    assert (critical_count == 0);
    window.destroy ();
}

private void test_private_queue_error_is_redacted () {
    var f = new ProfileFixture ();
    f.login ();
    f.engine.pause ();
    assert (f.engine.favorite_added (101));
    try {
        var op = f.queue.peek_ready (double.MAX)[0];
        f.queue.mark_failure (op.id, "HTTP 500: confidential-fixture-details");
    } catch (Error error) {
        assert_not_reached ();
    }
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);
    assert (find_label_containing (view, "confidential-fixture-details") == null);
    assert (find_label (view, "Unknown error") != null);
    window.destroy ();
}

private void test_rate_limit_countdown () {
    critical_count = 0;
    var f = new ProfileFixture ();
    f.login ();
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);
    var button = button_by_tooltip (view, "Sync now");
    f.endpoints.throttle_history = true;
    button.clicked ();
    assert (spin_until (() => f.transport.retry_after_seconds > 0));
    assert (button.child is Adw.Spinner);
    var label = find_label_containing (view, "Retrying in 2 s.");
    assert (label != null && label.visible && !button.sensitive);
    assert (spin_until (() => label.label.contains ("Retrying in 1 s.")));
    assert (!button.sensitive);
    assert (spin_until (() => !label.visible && button.sensitive));
    assert (!(button.child is Adw.Spinner) && f.engine.last_full > 0);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/views/history") == 2);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == 1);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/collections/ids") == 1);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_ambiguous_collection_status () {
    critical_count = 0;
    var f = new ProfileFixture ();
    f.login ();
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);
    var sync_button = button_by_tooltip (view, "Sync now");
    sync_button.clicked ();
    assert (spin_until (() => sync_button.sensitive && f.engine.last_full > 0));
    f.endpoints.collections_json = """[[42,"WATCHED"],[42,"WATCHING"]]""";
    sync_button.clicked ();
    assert (spin_until (() => sync_button.sensitive && f.engine.collections_paused));
    var label = find_label_containing (view, "Collection sync paused");
    assert (label != null && label.visible);
    capture_profiles_if_requested (f);
    f.endpoints.collections_json = "[]";
    sync_button.clicked ();
    assert (spin_until (() => sync_button.sensitive && !f.engine.collections_paused));
    assert (!label.visible);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_pending_error_retry_visibility_and_attempts () {
    critical_count = 0;
    var f = new ProfileFixture ();
    f.login ();
    f.endpoints.fail_mutations = true;
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);

    assert (f.engine.favorite_added (101));
    assert (spin_until (() => find_label (view, "1 operation waiting to sync") != null));
    var pending_row = find_label (view, "1 operation waiting to sync").get_parent ();
    assert (pending_row.visible);

    assert (spin_until (() => f.engine.queue_has_errors));
    var error_row = find_label (view, "Last error:").get_parent ();
    var retry = button_by_label (view, "Retry now");
    assert (spin_until (() => error_row.visible && retry.visible));
    assert (f.engine.queue_size == 1);
    var ops = f.queue.peek_ready (GLib.get_real_time () / 1e6 + 1e9);
    assert (ops.length == 1 && ops[0].attempt_count == 1);
    assert (f.endpoints.count_path ("POST", "/accounts/users/me/favorites") == 1);

    // Retry keeps the failure counter (a reset-to-zero would show 1 again
    // after the second failed dispatch, not 2) and triggers a new request.
    retry.clicked ();
    assert (spin_until (() => f.endpoints.count_path ("POST", "/accounts/users/me/favorites") == 2));
    ops = f.queue.peek_ready (GLib.get_real_time () / 1e6 + 1e9);
    assert (ops.length == 1 && ops[0].attempt_count == 2);

    f.endpoints.fail_mutations = false;
    retry.clicked ();
    assert (spin_until (() => f.engine.queue_size == 0));
    assert (spin_until (() => !pending_row.visible && !error_row.visible && !retry.visible));
    assert (critical_count == 0);
    window.destroy ();
}

private Gtk.Label? find_label_containing (Gtk.Widget root, string substring) {
    var label = root as Gtk.Label;
    if (label != null && label.label.contains (substring)) {
        return label;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_label_containing (child, substring);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void capture_sync_profile (ProfileFixture fixture, bool narrow, string output) {
    var view = new Kitsune.ProfileView (fixture.session, fixture.engine, fixture.library, fixture.image_loader);
    view.update_profile (fixture_user ());
    view.set_narrow (narrow);
    int width = narrow ? 360 : 800;
    var window = host_view (view, width, narrow ? 780 : 860);
    window.title = "Kitsune";
    assert (spin_until (() => view.get_mapped () && view.get_allocated_width () >= width));
    var detail = view.get_template_child (typeof (Kitsune.ProfileView), "sync_detail_label") as Gtk.Label;
    assert (detail != null && detail.visible == Kitsune.ApplicationProfile.DEVELOPMENT);
    if (detail.visible) {
        assert (spin_until (() => detail.get_allocated_height () > 0));
    }
    int minimum;
    view.measure (Gtk.Orientation.HORIZONTAL, -1, out minimum, null, null, null);
    assert (minimum <= width);
    if (Kitsune.ApplicationProfile.DEVELOPMENT && !narrow) {
        var toggle = view.get_template_child (typeof (Kitsune.ProfileView), "diagnostics_button") as Gtk.ToggleButton;
        var label = view.get_template_child (typeof (Kitsune.ProfileView), "diagnostics_label") as Gtk.Label;
        var details = label.get_parent () as Gtk.Revealer;
        assert (toggle != null && details != null && !details.reveal_child);
        toggle.active = true;
        assert (spin_until (() => details.child_revealed));
        spin_until (() => false, 50);
    }
    var paintable = new Gtk.WidgetPaintable (window);
    var snapshot = new Gtk.Snapshot ();
    paintable.snapshot (snapshot, window.get_width (), window.get_height ());
    var node = snapshot.to_node ();
    assert (node != null);
    var renderer = new Gsk.CairoRenderer ();
    assert (renderer.realize_for_display (Gdk.Display.get_default ()));
    var texture = renderer.render_texture (node, null);
    assert (texture.save_to_png (output));
    Test.message ("Profile %d x %d scale %d", window.get_width (), window.get_height (),
        window.get_scale_factor ());
    renderer.unrealize ();
    window.destroy ();
}

private void capture_profiles_if_requested (ProfileFixture fixture) {
    string? capture = Environment.get_variable ("KITSUNE_PROFILE_CAPTURE");
    if (capture != null) {
        if (fixture.engine.collections_paused) {
            capture += "-collections-paused";
        }
        var localedir = Environment.get_variable ("KITSUNE_PROFILE_LOCALEDIR");
        if (localedir != null) {
            assert (Intl.setlocale (LocaleCategory.ALL, "ru_RU.UTF-8") != null);
            Intl.bindtextdomain ("kitsune", localedir);
            Intl.bind_textdomain_codeset ("kitsune", "UTF-8");
            Intl.textdomain ("kitsune");
        }
        capture_sync_profile (fixture, false, capture + "-wide.png");
        capture_sync_profile (fixture, true, capture + "-narrow.png");
        Intl.setlocale (LocaleCategory.ALL, "C");
    }
}

private void test_sync_spinner_restores_on_success_and_failure () {
    critical_count = 0;
    var f = new ProfileFixture ();
    f.login ();
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);
    var sync_button = button_by_tooltip (view, "Sync now");
    assert (sync_button != null);

    sync_button.clicked ();
    assert (sync_button.child is Adw.Spinner);
    assert (!sync_button.sensitive);
    assert (spin_until (() => !(sync_button.child is Adw.Spinner)));
    assert (sync_button.sensitive);
    assert (sync_button.get_icon_name () == "net.armatik.Kitsune.update-symbolic");
    var synced_label = find_label_containing (view, "Synced at ");
    assert (synced_label != null);
    bool development = Kitsune.ApplicationProfile.DEVELOPMENT;
    var last = new DateTime.from_unix_local ((int64) f.engine.last_sync);
    assert (synced_label.label == "Synced at " + last.format (development ? "%H:%M:%S" : "%H:%M"));
    var detail = view.get_template_child (typeof (Kitsune.ProfileView), "sync_detail_label") as Gtk.Label;
    assert (detail.visible == development);
    var full = new DateTime.from_unix_local ((int64) f.engine.last_full);
    string full_line = "Full sync · " + full.format ("%x %H:%M:%S");
    assert (detail.label == (development ? full_line : ""));
    bool light_done = false;
    f.engine.pull_from_server.begin ((obj, res) => {
        light_done = f.engine.pull_from_server.end (res);
    });
    assert (spin_until (() => light_done));
    var quick = new DateTime.from_unix_local ((int64) f.engine.last_light);
    string quick_line = "Quick sync · " + quick.format ("%x %H:%M:%S");
    assert (detail.visible == development);
    assert (detail.label == (development ? full_line + "\n" + quick_line : ""));
    string last_sync_time = synced_label.label;
    assert ((find_label_containing (view, "HTTP requests") != null) == Kitsune.ApplicationProfile.DEVELOPMENT);
    var toggle = view.get_template_child (typeof (Kitsune.ProfileView), "diagnostics_button") as Gtk.ToggleButton;
    assert (toggle.visible == Kitsune.ApplicationProfile.DEVELOPMENT && !toggle.active);
    if (toggle.visible) {
        toggle.active = true;
        assert (find_label_containing (view, "HTTP requests " +
            f.transport.scheduler.dispatched.to_string ()) != null);
        toggle.active = false;
    }
    capture_profiles_if_requested (f);

    f.endpoints.fail_gets = true;
    sync_button.clicked ();
    assert (sync_button.child is Adw.Spinner);
    assert (spin_until (() => !(sync_button.child is Adw.Spinner)));
    assert (sync_button.sensitive);
    assert (sync_button.get_icon_name () == "net.armatik.Kitsune.update-symbolic");
    assert (find_label_containing (view, "Synced at ").label == last_sync_time);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_large_profile_import_keeps_main_context_live () {
    var f = new ProfileFixture ();
    f.login ();
    f.engine.pause ();
    const int count = 10000;
    string[] ids = {};
    Kitsune.EpisodeIndexEntry[] entries = {};
    var body = new StringBuilder ("[");
    for (int i = 0; i < count; i++) {
        string id = "ep-" + i.to_string ();
        ids += id;
        entries += new Kitsune.EpisodeIndexEntry (1000 + (i / 10), 1 + (i % 10));
        if (i > 0) { body.append (","); }
        body.append_printf ("[\"%s\",45,false]", id);
    }
    body.append ("]");
    f.endpoints.timecodes_json = body.str;
    try {
        f.library.episode_index.save (new Kitsune.EpisodeIndexSnapshot (ids, entries));
        FileUtils.set_contents (f.library.paths.data_dir.get_child ("reindexed_user_id").get_path (), "7");
    } catch (Error error) {
        assert_not_reached ();
    }
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view, 360, 780);
    var button = button_by_tooltip (view, "Sync now");
    assert (spin_until (() => view.get_mapped ()));
    int64 parse = 0;
    int64 heartbeat = 0;
    int64 last = get_monotonic_time ();
    int64 start = last;
    int turns = 0;
    int frames = 0;
    var handler = f.transport.notify["last-parse-us"].connect (() => {
        parse = int64.max (parse, f.transport.last_parse_us);
    });
    uint tick = view.add_tick_callback ((widget, clock) => {
        frames++;
        return Source.CONTINUE;
    });
    uint timer = Timeout.add (2, () => {
        int64 now = get_monotonic_time ();
        heartbeat = int64.max (heartbeat, now - last);
        last = now;
        turns++;
        return Source.CONTINUE;
    });
    button.clicked ();
    assert (button.child is Adw.Spinner);
    assert (spin_until (() => !(button.child is Adw.Spinner)));
    int64 end = get_monotonic_time ();
    view.remove_tick_callback (tick);
    Source.remove (timer);
    f.transport.disconnect (handler);
    assert (f.engine.last_full > 0);
    assert (f.library.positions.snapshot ().size == count);
    assert (turns > 0 && parse > 0);
    Test.message ("GTK import %d, %.1f ms total, longest JSON %.1f ms, %.1f ms max main-loop gap, %d ticks",
        count, (end - start) / 1000.0, parse / 1000.0, int64.max (heartbeat, end - last) / 1000.0, frames);
    window.destroy ();
}

private void test_reset_confirmation_wipes_and_pulls_server () {
    critical_count = 0;
    var f = new ProfileFixture ();
    f.login ();
    assert (f.library.set_membership ("favorites", 1, true));
    f.endpoints.favorites_json = "[2]";
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);

    var clear_button = button_by_tooltip (view, "Clear local data");
    assert (clear_button != null);
    clear_button.clicked ();
    var dialog = find_alert_dialog (view);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "cancel");
    dialog.close ();
    assert (f.library.tags_snapshot ().release_ids_for_tag ("favorites").length == 1);

    clear_button.clicked ();
    dialog = find_alert_dialog (view);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    assert (spin_until (() => {
        var ids = f.library.tags_snapshot ().release_ids_for_tag ("favorites");
        return ids.length == 1 && ids[0] == 2;
    }));
    assert (f.engine.queue_size == 0);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_logout_confirmation_clears_session_and_data () {
    critical_count = 0;
    var f = new ProfileFixture ();
    f.login ();
    assert (f.library.set_membership ("favorites", 1, true));
    f.endpoints.fail_mutations = true;
    assert (f.engine.favorite_added (101));
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);
    view.update_profile (f.session.user);
    bool logged_out_emitted = false;
    view.logged_out.connect (() => { logged_out_emitted = true; });

    var logout_button = button_by_label (view, "Log out");
    assert (logout_button != null);
    logout_button.clicked ();
    var dialog = find_alert_dialog (view);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "cancel");
    dialog.close ();
    assert (f.session.is_logged_in);

    logout_button.clicked ();
    dialog = find_alert_dialog (view);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    assert (spin_until (() => !f.session.is_logged_in));
    assert (spin_until (() => logged_out_emitted));
    assert (find_label (view, "Fox") == null);
    assert (f.library.tags_snapshot ().release_ids_for_tag ("favorites").length == 0);
    assert (f.engine.queue_size == 0);
    assert (f.settings.get_int ("last-user-id") == 0);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_narrow_mode_layout_at_360 () {
    critical_count = 0;
    var f = new ProfileFixture ();
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    // Gtk.Fixed allocates the child at its natural/requested width, immune
    // to the toplevel's WM-less natural sizing under Xwayland.
    var window = new Gtk.Window () { default_width = 400, default_height = 720 };
    var fixed = new Gtk.Fixed ();
    fixed.put (view, 0, 0);
    window.child = fixed;
    window.present ();
    assert (spin_until (() => view.get_realized ()));

    var avatar = find_descendant (view, typeof (Adw.Avatar)) as Adw.Avatar;
    int original_size = avatar.size;
    view.set_narrow (true);
    assert (view.has_css_class ("profile-narrow") && avatar.size < original_size);
    assert (find_css_box (view, "profile-card") == null);
    var clamp = find_descendant (view, typeof (Adw.Clamp)) as Adw.Clamp;
    assert (clamp.child is Gtk.Box);
    assert (clamp.child.get_parent () == clamp);
    assert (clamp.margin_bottom == 72);
    assert (clamp.margin_start == 0 && clamp.margin_end == 0 && clamp.margin_top == 0);
    assert (clamp.maximum_size > 100000);
    // No horizontal overflow at 360px: the content's minimum width fits,
    // and allocated at exactly 360px every block stays inside. (Under
    // Xwayland without a WM the toplevel keeps its natural size, so the
    // view is allocated directly instead of relying on default-width.)
    int min_width, nat_width;
    view.measure (Gtk.Orientation.HORIZONTAL, -1, out min_width, out nat_width, null, null);
    assert (min_width <= 360);
    view.set_size_request (360, -1);
    assert (spin_until (() => view.get_allocated_width () == 360));
    var flow = collections_flow (view);
    assert (flow.get_allocated_width () <= 360);
    assert (clamp.get_allocated_width () <= 360);

    view.set_size_request (-1, -1);
    view.set_narrow (false);
    assert (!view.has_css_class ("profile-narrow") && avatar.size == original_size);
    assert (clamp.margin_start == 16 && clamp.margin_end == 16);
    assert (clamp.margin_top == 20 && clamp.margin_bottom == 20);
    assert (clamp.maximum_size == 520);
    assert (critical_count == 0);
    window.destroy ();
}

private Gtk.Box? find_css_box (Gtk.Widget root, string css_class) {
    var box = root as Gtk.Box;
    if (box != null && box.has_css_class (css_class)) {
        return box;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_css_box (child, css_class);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void test_profile_lifetime () {
    var f = new ProfileFixture ();
    f.login ();
    Kitsune.ProfileView? view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var reference = WeakRef (view);
    view = null;
    assert (spin_until (() => reference.get () == null));
}

private void test_dispose_disconnects_sync_handlers () {
    critical_count = 0;
    var f = new ProfileFixture ();
    f.login ();
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);
    assert (spin_until (() => view.get_realized ()));
    // Explicit dispose requires an unparented widget (parents hold a ref).
    window.child = null;
    view.dispose ();
    // Signals after dispose must not touch the torn-down template children.
    assert (f.engine.favorite_added (102));
    assert (spin_until (() => f.engine.queue_size >= 0));
    f.engine.queue_changed (f.engine.queue_size);
    f.engine.sync_complete (true);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_manual_sync_applies_server_state_without_writes () {
    critical_count = 0;
    var f = new ProfileFixture ();
    assert (f.library.set_membership ("favorites", 1, true));
    assert (f.library.set_membership ("watching", 11, true));
    f.settings.set_int ("last-user-id", 7);
    f.login ();
    assert (!f.engine.awaiting_import);
    f.endpoints.favorites_json = "[]";
    f.endpoints.collections_json = "[[11,\"WATCHED\"]]";
    var view = new Kitsune.ProfileView (f.session, f.engine, f.library, f.image_loader);
    var window = host_view (view);
    var sync_button = button_by_tooltip (view, "Sync now");
    assert (sync_button != null);
    var mutations_before_sync = f.endpoints.non_get_count ();

    sync_button.clicked ();
    assert (spin_until (() => find_label_containing (view, "Synced at ") != null));
    assert (spin_until (() => {
        var watching = f.library.tags_snapshot ().release_ids_for_tag ("watching");
        var watched = f.library.tags_snapshot ().release_ids_for_tag ("watched");
        return !f.library.is_favorited (1) && watching.length == 0
            && watched.length == 1 && watched[0] == 11;
    }));
    assert (f.engine.queue_size == 0);
    assert (f.endpoints.non_get_count () == mutations_before_sync);
    assert (critical_count == 0);
    window.destroy ();
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    GLib.Log.set_default_handler (count_critical);
    Gtk.init ();
    Adw.init ();
    // Month names in "Member since %B %Y" must be deterministic across host
    // locales (the dev host runs ru_RU.UTF-8); Gtk.init resets LC_ALL from
    // the environment, so pin the locale afterwards.
    GLib.Intl.setlocale (GLib.LocaleCategory.ALL, "C");
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/profile/template-user-labels", test_template_binds_and_user_labels);
    Test.add_func ("/profile/avatar-generation-dispose", test_profile_avatar_loads_and_ignores_late_results);
    Test.add_func ("/profile/counts-total-completed", test_collection_counts_total_and_completed);
    Test.add_func ("/profile/navigate-tag", test_collection_click_emits_navigate_tag);
    Test.add_func ("/profile/redact-queue-details", test_private_queue_error_is_redacted);
    Test.add_func ("/profile/pending-error-retry", test_pending_error_retry_visibility_and_attempts);
    Test.add_func ("/profile/rate-limit-countdown", test_rate_limit_countdown);
    Test.add_func ("/profile/collection-sync-paused", test_ambiguous_collection_status);
    Test.add_func ("/profile/large-import", test_large_profile_import_keeps_main_context_live);
    Test.add_func ("/profile/sync-spinner", test_sync_spinner_restores_on_success_and_failure);
    Test.add_func ("/profile/reset-confirmation", test_reset_confirmation_wipes_and_pulls_server);
    Test.add_func ("/profile/logout-confirmation", test_logout_confirmation_clears_session_and_data);
    Test.add_func ("/profile/narrow-360", test_narrow_mode_layout_at_360);
    Test.add_func ("/profile/lifetime", test_profile_lifetime);
    Test.add_func ("/profile/dispose-disconnect", test_dispose_disconnects_sync_handlers);
    Test.add_func ("/profile/manual-sync-server-state-no-writes", test_manual_sync_applies_server_state_without_writes);
    return Test.run ();
}
