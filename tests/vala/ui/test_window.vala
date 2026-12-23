// SPDX-License-Identifier: GPL-3.0-or-later

private uint8[] avatar_png_bytes () {
    return GLib.Base64.decode ("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==");
}

private class WindowEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int catalog_requests = 0;
    internal bool fail_catalog_transport = false;
    internal bool fail_profile_transport = false;
    internal bool fail_counts_transport;
    internal bool hold_profile = false;
    internal bool hold_login = false;
    private Soup.ServerMessage? pending_login;
    internal bool hold_favorites;
    private Soup.ServerMessage? pending_favorites;
    internal bool hold_avatar = false;
    internal string? avatar_authorization = null;
    private Soup.ServerMessage? pending_avatar = null;
    private Soup.ServerMessage[] pending_profiles = {};
    internal string[] requests = {};
    internal string favorites_json = "[]";
    internal string collections_json = "[]";
    internal string profile_json =
        "{\"id\":7,\"login\":\"fox\",\"nickname\":\"Fox\",\"email\":\"fox@example.com\",\"created_at\":\"2020-05-15T10:00:00Z\"}";
    internal uint profile_status = 200;
    internal uint favorites_status = 200;
    internal bool fail_mutations = false;

    internal WindowEndpoints () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Window-Test");
        server.add_handler (null, request_handler (this));
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    private static Soup.ServerCallback request_handler (WindowEndpoints endpoints) {
        var reference = GLib.WeakRef (endpoints);
        return (server, message, path, query) => {
            var target = reference.get () as WindowEndpoints;
            if (target != null) {
                target.handle_request (server, message, path, query);
            }
        };
    }

    ~WindowEndpoints () {
        server.disconnect ();
    }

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

    internal void release_avatar () {
        if (pending_avatar != null) {
            var message = pending_avatar;
            pending_avatar = null;
            message.set_status (200, null);
            message.set_response ("image/png", Soup.MemoryUse.COPY, avatar_png_bytes ());
            server.unpause_message (message);
        }
    }

    internal void release_favorites () {
        var message = pending_favorites;
        pending_favorites = null;
        message.set_status (200, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, favorites_json.data);
        message.unpause ();
    }

    internal void release_login () {
        var message = pending_login;
        pending_login = null;
        message.set_status (200, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, """{"token":"new-login"}""".data);
        message.unpause ();
    }

    internal void release_profiles () {
        foreach (var message in pending_profiles) {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, profile_json.data);
            server.unpause_message (message);
        }
        pending_profiles = {};
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        var method = message.get_method ();
        requests += "%s %s".printf (method, path);
        if (path == "/avatar.png" || path == "/slow-avatar.png") {
            avatar_authorization = message.get_request_headers ().get_one ("Authorization");
            if (hold_avatar) {
                server.pause_message (message);
                pending_avatar = message;
                return;
            }
            message.set_status (200, null);
            message.set_response ("image/png", Soup.MemoryUse.COPY, avatar_png_bytes ());
            return;
        }
        if (path == "/clip.ogg") {
            try {
                uint8[] contents;
                GLib.FileUtils.get_data (GLib.Path.build_filename (
                    GLib.Environment.get_variable ("KITSUNE_TEST_MEDIA_DIR") ?? "../tests/fixtures/media",
                    "clip.ogg"), out contents);
                Soup.Range[] ranges;
                if (message.get_request_headers ().get_ranges (contents.length, out ranges)) {
                    int64 start = ranges[0].start;
                    int64 end = ranges[0].end;
                    message.set_status (206, null);
                    message.get_response_headers ().append ("Accept-Ranges", "bytes");
                    message.get_response_headers ().set_content_range (start, end, contents.length);
                    message.set_response ("application/octet-stream", Soup.MemoryUse.COPY, contents[start:end + 1]);
                } else {
                    message.set_status (200, null);
                    message.set_response ("application/octet-stream", Soup.MemoryUse.COPY, contents);
                }
            } catch (GLib.Error error) {
                message.set_status (500, null);
            }
            return;
        }
        if (path == "/anime/catalog/releases") {
            catalog_requests++;
            if (fail_catalog_transport) {
                try {
                    message.get_socket ().close ();
                } catch (GLib.Error error) {
                }
                return;
            }
            string body = "{\"data\":[{\"id\":1,\"alias\":\"release-1\",\"name\":{\"main\":\"Release 1\"}}],\"meta\":{\"pagination\":{\"current_page\":1,\"total_pages\":1,\"total\":1}}}";
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
            return;
        }
        if (method == "GET" && (path == "/anime/releases/1/rating" || path == "/anime/releases/2/rating")) {
            string body = path == "/anime/releases/1/rating"
                ? """{"release_id":1,"score":7}""" : """{"release_id":2,"score":8}""";
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
            return;
        }
        if (path == "/anime/releases/release-1") {
            string body = "{\"id\":1,\"alias\":\"release-1\",\"name\":{\"main\":\"Release 1\"},\"episodes\":[],\"members\":[],\"torrents\":[]}";
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
            return;
        }
        if (path == "/anime/franchises/release/1") {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, "[]".data);
            return;
        }
        if (path == "/anime/genres") {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                "[{\"id\":7,\"name\":\"Драма\",\"total_releases\":3}]".data);
            return;
        }
        if (path == "/anime/franchises") {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                "[{\"id\":\"fr-1\",\"name\":\"Fixture Franchise\"}]".data);
            return;
        }
        if (path.has_prefix ("/anime/franchises/")) {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                "{\"id\":\"fr-1\",\"name\":\"Fixture Franchise\",\"franchise_releases\":[{\"release\":{\"id\":5,\"alias\":\"release-5\",\"name\":{\"main\":\"Franchise Release\"}}}]}".data);
            return;
        }
        if (method != "GET" && fail_mutations) {
            message.set_status (500, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            return;
        }
        if (path == "/accounts/users/auth/login") {
            if (hold_login) {
                pending_login = message;
                message.pause ();
                return;
            }
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, "{\"token\":\"fixture-token\"}".data);
            return;
        }
        if (path == "/accounts/users/auth/logout") {
            message.set_status (204, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            return;
        }
        if (path == "/accounts/users/me/profile") {
            if (fail_profile_transport) {
                try {
                    message.get_socket ().close ();
                } catch (GLib.Error error) {
                }
                return;
            }
            if (hold_profile) {
                server.pause_message (message);
                pending_profiles += message;
                return;
            }
            if (profile_status == 200) {
                message.set_status (200, null);
                message.set_response ("application/json", Soup.MemoryUse.COPY, profile_json.data);
            } else {
                message.set_status (profile_status, null);
                if (profile_status == 429) {
                    message.get_response_headers ().append ("Retry-After", "1");
                }
                message.set_response (null, Soup.MemoryUse.COPY, null);
            }
            return;
        }
        if (path == "/accounts/users/me/favorites/ids") {
            if (hold_favorites) {
                pending_favorites = message;
                message.pause ();
                return;
            }
            if (fail_counts_transport) {
                try {
                    message.get_socket ().close ();
                } catch (GLib.Error error) {
                }
                return;
            }
            uint status = favorites_status;
            if (status == 429) {
                message.get_response_headers ().append ("Retry-After", "1");
            }
            favorites_status = 200;
            message.set_status (status, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                status == 200 ? favorites_json.data : null);
            return;
        }
        if (path == "/accounts/users/me/collections/ids") {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, collections_json.data);
            return;
        }
        if (path == "/accounts/users/me/views/history") {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                """{"data":[],"meta":{"pagination":{"current_page":1,"total_pages":1,"total":0}}}""".data);
            return;
        }
        if (path == "/accounts/users/me/views/timecodes") {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, "[]".data);
            return;
        }
        if (path.has_prefix ("/anime/releases/")) {
            int id = int.parse (path.substring ("/anime/releases/".length));
            string body = """{"id":%d,"alias":"release-%d","name":{"main":"Fixture"},"episodes":[],"members":[],"torrents":[]}""".printf (id, id);
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                body.data);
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

private int critical_count = 0;

private void count_critical (string? domain, GLib.LogLevelFlags level, string message) {
    if ((level & (GLib.LogLevelFlags.LEVEL_CRITICAL | GLib.LogLevelFlags.LEVEL_ERROR)) != 0) {
        critical_count++;
    }
    GLib.Log.default_handler (domain, level, message);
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

private Gtk.FlowBox? catalog_flowbox (Kitsune.CatalogView catalog) {
    return find_descendant (catalog, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
}

private Adw.NavigationView navigation_view (Kitsune.Window window) {
    return find_descendant (window, typeof (Adw.NavigationView)) as Adw.NavigationView;
}

private Adw.Banner? offline_banner (Kitsune.Window window) {
    for (var child = window.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var banner = child as Adw.Banner;
        if (banner != null && banner.title.has_prefix ("No internet connection")) {
            return banner;
        }
        var found = offline_banner_in (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Adw.Banner? offline_banner_in (Gtk.Widget root) {
    var banner = root as Adw.Banner;
    if (banner != null && banner.title.has_prefix ("No internet connection")) {
        return banner;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = offline_banner_in (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? back_button (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.tooltip_text == "Back") {
            return button;
        }
        var found = back_button (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? home_button (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.tooltip_text == "Home") {
            return button;
        }
        var found = home_button (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private bool spin_until (owned GLib.SourceFunc condition, int timeout_ms = 5000) {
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

private bool resize_window_and_wait (Gtk.Window window, int width, int height,
                                      Adw.MultiLayoutView multi) {
    window.set_default_size (width, height);
    return spin_until (() => window.get_allocated_width () == width
        && multi.layout_name == "wide");
}

private Kitsune.Window show_window (WindowEndpoints endpoints) {
    var transport = new Kitsune.ApiTransport (endpoints.base_url);
    var client = new Kitsune.ApiClient (transport);
    var cache = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-window-XXXXXX"));
    var window = new Kitsune.Window (client, new Kitsune.ImageLoader (cache));
    window.present ();
    return window;
}

private void test_development_window_style () {
    var endpoints = new WindowEndpoints ();
    var window = show_window (endpoints);
    assert (window.has_css_class ("devel") == Kitsune.ApplicationProfile.DEVELOPMENT);
    window.destroy ();
}

private void test_catalog_release_related_and_back_navigation () {
    critical_count = 0;
    var endpoints = new WindowEndpoints ();
    var window = show_window (endpoints);
    var nav = navigation_view (window);
    var catalog = find_descendant (window, typeof (Kitsune.CatalogView)) as Kitsune.CatalogView;
    assert (catalog != null);
    assert (spin_until (() => catalog_flowbox (catalog).get_first_child () != null));

    var card = catalog_flowbox (catalog).get_first_child ();
    GLib.Signal.emit_by_name (catalog_flowbox (catalog), "child-activated", card);
    assert (spin_until (() => nav.visible_page is Kitsune.ReleaseView));
    var first_release = nav.visible_page as Kitsune.ReleaseView;
    assert (first_release.release.id == 1);

    var related = new Kitsune.Release ();
    related.id = 2;
    related.name.main = "Related release";
    first_release.related_activated (related);
    assert (spin_until (() => nav.visible_page is Kitsune.ReleaseView && nav.visible_page != first_release));

    var back = back_button (window);
    assert (back.visible);
    back.clicked ();
    assert (spin_until (() => nav.visible_page == first_release));
    assert (back.visible);
    back.clicked ();
    assert (spin_until (() => nav.visible_page.tag == "main"));
    assert (!back.visible);
    assert (endpoints.non_get_count () == 0);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_release_rating_login_opens_auth_dialog () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    var endpoints = f.endpoints;
    var window = f.show_window ();
    var nav = navigation_view (window);
    var catalog = find_descendant (window, typeof (Kitsune.CatalogView)) as Kitsune.CatalogView;
    assert (catalog != null);
    assert (spin_until (() => catalog_flowbox (catalog).get_first_child () != null));
    GLib.Signal.emit_by_name (catalog_flowbox (catalog), "child-activated", catalog_flowbox (catalog).get_first_child ());
    assert (spin_until (() => nav.visible_page is Kitsune.ReleaseView));
    var release = nav.visible_page as Kitsune.ReleaseView;
    release.login_requested ();
    assert (spin_until (() => find_auth_dialog () != null));
    assert (count_auth_dialogs () == 1);
    find_auth_dialog ().close ();
    assert (endpoints.non_get_count () == 0);
    assert (critical_count == 0);
    window.destroy ();
}

private Gtk.Button? button_by_class (Gtk.Widget root, string css_class) {
    if (root is Gtk.Button && root.has_css_class (css_class)) {
        return (Gtk.Button) root;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = button_by_class (child, css_class);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Kitsune.Window open_window_rating_match (WindowSessionFixture f, out Kitsune.ReleaseView source,
                                                 bool gated = false) {
    critical_count = 0;
    f.transport.token = "fixture-token";
    f.settings.set_int ("window-width", 1200);
    var match = new Kitsune.Release () { id = 2, is_adult = gated };
    match.name.main = "Matching release";
    try {
        f.library.rating_history.bind_account (7);
        f.library.rating_history.record (match, 8);
    } catch (GLib.Error error) {
        Test.fail_printf ("rating history: %s", error.message);
    }

    var window = f.show_window ();
    var nav = navigation_view (window);
    var main = nav.visible_page;
    assert (spin_until (() => main.get_mapped () && main.get_width () > 0));
    var release = new Kitsune.Release () { id = 1, alias = "release-1" };
    release.name.main = "Release 1";
    window.show_release (release);
    assert (spin_until (() => nav.visible_page is Kitsune.ReleaseView && !main.get_mapped ()
        && f.library.rating_history.score_for (1) == 7));
    var page = nav.visible_page as Kitsune.ReleaseView;
    source = page;
    var control = find_descendant (page, typeof (Kitsune.OwnRatingControl));
    assert (control != null);
    var summary = button_by_class (control, "rating-summary-button");
    assert (summary != null && spin_until (() => summary.get_mapped ()));
    summary.clicked ();
    assert (spin_until (() => window.visible_dialog != null && window.visible_dialog.get_mapped ()
        && window.visible_dialog.child is Kitsune.DesktopRatingEditor));
    var dialog = window.visible_dialog;
    var preview = button_by_label (dialog, "8") as Gtk.ToggleButton;
    assert (preview != null && !preview.active);
    preview.clicked ();
    var list = find_descendant (dialog, typeof (Gtk.ListView)) as Gtk.ListView;
    assert (list != null && spin_until (() => list.get_mapped () && list.model.get_n_items () == 1 &&
        list.get_allocated_height () > 0));
    assert (preview.active && ((Kitsune.RatedRelease) list.model.get_item (0)).release.id == 2);
    assert (list.grab_focus ());
    list.activate (0);
    if (gated) {
        assert (spin_until (() => window.visible_dialog is Adw.AlertDialog && window.visible_dialog.get_mapped ()));
        button_by_label (window.visible_dialog, "Cancel").clicked ();
        assert (spin_until (() => window.visible_dialog == dialog));
        assert (nav.visible_page == page && preview.active);
        list.activate (0);
        assert (spin_until (() => window.visible_dialog is Adw.AlertDialog && window.visible_dialog.get_mapped ()));
        button_by_label (window.visible_dialog, "Continue").clicked ();
    }
    assert (spin_until (() => nav.visible_page is Kitsune.ReleaseView && !page.get_mapped ()
        && ((Kitsune.ReleaseView) nav.visible_page).release.id == 2 && window.visible_dialog == null));
    return window;
}

private void assert_rating_stays_closed (Kitsune.Window window, WindowSessionFixture f) {
    // Let the destination's shown handlers and any deferred dialog presentation run.
    bool next_frame = false;
    window.add_tick_callback (() => {
        next_frame = true;
        return Source.REMOVE;
    });
    assert (spin_until (() => next_frame));
    assert (window.visible_dialog == null);
    assert (f.endpoints.non_get_count () == 0 && critical_count == 0);
    window.destroy ();
}

private void test_rating_match_back (bool gated = false) {
    var f = new WindowSessionFixture ();
    Kitsune.ReleaseView source;
    var window = open_window_rating_match (f, out source, gated);
    var nav = navigation_view (window);
    var match = nav.visible_page as Kitsune.ReleaseView;
    assert (nav.pop ());
    assert (spin_until (() => nav.visible_page == source && !match.get_mapped ()));
    assert (spin_until (() => window.visible_dialog != null && window.visible_dialog.get_mapped ()));
    var dialog = window.visible_dialog;
    assert (dialog.child is Kitsune.DesktopRatingEditor && find_label (dialog, source.release.name.main) != null);
    var selected = button_by_label (dialog, "8") as Gtk.ToggleButton;
    assert (selected != null && selected.active && f.library.rating_history.score_for (1) == 7);
    var list = find_descendant (dialog, typeof (Gtk.ListView)) as Gtk.ListView;
    assert (spin_until (() => list.get_focus_child () != null && window.get_focus () == list.get_focus_child ()));

    var header = find_descendant (dialog.child, typeof (Adw.HeaderBar));
    assert (header != null && spin_until (() => header.get_mapped ()));
    var close = button_by_class (header, "close");
    assert (close != null && close.get_mapped ());
    close.clicked ();
    assert (spin_until (() => window.visible_dialog == null));
    source.related_activated (match.release);
    assert (spin_until (() => !source.get_mapped () && nav.visible_page is Kitsune.ReleaseView));
    var related = nav.visible_page as Kitsune.ReleaseView;
    assert (related.release.id == 2);
    assert (nav.pop ());
    assert (spin_until (() => nav.visible_page == source && !related.get_mapped ()));
    assert_rating_stays_closed (window, f);
}

private void test_rating_match_abandoned (bool home) {
    var f = new WindowSessionFixture ();
    Kitsune.ReleaseView source;
    var window = open_window_rating_match (f, out source);
    var nav = navigation_view (window);
    var match = nav.visible_page;
    if (home) {
        assert (nav.pop_to_tag ("main"));
        assert (spin_until (() => nav.visible_page.tag == "main" && !match.get_mapped ()));
    } else {
        f.transport.token = null;
        f.transport.token = "replacement-token";
        assert (nav.pop ());
        assert (spin_until (() => nav.visible_page == source && !match.get_mapped ()));
    }
    assert_rating_stays_closed (window, f);
}

private void test_home_returns_to_main_navigation () {
    critical_count = 0;
    var endpoints = new WindowEndpoints ();
    var window = show_window (endpoints);
    var nav = navigation_view (window);
    var catalog = find_descendant (window, typeof (Kitsune.CatalogView)) as Kitsune.CatalogView;
    assert (spin_until (() => catalog_flowbox (catalog).get_first_child () != null));

    GLib.Signal.emit_by_name (catalog_flowbox (catalog), "child-activated", catalog_flowbox (catalog).get_first_child ());
    assert (spin_until (() => nav.visible_page is Kitsune.ReleaseView));
    // visible_page changes at the start of the transition. Resizing across a
    // breakpoint while the previous layout is still mapped snapshots it mid-layout.
    assert (spin_until (() => !catalog.get_mapped () && nav.visible_page.get_width () > 0));
    var home = home_button (window);
    assert (home != null && !home.visible);
    window.set_default_size (480, 700);
    assert (spin_until (() => home.visible));
    home.clicked ();
    assert (spin_until (() => nav.visible_page.tag == "main"));
    assert (!back_button (window).visible);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_offline_banner_retry_reloads_catalog () {
    critical_count = 0;
    var endpoints = new WindowEndpoints ();
    endpoints.fail_catalog_transport = true;
    var window = show_window (endpoints);
    var banner = offline_banner (window);
    assert (banner != null);
    assert (spin_until (() => banner.revealed));
    assert (endpoints.catalog_requests == 1);

    endpoints.fail_catalog_transport = false;
    GLib.Signal.emit_by_name (banner, "button-clicked");
    var catalog = find_descendant (window, typeof (Kitsune.CatalogView)) as Kitsune.CatalogView;
    assert (spin_until (() => endpoints.catalog_requests == 2 && !banner.revealed && catalog_flowbox (catalog).get_first_child () != null));
    assert (critical_count == 0);
    window.destroy ();
}

private void test_width_override_applies_narrow_layout () {
    critical_count = 0;
    string? previous_width = GLib.Environment.get_variable ("KITSUNE_WINDOW_WIDTH");
    GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", "480", true);
    var endpoints = new WindowEndpoints ();
    var window = show_window (endpoints);
    if (previous_width == null) {
        GLib.Environment.unset_variable ("KITSUNE_WINDOW_WIDTH");
    } else {
        GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", previous_width, true);
    }

    assert (window.default_width == 480);
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    var catalog = find_descendant (window, typeof (Kitsune.CatalogView)) as Kitsune.CatalogView;
    assert (spin_until (() => multi.layout_name == "narrow" && catalog_flowbox (catalog).get_max_children_per_line () == 2));
    assert (critical_count == 0);
    window.destroy ();
}

private Kitsune.Library make_window_library (string directory) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-devel");
        if (!paths.data_dir.query_exists ()) {
            paths.data_dir.make_directory_with_parents ();
        }
        if (!paths.cache_dir.query_exists ()) {
            paths.cache_dir.make_directory_with_parents ();
        }
        return new Kitsune.Library (paths);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private Kitsune.Window show_window_with_library (WindowEndpoints endpoints, Kitsune.Library library,
                                                   GLib.Settings? settings = null) {
    var transport = new Kitsune.ApiTransport (endpoints.base_url);
    var client = new Kitsune.ApiClient (transport);
    var cache = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-window-XXXXXX"));
    var window = new Kitsune.Window (client, new Kitsune.ImageLoader (cache), library, settings);
    window.present ();
    return window;
}

private Kitsune.Release playable_release (bool adult = false) {
    try {
        string json = """{"id":42,"name":{"main":"Playable"},"age_rating":{"value":"%s","is_adult":%s},"episodes":[{"id":"episode-42-1","ordinal":1,"duration":600}]}"""
            .printf (adult ? "R18_PLUS" : "R16_PLUS", adult ? "true" : "false");
        var parser = new Json.Parser ();
        parser.load_from_data (json, -1);
        return new Kitsune.Release.from_json (parser.get_root ());
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private const string VIEWER_EPISODE = "12345678-9000-4000-8000-123456789012";

private class WindowWatchingTransport : Object, Kitsune.RealtimeTransport {
    public int current;
    public int starts;
    public int stops;

    public async void subscribe_release (int id, GLib.Object? cancellable = null) throws Error {
        assert (current == 0 && id > 0);
        current = id;
        starts++;
    }

    public void close () {
        assert (current > 0);
        stops++;
        current = 0;
    }

    public void emit_snapshot (int count) {
        try {
            string json = """{"page":321,"watching":123,"episodes":{"%s":%d}}""".printf (VIEWER_EPISODE, count);
            var parser = new Json.Parser ();
            parser.load_from_data (json);
            counts_received (new Kitsune.WatchingCounts.from_json (parser.get_root ()));
        } catch (Error error) {
            assert_not_reached ();
        }
    }
}

private class WindowReleaseRequests : Object {
    internal const string[] PATHS = {
        "/anime/releases/42", "/anime/franchises/release/42", "/anime/releases/42/comments", "/anime/releases/42/rating"
    };
    internal HashTable<string, Soup.ServerMessage> requests = new HashTable<string, Soup.ServerMessage> (str_hash, str_equal);

    internal WindowReleaseRequests (Soup.Server server) {
        server.add_handler (PATHS[0], hold);
        server.add_handler (PATHS[1], hold);
    }

    private void hold (Soup.Server server, Soup.ServerMessage message, string path, HashTable? query) {
        assert (message.get_method () == "GET" && !requests.contains (path));
        message.pause ();
        requests[path] = message;
    }

    internal void finish (int index, bool fail = false, bool empty = false) {
        string path = PATHS[index];
        var message = requests[path];
        requests.remove (path);
        string[] payloads = {
            empty ? """{"id":42,"name":{"main":"Empty"},"episodes":[]}""" :
                """{"id":42,"name":{"main":"Ready"},"episodes":[{"id":"%s","ordinal":1,"duration":600}]}""".printf (VIEWER_EPISODE),
            "[]",
            """{"data":[],"meta":{"next":null,"has_more":false,"comments_count":0}}""",
            """{"release_id":42,"score":7}"""
        };
        message.set_status (fail ? 500 : 200, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, payloads[index].data);
        message.unpause ();
    }
}

private void test_watchers_wait_for_release (int last, bool fail = false) {
    var f = new WindowSessionFixture ();
    f.transport.token = "fixture-token";
    var requests = new WindowReleaseRequests (f.endpoints.server);
    var source = new WindowWatchingTransport ();
    var window = f.show_window (null, null, null, source);
    var release = playable_release ();
    release.episodes[0].id = VIEWER_EPISODE;
    window.show_release (release);
    assert (spin_until (() => requests.requests.size () == 4));
    for (int i = 0; i < 4; i++) {
        if (i != last) {
            requests.finish (i);
        }
    }
    assert (!spin_until (() => source.starts != 0, 100));
    requests.finish (last, fail);
    assert (spin_until (() => source.current == 42));
    assert (source.starts == 1);
    window.close ();
    assert (spin_until (() => source.stops == 1));
}

private void test_watchers_refresh_while_waiting () {
    var f = new WindowSessionFixture ();
    var requests = new WindowReleaseRequests (f.endpoints.server);
    var source = new WindowWatchingTransport ();
    var window = f.show_window (null, null, null, source);
    window.show_release (playable_release ());
    var page = navigation_view (window).visible_page as Kitsune.ReleaseView;
    assert (spin_until (() => requests.requests.size () == 3));
    requests.finish (0);
    requests.finish (1);
    assert (spin_until (() => page.title == "Ready"));
    assert (!spin_until (() => source.starts != 0, 60));
    // Supersede the old request before its callback runs.
    requests.finish (2);
    page.refresh ();
    assert (spin_until (() => requests.requests.size () == 2));
    requests.finish (2);
    assert (!spin_until (() => source.starts != 0, 60));
    requests.finish (0);
    assert (spin_until (() => source.current == 42));
    assert (source.starts == 1);
    window.destroy ();
}

private void test_watchers_session_refresh_while_waiting (bool verifying = false) {
    var f = new WindowSessionFixture ();
    var requests = new WindowReleaseRequests (f.endpoints.server);
    var source = new WindowWatchingTransport ();
    var window = f.show_window (null, null, null, source);
    window.show_release (playable_release ());
    var page = navigation_view (window).visible_page as Kitsune.ReleaseView;
    assert (spin_until (() => requests.requests.size () == 3));
    requests.finish (0);
    requests.finish (1);
    assert (spin_until (() => page.title == "Ready" && f.transport.scheduler.active == 1));
    assert (page.watching_release_id == 0 && source.starts == 0);

    // Replacing a guest request also starts a private rating request.
    // Wait for both, even if cancellation notifies the page synchronously.
    requests.finish (2);
    f.transport.token = "fixture-token";
    if (verifying) {
        f.transport.set ("account-pending", true);
        assert (!spin_until (() => source.starts != 0, 60));
        f.transport.set ("account-pending", false);
    }
    assert (spin_until (() => requests.requests.size () == 2));
    assert (!spin_until (() => source.starts != 0, 60));
    requests.finish (2);
    assert (!spin_until (() => source.starts != 0, 60));
    requests.finish (3);
    assert (spin_until (() => source.current == 42));
    assert (source.starts == 1);
    window.destroy ();
}

private void test_watchers_follow_visible_page () {
    var f = new WindowSessionFixture ();
    var requests = new WindowReleaseRequests (f.endpoints.server);
    var source = new WindowWatchingTransport ();
    var window = f.show_window (null, null, null, source);
    var nav = navigation_view (window);
    nav.animate_transitions = false;
    var release = playable_release ();
    release.episodes[0].id = VIEWER_EPISODE;
    window.show_release (release);
    var page = nav.visible_page as Kitsune.ReleaseView;
    assert (spin_until (() => requests.requests.size () == 3));
    requests.finish (0);
    requests.finish (1);
    requests.finish (2);
    assert (spin_until (() => source.current == 42));
    var card = find_descendant (page, typeof (Kitsune.WatchingIndicator)) as Kitsune.WatchingIndicator;
    source.emit_snapshot (7);
    assert (card.visible && card.viewer_count == 7);
    window.play_episode (page.release, page.release.episodes[0]);
    var player = nav.visible_page as Kitsune.PlayerView;
    var badge = find_descendant (player, typeof (Kitsune.WatchingIndicator)) as Kitsune.WatchingIndicator;
    assert (spin_until (() => badge.visible && badge.viewer_count == 7));
    assert (!card.visible);
    source.emit_snapshot (9);
    assert (badge.viewer_count == 9);
    nav.pop ();
    assert (spin_until (() => nav.visible_page == page && card.visible && card.viewer_count == 9));
    assert (source.starts == 1 && source.stops == 0);
    window.visible = false;
    assert (spin_until (() => source.current == 0 && !card.visible));
    source.emit_snapshot (99);
    assert (!card.visible);
    window.present ();
    assert (spin_until (() => source.current == 42));
    assert (!card.visible);
    source.emit_snapshot (12);
    assert (card.viewer_count == 12);
    var other = new Kitsune.Release () { id = 1, alias = "release-1" };
    other.name.main = "Release 1";
    window.show_release (other);
    assert (spin_until (() => source.current == 0 && !card.visible));
    assert (spin_until (() => f.endpoints.count_path ("GET", "/anime/releases/release-1") == 1));
    assert (source.starts == 2 && source.stops == 2);
    nav.pop ();
    assert (spin_until (() => source.current == 42));
    assert (!card.visible);
    page.refresh ();
    assert (spin_until (() => requests.requests.size () == 2));
    requests.finish (0, false, true);
    requests.finish (2);
    assert (spin_until (() => source.current == 0));
    assert (source.starts == 3 && source.stops == 3);
    window.destroy ();
}

private void test_watchers_hidden_page_and_offline () {
    var f = new WindowSessionFixture ();
    var requests = new WindowReleaseRequests (f.endpoints.server);
    var source = new WindowWatchingTransport ();
    var window = f.show_window (null, null, null, source);
    var nav = navigation_view (window);
    nav.animate_transitions = false;
    window.show_release (playable_release ());
    var page = nav.visible_page as Kitsune.ReleaseView;
    assert (spin_until (() => requests.requests.size () == 3));
    nav.push (new Adw.NavigationPage (new Gtk.Box (Gtk.Orientation.VERTICAL, 0), "Other page"));
    requests.finish (0);
    requests.finish (1);
    requests.finish (2);
    assert (spin_until (() => page.watching_release_id == 42));
    assert (!spin_until (() => source.starts != 0, 60));
    nav.pop ();
    assert (spin_until (() => source.current == 42));
    var card = find_descendant (page, typeof (Kitsune.WatchingIndicator)) as Kitsune.WatchingIndicator;
    source.emit_snapshot (52);
    assert (card.visible && card.viewer_count == 52);

    foreach (bool offline in new bool[] { true, false }) {
        f.endpoints.fail_catalog_transport = offline;
        bool done = false;
        f.transport.request_json.begin ("GET", "/anime/catalog/releases", null, null, (source, result) => {
            try {
                f.transport.request_json.end (result);
            } catch (Kitsune.ApiError error) {
            }
            done = true;
        });
        assert (spin_until (() => done && f.transport.offline == offline &&
            source.current == (offline ? 0 : 42)));
        assert (!card.visible);
    }
    assert (source.starts == 2 && source.stops == 1);
    source.emit_snapshot (4);
    assert (card.viewer_count == 4);
    var reference = WeakRef (window);
    window.destroy ();
    window = null;
    nav = null;
    card = null;
    page = null;
    assert (spin_until (() => source.stops == 2 && reference.get () == null));
}

private class WindowPlayerFixture : Object {
    public Kitsune.Library library;
    public Adw.NavigationView nav;
    public Kitsune.PlayerView view;
    public Kitsune.PlayerBackend backend;
    public int position_updates = 0;
    public string state = "";
    private WindowEndpoints endpoints;
    private Kitsune.Window window;
    private string? playback_error;
    private string? previous_media_base;

    public WindowPlayerFixture () {
        critical_count = 0;
        try {
            var directory = GLib.DirUtils.make_tmp ("kitsune-window-player-XXXXXX");
            library = make_window_library (directory);
            endpoints = new WindowEndpoints ();
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("Player fixture failed: %s", error.message);
            assert_not_reached ();
        }
        var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
            new_memory_settings_backend ());
        previous_media_base = GLib.Environment.get_variable ("KITSUNE_MEDIA_BASE_URL");
        GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", endpoints.base_url, true);
        window = show_window_with_library (endpoints, library, settings);
        nav = navigation_view (window);
        var release = playable_release ();
        release.episodes[0].hls_1080 = endpoints.base_url + "/clip.ogg";
        window.play_episode (release, release.episodes[0]);
        view = nav.visible_page as Kitsune.PlayerView;
        assert (view != null);
        backend = view.player_backend;
        assert (backend != null);
        backend.error.connect ((message) => { playback_error = message; });
        backend.position_updated.connect (() => { position_updates++; });
        backend.state_changed.connect ((value) => { state = value; });

        // PlayerView starts its stream on the first map. A manual play_uri
        // here would restart the pipeline while it is still preparing.
        assert (spin_until (() => playback_error != null ||
            (state == "playing" && backend.is_playing && backend.get_duration () >= 11.0)));
        assert (playback_error == null);
    }

    public void cleanup () {
        assert (!backend.is_playing);
        assert (spin_until (() => nav.visible_page.tag == "main" && view.get_parent () == null));
        assert (playback_error == null);
        var window_reference = GLib.WeakRef (window);
        var view_reference = GLib.WeakRef (view);
        var backend_reference = GLib.WeakRef (backend);
        window.destroy ();
        window = null;
        nav = null;
        view = null;
        backend = null;
        assert (spin_until (() => window_reference.get () == null &&
            view_reference.get () == null && backend_reference.get () == null));
        if (previous_media_base == null) {
            GLib.Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
        } else {
            GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", previous_media_base, true);
        }
        assert (critical_count == 0);
    }
}

private void test_play_episode_push_and_stop () {
    var f = new WindowPlayerFixture ();
    f.backend.seek (7.25);
    assert (spin_until (() => f.backend.is_playing && f.backend.get_position () >= 7.0));
    f.backend.pause ();
    assert (spin_until (() => f.state == "paused" && !f.backend.is_playing));
    double expected_position = f.backend.get_position ();
    assert (expected_position > 5.0 && expected_position < 9.0);
    assert (f.nav.pop ());
    double saved_position = f.library.positions.get_position (42, 1.0);
    assert (saved_position == Kitsune.PositionKey.round_position (expected_position));
    f.cleanup ();
}

private void test_unrelated_pop_keeps_player_active () {
    var f = new WindowPlayerFixture ();
    assert (spin_until (() => f.position_updates > 1));
    assert (f.library.positions.get_position (42, 1.0) == 0.0);

    var other = new Adw.NavigationPage (new Gtk.Label ("Other"), "Other");
    f.nav.push (other);
    assert (spin_until (() => f.nav.visible_page == other && !f.view.get_mapped ()));
    assert (f.nav.pop ());
    int updates_after_unrelated_pop = f.position_updates;
    double position_after_pop = f.backend.get_position ();
    assert (spin_until (() => f.position_updates > updates_after_unrelated_pop &&
        f.backend.get_position () > position_after_pop &&
        other.get_parent () == null && f.view.get_mapped ()));
    assert (f.backend.is_playing);
    assert (f.nav.visible_page == f.view);
    assert (f.library.positions.get_position (42, 1.0) == 0.0);

    assert (f.nav.pop ());
    assert (f.library.positions.get_position (42, 1.0) >= 0.0);
    f.cleanup ();
}

private void test_adult_gate () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-adult-XXXXXX");
    var library = make_window_library (directory);
    var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, new_memory_settings_backend ());
    settings.set_boolean ("adult-warning-disabled", false);
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library, settings);
    var release = playable_release (true);
    window.play_episode (release, release.episodes[0]);
    assert (!(navigation_view (window).visible_page is Kitsune.PlayerView));
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    var check = dialog.get_extra_child () as Gtk.CheckButton;
    assert (check != null);
    check.active = true;
    GLib.Signal.emit_by_name (dialog, "response", "continue");
    assert (spin_until (() => navigation_view (window).visible_page is Kitsune.PlayerView));
    assert (settings.get_boolean ("adult-warning-disabled"));
    assert (critical_count == 0);
    window.destroy ();
    spin_until (() => false, 50);
}

private Gtk.ListBox sidebar_list (Kitsune.Window window) {
    return find_selectable_listbox (window);
}

private Gtk.ListBox? find_selectable_listbox (Gtk.Widget root) {
    var list = root as Gtk.ListBox;
    if (list != null && list.selection_mode != Gtk.SelectionMode.NONE) {
        return list;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_selectable_listbox (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Adw.ActionRow? sidebar_row (Gtk.ListBox sidebar, string title) {
    for (uint index = 0; sidebar.get_row_at_index ((int) index) != null; index++) {
        var row = sidebar.get_row_at_index ((int) index) as Adw.ActionRow;
        if (row != null && row.title == title) {
            return row;
        }
    }
    return null;
}

private Gtk.Stack content_stack (Kitsune.Window window) {
    return find_descendant (window, typeof (Gtk.Stack)) as Gtk.Stack;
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

private GLib.List<Gtk.Button> buttons_by_tooltip (Gtk.Widget root, string tooltip) {
    var result = new GLib.List<Gtk.Button> ();
    var button = root as Gtk.Button;
    if (button != null && button.tooltip_text == tooltip) {
        result.append (button);
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        foreach (var found in buttons_by_tooltip (child, tooltip)) {
            result.append (found);
        }
    }
    return result;
}

private int visible_count (GLib.List<Gtk.Button> buttons) {
    var count = 0;
    foreach (var button in buttons) {
        if (button.visible) {
            count++;
        }
    }
    return count;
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

private void test_home_default_and_hidden_catalog () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-home-XXXXXX");
    var library = make_window_library (directory);
    var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, new_memory_settings_backend ());
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library, settings);
    var stack = content_stack (window);
    var home = stack.visible_child as Kitsune.HomeView;
    assert (home != null && stack.visible_child_name == "home");
    assert (stack.get_child_by_name ("catalog") == null);
    assert (!button_by_tooltip (window, "Filters").visible);
    assert (button_by_tooltip (window, "Refresh").visible);
    var sidebar = sidebar_list (window);
    assert (sidebar.get_selected_row () == sidebar_row (sidebar, "Home"));
    settings.set_string ("navbar-desktop", "[\"home\"]");
    assert (sidebar_row (sidebar, "Catalog") == null);
    home.catalog_requested ();
    assert (stack.visible_child is Kitsune.CatalogView);
    assert (button_by_tooltip (window, "Filters").visible);
    assert (sidebar.get_selected_row () == null);
    sidebar.select_row (sidebar_row (sidebar, "Home"));
    assert (stack.visible_child == home);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_initial_tab_follows_visible_settings_and_defaults_to_catalog () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-initial-tags-XXXXXX");
    var library = make_window_library (directory);
    var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
    settings.set_boolean ("navbar-sync", true);
    settings.set_string ("navbar-desktop", "[\"tags\"]");
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library, settings);
    var stack = content_stack (window);
    assert (stack.visible_child_name == "tags");
    assert (stack.visible_child is Kitsune.TagsView);
    var sidebar = sidebar_list (window);
    assert (sidebar.get_selected_row () == sidebar.get_row_at_index (0));
    window.set_default_size (480, 700);
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (spin_until (() => multi.layout_name == "narrow"));
    assert (spin_until (() => collect_nav_buttons (window).length > 0));
    var nav_buttons = collect_nav_buttons (window);
    foreach (var button in nav_buttons) {
        assert (nav_button_label (button) == "Favorites");
        assert (button.has_css_class ("nav-tab-active"));
    }
    window.destroy ();

    window = show_window (endpoints);
    assert (content_stack (window).visible_child_name == "catalog");
    assert (critical_count == 0);
    window.destroy ();
}

private void test_tags_tab_navigation_and_header_matrix () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-tags-XXXXXX");
    var library = make_window_library (directory);
    var tag = library.create_tag ("Nav tag", "emoji", "🦊");
    assert (tag != null);
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    var sidebar = sidebar_list (window);
    var tags_row = sidebar_row (sidebar, "Favorites and Tags");
    assert (tags_row != null);
    var stack = content_stack (window);

    sidebar.select_row (tags_row);
    assert (spin_until (() => stack.visible_child_name == "tags"));
    var add_button = button_by_label (window, "New Tag");
    assert (add_button != null && add_button.visible);
    var tags_view = find_descendant (window, typeof (Kitsune.TagsView)) as Kitsune.TagsView;
    assert (tags_view != null);

    var flowbox = find_descendant (tags_view, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => flowbox.get_first_child () != null));
    var card = flowbox.get_first_child ();
    while (card != null && !(card is Kitsune.TagCard && (card as Kitsune.TagCard).tag.id == tag.id)) {
        card = card.get_next_sibling ();
    }
    assert (card != null);
    GLib.Signal.emit_by_name (flowbox, "child-activated", card);
    assert (spin_until (() => tags_view.in_releases));
    assert (add_button != null && !add_button.visible);
    var delete_button = button_by_tooltip (window, "Delete Tag");
    assert (delete_button != null && delete_button.visible);
    var back = button_by_tooltip (window, "Back");
    assert (back != null && back.visible);
    back.clicked ();
    assert (spin_until (() => !tags_view.in_releases));
    assert (add_button.visible);
    assert (!delete_button.visible);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_tags_view_mode_setting_updates_existing_view () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-tags-live-mode-XXXXXX");
    var library = make_window_library (directory);
    var tag = library.create_tag ("Live mode", "emoji", "🦊");
    assert (tag != null);
    var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, new_memory_settings_backend ());
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library, settings);
    assert (find_descendant (window, typeof (Kitsune.TagsView)) == null);

    sidebar_list (window).select_row (sidebar_row (sidebar_list (window), "Favorites and Tags"));
    var tags = find_descendant (window, typeof (Kitsune.TagsView)) as Kitsune.TagsView;
    assert (tags != null && !tags.is_list_mode);
    var grid = find_descendant (tags, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    Gtk.Widget? selected = grid.get_first_child ();
    while (selected != null && !(selected is Kitsune.TagCard &&
           (selected as Kitsune.TagCard).tag.id == tag.id)) {
        selected = selected.get_next_sibling ();
    }
    assert (selected != null);
    GLib.Signal.emit_by_name (grid, "child-activated", selected);
    assert (tags.in_releases);
    settings.set_string ("tags-view-mode", "list");
    assert (find_descendant (window, typeof (Kitsune.TagsView)) == tags);
    assert (tags.is_list_mode);
    assert (tags.in_releases && tags.current_tag_name == "Live mode");
    settings.set_string ("tags-view-mode", "cards");
    assert (find_descendant (window, typeof (Kitsune.TagsView)) == tags);
    assert (!tags.is_list_mode);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_narrow_bottom_bar_switches_tabs () {
    critical_count = 0;
    string? previous_width = GLib.Environment.get_variable ("KITSUNE_WINDOW_WIDTH");
    GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", "480", true);
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-narrow-XXXXXX");
    var library = make_window_library (directory);
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    if (previous_width == null) {
        GLib.Environment.unset_variable ("KITSUNE_WINDOW_WIDTH");
    } else {
        GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", previous_width, true);
    }
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (spin_until (() => multi.layout_name == "narrow"));
    assert (spin_until (() => collect_nav_buttons (window).length == 3));
    var nav_buttons = collect_nav_buttons (window);
    assert (nav_buttons.length == 3);
    var stack = content_stack (window);
    assert (nav_button_label (nav_buttons[0]) == "Catalog");
    assert (nav_button_label (nav_buttons[1]) == "Genres");
    assert (nav_button_label (nav_buttons[2]) == "Franchises");
    nav_buttons[2].clicked ();
    assert (spin_until (() => stack.visible_child_name == "franchises"));
    assert (nav_buttons[2].has_css_class ("nav-tab-active"));
    assert (!nav_buttons[0].has_css_class ("nav-tab-active"));
    nav_buttons[0].clicked ();
    assert (spin_until (() => stack.visible_child_name == "catalog"));
    assert (critical_count == 0);
    window.destroy ();
}

private Gtk.Button[] collect_nav_buttons (Gtk.Widget root) {
    Gtk.Button[] buttons = {};
    var button = root as Gtk.Button;
    if (button != null && button.has_css_class ("nav-tab")) {
        buttons += button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        foreach (var descendant in collect_nav_buttons (child)) {
            buttons += descendant;
        }
    }
    return buttons;
}

private string nav_button_label (Gtk.Button button) {
    var box = button.child as Gtk.Box;
    for (var child = box.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var label = child as Gtk.Label;
        if (label != null) {
            return label.label;
        }
    }
    return "";
}

private void test_narrow_bottom_bar_uses_mobile_settings_and_preserves_tab () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-mobile-settings-XXXXXX");
    var library = make_window_library (directory);
    var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
    settings.set_boolean ("navbar-sync", false);
    settings.set_string ("navbar-desktop", "[\"tags\",\"catalog\"]");
    settings.set_string ("navbar-mobile", "[\"catalog\",\"tags\"]");
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library, settings);
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (resize_window_and_wait (window, 1000, 700, multi));

    var stack = content_stack (window);
    var sidebar = sidebar_list (window);
    sidebar.select_row (sidebar_row (sidebar, "Catalog"));
    assert (spin_until (() => stack.visible_child_name == "catalog"));
    sidebar.select_row (sidebar_row (sidebar, "Favorites and Tags"));
    assert (spin_until (() => stack.visible_child_name == "tags"));

    window.set_default_size (480, 700);
    assert (spin_until (() => multi.layout_name == "narrow"));

    assert (spin_until (() => collect_nav_buttons (window).length == 2));
    var nav_buttons = collect_nav_buttons (window);
    assert (nav_buttons.length == 2);
    assert (nav_button_label (nav_buttons[0]) == "Catalog");
    assert (stack.visible_child_name == "tags");
    var narrow_tabs = nav_buttons[0].get_parent () as Gtk.Box;

    assert (resize_window_and_wait (window, 1000, 700, multi));
    nav_buttons = collect_nav_buttons (narrow_tabs);
    assert (nav_buttons.length == 2);
    assert (nav_button_label (nav_buttons[0]) == "Catalog");
    assert (stack.visible_child_name == "tags");
    assert (critical_count == 0);
    window.destroy ();
}

private void test_tag_pill_pushes_tag_releases_page () {
    critical_count = 0;
    string? previous_width = GLib.Environment.get_variable ("KITSUNE_WINDOW_WIDTH");
    GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", "480", true);
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-pill-XXXXXX");
    var library = make_window_library (directory);
    assert (library.set_membership ("favorites", 1, true));
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    if (previous_width == null) {
        GLib.Environment.unset_variable ("KITSUNE_WINDOW_WIDTH");
    } else {
        GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", previous_width, true);
    }
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (spin_until (() => multi.layout_name == "narrow"));
    var nav = navigation_view (window);
    var catalog = find_descendant (window, typeof (Kitsune.CatalogView)) as Kitsune.CatalogView;
    assert (spin_until (() => catalog_flowbox (catalog).get_first_child () != null));
    GLib.Signal.emit_by_name (catalog_flowbox (catalog), "child-activated", catalog_flowbox (catalog).get_first_child ());
    assert (spin_until (() => nav.visible_page is Kitsune.ReleaseView));
    var release_view = nav.visible_page as Kitsune.ReleaseView;
    assert (spin_until (() => !catalog.get_mapped () && release_view.get_width () > 0));
    Gtk.Button? pill = null;
    find_chip_button (release_view, "Favorites", ref pill);
    assert (pill != null);
    pill.clicked ();
    assert (spin_until (() => find_descendant (nav.visible_page, typeof (Kitsune.TagReleasesView)) != null));
    assert (spin_until (() => !release_view.get_mapped () && nav.visible_page.get_width () > 0));
    assert (nav.visible_page.child is Adw.ToolbarView);
    var releases = find_descendant (nav.visible_page, typeof (Kitsune.TagReleasesView)) as Kitsune.TagReleasesView;
    var releases_grid = find_descendant (releases, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (releases_grid.get_max_children_per_line () == 2);
    window.set_default_size (1000, 700);
    assert (spin_until (() => multi.layout_name == "wide" && releases_grid.get_max_children_per_line () == 6));
    window.set_default_size (480, 700);
    assert (spin_until (() => multi.layout_name == "narrow" && releases_grid.get_max_children_per_line () == 2));
    assert (critical_count == 0);
    window.destroy ();
}

private void test_profile_collection_uses_inline_adaptive_detail () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    assert (f.library.set_membership ("favorites", 1, true));
    f.login_direct ();
    var window = f.show_window ();
    var stack = content_stack (window);
    var nav = navigation_view (window);
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (resize_window_and_wait (window, 1000, 700, multi));
    auth_sidebar (window).select_row (auth_row (window));
    assert (spin_until (() => stack.visible_child_name == "profile"));
    var profile = find_descendant (window, typeof (Kitsune.ProfileView)) as Kitsune.ProfileView;
    var collections = find_descendant (profile, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    var cell = collections.get_first_child () as Gtk.FlowBoxChild;
    assert (cell != null);
    var favorites = cell.child as Gtk.Button;
    assert (favorites != null && find_label (favorites, "Favorites") != null);
    favorites.clicked ();

    assert (spin_until (() => stack.visible_child_name == "profile-tag"));
    assert (nav.visible_page.tag == "main");
    var releases = stack.visible_child as Kitsune.TagReleasesView;
    assert (releases != null && releases.tag.id == "favorites");
    assert (stack.get_child_by_name ("profile") == profile);
    var releases_grid = find_descendant (releases, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (releases_grid.get_max_children_per_line () == 6);
    assert (button_by_tooltip (window, "Back").visible);

    window.set_default_size (480, 700);
    assert (spin_until (() => multi.layout_name == "narrow" && releases_grid.get_max_children_per_line () == 2));
    assert (stack.visible_child_name == "profile-tag" && nav.visible_page.tag == "main");
    window.set_default_size (1000, 700);
    assert (spin_until (() => multi.layout_name == "wide" && releases_grid.get_max_children_per_line () == 6));
    assert (stack.visible_child_name == "profile-tag");

    button_by_tooltip (window, "Back").clicked ();
    assert (spin_until (() => stack.visible_child_name == "profile"));
    assert (stack.get_child_by_name ("profile-tag") == null);
    assert (nav.visible_page.tag == "main");
    assert (critical_count == 0);
    window.destroy ();
}

private void find_chip_button (Gtk.Widget root, string label, ref Gtk.Button? found) {
    if (found != null) {
        return;
    }
    var button = root as Gtk.Button;
    if (button != null && button.has_css_class ("release-chip")) {
        var text = button.child as Gtk.Box;
        if (text != null) {
            for (var child = text.get_first_child (); child != null; child = child.get_next_sibling ()) {
                var lbl = child as Gtk.Label;
                if (lbl != null && lbl.label == label) {
                    found = button;
                    return;
                }
            }
        }
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        find_chip_button (child, label, ref found);
    }
}

private Adw.AlertDialog? find_alert_dialog_in (Gtk.Widget root) {
    var dialog = root as Adw.AlertDialog;
    if (dialog != null) {
        return dialog;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_alert_dialog_in (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Adw.AlertDialog? find_alert_dialog (Gtk.Widget host) {
    var found = find_alert_dialog_in (host);
    if (found != null) {
        return found;
    }
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        found = find_alert_dialog_in (toplevel);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void test_storage_warning_banner_and_explicit_recovery () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-corrupt-XXXXXX");
    var library = make_window_library (directory);
    var tags_file = library.paths.data_dir.get_child ("tags.json");
    try {
        tags_file.replace_contents ("{broken json\n".data, null, false, GLib.FileCreateFlags.NONE, null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    Adw.Banner? banner = null;
    find_storage_banner (window, ref banner);
    assert (banner != null);
    assert (spin_until (() => banner.revealed));
    assert (library.writes_blocked);
    GLib.Signal.emit_by_name (banner, "button-clicked");
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    assert (spin_until (() => !library.writes_blocked && !banner.revealed));
    assert (library.tags_snapshot ().size == 6);
    dialog.close ();
    assert (critical_count == 0);
    window.destroy ();
}

private class RecoveryFaultOperations : Object, Kitsune.AtomicFileOperations {
    private Kitsune.PosixAtomicFileOperations real = new Kitsune.PosixAtomicFileOperations ();
    public int writes_before_failure = -1;

    public int create_temp (string directory, string basename, out string temp_path) throws GLib.Error {
        if (writes_before_failure == 0) {
            temp_path = "";
            throw new GLib.IOError.FAILED ("injected index rebuild failure");
        }
        if (writes_before_failure > 0) {
            writes_before_failure--;
        }
        return real.create_temp (directory, basename, out temp_path);
    }

    public ssize_t write (int fd, uint8[] data) throws GLib.Error { return real.write (fd, data); }
    public void fsync_file (int fd) throws GLib.Error { real.fsync_file (fd); }
    public void close (int fd) throws GLib.Error { real.close (fd); }
    public void rename (string source, string destination) throws GLib.Error { real.rename (source, destination); }
    public void fsync_directory (string directory) throws GLib.Error { real.fsync_directory (directory); }
    public void unlink (string path) { real.unlink (path); }
}

private void assert_storage_backup (Kitsune.Library library, string prefix, string original) {
    try {
        var enumerator = library.paths.data_dir.enumerate_children (
            GLib.FileAttribute.STANDARD_NAME, GLib.FileQueryInfoFlags.NONE);
        GLib.FileInfo info;
        int matches = 0;
        while ((info = enumerator.next_file ()) != null) {
            string name = info.get_name ();
            if (!name.has_prefix (prefix)) {
                continue;
            }
            matches++;
            uint8[] bytes;
            string etag;
            library.paths.data_dir.get_child (name).load_contents (null, out bytes, out etag);
            assert (((string) bytes).substring (0, bytes.length) == original);
        }
        assert (matches == 1);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
}

private string read_storage_file (GLib.File file) {
    try {
        uint8[] bytes;
        string etag;
        file.load_contents (null, out bytes, out etag);
        return ((string) bytes).substring (0, bytes.length);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private void test_storage_recovers_queue_and_index_and_resumes_drain () {
    critical_count = 0;
    var f = new WindowSessionFixture ("pending-queue");
    var index_file = f.library.paths.data_dir.get_child ("episode_index.json");
    f.login_direct ();
    var window = f.show_window ();
    Adw.Banner? banner = null;
    find_storage_banner (window, ref banner);
    assert (banner != null);
    assert (spin_until (() => banner.revealed));
    assert (f.queue.sync_blocked);
    assert (!f.library.writes_blocked);

    try {
        var parser = new Json.Parser ();
        parser.load_from_data ("{\"id\":42,\"episodes\":[{\"id\":\"episode-42\",\"ordinal\":1}] }");
        f.library.release_cache.save (42, parser.get_root ());
        parser.load_from_data ("{\"id\":43,\"episodes\":[{\"id\":\"episode-43\",\"ordinal\":2}] }");
        f.library.release_cache.save (43, parser.get_root ());
        f.library.paths.cache_dir.get_child ("releases").get_child ("44.json").replace_contents (
            "broken cache\n".data, null, false, GLib.FileCreateFlags.NONE, null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    int release_id;
    double ordinal;
    assert (f.library.episode_index.lookup ("episode-42", out release_id, out ordinal));

    try {
        index_file.replace_contents ("broken index\n".data, null, false, GLib.FileCreateFlags.NONE, null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    f.library.refresh_status ();
    assert (f.library.writes_blocked);
    assert (Kitsune.EpisodeIndexStore.load (index_file).status == Kitsune.StorageStatus.CORRUPT);

    GLib.Signal.emit_by_name (banner, "button-clicked");
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    assert (spin_until (() => !f.queue.sync_blocked && !banner.revealed));
    assert (!f.library.writes_blocked);
    assert (Kitsune.EpisodeIndexStore.load (index_file).status == Kitsune.StorageStatus.READY);
    assert_storage_backup (f.library, "pending_ops.json.corrupt-", "not json\n");
    assert_storage_backup (f.library, "episode_index.json.corrupt-", "broken index\n");

    assert (f.library.episode_index.lookup ("episode-42", out release_id, out ordinal));
    assert (release_id == 42 && ordinal == 1.0);
    assert (f.library.episode_index.lookup ("episode-43", out release_id, out ordinal));
    assert (release_id == 43 && ordinal == 2.0);

    int mutations_before = f.endpoints.non_get_count ();
    assert (f.engine.favorite_added (42));
    assert (spin_until (() => f.engine.queue_size == 0 && f.endpoints.non_get_count () > mutations_before));
    assert (critical_count == 0);
    window.destroy ();
}

private void test_storage_recovery_rebuild_failure_stays_visible () {
    critical_count = 0;
    var operations = new RecoveryFaultOperations ();
    var f = new WindowSessionFixture (null, operations);
    var index_file = f.library.paths.data_dir.get_child ("episode_index.json");
    try {
        var parser = new Json.Parser ();
        parser.load_from_data ("{\"id\":42,\"episodes\":[{\"id\":\"episode-42\",\"ordinal\":1}] }");
        f.library.release_cache.save (42, parser.get_root ());
        index_file.replace_contents ("broken index\n".data, null, false, GLib.FileCreateFlags.NONE, null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    f.library.refresh_status ();
    f.login_direct ();
    var window = f.show_window ();
    Adw.Banner? banner = null;
    find_storage_banner (window, ref banner);
    assert (banner != null && banner.revealed);

    operations.writes_before_failure = 1;
    GLib.Test.expect_message (null, GLib.LogLevelFlags.LEVEL_WARNING,
        "*Episode-index recovery failed (g-io-error-quark:0)");
    GLib.Signal.emit_by_name (banner, "button-clicked");
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    assert (banner.revealed);
    assert (spin_until (() => find_label (window, "Recovery failed; the storage warning stays visible") != null));
    GLib.Test.assert_expected_messages ();
    assert (operations.writes_before_failure == 0);
    int release_id;
    double ordinal;
    assert (!f.library.episode_index.lookup ("episode-42", out release_id, out ordinal));
    assert_storage_backup (f.library, "episode_index.json.corrupt-", "broken index\n");
    assert (critical_count == 0);
    window.destroy ();
}

private void test_storage_recovery_preserves_unknown_queue_version () {
    critical_count = 0;
    var f = new WindowSessionFixture ("unknown-queue");
    var queue_file = f.library.paths.data_dir.get_child ("pending_ops.json");
    string original = read_storage_file (queue_file);
    var index_file = f.library.paths.data_dir.get_child ("episode_index.json");
    try {
        index_file.replace_contents ("broken index\n".data, null, false, GLib.FileCreateFlags.NONE, null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    f.library.refresh_status ();
    f.login_direct ();
    var window = f.show_window ();
    Adw.Banner? banner = null;
    find_storage_banner (window, ref banner);
    assert (banner != null && banner.revealed);

    GLib.Signal.emit_by_name (banner, "button-clicked");
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    assert (spin_until (() => Kitsune.EpisodeIndexStore.load (index_file).status == Kitsune.StorageStatus.READY));
    assert (banner.revealed);
    assert (f.queue.sync_blocked);
    assert (read_storage_file (queue_file) == original);
    assert (Kitsune.EpisodeIndexStore.load (index_file).status == Kitsune.StorageStatus.READY);
    assert (critical_count == 0);
    window.destroy ();
}

private void find_storage_banner (Gtk.Widget root, ref Adw.Banner? found) {
    if (found != null) {
        return;
    }
    var banner = root as Adw.Banner;
    if (banner != null && banner.button_label == "Recover") {
        found = banner;
        return;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        find_storage_banner (child, ref found);
    }
}

private void test_suggest_toast_moves_collection () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-suggest-XXXXXX");
    var library = make_window_library (directory);
    assert (library.set_membership ("planned", 1, true));
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    assert (library.save_position (1, 1.0, 120.0, "episode-1"));
    Gtk.Button? move_button = null;
    assert (spin_until (() => {
        move_button = button_by_label (window, "Move");
        return move_button != null;
    }));
    move_button.clicked ();
    assert (spin_until (() => library.tags_snapshot ().release_ids_for_tag ("watching").length == 1));
    assert (library.tags_snapshot ().release_ids_for_tag ("planned").length == 0);
    assert (endpoints.non_get_count () == 0);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_suggest_toast_ignores_changed_collection () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.settings.set_boolean ("auto-collections-watch-events", true);
    f.login_direct ();
    f.engine.pause ();
    var library = f.library;
    var queue_file = library.paths.data_dir.get_child ("pending_ops.json");
    int requests = f.endpoints.non_get_count ();
    assert (library.set_membership ("planned", 1, true));
    var window = f.show_window ();
    Adw.Toast? suggestion = null;
    ulong handler = window.toast_shown.connect ((toast) => {
        if (toast.button_label == "Move") {
            suggestion = toast;
        }
    });
    assert (library.save_position (1, 1.0, 120.0, "episode-1"));
    assert (suggestion != null);
    assert (library.move_collection (1, "planned", "watched"));
    string pending = read_storage_file (queue_file);
    int changes = 0;
    library.tags_changed.connect (() => { changes++; });
    suggestion.button_clicked ();
    assert (changes == 0);
    assert (read_storage_file (queue_file) == pending);
    var tags = library.tags_snapshot ();
    assert (tags.find ("watched").contains_release (1));
    assert (!tags.find ("watching").contains_release (1));

    // Older files can contain two statuses. Even when the original one
    // remains, accepting a suggestion must leave such a set untouched.
    assert (library.set_membership ("planned", 2, true));
    suggestion = null;
    assert (library.save_position (2, 1.0, 120.0, "episode-2"));
    assert (suggestion != null);
    try {
        library.tags_store.save (library.tags_snapshot ().add_release ("postponed", 2));
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    pending = read_storage_file (queue_file);
    changes = 0;
    suggestion.button_clicked ();
    assert (changes == 0);
    assert (read_storage_file (queue_file) == pending);
    tags = library.tags_snapshot ();
    assert (tags.find ("planned").contains_release (2));
    assert (tags.find ("postponed").contains_release (2));
    assert (!tags.find ("watching").contains_release (2));
    window.disconnect (handler);
    suggestion = null;
    assert (f.endpoints.non_get_count () == requests);
    assert (critical_count == 0);
    window.destroy ();
}

private class FakeSyncClock : Kitsune.PositionClock {
    public double current = 100.0;
    public override double now () { return current; }
}

private Adw.ToastOverlay? find_toast_overlay (Gtk.Widget root) {
    var overlay = root as Adw.ToastOverlay;
    if (overlay != null) {
        return overlay;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_toast_overlay (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void test_sync_error_toast_throttled () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    var clock = new FakeSyncClock ();
    f.sync_clock = clock;
    var window = f.show_window (null, null, clock);

    var overlay = find_toast_overlay (window);
    assert (overlay != null);
    var shown = new Adw.Toast[0];
    window.toast_shown.connect ((toast) => { shown += toast; });

    f.engine.sync_error ("add_favorite", 42, "boom");
    assert (spin_until (() => shown.length == 1));
    assert (shown[0].title == "Failed to sync your change with the server");
    assert (shown[0].timeout == 4);

    f.engine.sync_error ("add_favorite", 43, "boom again");
    assert (shown.length == 1);

    clock.current += 6.0;
    f.engine.sync_error ("add_favorite", 44, "boom third");
    assert (spin_until (() => shown.length == 2));

    window.destroy ();
    assert (critical_count == 0);
}

// --- Phase 4: session/sync integration ---

[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

private class FakeTokenStore : Object, Kitsune.TokenStore {
    public string? value = null;
    public bool delay_next_load;
    public bool fail_load;
    private SourceFunc? pending_load;

    public async string? load () throws Kitsune.TokenStoreError {
        if (fail_load) {
            throw new Kitsune.TokenStoreError.BACKEND ("Unavailable keyring");
        }
        string? captured = value;
        if (delay_next_load) {
            delay_next_load = false;
            pending_load = load.callback;
            yield;
        }
        return captured;
    }

    public void release_load () {
        var callback = (owned) pending_load;
        callback ();
    }

    public async void save (string token) throws Kitsune.TokenStoreError {
        value = token;
    }

    public async void clear () throws Kitsune.TokenStoreError {
        value = null;
    }
}

private class ManualPeriodicSyncScheduler : Object, Kitsune.PeriodicSyncScheduler {
    private Kitsune.PeriodicSyncCallback? callback = null;
    private Kitsune.PeriodicSyncCallback? stopped_callback = null;
    internal int starts = 0;
    internal int stops = 0;

    public void start (owned Kitsune.PeriodicSyncCallback callback) {
        this.callback = (owned) callback;
        starts++;
    }

    public void stop () {
        if (callback != null) {
            stopped_callback = (owned) callback;
        }
        stops++;
    }

    internal bool fire () {
        return callback != null ? callback () : false;
    }

    internal bool fire_late () {
        return stopped_callback != null ? stopped_callback () : false;
    }
}

private class ManualIdleScanScheduler : Object, Kitsune.IdleScanScheduler {
    private Kitsune.IdleScanCallback? callback = null;
    private Kitsune.IdleScanCallback? stopped_callback = null;
    internal int starts = 0;
    internal int stops = 0;
    internal uint initial_delay = 0;
    internal uint hourly_interval = 0;

    public void start (uint initial_delay_seconds, uint hourly_interval_seconds,
                       owned Kitsune.IdleScanCallback callback) {
        initial_delay = initial_delay_seconds;
        hourly_interval = hourly_interval_seconds;
        this.callback = (owned) callback;
        starts++;
    }

    public void stop () {
        if (callback != null) {
            stopped_callback = (owned) callback;
        }
        stops++;
    }

    internal bool fire (bool initial) {
        return callback != null && callback (initial);
    }

    internal bool fire_late (bool initial) {
        return stopped_callback != null && stopped_callback (initial);
    }
}

private class WindowIdleScanClock : Kitsune.PositionClock {
    internal double value;
    internal WindowIdleScanClock (double value) { this.value = value; }
    public override double now () { return value; }
}

private class WindowSessionFixture : Object {
    public string directory;
    public WindowEndpoints endpoints;
    public Kitsune.ApiTransport transport;
    public Kitsune.ApiClient client;
    public Kitsune.Library library;
    public Kitsune.PendingQueue queue;
    public Kitsune.SyncEngine engine;
    public Kitsune.SessionManager session;
    public FakeTokenStore store;
    public GLib.Settings settings;
    public Kitsune.PositionClock? sync_clock = null;

    public WindowSessionFixture (string? corrupt_store = null,
                                 Kitsune.AtomicFileOperations? storage_operations = null) {
        try {
            directory = GLib.DirUtils.make_tmp ("kitsune-window-session-XXXXXX");
            endpoints = new WindowEndpoints ();
            transport = new Kitsune.ApiTransport (endpoints.base_url, "test");
            client = new Kitsune.ApiClient (transport);
            settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, new_memory_settings_backend ());
            // The session scenarios exercise a catalog request (retry, cancellation, offline).
            settings.set_string ("navbar-desktop", "[\"catalog\",\"genres\",\"franchises\",\"tags\"]");
            settings.set_boolean ("auto-collections-watch-events", false);
            settings.set_boolean ("auto-collections-idle-scan", false);
            var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-devel");
            if (!paths.data_dir.query_exists ()) {
                paths.data_dir.make_directory_with_parents ();
            }
            if (!paths.cache_dir.query_exists ()) {
                paths.cache_dir.make_directory_with_parents ();
            }
            if (corrupt_store != null) {
                string contents = corrupt_store == "unknown-queue"
                    ? "{\"version\":999,\"ops\":[],\"future\":true}\n"
                    : "not json\n";
                string name = corrupt_store == "episode-index" ? "episode_index.json" : "pending_ops.json";
                paths.data_dir.get_child (name).replace_contents (
                    contents.data, null, false, GLib.FileCreateFlags.NONE, null);
            }
            library = new Kitsune.Library (paths, null, settings, null,
                storage_operations != null ? new Kitsune.AtomicFileWriter (storage_operations) : null);
            queue = new Kitsune.PendingQueue (paths.data_dir.get_child ("pending_ops.json"));
            engine = new Kitsune.SyncEngine (client, library, queue);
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

    ~WindowSessionFixture () {
        session.close ();
        engine.close ();
    }

    public Kitsune.Window show_window (Kitsune.PeriodicSyncScheduler? periodic_scheduler = null,
                                       Kitsune.IdleScanScheduler? idle_scheduler = null,
                                       Kitsune.PositionClock? idle_clock = null,
                                       Kitsune.RealtimeTransport? realtime = null) {
        var cache = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-window-cache-XXXXXX"));
        var loader = new Kitsune.ImageLoader (cache);
        try {
            string hero_url = "https://cdn.anilibria.top/static/login.BNUp9-nA.webp";
            string hash = GLib.Checksum.compute_for_string (GLib.ChecksumType.SHA256, hero_url);
            var png = GLib.Base64.decode ("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==");
            cache.get_child (hash.substring (0, 16) + ".webp").replace_contents (
                png, null, false, GLib.FileCreateFlags.NONE, null, null);
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("auth hero fixture failed: %s", error.message);
        }
        var window = new Kitsune.Window (client, loader,
            library, settings, session, engine, null, null, periodic_scheduler, idle_scheduler, idle_clock,
            sync_clock, realtime);
        window.present ();
        return window;
    }

    public void initialize_session () {
        bool done = false;
        session.initialize.begin ((obj, res) => {
            session.initialize.end (res);
            done = true;
        });
        assert (spin_until (() => done));
    }

    public void login_direct () {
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

private Gtk.ListBox[] collect_listboxes (Gtk.Widget root) {
    Gtk.ListBox[] boxes = {};
    var box = root as Gtk.ListBox;
    if (box != null) {
        boxes += box;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        foreach (var found in collect_listboxes (child)) {
            boxes += found;
        }
    }
    return boxes;
}

private Gtk.ListBox auth_sidebar (Kitsune.Window window) {
    var boxes = collect_listboxes (window);
    assert (boxes.length >= 2);
    return boxes[1];
}

private Adw.ActionRow auth_row (Kitsune.Window window) {
    var row = auth_sidebar (window).get_row_at_index (0) as Adw.ActionRow;
    assert (row != null);
    return row;
}

private Kitsune.AuthDialog? find_auth_dialog () {
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        var dialog = find_descendant (toplevel, typeof (Kitsune.AuthDialog)) as Kitsune.AuthDialog;
        if (dialog != null) {
            return dialog;
        }
    }
    return null;
}

private void drive_dialog_login (Kitsune.AuthDialog dialog) {
    var login_entry = find_descendant (dialog, typeof (Gtk.Entry)) as Gtk.Entry;
    var password_entry = find_descendant (dialog, typeof (Gtk.PasswordEntry)) as Gtk.PasswordEntry;
    assert (login_entry != null && password_entry != null);
    login_entry.set_text ("fox");
    password_entry.set_text ("pw");
    var sign_in = button_by_label (dialog, "Sign in");
    assert (sign_in != null);
    sign_in.clicked ();
}

private Adw.Banner? expired_banner (Kitsune.Window window) {
    return find_banner_by_prefix (window, "Your session has expired");
}

private Adw.Banner? find_banner_by_prefix (Gtk.Widget root, string prefix) {
    var banner = root as Adw.Banner;
    if (banner != null && banner.title.has_prefix (prefix)) {
        return banner;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_banner_by_prefix (child, prefix);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Image? image_by_tooltip (Gtk.Widget root, string tooltip) {
    var image = root as Gtk.Image;
    if (image != null && image.tooltip_text == tooltip) {
        return image;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = image_by_tooltip (child, tooltip);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void test_auth_rows_keep_presentations_in_sync () {
    var cache = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-auth-rows-XXXXXX"));
    var rows = new Kitsune.AuthRows (new Kitsune.ImageLoader (cache));
    rows.update (null, "ignored");
    assert (rows.wide_row.title == "Login");
    assert (rows.narrow_row.title == "Login");
    assert (rows.wide_row.subtitle == "");
    assert (rows.narrow_row.subtitle == "");

    var user = new Kitsune.User () { nickname = "Fox" };
    rows.update (user, "Synced now");
    assert (rows.wide_row.title == "Fox");
    assert (rows.narrow_row.title == "Fox");
    assert (rows.wide_row.subtitle == "Synced now");
    assert (rows.narrow_row.subtitle == "Synced now");
    assert (rows.wide_avatar.text == "Fox");
    assert (rows.narrow_avatar.text == "Fox");
    assert (rows.narrow_grid_avatar.text == "Fox");
    assert (rows.narrow_grid_label.label == "Fox");

    int activations = 0;
    rows.activated.connect (() => { activations++; });
    GLib.Signal.emit_by_name (rows.wide_row, "activated");
    assert (activations == 1);
    GLib.Signal.emit_by_name (rows.narrow_row, "activated");
    assert (activations == 2);
}

private void test_auth_rows_load_avatar_and_ignore_late_previous_account () {
    critical_count = 0;
    var endpoints = new WindowEndpoints ();
    string? previous_media_base = GLib.Environment.get_variable ("KITSUNE_MEDIA_BASE_URL");
    GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", endpoints.base_url, true);
    var cache = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-auth-avatar-XXXXXX"));
    var rows = new Kitsune.AuthRows (new Kitsune.ImageLoader (cache));
    var first = new Kitsune.User () {
        nickname = "Fox",
        avatar = endpoints.base_url + "/avatar.png"
    };
    rows.update (first, "Synced now");
    assert (spin_until (() => rows.wide_avatar.custom_image != null
        && rows.narrow_avatar.custom_image != null
        && rows.narrow_grid_avatar.custom_image != null));
    assert (endpoints.avatar_authorization == null);

    endpoints.hold_avatar = true;
    var previous = new Kitsune.User () {
        nickname = "Previous",
        avatar = endpoints.base_url + "/slow-avatar.png"
    };
    rows.update (previous, "Synced again");
    assert (rows.wide_avatar.custom_image == null);
    assert (rows.narrow_avatar.custom_image == null);
    assert (rows.narrow_grid_avatar.custom_image == null);
    assert (spin_until (() => endpoints.count_path ("GET", "/slow-avatar.png") >= 1));

    var second = new Kitsune.User () { nickname = "Raccoon" };
    rows.update (second, "Synced now");
    endpoints.hold_avatar = false;
    endpoints.release_avatar ();
    spin_until (() => false, 100);
    assert (rows.wide_avatar.custom_image == null);
    assert (rows.narrow_avatar.custom_image == null);
    assert (rows.narrow_grid_avatar.custom_image == null);
    assert (rows.wide_avatar.text == "Raccoon");

    rows.update (null, "");
    assert (rows.wide_avatar.custom_image == null);
    assert (rows.wide_avatar.text == "");
    if (previous_media_base == null) {
        GLib.Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
    } else {
        GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", previous_media_base, true);
    }
    assert (critical_count == 0);
}

private void test_auth_row_opens_fresh_dialog_per_open () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    var window = f.show_window ();
    assert (auth_sidebar (window).visible);
    assert (auth_row (window).title == "Login");
    GLib.Signal.emit_by_name (auth_row (window), "activated");
    assert (find_auth_dialog () == null);

    auth_sidebar (window).select_row (auth_row (window));
    var first = find_auth_dialog ();
    assert (first != null);
    assert (!first.cancellable.is_cancelled ());
    first.close ();
    assert (spin_until (() => find_auth_dialog () == null));

    // Single-use cancellable: a second open must build a fresh dialog.
    auth_sidebar (window).select_row (auth_row (window));
    var second = find_auth_dialog ();
    assert (second != null && second != first);
    assert (!second.cancellable.is_cancelled ());
    var reference = GLib.WeakRef (first);
    first = null;
    assert (spin_until (() => reference.get () == null));
    second.close ();
    assert (critical_count == 0);
    window.destroy ();
}

private Kitsune.Window fresh_login_merge_dialog (WindowSessionFixture f, out Adw.AlertDialog dialog) {
    assert (f.library.set_membership ("favorites", 1, true));
    assert (f.library.set_membership ("watching", 11, true));
    f.endpoints.favorites_json = "[2,3]";
    f.endpoints.collections_json = "[[4,\"WATCHING\"],[5,\"WATCHED\"],[6,\"PLANNED\"]]";
    f.engine.pause ();
    int sync_starts = 0;
    ulong started_handler = f.engine.sync_started.connect (() => { sync_starts++; });
    var window = f.show_window ();
    auth_sidebar (window).select_row (auth_row (window));
    var auth = find_auth_dialog ();
    assert (auth != null);
    drive_dialog_login (auth);
    assert (spin_until (() => {
        var candidate = find_alert_dialog (window);
        return candidate != null && candidate.heading == "Sync data";
    }));
    dialog = find_alert_dialog (window);
    string expected_body = "Local: 1 favorites, 1 in collections\n" +
        "Server: 2 favorites, 3 in collections\n" +
        "\"Keep server\" removes the local data";
    assert (dialog.body == expected_body);
    assert (sync_starts == 0);
    f.engine.disconnect (started_handler);
    assert (f.engine.last_sync == 0.0);
    assert (f.engine.queue_size == 0);
    assert (f.library.is_favorited (1) && !f.library.is_favorited (2));
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == 1);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/collections/ids") == 1);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/views/timecodes") == 0);
    assert (f.endpoints.non_get_count () == 1);
    return window;
}

private void test_destroy_with_pending_merge_choice () {
    var f = new WindowSessionFixture ();
    Adw.AlertDialog dialog;
    var window = fresh_login_merge_dialog (f, out dialog);
    var reference = GLib.WeakRef (window);
    window.destroy ();
    window = null;
    assert (spin_until (() => reference.get () == null));
    GLib.Signal.emit_by_name (dialog, "response", "merge");
    assert (f.engine.last_sync == 0.0 && !f.engine.is_syncing);
}

private void test_destroy_with_pending_adult_gate () {
    var f = new WindowSessionFixture ();
    var window = f.show_window ();
    var release = playable_release (true);
    window.show_release_and_play (release, release.episodes[0]);
    assert (find_alert_dialog (window) != null);
    var reference = GLib.WeakRef (window);
    window.destroy ();
    window = null;
    assert (spin_until (() => reference.get () == null));
}

private void test_fresh_login_profile_network_ok_does_not_start_restored_pull () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    assert (f.library.set_membership ("favorites", 1, true));
    f.endpoints.favorites_json = "[2]";
    var window = f.show_window ();
    var catalog = find_descendant (window, typeof (Kitsune.CatalogView)) as Kitsune.CatalogView;
    assert (spin_until (() => catalog_flowbox (catalog).get_first_child () != null));

    f.endpoints.hold_profile = true;
    auth_sidebar (window).select_row (auth_row (window));
    drive_dialog_login (find_auth_dialog ());
    // A provisional token must not publish a user or enable writes while
    // profile validation is suspended, even when the network returns.
    assert (spin_until (() => f.session.is_logged_in
        && f.endpoints.count_path ("GET", "/accounts/users/me/profile") == 1));
    assert (f.session.user == null && f.transport.account_pending);
    assert (!f.library.toggle_favorite (5) && !f.engine.can_dispatch);

    f.endpoints.fail_catalog_transport = true;
    catalog.retry ();
    assert (spin_until (() => f.transport.offline));
    GLib.Signal.emit_by_name (f.transport, "network-ok");
    spin_until (() => false, 100);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/profile") == 1);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/views/timecodes") == 0);

    f.endpoints.fail_catalog_transport = false;
    f.endpoints.hold_profile = false;
    f.endpoints.release_profiles ();
    assert (spin_until (() => {
        var candidate = find_alert_dialog (window);
        return candidate != null && candidate.heading == "Sync data";
    }));
    spin_until (() => false, 100);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/profile") == 1);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/views/timecodes") == 0);
    assert (f.library.is_favorited (1) && !f.library.is_favorited (2));
    assert (critical_count == 0);
    window.destroy ();
}

private void test_login_merge_choice_waits_then_merges () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    Adw.AlertDialog dialog;
    var window = fresh_login_merge_dialog (f, out dialog);
    int sync_starts = 0;
    ulong started_handler = f.engine.sync_started.connect (() => { sync_starts++; });
    GLib.Signal.emit_by_name (dialog, "response", "merge");
    GLib.Signal.emit_by_name (dialog, "response", "merge");
    assert (spin_until (() => f.engine.last_sync > 0));
    assert (sync_starts == 1);
    f.engine.disconnect (started_handler);
    assert (f.library.is_favorited (1) && f.library.is_favorited (2) && f.library.is_favorited (3));
    f.engine.resume ();
    assert (spin_until (() => f.endpoints.count_path ("POST", "/accounts/users/me/favorites") >= 1));
    assert (spin_until (() => f.engine.queue_size == 0));
    assert (critical_count == 0);
    window.destroy ();
}

private void test_login_keep_local_uses_prefer_local () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    Adw.AlertDialog dialog;
    var window = fresh_login_merge_dialog (f, out dialog);
    GLib.Signal.emit_by_name (dialog, "response", "local");
    assert (spin_until (() => f.engine.last_sync > 0));
    assert (f.library.is_favorited (1) && !f.library.is_favorited (2));
    assert (f.engine.queue_size > 0);
    f.engine.resume ();
    assert (spin_until (() => f.endpoints.count_path ("DELETE", "/accounts/users/me/favorites") >= 2));
    assert (spin_until (() => f.engine.queue_size == 0));
    assert (critical_count == 0);
    window.destroy ();
}

private void test_login_keep_server_resets_local_before_pull () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    Adw.AlertDialog dialog;
    var window = fresh_login_merge_dialog (f, out dialog);
    GLib.Signal.emit_by_name (dialog, "response", "server");
    assert (spin_until (() => f.engine.last_sync > 0));
    assert (!f.library.is_favorited (1) && f.library.is_favorited (2) && f.library.is_favorited (3));
    assert (f.library.tags_snapshot ().release_ids_for_tag ("watching").length == 1);
    assert (f.library.tags_snapshot ().release_ids_for_tag ("watching")[0] == 4);
    assert (f.engine.queue_size == 0);
    f.engine.resume ();
    spin_until (() => false, 100);
    assert (f.endpoints.count_path ("POST", "/accounts/users/me/favorites") == 0);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_login_merge_cancel_is_inert_and_releases_dialog () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    Adw.AlertDialog dialog;
    var window = fresh_login_merge_dialog (f, out dialog);
    var dialog_reference = GLib.WeakRef (dialog);
    GLib.Signal.emit_by_name (dialog, "response", "cancel");
    dialog.close ();
    dialog = null;
    assert (spin_until (() => dialog_reference.get () == null));
    spin_until (() => false, 100);
    assert (f.engine.last_sync == 0.0 && f.engine.queue_size == 0);
    assert (f.library.is_favorited (1) && !f.library.is_favorited (2));
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/views/timecodes") == 0);
    assert (f.endpoints.non_get_count () == 1);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_login_merge_count_failure_asks_before_upload () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    assert (f.library.set_membership ("favorites", 1, true));
    f.endpoints.favorites_json = "[2]";
    f.endpoints.favorites_status = 500;
    f.engine.pause ();
    var window = f.show_window ();
    auth_sidebar (window).select_row (auth_row (window));
    drive_dialog_login (find_auth_dialog ());
    assert (spin_until (() => find_alert_dialog (window) != null));
    var alert = find_alert_dialog (window);
    assert (alert.heading == "Sync data" && alert.body.contains ("Server totals are unavailable."));
    assert (f.engine.awaiting_import && f.engine.last_sync == 0 && f.engine.queue_size == 0);
    GLib.Signal.emit_by_name (alert, "response", "merge");
    assert (spin_until (() => f.engine.last_sync > 0 && !f.engine.awaiting_import));
    f.engine.resume ();
    assert (spin_until (() => f.endpoints.count_path ("POST", "/accounts/users/me/favorites") >= 1));
    window.destroy ();
}

private void test_guest_progress_requires_choice () {
    var f = new WindowSessionFixture ();
    assert (f.library.save_position (42, 1, 21.7, "guest"));
    var window = f.show_window ();
    auth_sidebar (window).select_row (auth_row (window));
    drive_dialog_login (find_auth_dialog ());
    assert (spin_until (() => find_alert_dialog (window) != null));
    var dialog = find_alert_dialog (window);
    assert (dialog.body.contains ("Local watch progress"));
    assert (f.engine.awaiting_import);
    GLib.Signal.emit_by_name (dialog, "response", "cancel");
    dialog.close ();
    assert (spin_until (() => find_alert_dialog (window) == null));
    f.engine.flush_timecodes ();
    assert (f.engine.queue_size == 0 && f.engine.last_sync == 0);
    assert (f.endpoints.count_path ("POST", "/accounts/users/me/views/timecodes") == 0);
    var restored = new Kitsune.SyncEngine (f.client, f.library, f.queue);
    restored.set_user_id (7);
    assert (restored.awaiting_import);
    restored.close ();
    button_by_tooltip (window, "Sync now").clicked ();
    assert (spin_until (() => find_alert_dialog (window) != null));
    GLib.Signal.emit_by_name (find_alert_dialog (window), "response", "merge");
    assert (spin_until (() => !f.engine.awaiting_import && f.engine.queue_size == 0 &&
        f.endpoints.count_path ("POST", "/accounts/users/me/views/timecodes") == 1));
    assert (f.library.positions.get_position (42, 1) == 21.7);
    window.destroy ();
}

private void test_login_merge_response_after_logout_or_close_is_inert () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    Adw.AlertDialog dialog;
    var window = fresh_login_merge_dialog (f, out dialog);
    f.session.logout.begin ();
    assert (spin_until (() => !f.session.is_logged_in));
    GLib.Signal.emit_by_name (dialog, "response", "server");
    spin_until (() => false, 100);
    assert (f.engine.last_sync == 0.0 && f.engine.queue_size == 0);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/views/timecodes") == 0);
    window.destroy ();
    GLib.Signal.emit_by_name (dialog, "response", "merge");
    spin_until (() => false, 50);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/views/timecodes") == 0);
    assert (critical_count == 0);
}

private void test_restored_token_keeps_unowned_guest_edits (bool cached) {
    var f = new WindowSessionFixture ();
    if (cached) {
        try {
            var checkpoint = f.library.paths.data_dir.get_child ("sync_snapshot.json");
            var snapshot = """{"version":1,"uid":7,"last_full":1234,"favorites":{},"collections":{}}""";
            checkpoint.replace_contents (snapshot.data, null, false, GLib.FileCreateFlags.NONE, null);
        } catch (GLib.Error error) {
            assert_not_reached ();
        }
    }
    f.store.value = "restored-token";
    f.store.delay_next_load = true;
    bool done = false;
    f.session.initialize.begin ((source, result) => {
        f.session.initialize.end (result);
        done = true;
    });
    var window = f.show_window ();
    assert (!f.transport.account_pending && !f.session.is_logged_in);
    assert (f.library.set_membership ("favorites", 1, true));
    assert (f.library.save_position (42, 1, 21.7, "guest"));
    f.store.release_load ();
    assert (spin_until (() => done));
    window.restore_session ();
    assert (spin_until (() => find_alert_dialog (window) != null));
    var dialog = find_alert_dialog (window);
    assert (dialog.heading == "Sync data");
    GLib.Signal.emit_by_name (dialog, "response", "cancel");
    dialog.close ();
    f.engine.flush_timecodes ();
    assert (f.engine.queue_size == 0 && !f.engine.is_syncing);
    assert (f.engine.awaiting_import && f.library.is_favorited (1));
    assert (f.endpoints.count_path ("POST", "/accounts/users/me/views/timecodes") == 0);

    // Explicit consent is remembered, including when a checkpoint from
    // this UID survived the loss of the owner setting.
    assert (spin_until (() => find_alert_dialog (window) == null));
    auth_sidebar (window).select_row (auth_row (window));
    button_by_tooltip (window, "Sync now").clicked ();
    assert (spin_until (() => find_alert_dialog (window) != null));
    dialog = find_alert_dialog (window);
    GLib.Signal.emit_by_name (dialog, "response", "merge");
    dialog.close ();
    assert (spin_until (() => !f.engine.awaiting_import && f.engine.queue_size == 0 &&
        f.endpoints.count_path ("POST", "/accounts/users/me/views/timecodes") == 1));
    window.destroy ();
    var saved = new Kitsune.SyncEngine (f.client, f.library, f.queue);
    saved.set_user_id (7);
    assert (!saved.awaiting_import && saved.last_full > 0);
    saved.close ();
    f.endpoints.favorites_json = "[1]";
    window = f.show_window ();
    assert (spin_until (() => f.engine.last_light > 0));
    assert (!f.engine.awaiting_import && find_alert_dialog (window) == null);
    window.destroy ();
}

private void test_first_sync_after_counts_recovery (bool offline) {
    var f = new WindowSessionFixture ();
    var scheduler = new ManualPeriodicSyncScheduler ();
    var window = f.show_window (scheduler);
    assert (spin_until (() => f.endpoints.catalog_requests == 1 && f.transport.scheduler.active == 0));
    if (offline) {
        f.endpoints.fail_counts_transport = true;
    } else {
        f.endpoints.favorites_status = 429;
    }
    f.login_direct ();
    if (offline) {
        assert (spin_until (() => f.transport.offline));
        f.endpoints.fail_counts_transport = false;
        var catalog = find_descendant (window, typeof (Kitsune.CatalogView)) as Kitsune.CatalogView;
        catalog.retry ();
    } else {
        assert (spin_until (() => f.transport.retry_after_seconds > 0));
    }
    assert (spin_until (() => scheduler.starts == 1 && f.engine.last_full > 0));
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/views/history") == 1);
    assert (f.endpoints.non_get_count () == 1);
    window.destroy ();
}

private void test_stale_profile_confirmation (bool logout) {
    var f = new WindowSessionFixture ();
    var window = f.show_window ();
    f.login_direct ();
    assert (spin_until (() => f.engine.last_full > 0 && !f.engine.is_syncing));
    var profile = find_descendant (window, typeof (Kitsune.ProfileView)) as Kitsune.ProfileView;
    assert (profile != null);
    var button = logout ? button_by_label (profile, "Log out") : button_by_tooltip (profile, "Clear local data");
    assert (button != null && button.sensitive);
    button.clicked ();
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    f.endpoints.profile_json = """{"id":8,"login":"other","nickname":"Other"}""";
    f.login_direct ();
    assert (spin_until (() => f.engine.last_full > 0 && !f.engine.is_syncing));
    assert (f.session.user != null && f.session.user.id == 8);
    f.engine.pause ();
    assert (f.library.set_membership ("favorites", 42, true));
    assert (f.engine.queue_size == 1);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    assert (!f.engine.is_syncing && !f.transport.account_pending);
    assert (f.session.is_logged_in && f.library.is_favorited (42) && f.engine.queue_size == 1);
    window.destroy ();
}

private void test_locked_keyring_local_logout (bool change_owner) {
    var f = new WindowSessionFixture ();
    f.settings.set_int ("last-user-id", 7);
    f.store.fail_load = true;
    assert (f.library.set_membership ("favorites", 1, true));
    f.initialize_session ();
    assert (f.transport.account_pending && !f.session.is_logged_in && f.session.credentials_unavailable);
    var window = f.show_window ();
    auth_sidebar (window).select_row (auth_row (window));
    var auth = find_auth_dialog ();
    var logout = button_by_label (auth, "Log out");
    assert (logout != null);
    logout.clicked ();
    var dialog = find_alert_dialog (window);
    assert (dialog != null && dialog.heading == "Log Out?");
    GLib.Signal.emit_by_name (dialog, "response", "cancel");
    dialog.close ();
    assert (spin_until (() => find_alert_dialog (window) == null));
    assert (f.settings.get_int ("last-user-id") == 7 && f.library.is_favorited (1));
    logout.clicked ();
    dialog = find_alert_dialog (window);
    assert (dialog != null);
    if (change_owner) {
        f.endpoints.profile_json = """{"id":8,"login":"other","nickname":"Other"}""";
        f.login_direct ();
        assert (spin_until (() => f.engine.last_full > 0 && !f.engine.is_syncing));
        assert (f.session.user != null && f.session.user.id == 8);
        f.engine.pause ();
        assert (f.library.set_membership ("favorites", 42, true));
    }
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    dialog.close ();
    if (change_owner) {
        assert (f.session.is_logged_in && f.library.is_favorited (42) && f.engine.queue_size == 1);
    } else {
        assert (spin_until (() => !f.transport.account_pending && find_auth_dialog () == null));
        assert (f.settings.get_int ("last-user-id") == 0 && !f.library.is_favorited (1));
        assert (f.library.set_membership ("favorites", 2, true) && f.engine.queue_size == 0);
        assert (f.endpoints.non_get_count () == 0);
    }
    window.destroy ();
}

private void test_stale_import_response () {
    var f = new WindowSessionFixture ();
    Adw.AlertDialog original;
    var window = fresh_login_merge_dialog (f, out original);
    f.endpoints.profile_json = """{"id":8,"login":"other","nickname":"Other"}""";
    f.endpoints.favorites_json = "[]";
    f.endpoints.collections_json = "[]";
    f.login_direct ();
    assert (spin_until (() => f.session.user.id == 8 && f.engine.last_full > 0 && !f.engine.is_syncing));
    assert (f.library.set_membership ("favorites", 42, true));
    GLib.Signal.emit_by_name (original, "response", "server");
    assert (!f.engine.is_syncing);
    assert (f.library.is_favorited (42));
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/views/history") == 1);
    window.destroy ();
}

private void test_deferred_first_sync_cancelled_on_logout () {
    var f = new WindowSessionFixture ();
    var scheduler = new ManualPeriodicSyncScheduler ();
    var window = f.show_window (scheduler);
    f.endpoints.favorites_status = 429;
    f.login_direct ();
    assert (spin_until (() => f.transport.retry_after_seconds > 0));
    f.session.logout.begin ();
    assert (spin_until (() => !f.session.is_logged_in && f.transport.retry_after_seconds == 0));
    assert (!f.engine.is_syncing);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/views/timecodes") == 0);
    assert (scheduler.starts == 0);
    window.destroy ();
}

private void test_restored_token_validates_with_quiet_prefer_server () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.store.value = "restored-token";
    f.settings.set_int ("last-user-id", 7);
    assert (f.library.set_membership ("favorites", 1, true));
    f.endpoints.favorites_json = "[2]";
    f.initialize_session ();
    assert (f.session.is_logged_in);
    assert (f.session.user == null);
    var scheduler = new ManualPeriodicSyncScheduler ();
    var window = f.show_window (scheduler);
    assert (auth_row (window).title == "...");
    assert (auth_row (window).subtitle == "Not synced yet");
    var loading_avatar = find_descendant (auth_row (window), typeof (Adw.Avatar)) as Adw.Avatar;
    assert (loading_avatar != null && loading_avatar.text == "...");
    assert (spin_until (() => f.endpoints.count_path ("GET", "/accounts/users/me/profile") >= 1));
    assert (spin_until (() => scheduler.starts == 1));
    assert (auth_row (window).title == "Fox");
    // Quiet PREFER_SERVER pull: server membership replaces local, no writes.
    assert (spin_until (() => {
        var ids = f.library.tags_snapshot ().release_ids_for_tag ("favorites");
        return ids.length == 1 && ids[0] == 2;
    }));
    assert (f.endpoints.non_get_count () == 0);
    assert (content_stack (window).visible_child_name != "profile");
    assert (critical_count == 0);
    window.destroy ();
}

private void test_restored_token_retries_after_transport_recovery_and_drains_queue () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.store.value = "restored-token";
    f.settings.set_int ("last-user-id", 7);
    f.initialize_session ();
    f.endpoints.fail_profile_transport = true;
    f.endpoints.fail_catalog_transport = true;
    f.endpoints.favorites_json = "[2]";
    var payload = new Json.Node (Json.NodeType.OBJECT);
    payload.set_object (new Json.Object ());
    try {
        f.queue.enqueue ("add_favorite", 44, 7, payload);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("queue setup failed: %s", error.message);
    }
    var scheduler = new ManualPeriodicSyncScheduler ();
    var window = f.show_window (scheduler);
    assert (spin_until (() => f.endpoints.count_path ("GET", "/accounts/users/me/profile") == 1
        && offline_banner (window).revealed));
    assert (f.engine.queue_size == 1);

    f.endpoints.fail_profile_transport = false;
    f.endpoints.fail_catalog_transport = false;
    GLib.Signal.emit_by_name (offline_banner (window), "button-clicked");
    bool recovered = spin_until (() => f.endpoints.count_path ("GET", "/accounts/users/me/profile") == 2
        && f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") >= 1
        && f.endpoints.count_path ("GET", "/accounts/users/me/views/timecodes") >= 1
        && f.endpoints.count_path ("POST", "/accounts/users/me/favorites") == 1
        && f.engine.queue_size == 0 && scheduler.starts == 1);
    if (!recovered) {
        foreach (var request in f.endpoints.requests) {
            GLib.printerr ("recovery request: %s\n", request);
        }
        GLib.printerr ("recovery queue=%d scheduler=%d expired=%s\n", f.engine.queue_size,
            scheduler.starts, f.session.is_expired.to_string ());
    }
    assert (recovered);
    assert (auth_row (window).title == "Fox");
    assert (find_auth_dialog () == null);
    var alert = find_alert_dialog (window);
    assert (alert == null || alert.heading != "Sync data");
    assert (critical_count == 0);
    window.destroy ();
}

private const string PROFILE_PATH = "/accounts/users/me/profile";

private Kitsune.Window start_restored_profile (WindowSessionFixture f, uint status) {
    f.store.value = "restored-token";
    f.settings.set_int ("last-user-id", 7);
    f.initialize_session ();
    f.endpoints.profile_status = status;
    var window = f.show_window ();
    assert (spin_until (() => f.endpoints.count_path ("GET", PROFILE_PATH) == 1 &&
        f.transport.scheduler.active == 0));
    assert (!f.transport.offline && !f.session.is_expired && f.transport.account_pending);
    assert (!f.engine.can_dispatch && f.session.user == null);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == 0);
    return window;
}

private void test_restored_token_retries_temporary_failure (uint status) {
    var f = new WindowSessionFixture ();
    var window = start_restored_profile (f, status);
    if (status == 429) {
        assert (f.transport.retry_after_seconds > 0);
    }
    f.endpoints.profile_status = 200;
    // Application.initialize and the window may both ask for restoration.
    // Neither another call nor a network hint bypasses the pending delay.
    window.restore_session ();
    window.restore_session ();
    GLib.Signal.emit_by_name (f.transport, "network-ok");
    spin_until (() => false, 150);
    assert (f.endpoints.count_path ("GET", PROFILE_PATH) == 1);
    assert (spin_until (() => f.session.user != null && f.engine.last_full > 0, 4000));
    assert (f.endpoints.count_path ("GET", PROFILE_PATH) == 2);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == 1);
    assert (f.endpoints.non_get_count () == 0);
    assert (f.engine.can_dispatch && !f.transport.account_pending);
    assert (auth_row (window).title == "Fox");
    window.destroy ();
}

private void test_restored_retry_cancelled_on_window_destroy () {
    var f = new WindowSessionFixture ();
    Kitsune.Window? window = start_restored_profile (f, 503);
    var reference = GLib.WeakRef (window);
    window.destroy ();
    window = null;
    assert (spin_until (() => reference.get () == null));
    f.endpoints.profile_status = 200;
    spin_until (() => false, 1250);
    assert (f.session.user == null && f.endpoints.count_path ("GET", PROFILE_PATH) == 1);
}

private void test_restored_retry_cancelled_on_token_change () {
    var f = new WindowSessionFixture ();
    var window = start_restored_profile (f, 429);
    f.endpoints.profile_status = 200;
    f.transport.token = "replaced-token";
    assert (spin_until (() => f.transport.retry_after_seconds == 0));
    spin_until (() => false, 150);
    assert (f.session.user == null && f.endpoints.count_path ("GET", PROFILE_PATH) == 1);
    window.destroy ();
}

private void test_restored_retry_cancelled_on_logout () {
    var f = new WindowSessionFixture ();
    var window = start_restored_profile (f, 503);
    f.endpoints.profile_status = 200;
    f.session.logout.begin ();
    assert (spin_until (() => !f.session.is_logged_in));
    spin_until (() => false, 1250);
    assert (f.session.user == null && f.endpoints.count_path ("GET", PROFILE_PATH) == 1);
    assert (f.endpoints.count_path ("POST", "/accounts/users/auth/logout") == 1);
    window.destroy ();
}

private void test_restored_retry_superseded_by_login () {
    var f = new WindowSessionFixture ();
    var window = start_restored_profile (f, 503);
    f.endpoints.profile_status = 200;
    f.endpoints.hold_login = true;
    bool signed_in = false;
    f.session.login_with_credentials.begin ("fox", "pw", null, (source, result) => {
        try {
            f.session.login_with_credentials.end (result);
            signed_in = true;
        } catch (GLib.Error error) {
            assert_not_reached ();
        }
    });
    assert (spin_until (() => f.endpoints.count_path ("POST", "/accounts/users/auth/login") == 1));
    // The old credential is still present until login returns. Its pending
    // profile GET must not unlock that session under the new login.
    spin_until (() => false, 1250);
    assert (f.session.user == null && f.endpoints.count_path ("GET", PROFILE_PATH) == 1);
    f.endpoints.release_login ();
    assert (spin_until (() => signed_in && f.engine.last_full > 0));
    assert (f.endpoints.count_path ("GET", PROFILE_PATH) == 2);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == 2);
    window.destroy ();
}

private void test_restored_validation_cancelled_on_window_destroy () {
    var f = new WindowSessionFixture ();
    f.store.value = "restored-token";
    f.settings.set_int ("last-user-id", 7);
    f.initialize_session ();
    f.endpoints.hold_profile = true;
    Kitsune.Window? window = f.show_window ();
    assert (spin_until (() => f.endpoints.count_path ("GET", PROFILE_PATH) == 1));
    var reference = GLib.WeakRef (window);
    window.destroy ();
    window = null;
    assert (spin_until (() => reference.get () == null));
    assert (spin_until (() => f.transport.scheduler.active == 0, 1000));
    f.endpoints.release_profiles ();
    spin_until (() => false, 100);
    assert (f.session.user == null && f.transport.account_pending);
    assert (f.engine.last_full == 0);
}

private void test_double_initialize_preserves_validation () {
    var f = new WindowSessionFixture ();
    f.store.value = "restored-token";
    f.settings.set_int ("last-user-id", 7);
    f.store.delay_next_load = true;
    bool first_done = false;
    f.session.initialize.begin ((source, result) => {
        f.session.initialize.end (result);
        first_done = true;
    });
    f.store.value = "current-token";
    f.initialize_session ();
    f.endpoints.profile_json = """{"id":8,"login":"other","nickname":"Other"}""";
    f.endpoints.hold_profile = true;
    var window = f.show_window ();
    assert (spin_until (() => f.endpoints.count_path ("GET", PROFILE_PATH) == 1));
    uint64 token_generation = f.transport.token_generation;
    f.store.release_load ();
    assert (spin_until (() => first_done));
    window.restore_session ();
    f.endpoints.release_profiles ();
    assert (f.transport.token_generation == token_generation && f.transport.token == "current-token");
    assert (spin_until (() => f.session.user != null && f.engine.last_full > 0));
    assert (f.session.user.id == 8 && f.settings.get_int ("last-user-id") == 8);
    assert (f.endpoints.count_path ("GET", PROFILE_PATH) == 1);
    window.destroy ();
}

private void test_delayed_load_cannot_revive_old_session (bool logout) {
    var f = new WindowSessionFixture ();
    f.store.value = "obsolete-token";
    f.settings.set_int ("last-user-id", 7);
    f.store.delay_next_load = true;
    bool first_done = false;
    f.session.initialize.begin ((source, result) => {
        f.session.initialize.end (result);
        first_done = true;
    });
    var window = f.show_window ();
    assert (f.transport.account_pending && !f.session.is_logged_in);
    if (logout) {
        bool done = false;
        f.session.logout.begin (null, (source, result) => {
            f.session.logout.end (result);
            done = true;
        });
        assert (spin_until (() => done));
    } else {
        f.store.value = null;
        f.initialize_session ();
    }
    f.store.release_load ();
    assert (spin_until (() => first_done));
    window.restore_session ();
    spin_until (() => false, 100);
    assert (f.transport.token == null && !f.session.is_logged_in && f.session.user == null);
    assert (f.transport.account_pending == !logout);
    assert (f.settings.get_int ("last-user-id") == (logout ? 0 : 7));
    assert (f.endpoints.count_path ("GET", PROFILE_PATH) == 0);
    window.destroy ();
}

private void test_restored_pull_releases_window () {
    var f = new WindowSessionFixture ();
    f.store.value = "restored-token";
    f.settings.set_int ("last-user-id", 7);
    f.initialize_session ();
    f.endpoints.hold_favorites = true;
    Kitsune.Window? window = f.show_window ();
    assert (spin_until (() => f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == 1));
    var reference = GLib.WeakRef (window);
    window.destroy ();
    window = null;
    assert (spin_until (() => reference.get () == null, 1000));
    f.endpoints.hold_favorites = false;
    f.endpoints.release_favorites ();
    assert (spin_until (() => !f.engine.is_syncing));
}

private void test_restored_token_network_ok_does_not_duplicate_withheld_validation () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.store.value = "restored-token";
    f.settings.set_int ("last-user-id", 7);
    f.initialize_session ();
    f.endpoints.hold_profile = true;
    f.endpoints.fail_catalog_transport = true;
    var window = f.show_window ();
    assert (spin_until (() => f.endpoints.count_path ("GET", "/accounts/users/me/profile") == 1
        && offline_banner (window).revealed));

    f.endpoints.fail_catalog_transport = false;
    GLib.Signal.emit_by_name (offline_banner (window), "button-clicked");
    assert (spin_until (() => f.endpoints.catalog_requests == 2 && !offline_banner (window).revealed));
    spin_until (() => false, 100);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/profile") == 1);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == 0);

    f.endpoints.hold_profile = false;
    f.endpoints.release_profiles ();
    assert (spin_until (() => f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") >= 1));
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/profile") == 1);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_expired_restored_token_is_not_retried_on_network_ok () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.store.value = "restored-token";
    f.settings.set_int ("last-user-id", 7);
    f.initialize_session ();
    f.endpoints.profile_status = 401;
    f.endpoints.fail_catalog_transport = true;
    var window = f.show_window ();
    assert (spin_until (() => f.session.is_expired && expired_banner (window).revealed
        && offline_banner (window).revealed));
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/profile") == 1);

    f.endpoints.profile_status = 200;
    f.endpoints.fail_catalog_transport = false;
    GLib.Signal.emit_by_name (offline_banner (window), "button-clicked");
    assert (spin_until (() => f.endpoints.catalog_requests == 2 && !offline_banner (window).revealed));
    spin_until (() => false, 100);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/profile") == 1);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == 0);
    window.restore_session ();
    spin_until (() => false, 1100);
    assert (f.endpoints.count_path ("GET", PROFILE_PATH) == 1);
    assert (f.session.is_expired && expired_banner (window).revealed);
    assert (critical_count == 0);
    window.destroy ();
}

private void prepare_window_idle_scan (Kitsune.Library library, double now) {
    try {
        assert (library.set_membership ("watching", 200, true));
        library.positions.save_position (200, 1.0, 100.0, "e200");
        var entry = new Kitsune.WatchPositionEntry (100.0, "e200", now - 35 * 86400.0);
        var stale = new Kitsune.WatchPositionsSnapshot (
            new string[] {"200_1.0"}, new Kitsune.WatchPositionEntry[] {entry});
        new Kitsune.WatchPositionsStore (
            library.paths.data_dir.get_child ("watch_positions.json")).save (stale);
        library.positions.load ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("idle-scan setup failed: %s", error.message);
    }
}

private void test_idle_scan_schedule_gates_debounce_and_dispose () {
    critical_count = 0;
    double NOW = 1700000200.75;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-idle-scan-XXXXXX");
    var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, new_memory_settings_backend ());
    settings.set_boolean ("auto-collections-idle-scan", true);
    var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-test");
    try {
        paths.data_dir.make_directory_with_parents ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("idle-scan setup failed: %s", error.message);
    }
    var library = new Kitsune.Library (paths, null, settings);
    prepare_window_idle_scan (library, NOW);
    var endpoints = new WindowEndpoints ();
    var transport = new Kitsune.ApiTransport (endpoints.base_url);
    var client = new Kitsune.ApiClient (transport);
    var cache = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-window-cache-XXXXXX"));
    var scheduler = new ManualIdleScanScheduler ();
    var clock = new WindowIdleScanClock (NOW);
    var window = new Kitsune.Window (client, new Kitsune.ImageLoader (cache),
        library, settings, null, null, null, null, null, scheduler, clock);

    assert (scheduler.starts == 1);
    assert (scheduler.initial_delay == 30 && scheduler.hourly_interval == 3600);
    assert (library.scan_store.get_last_scan_time () == 0.0);
    assert (library.tags_snapshot ().release_ids_for_tag ("watching").length == 1);

    library.tags_changed.connect (() => {
        clock.value = NOW + 86400.0;
        scheduler.fire (false);
    });
    assert (!scheduler.fire (true));
    assert (library.scan_store.get_last_scan_time () == NOW);
    assert (library.tags_snapshot ().release_ids_for_tag ("postponed").length == 1);

    clock.value = NOW + 100.0;
    assert (scheduler.fire (false));
    assert (library.scan_store.get_last_scan_time () == NOW);
    settings.set_boolean ("auto-collections-idle-scan", false);
    clock.value = NOW + 86400.0;
    assert (scheduler.fire (false));
    assert (library.scan_store.get_last_scan_time () == NOW);
    settings.set_boolean ("auto-collections-idle-scan", true);
    assert (scheduler.fire (false));
    assert (library.scan_store.get_last_scan_time () == NOW + 86400.0);

    var reference = GLib.WeakRef (window);
    window.destroy ();
    window = null;
    assert (spin_until (() => reference.get () == null));
    assert (scheduler.stops == 1);
    clock.value = NOW + 2 * 86400.0;
    assert (!scheduler.fire_late (false));
    assert (library.scan_store.get_last_scan_time () == NOW + 86400.0);
    assert (critical_count == 0);
}

private void test_idle_scan_continues_after_logout () {
    critical_count = 0;
    double NOW = 1700000200.75;
    var f = new WindowSessionFixture ();
    f.settings.set_boolean ("auto-collections-idle-scan", true);
    f.login_direct ();
    var scheduler = new ManualIdleScanScheduler ();
    var clock = new WindowIdleScanClock (NOW);
    var window = f.show_window (null, scheduler, clock);
    assert (library_last_scan (f.library) == 0.0);

    f.session.logout.begin ();
    assert (spin_until (() => !f.session.is_logged_in));
    assert (scheduler.stops == 0);
    assert (scheduler.fire (false));
    assert (library_last_scan (f.library) == NOW);
    assert (critical_count == 0);
    window.destroy ();
}

private double library_last_scan (Kitsune.Library library) {
    return library.scan_store.get_last_scan_time ();
}

private void test_periodic_sync_prefers_server_and_skips_overlap () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.endpoints.favorites_status = 500;
    var scheduler = new ManualPeriodicSyncScheduler ();
    var window = f.show_window (scheduler);
    assert (scheduler.starts == 0);
    f.login_direct ();
    assert (spin_until (() => scheduler.starts == 1));
    assert (Kitsune.TimeoutPeriodicSyncScheduler.INTERVAL_SECONDS == 300);
    int baseline = f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids");

    assert (scheduler.fire ());
    assert (scheduler.fire ());
    assert (spin_until (() => f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == baseline + 1));
    assert (spin_until (() => !f.engine.is_syncing));
    assert (f.endpoints.non_get_count () == 1);

    assert (scheduler.fire ());
    assert (spin_until (() => f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == baseline + 2));
    assert (f.endpoints.non_get_count () == 1);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_periodic_sync_logout_removes_timer_and_blocks_late_tick () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.login_direct ();
    var scheduler = new ManualPeriodicSyncScheduler ();
    var window = f.show_window (scheduler);
    assert (spin_until (() => scheduler.starts == 1));
    int baseline = f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids");

    f.session.logout.begin ();
    assert (spin_until (() => !f.session.is_logged_in));
    assert (scheduler.stops == 1);
    assert (!scheduler.fire_late ());
    spin_until (() => false, 50);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == baseline);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_periodic_sync_dispose_blocks_late_tick () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.login_direct ();
    var scheduler = new ManualPeriodicSyncScheduler ();
    var window = f.show_window (scheduler);
    assert (spin_until (() => scheduler.starts == 1));
    int baseline = f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids");

    var reference = GLib.WeakRef (window);
    window.destroy ();
    window = null;
    assert (spin_until (() => reference.get () == null));
    assert (scheduler.stops == 1);
    assert (!scheduler.fire_late ());
    spin_until (() => false, 50);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == baseline);
    assert (critical_count == 0);
}

private void test_401_reveals_expired_banner_and_pauses_sync () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.login_direct ();
    var window = f.show_window ();
    var banner = expired_banner (window);
    assert (banner != null && !banner.revealed);

    f.endpoints.profile_status = 401;
    bool done = false;
    f.session.validate_session.begin (null, (obj, res) => {
        try {
            f.session.validate_session.end (res);
        } catch (GLib.Error error) {
        }
        done = true;
    });
    assert (spin_until (() => done));
    assert (f.session.is_expired);
    assert (spin_until (() => banner.revealed));

    // Paused: an authenticated mutation queues locally but never dispatches.
    assert (f.engine.favorite_added (5));
    assert (f.engine.queue_size == 1);
    spin_until (() => false, 200);
    assert (f.endpoints.count_path ("POST", "/accounts/users/me/favorites") == 0);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_banner_login_same_user_restores_and_resumes () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.login_direct ();
    var window = f.show_window ();
    var banner = expired_banner (window);
    f.endpoints.profile_status = 401;
    bool done = false;
    f.session.validate_session.begin (null, (obj, res) => {
        try {
            f.session.validate_session.end (res);
        } catch (GLib.Error error) {
        }
        done = true;
    });
    assert (spin_until (() => done && banner.revealed));
    assert (f.engine.favorite_added (5));

    f.endpoints.profile_status = 200;
    GLib.Signal.emit_by_name (banner, "button-clicked");
    var dialog = find_auth_dialog ();
    assert (dialog != null);
    drive_dialog_login (dialog);
    assert (spin_until (() => !f.session.is_expired && !banner.revealed));
    // Expired same-user re-login uses PREFER_SERVER and resumes the queue.
    assert (spin_until (() => f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") >= 1));
    assert (spin_until (() => f.endpoints.count_path ("POST", "/accounts/users/me/favorites") >= 1));
    assert (spin_until (() => f.engine.queue_size == 0));
    assert (critical_count == 0);
    window.destroy ();
}

private void test_logout_returns_to_catalog_and_empties_synced_state () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    assert (f.library.set_membership ("favorites", 1, true));
    f.login_direct ();
    f.endpoints.fail_mutations = true;
    assert (f.engine.favorite_added (101));
    var window = f.show_window ();
    var stack = content_stack (window);
    auth_sidebar (window).select_row (auth_row (window));
    assert (spin_until (() => stack.visible_child_name == "profile"));
    var profile = find_descendant (window, typeof (Kitsune.ProfileView)) as Kitsune.ProfileView;
    assert (profile != null);
    var logout = button_by_label (profile, "Log out");
    assert (logout != null);
    logout.clicked ();
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    assert (spin_until (() => !f.session.is_logged_in));
    assert (spin_until (() => stack.visible_child_name == "catalog"));
    assert (f.library.tags_snapshot ().release_ids_for_tag ("favorites").length == 0);
    assert (f.engine.queue_size == 0);
    assert (f.settings.get_int ("last-user-id") == 0);
    assert (auth_row (window).title == "Login");
    var banner = expired_banner (window);
    assert (!banner.revealed);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_close_closes_session_and_sync () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.login_direct ();
    var window = f.show_window ();
    assert (f.engine.can_dispatch);
    window.close ();
    assert (spin_until (() => !f.engine.can_dispatch));
    // Closed engine rejects authenticated intent; nothing reaches the wire.
    assert (!f.engine.favorite_added (9));
    assert (f.endpoints.count_path ("POST", "/accounts/users/me/favorites") == 0);
    assert (critical_count == 0);
}

private void test_close_flushes_new_timecode_before_sync_close () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.login_direct ();
    var scheduler = new ManualPeriodicSyncScheduler ();
    var window = f.show_window (scheduler);
    assert (spin_until (() => scheduler.starts == 1));
    assert (f.library.save_position (42, 1.0, 240.25, "episode-42-1"));
    assert (f.engine.queue_size == 1);
    assert (f.endpoints.count_path ("POST", "/accounts/users/me/views/timecodes") == 0);
    window.close ();
    window.close ();
    assert (spin_until (() =>
        f.endpoints.count_path ("POST", "/accounts/users/me/views/timecodes") == 1 &&
        f.engine.queue_size == 0 && !f.engine.can_dispatch));
    assert (scheduler.starts == 1);
    assert (critical_count == 0);
}

private void test_logged_out_flows_issue_zero_non_get () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    var window = f.show_window ();
    var catalog = find_descendant (window, typeof (Kitsune.CatalogView)) as Kitsune.CatalogView;
    assert (spin_until (() => catalog_flowbox (catalog).get_first_child () != null));
    var sidebar = sidebar_list (window);
    var tags_row = sidebar_row (sidebar, "Favorites and Tags");
    assert (tags_row != null);
    sidebar.select_row (tags_row);
    assert (spin_until (() => content_stack (window).visible_child_name == "tags"));
    assert (f.library.toggle_favorite (1));
    assert (f.library.save_position (1, 1.0, 120.0, "episode-1"));
    assert (f.engine.queue_size == 0);
    assert (f.endpoints.non_get_count () == 0);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_tag_sync_badge_builtin_only_and_follows_session () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    var custom = f.library.create_tag ("Custom", "emoji", "🦊");
    assert (custom != null);
    f.login_direct ();
    var window = f.show_window ();
    var sidebar = sidebar_list (window);
    var tags_row = sidebar_row (sidebar, "Favorites and Tags");
    assert (tags_row != null);
    sidebar.select_row (tags_row);
    var tags_view = find_descendant (window, typeof (Kitsune.TagsView)) as Kitsune.TagsView;
    assert (tags_view != null);
    var flowbox = find_descendant (tags_view, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => flowbox.get_first_child () != null));

    bool checked_builtin = false;
    bool checked_custom = false;
    for (var child = flowbox.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var card = child as Kitsune.TagCard;
        if (card == null) {
            continue;
        }
        var badge = image_by_tooltip (card, "Synced with your AniLibria account");
        assert (badge != null);
        if (card.tag.id == "favorites") {
            assert (badge.visible);
            checked_builtin = true;
        } else if (card.tag.id == custom.id) {
            assert (!badge.visible);
            checked_custom = true;
        }
    }
    assert (checked_builtin && checked_custom);

    f.session.logout.begin ();
    assert (spin_until (() => !f.session.is_logged_in));
    assert (spin_until (() => {
        for (var child = flowbox.get_first_child (); child != null; child = child.get_next_sibling ()) {
            var card = child as Kitsune.TagCard;
            if (card != null && card.tag.id == "favorites") {
                var badge = image_by_tooltip (card, "Synced with your AniLibria account");
                return badge != null && !badge.visible;
            }
        }
        return false;
    }));
    assert (critical_count == 0);
    window.destroy ();
}

// The sheet's auth row, skipping the Preferences/About menu rows that the
// sheet appends after it.
private Adw.ActionRow? narrow_sheet_auth_row (Gtk.Widget root) {
    var row = root as Adw.ActionRow;
    if (row != null && (row.title == "Login" || row.title == "Fox" || row.title == "...")) {
        for (Gtk.Widget? parent = row.get_parent (); parent != null; parent = parent.get_parent ()) {
            if (parent is Adw.BottomSheet) {
                return row;
            }
        }
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = narrow_sheet_auth_row (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

// Depth-first: the sheet's own auth row must be found before the
// Preferences/About menu rows appended after it.
private Adw.ActionRow? narrow_sheet_row (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = narrow_sheet_row (child);
        if (found != null) {
            return found;
        }
    }
    var row = root as Adw.ActionRow;
    if (row != null) {
        for (Gtk.Widget? parent = row.get_parent (); parent != null; parent = parent.get_parent ()) {
            if (parent is Adw.BottomSheet) {
                return row;
            }
        }
    }
    return null;
}

private Gtk.Button? narrow_grid_auth_button_in (Gtk.Widget root) {
    var button = root as Gtk.Button;
    if (button != null && button.has_css_class ("sheet-grid-item") &&
        find_descendant (button, typeof (Adw.Avatar)) != null) {
        for (Gtk.Widget? parent = button.get_parent (); parent != null; parent = parent.get_parent ()) {
            if (parent is Adw.BottomSheet) {
                return button;
            }
        }
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = narrow_grid_auth_button_in (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void test_narrow_sheet_grid_auth_button_opens_dialog_and_closes_sheet () {
    critical_count = 0;
    GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", "480", true);
    var f = new WindowSessionFixture ();
    f.settings.set_string ("navbar-sheet-style", "grid");
    var window = f.show_window ();
    GLib.Environment.unset_variable ("KITSUNE_WINDOW_WIDTH");
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (spin_until (() => multi.layout_name == "narrow"));
    var button = narrow_grid_auth_button_in (window);
    assert (button != null);
    var box = button.child as Gtk.Box;
    var avatar = box.get_first_child () as Adw.Avatar;
    assert (avatar != null && avatar.size == 24 && avatar.show_initials);
    var label = avatar.get_next_sibling () as Gtk.Label;
    assert (label != null && label.label == "Login" && label.max_width_chars == 12);
    assert (label.ellipsize == Pango.EllipsizeMode.END && label.has_css_class ("caption"));
    var sheet = find_descendant (window, typeof (Adw.BottomSheet)) as Adw.BottomSheet;
    sheet.open = true;
    button.clicked ();
    assert (!sheet.open);
    assert (spin_until (() => find_auth_dialog () != null));
    assert (count_auth_dialogs () == 1);
    find_auth_dialog ().close ();
    assert (critical_count == 0);
    window.destroy ();
}

private void test_narrow_sheet_auth_row_opens_dialog () {
    critical_count = 0;
    string? previous_width = GLib.Environment.get_variable ("KITSUNE_WINDOW_WIDTH");
    GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", "480", true);
    var f = new WindowSessionFixture ();
    f.settings.set_string ("navbar-sheet-style", "list");
    var window = f.show_window ();
    if (previous_width == null) {
        GLib.Environment.unset_variable ("KITSUNE_WINDOW_WIDTH");
    } else {
        GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", previous_width, true);
    }
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (spin_until (() => multi.layout_name == "narrow"));
    var row = narrow_sheet_auth_row (window);
    assert (row != null);
    // A real pointer click only activates a ListBoxRow hosted in a
    // Gtk.ListBox; a row parented into a plain Gtk.Box is click-dead.
    var list = row.get_parent () as Gtk.ListBox;
    assert (list != null);
    assert (list.selection_mode == Gtk.SelectionMode.NONE);
    assert (row.activatable);
    // Python 1.0.0 activates this row through the containing ListBox.
    GLib.Signal.emit_by_name (list, "row-activated", row);
    assert (spin_until (() => find_auth_dialog () != null));
    var first = find_auth_dialog ();

    assert (first != null && !first.cancellable.is_cancelled ());
    first.close ();
    assert (spin_until (() => find_auth_dialog () == null));
    GLib.Signal.emit_by_name (list, "row-activated", row);
    var second = find_auth_dialog ();
    assert (second != null && second != first);
    assert (!second.cancellable.is_cancelled ());
    second.close ();
    assert (critical_count == 0);
    window.destroy ();
}

private void test_narrow_sheet_auth_row_navigates_to_profile () {
    critical_count = 0;
    string? previous_width = GLib.Environment.get_variable ("KITSUNE_WINDOW_WIDTH");
    GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", "480", true);
    var f = new WindowSessionFixture ();
    f.login_direct ();
    f.settings.set_string ("navbar-sheet-style", "list");
    var window = f.show_window ();
    if (previous_width == null) {
        GLib.Environment.unset_variable ("KITSUNE_WINDOW_WIDTH");
    } else {
        GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", previous_width, true);
    }
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (spin_until (() => multi.layout_name == "narrow"));
    var row = narrow_sheet_auth_row (window);
    assert (row != null && row.title == "Fox");
    var list = row.get_parent () as Gtk.ListBox;
    assert (list != null && list.selection_mode == Gtk.SelectionMode.NONE);
    GLib.Signal.emit_by_name (list, "row-activated", row);
    assert (spin_until (() => content_stack (window).visible_child_name == "profile"));
    assert (find_descendant (window, typeof (Kitsune.ProfileView)) != null);
    assert (count_auth_dialogs () == 0);
    assert (critical_count == 0);
    window.destroy ();
}

// A failed mutation leaves its op in retry backoff. A later successful sync
// (restored-session quiet pull) must not feed idle drain completions back
// into new drains: drain_ready reports success=true even when nothing was
// ready, so a sync_complete-triggered kick would livelock.
private void test_backoff_sync_does_not_loop_drain () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    f.login_direct ();
    f.endpoints.fail_mutations = true;
    assert (f.engine.favorite_added (101));
    assert (spin_until (() => f.engine.queue_has_errors));
    assert (f.endpoints.count_path ("POST", "/accounts/users/me/favorites") == 1);
    f.endpoints.fail_mutations = false;

    int complete_count = 0;
    ulong complete_handler = f.engine.sync_complete.connect ((success) => { complete_count++; });
    var window = f.show_window ();
    assert (spin_until (() => f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") >= 1));
    int baseline = complete_count;
    spin_until (() => false, 300);
    // At most the pull's own completion; no idle-drain feedback chain.
    assert (complete_count <= baseline + 1);
    f.engine.disconnect (complete_handler);
    // The backoff op is not dispatched early nor reset by idle drains.
    assert (f.endpoints.count_path ("POST", "/accounts/users/me/favorites") == 1);
    assert (f.engine.queue_size == 1);
    assert (critical_count == 0);
    window.destroy ();
}

private int count_auth_dialogs () {
    int count = 0;
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        if (find_descendant (toplevel, typeof (Kitsune.AuthDialog)) != null) {
            count++;
        }
    }
    return count;
}

private Gtk.GestureClick? row_click_gesture (Gtk.Widget row) {
    var controllers = row.observe_controllers ();
    for (uint i = 0; i < controllers.get_n_items (); i++) {
        var gesture = controllers.get_item (i) as Gtk.GestureClick;
        if (gesture != null) {
            return gesture;
        }
    }
    return null;
}

// A real pointer click on the sheet row fires BOTH the row-level
// GestureClick released and the ListBox row-activated in one event cycle.
// Exactly one AuthDialog must result; after close a fresh one may open.
private void test_narrow_sheet_single_dialog_per_click () {
    critical_count = 0;
    string? previous_width = GLib.Environment.get_variable ("KITSUNE_WINDOW_WIDTH");
    GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", "480", true);
    var f = new WindowSessionFixture ();
    f.settings.set_string ("navbar-sheet-style", "list");
    var window = f.show_window ();
    if (previous_width == null) {
        GLib.Environment.unset_variable ("KITSUNE_WINDOW_WIDTH");
    } else {
        GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", previous_width, true);
    }
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (spin_until (() => multi.layout_name == "narrow"));
    var row = narrow_sheet_auth_row (window);
    assert (row != null);
    var list = row.get_parent () as Gtk.ListBox;
    assert (list != null);
    GLib.Signal.emit_by_name (list, "row-activated", row);
    assert (count_auth_dialogs () == 1);
    var first = find_auth_dialog ();
    assert (first != null);
    first.close ();
    assert (spin_until (() => count_auth_dialogs () == 0));

    // Fresh dialog per open after close, still exactly one per click.
    GLib.Signal.emit_by_name (list, "row-activated", row);
    assert (count_auth_dialogs () == 1);
    var second = find_auth_dialog ();
    assert (second != null && second != first);
    second.close ();
    assert (spin_until (() => count_auth_dialogs () == 0));
    assert (critical_count == 0);
    window.destroy ();
}

// The wide sidebar and the expired banner share show_auth_dialog; an open
// request while a dialog is live must not stack a second one.
private void test_auth_dialog_does_not_stack () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    var window = f.show_window ();
    auth_sidebar (window).select_row (auth_row (window));
    assert (count_auth_dialogs () == 1);
    var banner = expired_banner (window);
    GLib.Signal.emit_by_name (banner, "button-clicked");
    auth_sidebar (window).select_row (auth_row (window));
    assert (count_auth_dialogs () == 1);
    var dialog = find_auth_dialog ();
    dialog.close ();
    assert (spin_until (() => count_auth_dialogs () == 0));
    auth_sidebar (window).select_row (auth_row (window));
    assert (count_auth_dialogs () == 1);
    find_auth_dialog ().close ();
    assert (spin_until (() => count_auth_dialogs () == 0));
    assert (critical_count == 0);
    window.destroy ();
}

// --- Phase 6A Task 4C: discovery tab integration ---

private void test_genres_tab_lazy_view_and_release_route () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-genres-XXXXXX");
    var library = make_window_library (directory);
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    var stack = content_stack (window);
    var sidebar = sidebar_list (window);

    // Lazy: no concrete view exists before the first switch.
    assert (find_descendant (window, typeof (Kitsune.GenresView)) == null);
    sidebar.select_row (sidebar_row (sidebar, "Genres"));
    assert (spin_until (() => stack.visible_child_name == "genres"));
    var genres = find_descendant (window, typeof (Kitsune.GenresView)) as Kitsune.GenresView;
    assert (genres != null);
    assert (stack.get_child_by_name ("genres") == genres);
    var grid = find_descendant (genres, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => grid.get_first_child () != null));
    assert (find_label (genres, "Драма") != null);
    assert (button_by_tooltip (window, "Refresh").visible);

    // Drill-down updates the headers, Back restores the grid.
    GLib.Signal.emit_by_name (grid, "child-activated", grid.get_first_child ());
    assert (spin_until (() => genres.in_releases));
    var back = button_by_tooltip (window, "Back");
    assert (back != null && back.visible);
    var all_backs = buttons_by_tooltip (window, "Back");
    assert (visible_count (all_backs) == 1);
    assert (button_by_tooltip (genres, "Back") == null);
    back.clicked ();
    assert (spin_until (() => !genres.in_releases));
    assert (spin_until (() => visible_count (all_backs) == 0));

    // Release activation routes into the existing ReleaseView page.
    var nav = navigation_view (window);
    GLib.Signal.emit_by_name (grid, "child-activated", grid.get_first_child ());
    assert (spin_until (() => genres.in_releases));
    // The drill-down swaps the grid for a nested releases view; inspect it
    // through the view accessor so the nested grid is found, not the outer.
    var nested = genres.nested_releases_view ();
    assert (nested != null);
    var nested_grid = find_descendant (nested, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => nested_grid.get_first_child () != null));
    GLib.Signal.emit_by_name (nested_grid, "child-activated", nested_grid.get_first_child ());
    assert (spin_until (() => nav.visible_page is Kitsune.ReleaseView));
    var release_view = nav.visible_page as Kitsune.ReleaseView;
    assert (release_view.release.id == 1);
    // Header still shows the drill-down title while the release page is up.
    nav.pop ();
    assert (spin_until (() => nav.visible_page.tag == "main"));
    assert (critical_count == 0);
    window.destroy ();
}

private void test_franchises_tab_lazy_view_and_release_route () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-franchises-XXXXXX");
    var library = make_window_library (directory);
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    var stack = content_stack (window);
    var sidebar = sidebar_list (window);

    assert (find_descendant (window, typeof (Kitsune.FranchisesView)) == null);
    sidebar.select_row (sidebar_row (sidebar, "Franchises"));
    assert (spin_until (() => stack.visible_child_name == "franchises"));
    var franchises = find_descendant (window, typeof (Kitsune.FranchisesView)) as Kitsune.FranchisesView;
    assert (franchises != null);
    assert (stack.get_child_by_name ("franchises") == franchises);
    var grid = find_descendant (franchises, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (grid != null);
    assert (spin_until (() => grid.get_first_child () != null));
    assert (find_label (franchises, "Fixture Franchise") != null);

    GLib.Signal.emit_by_name (grid, "child-activated", grid.get_first_child ());
    assert (spin_until (() => franchises.in_releases));
    assert (button_by_tooltip (franchises, "Back") == null);
    var nested = franchises.franchise_releases_view ();
    assert (nested != null);
    var nested_grid = find_descendant (nested, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => nested_grid.get_first_child () != null));
    var nav = navigation_view (window);
    GLib.Signal.emit_by_name (nested_grid, "child-activated", nested_grid.get_first_child ());
    assert (spin_until (() => nav.visible_page is Kitsune.ReleaseView));
    assert ((nav.visible_page as Kitsune.ReleaseView).release.id == 5);
    nav.pop ();
    assert (spin_until (() => nav.visible_page.tag == "main"));
    assert (critical_count == 0);
    window.destroy ();
}

private void test_genres_drilldown_refresh_targets_nested_releases () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-genres-nested-refresh-XXXXXX");
    var library = make_window_library (directory);
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    var sidebar = sidebar_list (window);

    sidebar.select_row (sidebar_row (sidebar, "Genres"));
    var genres = find_descendant (window, typeof (Kitsune.GenresView)) as Kitsune.GenresView;
    assert (genres != null);
    var grid = find_descendant (genres, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => grid.get_first_child () != null));
    GLib.Signal.emit_by_name (grid, "child-activated", grid.get_first_child ());
    assert (spin_until (() => genres.in_releases));
    var nested_grid = find_descendant (genres.nested_releases_view (), typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (nested_grid != null);
    assert (spin_until (() => nested_grid.get_first_child () != null));

    int catalog_before = endpoints.catalog_requests;
    int genres_before = endpoints.count_path ("GET", "/anime/genres");
    var refresh = button_by_tooltip (window, "Refresh");
    assert (refresh != null && refresh.visible);
    refresh.clicked ();
    assert (spin_until (() => endpoints.catalog_requests > catalog_before
        || endpoints.count_path ("GET", "/anime/genres") > genres_before));
    assert (endpoints.catalog_requests == catalog_before + 1);
    assert (endpoints.count_path ("GET", "/anime/genres") == genres_before);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_discovery_tab_reset_and_refresh_owner () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-discovery-reset-XXXXXX");
    var library = make_window_library (directory);
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    var stack = content_stack (window);
    var sidebar = sidebar_list (window);

    sidebar.select_row (sidebar_row (sidebar, "Genres"));
    var genres = find_descendant (window, typeof (Kitsune.GenresView)) as Kitsune.GenresView;
    assert (genres != null);
    var grid = find_descendant (genres, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => grid.get_first_child () != null));
    GLib.Signal.emit_by_name (grid, "child-activated", grid.get_first_child ());
    assert (spin_until (() => genres.in_releases));
    var nested_grid = find_descendant (genres.nested_releases_view (), typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (nested_grid != null);
    assert (spin_until (() => nested_grid.get_first_child () != null));
    // Leaving the tab while drilled down resets the drill-down state.
    sidebar.select_row (sidebar_row (sidebar, "Catalog"));
    assert (spin_until (() => stack.visible_child_name == "catalog" && !genres.in_releases));

    // Refresh on the visible tab refreshes that owner, not the catalog.
    sidebar.select_row (sidebar_row (sidebar, "Franchises"));
    var franchises = find_descendant (window, typeof (Kitsune.FranchisesView)) as Kitsune.FranchisesView;
    assert (franchises != null);
    int before = endpoints.count_path ("GET", "/anime/franchises");
    int catalog_before = endpoints.catalog_requests;
    var refresh = button_by_tooltip (window, "Refresh");
    assert (refresh != null && refresh.visible);
    refresh.clicked ();
    assert (spin_until (() => endpoints.count_path ("GET", "/anime/franchises") > before));
    assert (endpoints.catalog_requests == catalog_before);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_discovery_views_follow_narrow_state () {
    critical_count = 0;
    string? previous_width = GLib.Environment.get_variable ("KITSUNE_WINDOW_WIDTH");
    GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", "480", true);
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-discovery-narrow-XXXXXX");
    var library = make_window_library (directory);
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    if (previous_width == null) {
        GLib.Environment.unset_variable ("KITSUNE_WINDOW_WIDTH");
    } else {
        GLib.Environment.set_variable ("KITSUNE_WINDOW_WIDTH", previous_width, true);
    }
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (spin_until (() => multi.layout_name == "narrow"));
    assert (spin_until (() => collect_nav_buttons (window).length == 3));
    Gtk.Button? genres_button = null;
    Gtk.Button? franchises_button = null;
    foreach (var button in collect_nav_buttons (window)) {
        var label = nav_button_label (button);
        if (label == "Genres") {
            genres_button = button;
        } else if (label == "Franchises") {
            franchises_button = button;
        }
    }
    assert (genres_button != null);
    assert (franchises_button != null);
    genres_button.clicked ();
    var genres = find_descendant (window, typeof (Kitsune.GenresView)) as Kitsune.GenresView;
    assert (genres != null);
    var grid = find_descendant (genres, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => grid.get_first_child () != null));
    assert (grid.get_max_children_per_line () == 2);

    franchises_button.clicked ();
    var franchises = find_descendant (window, typeof (Kitsune.FranchisesView)) as Kitsune.FranchisesView;
    assert (franchises != null);
    var franchises_grid = find_descendant (franchises, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => franchises_grid.get_first_child () != null));
    assert (franchises_grid.get_max_children_per_line () == 2);

    // Layout changes propagate to both concrete discovery views.
    window.set_default_size (1000, 700);
    assert (spin_until (() => multi.layout_name == "wide"));
    assert (spin_until (() => grid.get_max_children_per_line () == 6
        && franchises_grid.get_max_children_per_line () == 6));
    window.set_default_size (480, 700);
    assert (spin_until (() => multi.layout_name == "narrow"
        && grid.get_max_children_per_line () == 2
        && franchises_grid.get_max_children_per_line () == 2));
    assert (critical_count == 0);
    window.destroy ();
}

private Adw.ActionRow? action_row_by_title (Gtk.Widget root, string title) {
    var row = root as Adw.ActionRow;
    if (row != null && row.title == title) {
        return row;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = action_row_by_title (child, title);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Kitsune.PreferencesWindow? find_preferences_dialog (Kitsune.Window window) {
    var direct = find_descendant (window, typeof (Kitsune.PreferencesWindow)) as Kitsune.PreferencesWindow;
    if (direct != null) {
        return direct;
    }
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        var found = find_descendant (toplevel, typeof (Kitsune.PreferencesWindow)) as Kitsune.PreferencesWindow;
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void test_preferences_presenter_retains_single_dialog_and_action () {
    critical_count = 0;
    var endpoints = new WindowEndpoints ();
    var plain = show_window (endpoints);
    plain.show_preferences ();
    assert (find_preferences_dialog (plain) == null);
    plain.destroy ();

    var directory = GLib.DirUtils.make_tmp ("kitsune-window-preferences-XXXXXX");
    var library = make_window_library (directory);
    var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, new_memory_settings_backend ());
    Kitsune.Window? window = show_window_with_library (endpoints, library, settings);
    window.show_preferences ();
    var first = find_preferences_dialog (window);
    assert (first != null);
    window.show_preferences ();
    assert (find_preferences_dialog (window) == first);
    window.activate_action ("preferences", null);
    assert (find_preferences_dialog (window) == first);
    var posters = action_row_by_title (first, "Posters");
    assert (posters != null);
    var clear_posters = find_descendant (posters, typeof (Gtk.Button)) as Gtk.Button;
    assert (clear_posters != null);
    clear_posters.clicked ();
    assert (spin_until (() => find_label (window, "Posters cleared") != null));
    first.close ();
    assert (spin_until (() => find_preferences_dialog (window) == null));
    window.show_preferences ();
    var second = find_preferences_dialog (window);
    assert (second != null && second != first);
    var first_reference = GLib.WeakRef (first);
    first = null;
    assert (spin_until (() => first_reference.get () == null));
    var second_reference = GLib.WeakRef (second);
    var window_reference = GLib.WeakRef (window);
    window.destroy ();
    window = null;
    second = null;
    assert (spin_until (() => window_reference.get () == null));
    assert (spin_until (() => second_reference.get () == null));
    assert (critical_count == 0);
}

private Adw.ExpanderRow? window_expander_by_title (Gtk.Widget root, string title) {
    var row = root as Adw.ExpanderRow;
    if (row != null && row.title == title) {
        return row;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = window_expander_by_title (child, title);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Widget? window_mini_card (Gtk.Widget root, int release_id) {
    if (root.get_data<int> ("tag-release-id") == release_id) {
        return root;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = window_mini_card (child, release_id);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.GestureClick? window_mini_gesture (Gtk.Widget root) {
    var controllers = root.observe_controllers ();
    for (uint index = 0; index < controllers.get_n_items (); index++) {
        var gesture = controllers.get_item (index) as Gtk.GestureClick;
        if (gesture != null) {
            return gesture;
        }
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = window_mini_gesture (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void test_tags_list_mini_card_uses_adult_gated_release_route () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-tags-list-XXXXXX");
    var library = make_window_library (directory);
    var tag = library.create_tag ("List route", "emoji", "🦊");
    assert (tag != null);
    assert (library.set_membership (tag.id, 42, true));
    var release = playable_release (true);
    try {
        library.release_cache.save (42, release.to_json ());
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, new_memory_settings_backend ());
    settings.set_boolean ("adult-warning-disabled", false);
    settings.set_string ("tags-view-mode", "list");
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library, settings);
    sidebar_list (window).select_row (sidebar_row (sidebar_list (window), "Favorites and Tags"));
    var tags = find_descendant (window, typeof (Kitsune.TagsView)) as Kitsune.TagsView;
    assert (tags != null && tags.is_list_mode);
    var row = window_expander_by_title (tags, "List route");
    assert (row != null);
    row.expanded = true;
    var mini = window_mini_card (row, 42);
    assert (mini != null);
    var gesture = window_mini_gesture (mini);
    assert (gesture != null);

    GLib.Signal.emit_by_name (gesture, "released", 1, 0.0, 0.0);
    assert (!(navigation_view (window).visible_page is Kitsune.ReleaseView));
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "continue");
    assert (spin_until (() => navigation_view (window).visible_page is Kitsune.ReleaseView));
    var release_view = navigation_view (window).visible_page as Kitsune.ReleaseView;
    assert (release_view.release.id == 42);
    assert (critical_count == 0);
    window.destroy ();
}

private Gtk.ToggleButton? filter_chip_by_label (Gtk.Widget root, string label) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.ToggleButton;
        if (button != null && button.get_label () == label) {
            return button;
        }
        var found = filter_chip_by_label (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void seed_filter_genre_cache (Kitsune.Library library, int64 fetched_at,
                                      int id, string name) {
    var genre = new Kitsune.Genre ();
    genre.id = id;
    genre.name = name;
    genre.total_releases = 3;
    try {
        library.search_index.update_genres ({ genre });
        var target = library.paths.cache_dir.get_child ("index.json");
        uint8[] contents;
        string etag;
        target.load_contents (null, out contents, out etag);
        var parser = new Json.Parser ();
        parser.load_from_data (((string) contents).substring (0, contents.length));
        var root = parser.get_root ().get_object ();
        root.get_object_member ("genres").set_int_member ("fetched_at", fetched_at);
        var generator = new Json.Generator ();
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (root);
        generator.set_root (node);
        var data = generator.to_data (null);
        target.replace_contents (data.data, null, false,
            GLib.FileCreateFlags.NONE, null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
}

private void test_filter_genres_cache_hit_skips_http () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-filter-cache-XXXXXX");
    var library = make_window_library (directory);
    seed_filter_genre_cache (library, GLib.get_real_time () / 1000000, 11, "Cached Drama");
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    var filter_btn = button_by_tooltip (window, "Filters");
    assert (filter_btn != null);
    filter_btn.clicked ();
    assert (spin_until (() => filter_chip_by_label (window, "Cached Drama") != null, 10000));
    assert (endpoints.count_path ("GET", "/anime/genres") == 0);
    var dialog = find_descendant (window, typeof (Kitsune.FilterDialog)) as Kitsune.FilterDialog;
    assert (dialog != null);
    var chip = filter_chip_by_label (window, "Cached Drama");
    assert (chip != null);
    chip.active = true;
    assert (dialog.get_filters ().genre_ids.length == 1
        && dialog.get_filters ().genre_ids[0] == 11);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_filter_genres_http_fallback_and_cache_write () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-filter-fallback-XXXXXX");
    var library = make_window_library (directory);
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    var filter_btn = button_by_tooltip (window, "Filters");
    assert (filter_btn != null);
    filter_btn.clicked ();
    assert (spin_until (() => filter_chip_by_label (window, "Драма") != null, 10000));
    assert (endpoints.count_path ("GET", "/anime/genres") == 1);
    var cached = library.search_index.get_genres (false);
    assert (cached != null && cached.length == 1);
    assert (cached[0].id == 7 && cached[0].name == "Драма");
    assert (critical_count == 0);
    window.destroy ();
}

private void test_filter_genres_stale_cache_refreshes_over_http () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-filter-stale-XXXXXX");
    var library = make_window_library (directory);
    seed_filter_genre_cache (library, GLib.get_real_time () / 1000000 - 604801,
        11, "Cached Drama");
    library = make_window_library (directory);
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    button_by_tooltip (window, "Filters").clicked ();
    assert (spin_until (() => filter_chip_by_label (window, "Cached Drama") != null));
    assert (spin_until (() => filter_chip_by_label (window, "Драма") != null, 10000));
    assert (endpoints.count_path ("GET", "/anime/genres") == 1);
    assert (filter_chip_by_label (window, "Cached Drama") == null);
    var cached = library.search_index.get_genres ();
    assert (cached != null && cached.length == 1 && cached[0].id == 7);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_filter_genres_stale_cache_survives_offline_refresh () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-filter-offline-XXXXXX");
    var library = make_window_library (directory);
    seed_filter_genre_cache (library, GLib.get_real_time () / 1000000 - 604801,
        11, "Cached Drama");
    library = make_window_library (directory);
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library);
    endpoints.server.remove_handler ("/anime/genres");
    endpoints.server.add_handler ("/anime/genres", (server, message, path, query) => {
        endpoints.requests += "%s %s".printf (message.get_method (), path);
        try {
            message.get_socket ().close ();
        } catch (GLib.Error error) {
        }
    });
    button_by_tooltip (window, "Filters").clicked ();
    assert (spin_until (() => filter_chip_by_label (window, "Cached Drama") != null));
    assert (spin_until (() => endpoints.count_path ("GET", "/anime/genres") == 1));
    var dialog = find_descendant (window, typeof (Kitsune.FilterDialog)) as Kitsune.FilterDialog;
    var chip = filter_chip_by_label (window, "Cached Drama");
    chip.active = true;
    assert (dialog.get_filters ().genre_ids.length == 1
        && dialog.get_filters ().genre_ids[0] == 11);
    assert (critical_count == 0);
    window.destroy ();
    endpoints.server.remove_handler ("/anime/genres");
}

private void test_close_releases_session_and_writer () {
    WindowSessionFixture? f = new WindowSessionFixture ();
    var session = GLib.WeakRef (f.session);
    var sync = GLib.WeakRef (f.engine);
    var library = GLib.WeakRef (f.library);
    var transport = GLib.WeakRef (f.transport);
    f.session.close ();
    f.engine.close ();
    assert (!f.library.writer.allows_synced_writes ());
    assert (!f.library.toggle_favorite (42));
    assert (!f.library.is_favorited (42));
    f.transport.close ();
    f = null;
    spin_until (() => false, 100);
    Test.message ("owner=%s engine=%s library=%s transport=%s",
        (session.get () != null).to_string (), (sync.get () != null).to_string (),
        (library.get () != null).to_string (), (transport.get () != null).to_string ());
    assert (session.get () == null && sync.get () == null && library.get () == null && transport.get () == null);
}

public int run_tests (string[] args) {
    Test.init (ref args);
    GLib.Log.set_default_handler (count_critical);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/window/close-releases-session", test_close_releases_session_and_writer);
    Test.add_func ("/window/development-style", test_development_window_style);
    Test.add_func ("/window/navigation", test_catalog_release_related_and_back_navigation);
    Test.add_func ("/window/watchers/release", () => { test_watchers_wait_for_release (0); });
    Test.add_func ("/window/watchers/related", () => { test_watchers_wait_for_release (1); });
    Test.add_func ("/window/watchers/comments", () => { test_watchers_wait_for_release (2); });
    Test.add_func ("/window/watchers/rating", () => { test_watchers_wait_for_release (3); });
    Test.add_func ("/window/watchers/failed-refresh", () => { test_watchers_wait_for_release (0, true); });
    Test.add_func ("/window/watchers/failed-comments", () => { test_watchers_wait_for_release (2, true); });
    Test.add_func ("/window/watchers/session-refresh", () => { test_watchers_session_refresh_while_waiting (); });
    Test.add_func ("/window/watchers/verification", () => { test_watchers_session_refresh_while_waiting (true); });
    Test.add_func ("/window/watchers/navigation", test_watchers_follow_visible_page);
    Test.add_func ("/window/watchers/refresh", test_watchers_refresh_while_waiting);
    Test.add_func ("/window/watchers/offline", test_watchers_hidden_page_and_offline);
    Test.add_func ("/window/release-rating-login", test_release_rating_login_opens_auth_dialog);
    Test.add_func ("/window/rating-match/back", () => { test_rating_match_back (); });
    Test.add_func ("/window/rating-match/confirmation", () => { test_rating_match_back (true); });
    Test.add_func ("/window/rating-match/home", () => { test_rating_match_abandoned (true); });
    Test.add_func ("/window/rating-match/session", () => { test_rating_match_abandoned (false); });
    Test.add_func ("/window/home", test_home_returns_to_main_navigation);
    Test.add_func ("/window/offline-retry", test_offline_banner_retry_reloads_catalog);
    Test.add_func ("/window/narrow", test_width_override_applies_narrow_layout);
    Test.add_func ("/window/home-hidden-catalog", test_home_default_and_hidden_catalog);
    Test.add_func ("/window/initial-visible-tab", test_initial_tab_follows_visible_settings_and_defaults_to_catalog);
    Test.add_func ("/window/tags-navigation", test_tags_tab_navigation_and_header_matrix);
    Test.add_func ("/window/tags-live-view-mode", test_tags_view_mode_setting_updates_existing_view);
    Test.add_func ("/window/tags-list-adult-release-route", test_tags_list_mini_card_uses_adult_gated_release_route);
    Test.add_func ("/window/narrow-bottom-bar", test_narrow_bottom_bar_switches_tabs);
    Test.add_func ("/window/narrow-mobile-settings", test_narrow_bottom_bar_uses_mobile_settings_and_preserves_tab);
    Test.add_func ("/window/tag-pill-page", test_tag_pill_pushes_tag_releases_page);
    Test.add_func ("/window/profile-inline-tag", test_profile_collection_uses_inline_adaptive_detail);
    Test.add_func ("/window/play-episode-push-and-stop", test_play_episode_push_and_stop);
    Test.add_func ("/window/unrelated-pop-keeps-player-active", test_unrelated_pop_keeps_player_active);
    Test.add_func ("/window/adult-gate", test_adult_gate);
    Test.add_func ("/window/destroy-with-pending-adult-gate", test_destroy_with_pending_adult_gate);
    Test.add_func ("/window/destroy-with-pending-merge-choice", test_destroy_with_pending_merge_choice);
    Test.add_func ("/window/storage-recovery", test_storage_warning_banner_and_explicit_recovery);
    Test.add_func ("/window/storage-recovery-queue-index-drain", test_storage_recovers_queue_and_index_and_resumes_drain);
    Test.add_func ("/window/storage-recovery-rebuild-failure", test_storage_recovery_rebuild_failure_stays_visible);
    Test.add_func ("/window/storage-recovery-unknown-version", test_storage_recovery_preserves_unknown_queue_version);
    Test.add_func ("/window/suggest-toast", test_suggest_toast_moves_collection);
    Test.add_func ("/window/suggest-toast-stale", test_suggest_toast_ignores_changed_collection);
    Test.add_func ("/window/sync-error-toast-throttled", test_sync_error_toast_throttled);
    Test.add_func ("/window/auth-rows-sync", test_auth_rows_keep_presentations_in_sync);
    Test.add_func ("/window/auth-avatar-generation", test_auth_rows_load_avatar_and_ignore_late_previous_account);
    Test.add_func ("/window/auth-row-fresh-dialog", test_auth_row_opens_fresh_dialog_per_open);
    Test.add_func ("/window/login-merge-choice", test_login_merge_choice_waits_then_merges);
    Test.add_func ("/window/login-keep-local", test_login_keep_local_uses_prefer_local);
    Test.add_func ("/window/login-keep-server", test_login_keep_server_resets_local_before_pull);
    Test.add_func ("/window/login-merge-cancel", test_login_merge_cancel_is_inert_and_releases_dialog);
    Test.add_func ("/window/login-merge-count-failure", test_login_merge_count_failure_asks_before_upload);
    Test.add_func ("/window/restored-unknown-owner", () => { test_restored_token_keeps_unowned_guest_edits (false); });
    Test.add_func ("/window/restored-unknown-owner-cached", () => { test_restored_token_keeps_unowned_guest_edits (true); });
    Test.add_func ("/window/login-counts-rate-limit", () => { test_first_sync_after_counts_recovery (false); });
    Test.add_func ("/window/login-counts-offline", () => { test_first_sync_after_counts_recovery (true); });
    Test.add_func ("/window/stale-logout", () => { test_stale_profile_confirmation (true); });
    Test.add_func ("/window/stale-reset", () => { test_stale_profile_confirmation (false); });
    Test.add_func ("/window/locked-logout", () => { test_locked_keyring_local_logout (false); });
    Test.add_func ("/window/locked-login", () => { test_locked_keyring_local_logout (true); });
    Test.add_func ("/window/stale-import", test_stale_import_response);
    Test.add_func ("/window/login-rate-limit-logout", test_deferred_first_sync_cancelled_on_logout);
    Test.add_func ("/window/guest-progress-choice", test_guest_progress_requires_choice);
    Test.add_func ("/window/login-merge-late-response", test_login_merge_response_after_logout_or_close_is_inert);
    Test.add_func ("/window/login-profile-network-ok-no-restored-pull", test_fresh_login_profile_network_ok_does_not_start_restored_pull);
    Test.add_func ("/window/restored-prefer-server", test_restored_token_validates_with_quiet_prefer_server);
    Test.add_func ("/window/restored-network-recovery", test_restored_token_retries_after_transport_recovery_and_drains_queue);
    Test.add_func ("/window/restored-rate-limit", () => { test_restored_token_retries_temporary_failure (429); });
    Test.add_func ("/window/restored-server-error", () => { test_restored_token_retries_temporary_failure (503); });
    Test.add_func ("/window/restored-destroy", test_restored_retry_cancelled_on_window_destroy);
    Test.add_func ("/window/restored-token-change", test_restored_retry_cancelled_on_token_change);
    Test.add_func ("/window/restored-logout", test_restored_retry_cancelled_on_logout);
    Test.add_func ("/window/restored-login", test_restored_retry_superseded_by_login);
    Test.add_func ("/window/restored-destroy-active", test_restored_validation_cancelled_on_window_destroy);
    Test.add_func ("/window/restored-double-initialize", test_double_initialize_preserves_validation);
    Test.add_func ("/window/restored-load-logout", () => { test_delayed_load_cannot_revive_old_session (true); });
    Test.add_func ("/window/restored-load-missing", () => { test_delayed_load_cannot_revive_old_session (false); });
    Test.add_func ("/window/restored-pull-destroy", test_restored_pull_releases_window);
    Test.add_func ("/window/restored-network-no-duplicate", test_restored_token_network_ok_does_not_duplicate_withheld_validation);
    Test.add_func ("/window/restored-expired-no-retry", test_expired_restored_token_is_not_retried_on_network_ok);
    Test.add_func ("/window/idle-scan-schedule-gates-debounce-dispose", test_idle_scan_schedule_gates_debounce_and_dispose);
    Test.add_func ("/window/idle-scan-logout", test_idle_scan_continues_after_logout);
    Test.add_func ("/window/periodic-prefer-server-no-overlap", test_periodic_sync_prefers_server_and_skips_overlap);
    Test.add_func ("/window/periodic-logout-late-tick", test_periodic_sync_logout_removes_timer_and_blocks_late_tick);
    Test.add_func ("/window/periodic-dispose-late-tick", test_periodic_sync_dispose_blocks_late_tick);
    Test.add_func ("/window/expired-banner-pause", test_401_reveals_expired_banner_and_pauses_sync);
    Test.add_func ("/window/banner-relogin-restores", test_banner_login_same_user_restores_and_resumes);
    Test.add_func ("/window/logout-catalog-empty", test_logout_returns_to_catalog_and_empties_synced_state);
    Test.add_func ("/window/close-session-sync", test_close_closes_session_and_sync);
    Test.add_func ("/window/close-flushes-new-timecode-before-sync-close", test_close_flushes_new_timecode_before_sync_close);
    Test.add_func ("/window/logged-out-zero-non-get", test_logged_out_flows_issue_zero_non_get);
    Test.add_func ("/window/tag-sync-badge", test_tag_sync_badge_builtin_only_and_follows_session);
    Test.add_func ("/window/narrow-sheet-grid-auth", test_narrow_sheet_grid_auth_button_opens_dialog_and_closes_sheet);
    Test.add_func ("/window/narrow-sheet-auth-row", test_narrow_sheet_auth_row_opens_dialog);
    Test.add_func ("/window/narrow-sheet-profile-nav", test_narrow_sheet_auth_row_navigates_to_profile);
    Test.add_func ("/window/narrow-sheet-single-dialog", test_narrow_sheet_single_dialog_per_click);
    Test.add_func ("/window/auth-dialog-no-stacking", test_auth_dialog_does_not_stack);
    Test.add_func ("/window/backoff-sync-no-drain-loop", test_backoff_sync_does_not_loop_drain);
    Test.add_func ("/window/genres-tab", test_genres_tab_lazy_view_and_release_route);
    Test.add_func ("/window/franchises-tab", test_franchises_tab_lazy_view_and_release_route);
    Test.add_func ("/window/genres-nested-refresh", test_genres_drilldown_refresh_targets_nested_releases);
    Test.add_func ("/window/discovery-reset-refresh", test_discovery_tab_reset_and_refresh_owner);
    Test.add_func ("/window/discovery-narrow", test_discovery_views_follow_narrow_state);
    Test.add_func ("/window/filter-genres-cache-hit", test_filter_genres_cache_hit_skips_http);
    Test.add_func ("/window/filter-genres-http-fallback", test_filter_genres_http_fallback_and_cache_write);
    Test.add_func ("/window/filter-genres-stale-fallback", test_filter_genres_stale_cache_refreshes_over_http);
    Test.add_func ("/window/filter-genres-stale-offline", test_filter_genres_stale_cache_survives_offline_refresh);
    Test.add_func ("/window/preferences-presenter", test_preferences_presenter_retains_single_dialog_and_action);
    return Test.run ();
}
