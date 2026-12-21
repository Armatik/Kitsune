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
    internal bool hold_profile = false;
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
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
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
                message.set_response (null, Soup.MemoryUse.COPY, null);
            }
            return;
        }
        if (path == "/accounts/users/me/favorites/ids") {
            uint status = favorites_status;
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
        if (path == "/accounts/users/me/views/timecodes") {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, "[]".data);
            return;
        }
        if (path.has_prefix ("/anime/releases/")) {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                "{\"id\":900,\"alias\":\"release-900\",\"name\":{\"main\":\"Fixture\"},\"episodes\":[],\"members\":[],\"torrents\":[]}".data);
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

private void test_home_returns_to_main_navigation () {
    critical_count = 0;
    var endpoints = new WindowEndpoints ();
    var window = show_window (endpoints);
    var nav = navigation_view (window);
    var catalog = find_descendant (window, typeof (Kitsune.CatalogView)) as Kitsune.CatalogView;
    assert (spin_until (() => catalog_flowbox (catalog).get_first_child () != null));

    GLib.Signal.emit_by_name (catalog_flowbox (catalog), "child-activated", catalog_flowbox (catalog).get_first_child ());
    assert (spin_until (() => nav.visible_page is Kitsune.ReleaseView));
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
    assert (spin_until (() => multi.layout_name == "narrow" && catalog_flowbox (catalog).get_max_children_per_line () == 1));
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
        string json = """{"id":42,"name":{"main":"Playable"},"age_rating":{"value":"%s","is_adult":%s},"episodes":[{"id":"episode-42-1","ordinal":1,"duration":600,"hls":{"fhd":"http://127.0.0.1/video.m3u8"}}]}"""
            .printf (adult ? "R18_PLUS" : "R16_PLUS", adult ? "true" : "false");
        var parser = new Json.Parser ();
        parser.load_from_data (json, -1);
        return new Kitsune.Release.from_json (parser.get_root ());
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_play_episode_push_and_stop () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-player-XXXXXX");
    var library = make_window_library (directory);
    var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library, settings);
    var release = playable_release ();
    GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", endpoints.base_url, true);
    release.episodes[0].hls_1080 = endpoints.base_url + "/clip.ogg";
    window.play_episode (release, release.episodes[0]);
    var player_view = navigation_view (window).visible_page as Kitsune.PlayerView;
    assert (player_view != null);
    var backend = player_view.player_backend;
    string? playback_error = null;
    backend.error.connect ((message) => { playback_error = message; });
    backend.play_uri (release.episodes[0].hls_1080);
    assert (spin_until (() => backend.get_duration () >= 11.0 && playback_error == null));
    backend.seek (7.25);
    assert (spin_until (() => backend.get_position () >= 7.0));
    backend.pause ();
    assert (spin_until (() => !backend.is_playing));
    double expected_position = backend.get_position ();
    assert (expected_position > 5.0 && expected_position < 9.0);
    navigation_view (window).pop ();
    double saved_position = library.positions.get_position (42, 1.0);
    assert (saved_position == ((int) (expected_position * 10.0)) / 10.0);
    assert (critical_count == 0);
    window.destroy ();
    GLib.Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
    spin_until (() => false, 50);
}

private void test_unrelated_pop_keeps_player_active () {
    critical_count = 0;
    var directory = GLib.DirUtils.make_tmp ("kitsune-window-player-stack-XXXXXX");
    var library = make_window_library (directory);
    var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, new_memory_settings_backend ());
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library, settings);
    var release = playable_release ();
    window.play_episode (release, release.episodes[0]);
    var nav = navigation_view (window);
    var player_view = nav.visible_page as Kitsune.PlayerView;
    assert (player_view != null);
    var backend = player_view.player_backend;
    assert (backend != null);
    spin_until (() => false, 100);
    int position_updates = 0;
    backend.position_updated.connect ((position, duration) => { position_updates++; });
    backend.play ();
    assert (spin_until (() => position_updates > 1));
    assert (library.positions.get_position (42, 1.0) == 0.0);

    var other = new Adw.NavigationPage (new Gtk.Label ("Other"), "Other");
    GLib.Signal.emit_by_name (nav, "popped", other);
    int updates_after_unrelated_pop = position_updates;
    assert (spin_until (() => position_updates > updates_after_unrelated_pop));
    assert (nav.visible_page == player_view);
    assert (library.positions.get_position (42, 1.0) == 0.0);

    nav.pop ();
    assert (library.positions.get_position (42, 1.0) >= 0.0);
    assert (!backend.is_playing);
    assert (critical_count == 0);
    window.destroy ();
    spin_until (() => false, 50);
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
    Gtk.Button? pill = null;
    find_chip_button (release_view, "Favorites", ref pill);
    assert (pill != null);
    pill.clicked ();
    assert (spin_until (() => find_descendant (nav.visible_page, typeof (Kitsune.TagReleasesView)) != null));
    assert (nav.visible_page.child is Adw.ToolbarView);
    var releases = find_descendant (nav.visible_page, typeof (Kitsune.TagReleasesView)) as Kitsune.TagReleasesView;
    var releases_grid = find_descendant (releases, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (releases_grid.get_max_children_per_line () == 1);
    window.set_default_size (1000, 700);
    assert (spin_until (() => multi.layout_name == "wide" && releases_grid.get_max_children_per_line () == 6));
    window.set_default_size (480, 700);
    assert (spin_until (() => multi.layout_name == "narrow" && releases_grid.get_max_children_per_line () == 1));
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
    assert (spin_until (() => multi.layout_name == "narrow" && releases_grid.get_max_children_per_line () == 1));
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
    GLib.Signal.emit_by_name (banner, "button-clicked");
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    assert (banner.revealed);
    assert (spin_until (() => find_label (window, "Recovery failed; the storage warning stays visible") != null));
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
                                       Kitsune.PositionClock? idle_clock = null) {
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
            sync_clock);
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
    f.engine.sync_started.connect (() => { sync_starts++; });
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
    assert (f.engine.last_sync == 0.0);
    assert (f.engine.queue_size == 0);
    assert (f.library.is_favorited (1) && !f.library.is_favorited (2));
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") == 1);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/collections/ids") == 1);
    assert (f.endpoints.count_path ("GET", "/accounts/users/me/views/timecodes") == 0);
    assert (f.endpoints.non_get_count () == 1);
    return window;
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
    assert (spin_until (() => f.session.is_logged_in
        && f.endpoints.count_path ("GET", "/accounts/users/me/profile") == 1));
    assert (f.session.user == null);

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
    f.engine.sync_started.connect (() => { sync_starts++; });
    GLib.Signal.emit_by_name (dialog, "response", "merge");
    GLib.Signal.emit_by_name (dialog, "response", "merge");
    assert (spin_until (() => f.engine.last_sync > 0));
    assert (sync_starts == 1);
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

private void test_login_merge_count_failure_falls_back_to_merge () {
    critical_count = 0;
    var f = new WindowSessionFixture ();
    assert (f.library.set_membership ("favorites", 1, true));
    f.endpoints.favorites_json = "[2]";
    f.endpoints.favorites_status = 500;
    f.engine.pause ();
    var window = f.show_window ();
    auth_sidebar (window).select_row (auth_row (window));
    drive_dialog_login (find_auth_dialog ());
    assert (spin_until (() => f.engine.last_sync > 0));
    var alert = find_alert_dialog (window);
    assert (alert == null || alert.heading != "Sync data");
    f.engine.resume ();
    assert (spin_until (() => f.endpoints.count_path ("POST", "/accounts/users/me/favorites") >= 1));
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

    window.destroy ();
    window.dispose ();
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

    window.destroy ();
    window.dispose ();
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
    f.engine.sync_complete.connect ((success) => { complete_count++; });
    var window = f.show_window ();
    assert (spin_until (() => f.endpoints.count_path ("GET", "/accounts/users/me/favorites/ids") >= 1));
    int baseline = complete_count;
    spin_until (() => false, 300);
    // At most the pull's own completion; no idle-drain feedback chain.
    assert (complete_count <= baseline + 1);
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
    assert (grid.get_max_children_per_line () == 1);

    franchises_button.clicked ();
    var franchises = find_descendant (window, typeof (Kitsune.FranchisesView)) as Kitsune.FranchisesView;
    assert (franchises != null);
    var franchises_grid = find_descendant (franchises, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => franchises_grid.get_first_child () != null));
    assert (franchises_grid.get_max_children_per_line () == 1);

    // Layout changes propagate to both concrete discovery views.
    window.set_default_size (1000, 700);
    assert (spin_until (() => multi.layout_name == "wide"));
    assert (spin_until (() => grid.get_max_children_per_line () == 6
        && franchises_grid.get_max_children_per_line () == 6));
    window.set_default_size (480, 700);
    assert (spin_until (() => multi.layout_name == "narrow"
        && grid.get_max_children_per_line () == 1
        && franchises_grid.get_max_children_per_line () == 1));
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
    var second_reference = GLib.WeakRef (second);
    window.destroy ();
    window.dispose ();
    window = null;
    second = null;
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
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    GLib.Log.set_default_handler (count_critical);
    string? display = GLib.Environment.get_variable ("DISPLAY");
    string? media_dir = GLib.Environment.get_variable ("KITSUNE_TEST_MEDIA_DIR");
    GLib.Environment.set_variable ("GSETTINGS_BACKEND", "memory", true);
    GLib.Environment.set_variable ("GTK_A11Y", "none", true);
    var dbus = new GLib.TestDBus (GLib.TestDBusFlags.NONE);
    dbus.up ();
    if (display != null) {
        GLib.Environment.set_variable ("DISPLAY", display, true);
    }
    if (media_dir != null) {
        GLib.Environment.set_variable ("KITSUNE_TEST_MEDIA_DIR", media_dir, true);
    }
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/window/development-style", test_development_window_style);
    Test.add_func ("/window/navigation", test_catalog_release_related_and_back_navigation);
    Test.add_func ("/window/release-rating-login", test_release_rating_login_opens_auth_dialog);
    Test.add_func ("/window/home", test_home_returns_to_main_navigation);
    Test.add_func ("/window/offline-retry", test_offline_banner_retry_reloads_catalog);
    Test.add_func ("/window/narrow", test_width_override_applies_narrow_layout);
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
    Test.add_func ("/window/storage-recovery", test_storage_warning_banner_and_explicit_recovery);
    Test.add_func ("/window/storage-recovery-queue-index-drain", test_storage_recovers_queue_and_index_and_resumes_drain);
    Test.add_func ("/window/storage-recovery-rebuild-failure", test_storage_recovery_rebuild_failure_stays_visible);
    Test.add_func ("/window/storage-recovery-unknown-version", test_storage_recovery_preserves_unknown_queue_version);
    Test.add_func ("/window/suggest-toast", test_suggest_toast_moves_collection);
    Test.add_func ("/window/sync-error-toast-throttled", test_sync_error_toast_throttled);
    Test.add_func ("/window/auth-rows-sync", test_auth_rows_keep_presentations_in_sync);
    Test.add_func ("/window/auth-avatar-generation", test_auth_rows_load_avatar_and_ignore_late_previous_account);
    Test.add_func ("/window/auth-row-fresh-dialog", test_auth_row_opens_fresh_dialog_per_open);
    Test.add_func ("/window/login-merge-choice", test_login_merge_choice_waits_then_merges);
    Test.add_func ("/window/login-keep-local", test_login_keep_local_uses_prefer_local);
    Test.add_func ("/window/login-keep-server", test_login_keep_server_resets_local_before_pull);
    Test.add_func ("/window/login-merge-cancel", test_login_merge_cancel_is_inert_and_releases_dialog);
    Test.add_func ("/window/login-merge-count-failure", test_login_merge_count_failure_falls_back_to_merge);
    Test.add_func ("/window/login-merge-late-response", test_login_merge_response_after_logout_or_close_is_inert);
    Test.add_func ("/window/login-profile-network-ok-no-restored-pull", test_fresh_login_profile_network_ok_does_not_start_restored_pull);
    Test.add_func ("/window/restored-prefer-server", test_restored_token_validates_with_quiet_prefer_server);
    Test.add_func ("/window/restored-network-recovery", test_restored_token_retries_after_transport_recovery_and_drains_queue);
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
