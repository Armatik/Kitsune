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

private Kitsune.Library make_window_library (string directory) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-devel");
        paths.data_dir.make_directory_with_parents ();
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

private Gtk.ListBox sidebar_list (Kitsune.Window window) {
    return find_descendant (window, typeof (Gtk.ListBox)) as Gtk.ListBox;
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
    var settings = new GLib.Settings ("net.armatik.Kitsune");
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
    assert (spin_until (() => sidebar.get_row_at_index (1) != null));
    var stack = content_stack (window);

    sidebar.select_row (sidebar.get_row_at_index (1));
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
    var nav_buttons = collect_nav_buttons (window);
    assert (nav_buttons.length == 2);
    var stack = content_stack (window);
    nav_buttons[1].clicked ();
    assert (spin_until (() => stack.visible_child_name == "tags"));
    assert (nav_buttons[1].has_css_class ("nav-tab-active"));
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
    var settings = new GLib.Settings ("net.armatik.Kitsune");
    settings.set_boolean ("navbar-sync", false);
    settings.set_string ("navbar-desktop", "[\"tags\",\"catalog\"]");
    settings.set_string ("navbar-mobile", "[\"catalog\",\"tags\"]");
    var endpoints = new WindowEndpoints ();
    var window = show_window_with_library (endpoints, library, settings);
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    window.set_default_size (1000, 700);
    assert (spin_until (() => multi.layout_name == "wide"));

    var stack = content_stack (window);
    var sidebar = sidebar_list (window);
    sidebar.select_row (sidebar.get_row_at_index (1));
    assert (spin_until (() => stack.visible_child_name == "catalog"));
    sidebar.select_row (sidebar.get_row_at_index (0));
    assert (spin_until (() => stack.visible_child_name == "tags"));

    window.set_default_size (480, 700);
    assert (spin_until (() => multi.layout_name == "narrow"));
    var nav_buttons = collect_nav_buttons (window);
    assert (nav_buttons.length == 2);
    assert (nav_button_label (nav_buttons[0]) == "Catalog");
    assert (nav_button_label (nav_buttons[1]) == "Favorites");
    assert (stack.visible_child_name == "tags");
    assert (nav_buttons[1].has_css_class ("nav-tab-active"));
    var narrow_tabs = nav_buttons[0].get_parent () as Gtk.Box;

    window.set_default_size (1000, 700);
    assert (spin_until (() => multi.layout_name == "wide"));
    nav_buttons = collect_nav_buttons (narrow_tabs);
    assert (nav_button_label (nav_buttons[0]) == "Favorites");
    assert (nav_buttons[0].has_css_class ("nav-tab-active"));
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
    var releases = nav.visible_page.child as Kitsune.TagReleasesView;
    var releases_grid = find_descendant (releases, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (releases_grid.get_max_children_per_line () == 1);
    window.set_default_size (1000, 700);
    assert (spin_until (() => multi.layout_name == "wide" && releases_grid.get_max_children_per_line () == 6));
    window.set_default_size (480, 700);
    assert (spin_until (() => multi.layout_name == "narrow" && releases_grid.get_max_children_per_line () == 1));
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
    GLib.Signal.emit_by_name (dialog, "response", "reset");
    assert (spin_until (() => !library.writes_blocked && !banner.revealed));
    assert (library.tags_snapshot ().size == 6);
    dialog.close ();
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
    Test.add_func ("/window/initial-visible-tab", test_initial_tab_follows_visible_settings_and_defaults_to_catalog);
    Test.add_func ("/window/tags-navigation", test_tags_tab_navigation_and_header_matrix);
    Test.add_func ("/window/narrow-bottom-bar", test_narrow_bottom_bar_switches_tabs);
    Test.add_func ("/window/narrow-mobile-settings", test_narrow_bottom_bar_uses_mobile_settings_and_preserves_tab);
    Test.add_func ("/window/tag-pill-page", test_tag_pill_pushes_tag_releases_page);
    Test.add_func ("/window/storage-recovery", test_storage_warning_banner_and_explicit_recovery);
    Test.add_func ("/window/suggest-toast", test_suggest_toast_moves_collection);
    return Test.run ();
}
