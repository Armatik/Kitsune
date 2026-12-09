// SPDX-License-Identifier: GPL-3.0-or-later

private class WindowEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int catalog_requests = 0;
    internal bool fail_catalog_transport = false;

    internal WindowEndpoints () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Window-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~WindowEndpoints () {
        server.disconnect ();
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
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

private Kitsune.Window show_window (WindowEndpoints endpoints) {
    var transport = new Kitsune.ApiTransport (endpoints.base_url);
    var client = new Kitsune.ApiClient (transport);
    var cache = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-window-XXXXXX"));
    var window = new Kitsune.Window (client, new Kitsune.ImageLoader (cache));
    window.present ();
    return window;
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
    assert (home != null && home.visible);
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

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    GLib.Log.set_default_handler (count_critical);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/window/navigation", test_catalog_release_related_and_back_navigation);
    Test.add_func ("/window/home", test_home_returns_to_main_navigation);
    Test.add_func ("/window/offline-retry", test_offline_banner_retry_reloads_catalog);
    Test.add_func ("/window/narrow", test_width_override_applies_narrow_layout);
    return Test.run ();
}
