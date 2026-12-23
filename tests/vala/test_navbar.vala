// SPDX-License-Identifier: GPL-3.0-or-later

private class NavigationEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal string[] queries = {};
    internal int tag_release_requests = 0;
    internal string catalog_json =
        "{\"data\":[{\"id\":1,\"alias\":\"release-1\",\"name\":{\"main\":\"Release 1\"}}],\"meta\":{\"pagination\":{\"current_page\":1,\"total_pages\":1,\"total\":1}}}";
    internal bool pause_catalog = false;
    internal bool catalog_arrived = false;
    internal int delayed_id = 1;
    internal string[] genres = { "{\"id\":7,\"name\":\"Seinen\"}" };
    internal string oldest_json = "{\"data\":[{\"id\":2,\"name\":{\"main\":\"Oldest\"},\"year\":1998}],\"meta\":{\"pagination\":{\"current_page\":1,\"total_pages\":1,\"total\":1}}}";
    internal string newest_json = "{\"data\":[{\"id\":3,\"name\":{\"main\":\"Newest\"},\"year\":2024}],\"meta\":{\"pagination\":{\"current_page\":1,\"total_pages\":1,\"total\":1}}}";

    private Soup.ServerMessage? delayed_message = null;
    internal bool pause_genres = false;
    internal bool genres_arrived = false;
    private Soup.ServerMessage[] delayed_genres_messages = {};
    internal bool pause_year = false;
    internal bool year_arrived = false;
    internal Soup.ServerMessage? delayed_year_message = null;

    internal NavigationEndpoints () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Navbar-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~NavigationEndpoints () {
        release_delayed ();
        server.disconnect ();
    }

    internal void release_delayed () {
        if (delayed_message != null) {
            var message = delayed_message;
            delayed_message = null;
            string body = catalog_json.contains ("\"id\":1,")
                ? catalog_json.replace ("\"id\":1,", "\"id\":%d,".printf (delayed_id))
                : catalog_json;
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
            message.unpause ();
        }
    }

    internal int delayed_genres_count () {
        return delayed_genres_messages.length;
    }

    internal void release_delayed_genres (string body = "[{\"id\":42,\"name\":\"Late Genres\"}]") {
        if (delayed_genres_messages.length > 0) {
            var message = delayed_genres_messages[0];
            delayed_genres_messages = delayed_genres_messages[1:delayed_genres_messages.length];
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
            message.unpause ();
        }
    }

    internal void release_delayed_year () {
        if (delayed_year_message != null) {
            var message = delayed_year_message;
            delayed_year_message = null;
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, oldest_json.data);
            message.unpause ();
        }
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        string method = message.get_method ();
        string query_string = message.get_uri ().get_query () ?? "";
        queries += "%s %s".printf (method, query_string);
        if (method == "GET" && path == "/anime/releases/1") {
            tag_release_requests++;
        }
        if (path == "/anime/catalog/releases") {
            if (query_string.contains ("YEAR_ASC")) {
                if (pause_year) {
                    pause_year = false;
                    year_arrived = true;
                    delayed_year_message = message;
                    message.pause ();
                } else {
                    respond (message, oldest_json);
                }
            } else if (query_string.contains ("YEAR_DESC")) {
                respond (message, newest_json);
            } else if (pause_catalog) {
                pause_catalog = false;
                catalog_arrived = true;
                delayed_message = message;
                message.pause ();
            } else {
                respond (message, catalog_json);
            }
            return;
        }
        if (path == "/anime/releases/1/comments") {
            respond (message, "{\"data\":[],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":0}}");
            return;
        }
        if (path == "/anime/genres") {
            if (pause_genres) {
                genres_arrived = true;
                delayed_genres_messages += message;
                message.pause ();
            } else {
                respond (message, "[%s]".printf (string.joinv (",", genres)));
            }
            return;
        }
        respond (message, "[]");
    }

    private static void respond (Soup.ServerMessage message, string body) {
        message.set_status (200, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
    }
}

[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend memory_backend ();

private GLib.Settings? make_settings () {
    var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, memory_backend ());
    settings.set_boolean ("navbar-sync", true);
    settings.set_string ("navbar-desktop", "[\"catalog\",\"genres\",\"franchises\",\"tags\"]");
    settings.set_string ("navbar-mobile", "[\"catalog\",\"genres\",\"franchises\",\"tags\"]");
    settings.set_string ("navbar-sheet-style", "grid");
    settings.set_string ("tags-view-mode", "cards");
    settings.set_int ("window-width", 900);
    settings.set_int ("window-height", 600);
    return settings;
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

private Gtk.ListBox first_listbox (Gtk.Widget root) {
    var list = root as Gtk.ListBox;
    if (list != null && list.selection_mode != Gtk.SelectionMode.NONE) {
        return list;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = first_listbox (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private string sidebar_row_title (Gtk.ListBoxRow? row) {
    var action_row = row as Adw.ActionRow;
    if (action_row == null) {
        return "";
    }
    var row_label = action_row.get_child () as Gtk.Label;
    return row_label == null ? action_row.title : row_label.get_text ();
}

private Gtk.Button? button_by_label (Gtk.Widget root, string label) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.get_label () == label) {
            return button;
        }
        var found = button_by_label (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? button_by_tooltip (Gtk.Widget root, string tooltip) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.tooltip_text == tooltip) {
            return button;
        }
        var found = button_by_tooltip (child, tooltip);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? window_refresh_button (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.tooltip_text == "Refresh" &&
            button.icon_name == "net.armatik.Kitsune.update-symbolic") {
            return button;
        }
        var found = window_refresh_button (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private bool catalog_has_release (Kitsune.CatalogView catalog, int id) {
    var flowbox = find_descendant (catalog, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    for (var child = flowbox.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var card = child as Kitsune.ReleaseCard;
        if (card != null && card.release.id == id) {
            return true;
        }
    }
    return false;
}

private void test_registry_order_and_complete () {
    assert (Kitsune.NavbarRegistry.parse_order ("bad").length == 5);
    assert (Kitsune.NavbarRegistry.parse_order ("{\"catalog\":true}")[0] == "catalog");
    assert (Kitsune.NavbarRegistry.parse_order ("[\"genres\",\"genres\",\"x\"]")[0] == "genres");
    assert (Kitsune.NavbarRegistry.parse_order ("[\"genres\",\"genres\",\"x\"]").length == 1);
    assert (Kitsune.NavbarRegistry.parse_order ("[]")[0] == "catalog");
    assert (Kitsune.NavbarRegistry.serialize_order ({"catalog", "tags"}) == "[\"catalog\",\"tags\"]");
    assert (Kitsune.NavbarRegistry.ensure_complete ({"tags", "unknown"})[0] == "tags");
    assert (Kitsune.NavbarRegistry.ensure_complete ({"tags", "unknown"})[1] == "catalog");
    assert (Kitsune.NavbarRegistry.label_for ("home") == "Home");
    assert (Kitsune.NavbarRegistry.icon_for ("home") == "net.armatik.Kitsune.home-symbolic");
    assert (Kitsune.NavbarRegistry.label_for ("tags") == "Favorites and Tags");
    assert (Kitsune.NavbarRegistry.icon_for ("franchises") == "net.armatik.Kitsune.franchises-symbolic");
}

private void test_registry_visible_and_live_settings () {
    var settings = make_settings ();
    settings.set_boolean ("navbar-sync", false);
    settings.set_string ("navbar-mobile", "[\"tags\",\"catalog\"]");
    assert (Kitsune.NavbarRegistry.visible_tabs (settings, true)[0] == "tags");
    settings.set_boolean ("navbar-sync", true);
    assert (Kitsune.NavbarRegistry.visible_tabs (settings, true)[0] == "catalog");
    settings.set_string ("navbar-desktop", "[]");
    assert (Kitsune.NavbarRegistry.visible_tabs (settings, false)[0] == "catalog");
}

private Kitsune.Library make_library (string directory) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-devel");
        paths.data_dir.make_directory_with_parents ();
        if (!paths.cache_dir.query_exists ()) {
            paths.cache_dir.make_directory_with_parents ();
        }
        return new Kitsune.Library (paths);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private Kitsune.Window show_window (NavigationEndpoints endpoints,
                                    Kitsune.Library? library = null,
                                    GLib.Settings? settings = null) {
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var cache = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-navbar-XXXXXX"));
    var window = new Kitsune.Window (client, new Kitsune.ImageLoader (cache), library, settings);
    window.present ();
    return window;
}

private void test_window_live_rebuild_and_active_retention () {
    var directory = GLib.DirUtils.make_tmp ("kitsune-navbar-window-XXXXXX");
    var library = make_library (directory);
    var settings = make_settings ();
    var endpoints = new NavigationEndpoints ();
    var window = show_window (endpoints, library, settings);
    var sidebar = first_listbox (window);
    assert (sidebar.get_row_at_index (3) != null);
    sidebar.select_row (sidebar.get_row_at_index (3));
    assert (spin_until (() => find_descendant (window, typeof (Kitsune.TagsView)) != null));
    settings.set_string ("navbar-desktop", "[\"tags\",\"catalog\",\"genres\",\"franchises\"]");
    assert (spin_until (() => first_listbox (window).get_row_at_index (0) != null &&
        sidebar_row_title (first_listbox (window).get_selected_row ()) == "Favorites and Tags"));
    settings.set_string ("navbar-desktop", "[\"franchises\",\"catalog\",\"genres\"]");
    assert (spin_until (() => find_descendant (window, typeof (Gtk.Stack)) != null &&
        (find_descendant (window, typeof (Gtk.Stack)) as Gtk.Stack).visible_child_name == "franchises"));
    assert (critical_count == 0);
    window.destroy ();
}

private void test_window_narrow_sheet_and_styles () {
    var settings = make_settings ();
    settings.set_boolean ("navbar-sync", false);
    settings.set_string ("navbar-mobile", "[\"genres\",\"franchises\",\"tags\",\"catalog\"]");
    var endpoints = new NavigationEndpoints ();
    var window = show_window (endpoints, null, settings);
    window.set_default_size (480, 700);
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (spin_until (() => multi.layout_name == "narrow"));
    assert (collect_nav_buttons (window).length == 3);

    var sheet = find_descendant (window, typeof (Adw.BottomSheet)) as Adw.BottomSheet;
    var sheet_box = sheet.sheet as Gtk.Box;
    assert (sheet_box != null && sheet_box.orientation == Gtk.Orientation.VERTICAL);
    var sheet_handle = sheet_box.get_first_child () as Gtk.Box;
    assert (sheet_handle != null && sheet_handle.halign == Gtk.Align.CENTER);
    assert (sheet_handle.margin_top == 8 && sheet_handle.margin_bottom == 4);
    var pill = sheet_handle.get_first_child () as Gtk.Box;
    assert (pill != null && pill.has_css_class ("drag-handle-pill"));
    assert (pill.width_request == 32 && pill.height_request == 4);

    var navigation_grid = sheet_handle.get_next_sibling () as Gtk.FlowBox;
    assert (navigation_grid != null && navigation_grid.has_css_class ("sheet-grid"));
    assert (navigation_grid.homogeneous && navigation_grid.min_children_per_line == 3);
    assert (navigation_grid.max_children_per_line == 4);
    assert (navigation_grid.row_spacing == 8 && navigation_grid.column_spacing == 8);
    assert (navigation_grid.margin_top == 12 && navigation_grid.margin_bottom == 12);
    assert (navigation_grid.margin_start == 12 && navigation_grid.margin_end == 12);
    var navigation_items = sheet_grid_buttons (navigation_grid);
    assert (navigation_items.length == 4);
    assert_sheet_item (navigation_items[0], "Genres", "net.armatik.Kitsune.genres-symbolic");
    assert_sheet_item (navigation_items[1], "Franchises", "net.armatik.Kitsune.franchises-symbolic");
    assert_sheet_item (navigation_items[2], "Favorites", "net.armatik.Kitsune.starred-symbolic");
    assert_sheet_item (navigation_items[3], "Catalog", "net.armatik.Kitsune.view-grid-symbolic");

    var separator = navigation_grid.get_next_sibling () as Gtk.Separator;
    assert (separator != null && separator.margin_start == 12 && separator.margin_end == 12);
    var menu_grid = separator.get_next_sibling () as Gtk.FlowBox;
    assert (menu_grid != null && menu_grid.get_next_sibling () == null);
    var menu_items = sheet_grid_buttons (menu_grid);
    assert (menu_items.length == 2);
    assert_sheet_item (menu_items[0], "Preferences", "preferences-system-symbolic");
    assert_sheet_item (menu_items[1], "About Kitsune", "help-about-symbolic");

    sheet.open = true;
    GLib.Signal.emit_by_name (first_click_gesture (sheet_handle), "released", 1, 0.0, 0.0);
    assert (!sheet.open);
    var bottom_bar = sheet.bottom_bar as Gtk.Box;
    var bottom_handle = bottom_bar.get_first_child ().get_next_sibling () as Gtk.Box;
    assert (bottom_handle != null && bottom_handle.visible);
    GLib.Signal.emit_by_name (first_click_gesture (bottom_handle), "released", 1, 0.0, 0.0);
    assert (sheet.open);
    navigation_items[3].clicked ();
    assert (!sheet.open);
    var stack = find_descendant (window, typeof (Gtk.Stack)) as Gtk.Stack;
    assert (spin_until (() => stack.visible_child_name == "catalog"));
    sheet.open = true;
    menu_items[0].clicked ();
    assert (!sheet.open);
    sheet.open = true;
    menu_items[1].clicked ();
    assert (!sheet.open);

    settings.set_string ("navbar-sheet-style", "list");
    assert (spin_until (() => sheet.sheet.get_first_child () != sheet_handle));
    assert (collect_sheet_grid_items (window).length == 0);
    var rows = narrow_sheet_rows (sheet.sheet);
    assert (rows.length == 6);
    string[] expected_titles = { "Genres", "Franchises", "Favorites", "Catalog", "Preferences", "About Kitsune" };
    for (int index = 0; index < expected_titles.length; index++) {
        assert (rows[index].title == expected_titles[index]);
        assert (rows[index].activatable);
    }
    settings.set_string ("navbar-sheet-style", "grid");
    assert (spin_until (() => collect_sheet_grid_items (window).length == 6));
    assert (critical_count == 0);
    window.destroy ();
}

private Gtk.Button[] sheet_grid_buttons (Gtk.FlowBox flow) {
    Gtk.Button[] buttons = {};
    for (var cell = flow.get_first_child (); cell != null; cell = cell.get_next_sibling ()) {
        var child = cell as Gtk.FlowBoxChild;
        var button = child.child as Gtk.Button;
        assert (button != null && button.has_css_class ("flat") && button.has_css_class ("sheet-grid-item"));
        buttons += button;
    }
    return buttons;
}

private void assert_sheet_item (Gtk.Button button, string title, string icon_name) {
    var box = button.child as Gtk.Box;
    assert (box != null && box.orientation == Gtk.Orientation.VERTICAL && box.spacing == 4);
    assert (box.halign == Gtk.Align.CENTER && box.valign == Gtk.Align.CENTER);
    var image = box.get_first_child () as Gtk.Image;
    if (image == null || image.icon_name != icon_name) {
        GLib.Test.fail_printf ("%s: expected icon %s, got %s", title, icon_name,
            image == null ? "<no image>" : image.icon_name);
    }
    var label = image.get_next_sibling () as Gtk.Label;
    assert (label != null && label.label == title && label.has_css_class ("caption"));
}

private Gtk.GestureClick first_click_gesture (Gtk.Widget widget) {
    var controllers = widget.observe_controllers ();
    for (uint index = 0; index < controllers.get_n_items (); index++) {
        var gesture = controllers.get_item (index) as Gtk.GestureClick;
        if (gesture != null) {
            return gesture;
        }
    }
    assert_not_reached ();
}

private void test_narrow_transition_preserves_current_tab_and_rebuilds_once () {
    var settings = make_settings ();
    settings.set_boolean ("navbar-sync", false);
    settings.set_string ("navbar-mobile", "[\"catalog\",\"genres\",\"franchises\"]");
    var endpoints = new NavigationEndpoints ();
    var directory = GLib.DirUtils.make_tmp ("kitsune-navbar-adaptive-XXXXXX");
    var library = make_library (directory);
    var window = show_window (endpoints, library, settings);
    var stack = find_descendant (window, typeof (Gtk.Stack)) as Gtk.Stack;
    var sidebar = first_listbox (window);
    sidebar.select_row (sidebar.get_row_at_index (3));
    assert (spin_until (() => stack.visible_child_name == "tags"));
    window.set_default_size (480, 700);
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (spin_until (() => multi.layout_name == "narrow"));
    assert (stack.visible_child_name == "tags");
    assert (collect_sheet_grid_items (window).length == 5);
    window.set_default_size (1000, 700);
    assert (spin_until (() => multi.layout_name == "wide"));
    assert (stack.visible_child_name == "tags");
    assert (critical_count == 0);
    window.destroy ();
}

private void test_window_narrow_rebuild_from_settings () {
    var settings = make_settings ();
    settings.set_boolean ("navbar-sync", false);
    settings.set_string ("navbar-mobile", "[\"tags\",\"catalog\",\"genres\",\"franchises\"]");
    var endpoints = new NavigationEndpoints ();
    var window = show_window (endpoints, null, settings);
    window.set_default_size (480, 700);
    var multi = find_descendant (window, typeof (Adw.MultiLayoutView)) as Adw.MultiLayoutView;
    assert (spin_until (() => multi.layout_name == "narrow"));
    var buttons = collect_nav_buttons (window);
    assert (buttons.length == 3);
    var labels = new Gtk.Label[3];
    for (int index = 0; index < 3; index++) {
        var box = buttons[index].child as Gtk.Box;
        labels[index] = box.get_last_child () as Gtk.Label;
        assert (labels[index] != null);
    }
    assert (labels[0].get_text () == "Favorites");
    assert (labels[1].get_text () == "Catalog");
    assert (labels[2].get_text () == "Genres");
    assert (collect_sheet_grid_items (window).length == 6);
    settings.set_string ("navbar-mobile", "[\"catalog\"]");
    assert (spin_until (() => collect_nav_buttons (window).length == 1 &&
        collect_sheet_grid_items (window).length == 3));
    settings.set_boolean ("navbar-sync", true);
    assert (spin_until (() => collect_nav_buttons (window).length == 3 &&
        collect_sheet_grid_items (window).length == 6));
    assert (critical_count == 0);
    window.destroy ();
}

private void test_window_geometry_restore_and_non_maximized_save () {
    var settings = make_settings ();
    settings.set_int ("window-width", 1010);
    settings.set_int ("window-height", 720);
    var endpoints = new NavigationEndpoints ();
    var window = show_window (endpoints, null, settings);
    int width = 0;
    int height = 0;
    window.get_default_size (out width, out height);
    assert (width == 1010 && height == 720);
    window.maximize ();
    window.close ();
    assert (settings.get_int ("window-width") == 1010 &&
        settings.get_int ("window-height") == 720);
    var second = show_window (endpoints, null, settings);
    second.set_default_size (800, 600);
    second.close ();
    assert (spin_until (() => settings.get_int ("window-width") == 800 &&
        settings.get_int ("window-height") == 600));
    assert (critical_count == 0);
}

private void test_filter_values_reset_and_snapshot () {
    var filters = new Kitsune.CatalogFilters ();
    filters.types = {"TV"};
    filters.seasons = {"winter"};
    filters.age_ratings = {"R16_PLUS"};
    filters.sorting = "YEAR_DESC";
    filters.publish_statuses = {"IS_ONGOING"};
    filters.production_statuses = {"IS_IN_PRODUCTION"};
    filters.genre_ids = {7};
    filters.from_year = 2000;
    filters.to_year = 2024;
    var genre = new Kitsune.Genre () { id = 7, name = "Seinen" };
    Kitsune.Genre[] genres = { genre };
    var dialog = new Kitsune.FilterDialog (genres, null);
    dialog.set_filters (filters);
    assert (dialog.get_filters ().types[0] == "TV");
    assert (dialog.get_filters ().sorting == "YEAR_DESC");
    dialog.reset ();
    assert (dialog.get_filters ().is_empty ());
    var snapshot = new Kitsune.CatalogFilters ();
    snapshot.genre_ids = {7};
    dialog.set_filters (snapshot);
    var emitted = new Kitsune.CatalogFilters ();
    dialog.filters_changed.connect ((value) => { emitted = value; });
    dialog.apply ();
    assert (emitted.genre_ids.length == 1 && emitted.genre_ids[0] == 7);
    emitted.genre_ids = {8};
    assert (dialog.get_filters ().genre_ids[0] == 7);
    dialog.set_filters (new Kitsune.CatalogFilters ());
    dialog.apply ();
    assert (emitted.is_empty ());
}

private void test_filter_template_geometry_and_actions () {
    var dialog = new Kitsune.FilterDialog ();
    assert (dialog.orientation == Gtk.Orientation.VERTICAL);
    assert (dialog.width_request == 340);

    var close_row = dialog.get_first_child () as Gtk.Box;
    assert (close_row != null && close_row.halign == Gtk.Align.END);
    assert (close_row.margin_end == 8 && close_row.margin_top == 8 && close_row.margin_bottom == 4);
    var close = close_row.get_first_child () as Gtk.Button;
    assert (close != null && close.has_css_class ("flat"));
    assert (close.icon_name == "net.armatik.Kitsune.sidebar-collapse-right-symbolic");
    int closes = 0;
    dialog.close_requested.connect (() => { closes++; });
    close.clicked ();
    assert (closes == 1);

    var scrolled = close_row.get_next_sibling () as Gtk.ScrolledWindow;
    assert (scrolled != null && scrolled.vexpand);
    assert (scrolled.hscrollbar_policy == Gtk.PolicyType.NEVER);
    var viewport = scrolled.child as Gtk.Viewport;
    var content = (viewport == null ? scrolled.child : viewport.child) as Gtk.Box;
    assert (content != null && content.orientation == Gtk.Orientation.VERTICAL && content.spacing == 10);
    assert (content.margin_start == 16 && content.margin_end == 16);
    assert (content.margin_top == 6 && content.margin_bottom == 16);

    var sorting_row = content.get_first_child () as Gtk.Box;
    assert (sorting_row != null && sorting_row.spacing == 8);
    var sorting_label = sorting_row.get_first_child () as Gtk.Label;
    assert (sorting_label != null && sorting_label.label == "Sorting");
    assert (sorting_label.xalign == 0 && sorting_label.hexpand && sorting_label.has_css_class ("heading"));
    var sorting = sorting_label.get_next_sibling () as Gtk.MenuButton;
    assert (sorting != null && sorting.halign == Gtk.Align.END && sorting.has_css_class ("flat"));
    assert (sorting.menu_model != null && sorting.menu_model.get_n_items () == 5);

    var period_label = sorting_row.get_next_sibling () as Gtk.Label;
    assert (period_label != null && period_label.label == "Release period");
    assert (period_label.margin_top == 2 && period_label.has_css_class ("heading"));
    var years = period_label.get_next_sibling () as Gtk.Box;
    assert (years != null && years.spacing == 8);
    var from_label = years.get_first_child () as Gtk.Label;
    assert (from_label != null && from_label.label == "from");
    var from = from_label.get_next_sibling () as Gtk.SpinButton;
    var to_label = from.get_next_sibling () as Gtk.Label;
    var to = to_label.get_next_sibling () as Gtk.SpinButton;
    assert (from != null && from.hexpand && to != null && to.hexpand);
    assert (to_label.label == "to");

    string[] headings = { "Type", "Season", "Age Rating", "Release status", "Dubbing status" };
    int[] chips = { 8, 4, 5, 2, 2 };
    var section = years.get_next_sibling ();
    for (int index = 0; index < headings.length; index++) {
        var label = section as Gtk.Label;
        assert (label != null && label.label == headings[index]);
        assert (label.xalign == 0 && label.margin_top == 2 && label.has_css_class ("heading"));
        var wrap = label.get_next_sibling () as Adw.WrapBox;
        assert (wrap != null && wrap.line_spacing == 6 && wrap.child_spacing == 6);
        int count = 0;
        for (var chip = wrap.get_first_child (); chip != null; chip = chip.get_next_sibling ()) {
            var toggle = chip as Gtk.ToggleButton;
            assert (toggle != null && toggle.has_css_class ("pill") && toggle.has_css_class ("filter-chip"));
            count++;
        }
        assert (count == chips[index]);
        section = wrap.get_next_sibling ();
    }
    assert (section == null);

    var footer = scrolled.get_next_sibling () as Gtk.Box;
    assert (footer != null && footer.margin_start == 16 && footer.margin_end == 16);
    assert (footer.margin_top == 10 && footer.margin_bottom == 12);
    var reset = footer.get_first_child () as Gtk.Button;
    assert (reset != null && reset.label == "Reset" && reset.hexpand && !reset.sensitive);
    assert (reset.has_css_class ("destructive-action") && footer.get_next_sibling () == null);

    var tv = chip_by_label (dialog, "TV");
    assert (tv != null);
    tv.active = true;
    from.value = 2001;
    assert (reset.sensitive);
    int emissions = 0;
    Kitsune.CatalogFilters emitted = null;
    dialog.filters_changed.connect ((filters) => { emissions++; emitted = filters; });
    reset.clicked ();
    assert (emissions == 1 && emitted != null && emitted.is_empty ());
    assert (dialog.get_filters ().is_empty () && !reset.sensitive);
}

private Gtk.ToggleButton? chip_by_label (Gtk.Widget root, string label) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.ToggleButton;
        if (button != null && button.get_label () == label) {
            return button;
        }
        var found = chip_by_label (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.SpinButton[] collect_spins (Gtk.Widget root) {
    Gtk.SpinButton[] found = {};
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var spin = child as Gtk.SpinButton;
        if (spin != null) {
            found += spin;
        }
        foreach (var extra in collect_spins (child)) {
            found += extra;
        }
    }
    return found;
}

private Gtk.SpinButton? first_spin_button (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var spin = child as Gtk.SpinButton;
        if (spin != null) {
            return spin;
        }
        var found = first_spin_button (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void test_filter_chip_reset_sensitivity_and_auto_apply () {
    var genre = new Kitsune.Genre () { id = 7, name = "Seinen" };
    Kitsune.Genre[] genres = { genre };
    var dialog = new Kitsune.FilterDialog (genres, null);
    var type_chip = chip_by_label (dialog, "TV");
    assert (type_chip != null);
    dialog.reset ();
    var reset = button_by_label (dialog, "Reset");
    assert (reset != null && !reset.sensitive);
    type_chip.active = true;
    assert (reset.sensitive);
    var emitted = new Kitsune.CatalogFilters ();
    int emissions = 0;
    dialog.filters_changed.connect ((value) => { emitted = value; emissions++; });
    type_chip.active = false;
    assert (emissions == 0);
    type_chip.active = true;
    assert (spin_until (() => emissions == 1, 3000));
    assert (emitted.types.length == 1 && emitted.types[0] == "TV");
    type_chip.active = false;
    assert (emissions == 1);
    dialog.reset ();
    assert (reset != null && !reset.sensitive);
}

private void test_filter_year_clamping_and_metadata_update () {
    var dialog = new Kitsune.FilterDialog ();
    var window = new Gtk.Window ();
    window.set_child (dialog);
    window.present ();
    var spins = collect_spins (dialog);
    assert (spins.length == 2);
    var from = spins[0];
    var to = spins[1];
    assert (from != to);
    double min = 0;
    double max = 0;
    from.get_range (out min, out max);
    assert (min == 1990 && max == 2026);
    to.get_range (out min, out max);
    assert (min == 1990 && max == 2026);
    from.set_value (2010);
    while (GLib.MainContext.default ().iteration (false)) {}
    assert (to.get_adjustment ().get_value () >= 2010);
    var filters = dialog.get_filters ();
    assert (filters.from_year == 2010);
    to.set_value (2020);
    while (GLib.MainContext.default ().iteration (false)) {}
    var range = new Kitsune.YearRange (1995, 2024);
    dialog.update_year_range (range);
    while (GLib.MainContext.default ().iteration (false)) {}
    assert (dialog.get_filters ().from_year == 2010);
    assert (dialog.get_filters ().to_year == 2020);
    var restored = new Kitsune.CatalogFilters ();
    restored.types = {"TV"};
    restored.genre_ids = {7};
    dialog.set_filters (restored);
    var genre = new Kitsune.Genre () { id = 7, name = "Seinen" };
    Kitsune.Genre[] genres = { genre };
    dialog.update_genres (genres);
    assert (dialog.get_filters ().genre_ids.length == 1 &&
        dialog.get_filters ().genre_ids[0] == 7);
    assert (dialog.get_filters ().types[0] == "TV");
    var genre_chip = chip_by_label (dialog, "Seinen");
    assert (genre_chip != null && genre_chip.active);
    genre_chip.active = false;
    assert (!dialog.get_filters ().is_empty ());
    dialog.reset ();
    assert (dialog.get_filters ().is_empty ());
}

private void test_catalog_filter_snapshot_and_late_page () {
    var endpoints = new NavigationEndpoints ();
    endpoints.pause_catalog = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var catalog = new Kitsune.CatalogView (client,
        new Kitsune.ImageLoader (GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-navbar-catalog-XXXXXX"))));
    var window = new Gtk.Window ();
    window.set_child (catalog);
    window.present ();
    assert (spin_until (() => endpoints.catalog_arrived));
    var filters = new Kitsune.CatalogFilters ();
    filters.genre_ids = {7};
    catalog.apply_filters (filters);
    filters.genre_ids = {8};
    assert (catalog.current_filters.genre_ids[0] == 7);
    endpoints.delayed_id = 42;
    endpoints.release_delayed ();
    assert (spin_until (() => endpoints.queries.length >= 2 &&
        endpoints.queries[1].contains ("f%5Bgenres%5D%5B%5D=7") &&
        catalog_has_release (catalog, 1)));
    assert (!catalog_has_release (catalog, endpoints.delayed_id));
    catalog.apply_filters (new Kitsune.CatalogFilters ());
    assert (catalog.current_filters.is_empty ());
    assert (spin_until (() => endpoints.queries.length >= 3 &&
        !endpoints.queries[2].contains ("f%5Bgenres%5D%5B%5D=7")));
    assert (critical_count == 0);
    window.destroy ();
}

private void find_chip_button (Gtk.Widget root, string label, ref Gtk.Button? found) {
    if (found != null) {
        return;
    }
    var button = root as Gtk.Button;
    if (button != null && button.has_css_class ("release-chip")) {
        var box = button.child as Gtk.Box;
        if (box != null) {
            for (var child = box.get_first_child (); child != null; child = child.get_next_sibling ()) {
                var text = child as Gtk.Label;
                if (text != null && text.label == label) {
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

private void test_pushed_tag_refresh_and_retry_stay_on_page () {
    var directory = GLib.DirUtils.make_tmp ("kitsune-navbar-retry-XXXXXX");
    var library = make_library (directory);
    assert (library.set_membership ("favorites", 1, true));
    var endpoints = new NavigationEndpoints ();
    var window = show_window (endpoints, library, make_settings ());
    var catalog = find_descendant (window, typeof (Kitsune.CatalogView)) as Kitsune.CatalogView;
    var flowbox = find_descendant (catalog, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => flowbox.get_first_child () != null));
    GLib.Signal.emit_by_name (flowbox, "child-activated", flowbox.get_first_child ());
    var nav = find_descendant (window, typeof (Adw.NavigationView)) as Adw.NavigationView;
    assert (spin_until (() => nav.visible_page is Kitsune.ReleaseView));
    Gtk.Button? pill = null;
    find_chip_button (nav.visible_page, "Favorites", ref pill);
    assert (pill != null);
    pill.clicked ();
    assert (spin_until (() => find_descendant (nav.visible_page, typeof (Kitsune.TagReleasesView)) != null));
    assert (spin_until (() => endpoints.tag_release_requests == 1));
    int initial_requests = endpoints.tag_release_requests;
    button_by_tooltip (window, "Refresh").clicked ();
    assert (spin_until (() => endpoints.tag_release_requests == initial_requests + 1));
    assert (endpoints.queries[endpoints.queries.length - 1].has_prefix ("GET "));
    int after_refresh = endpoints.tag_release_requests;
    // A previous page can also have a Retry button during the transition.
    var banner = window.get_template_child (typeof (Kitsune.Window), "offline_banner") as Adw.Banner;
    assert (banner != null && banner.button_label == "Retry");
    banner.button_clicked ();
    assert (spin_until (() => endpoints.tag_release_requests == after_refresh + 1));
    assert (find_descendant (nav.visible_page, typeof (Kitsune.TagReleasesView)) != null);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_tags_mode_persistence_and_lazy_restore () {
    var directory = GLib.DirUtils.make_tmp ("kitsune-navbar-mode-XXXXXX");
    var library = make_library (directory);
    var settings = make_settings ();
    settings.set_string ("tags-view-mode", "list");
    var endpoints = new NavigationEndpoints ();
    var window = show_window (endpoints, library, settings);
    var sidebar = first_listbox (window);
    sidebar.select_row (sidebar.get_row_at_index (3));
    var tags = find_descendant (window, typeof (Kitsune.TagsView)) as Kitsune.TagsView;
    assert (tags != null && tags.is_list_mode);
    var mode = button_by_tooltip (window, "Card view");
    assert (mode != null && mode.icon_name == "net.armatik.Kitsune.view-grid-symbolic");
    var flowbox = find_descendant (tags, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    var first = flowbox.get_first_child () as Gtk.FlowBoxChild;
    assert (first != null && first.get_child () is Gtk.Box);
    assert (find_descendant (first, typeof (Gtk.Label)) != null);
    first.activate ();
    assert (spin_until (() => tags.in_releases && !mode.visible));
    button_by_tooltip (window, "Back").clicked ();
    assert (spin_until (() => !tags.in_releases && mode.visible));
    mode.clicked ();
    assert (tags.is_list_mode == false && settings.get_string ("tags-view-mode") == "cards");
    assert (mode.icon_name == "net.armatik.Kitsune.view-list-symbolic" && mode.tooltip_text == "List view");
    assert (find_descendant (tags, typeof (Kitsune.TagCard)) != null);
    window.destroy ();

    window = show_window (endpoints, library, settings);
    sidebar = first_listbox (window);
    sidebar.select_row (sidebar.get_row_at_index (3));
    tags = find_descendant (window, typeof (Kitsune.TagsView)) as Kitsune.TagsView;
    assert (tags != null && !tags.is_list_mode);
    mode = button_by_tooltip (window, "List view");
    assert (mode != null && mode.icon_name == "net.armatik.Kitsune.view-list-symbolic");
    assert (critical_count == 0);
    window.destroy ();
}

private void test_tags_card_to_list_activation_and_persistence () {
    var directory = GLib.DirUtils.make_tmp ("kitsune-navbar-mode2-XXXXXX");
    var library = make_library (directory);
    assert (library.set_membership ("favorites", 1, true));
    var settings = make_settings ();
    var endpoints = new NavigationEndpoints ();
    var window = show_window (endpoints, library, settings);
    var sidebar = first_listbox (window);
    sidebar.select_row (sidebar.get_row_at_index (3));
    var tags = find_descendant (window, typeof (Kitsune.TagsView)) as Kitsune.TagsView;
    assert (tags != null && !tags.is_list_mode);
    var flowbox = find_descendant (tags, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    var first = flowbox.get_first_child () as Gtk.FlowBoxChild;
    assert (first != null);
    first.activate ();
    assert (spin_until (() => tags.in_releases));
    var back = button_by_tooltip (window, "Back");
    assert (back != null);
    back.clicked ();
    assert (spin_until (() => !tags.in_releases));
    var mode = button_by_tooltip (window, "List view");
    assert (mode != null);
    mode.clicked ();
    assert (tags.is_list_mode);
    assert (settings.get_string ("tags-view-mode") == "list");
    assert (find_descendant (tags, typeof (Adw.ExpanderRow)) != null);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_catalog_retry_generation_and_filter_metadata_preservation () {
    var endpoints = new NavigationEndpoints ();
    endpoints.pause_catalog = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var catalog = new Kitsune.CatalogView (client,
        new Kitsune.ImageLoader (GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-navbar-retry2-XXXXXX"))));
    var window = new Gtk.Window ();
    window.set_child (catalog);
    window.present ();
    assert (spin_until (() => endpoints.catalog_arrived));
    int initial_requests = endpoints.queries.length;
    catalog.retry ();
    assert (endpoints.queries.length == initial_requests);
    endpoints.release_delayed ();
    assert (spin_until (() => catalog_has_release (catalog, 1)));
    assert (endpoints.queries.length == initial_requests);
    endpoints.pause_catalog = true;
    endpoints.catalog_arrived = false;
    int before_retry = endpoints.queries.length;
    catalog.retry ();
    assert (spin_until (() => endpoints.catalog_arrived, 10000));
    assert (endpoints.queries.length == before_retry + 1);
    endpoints.release_delayed ();
    assert (spin_until (() => catalog_has_release (catalog, 1)));
    assert (endpoints.queries.length == before_retry + 1);

    var dialog = new Kitsune.FilterDialog ();
    var filters = new Kitsune.CatalogFilters ();
    filters.types = {"TV"};
    filters.genre_ids = {7};
    dialog.set_filters (filters);
    var genre = new Kitsune.Genre () { id = 7, name = "Seinen" };
    Kitsune.Genre[] genres = { genre };
    dialog.update_genres (genres);
    assert (dialog.get_filters ().genre_ids[0] == 7);
    var genre_chip = chip_by_label (dialog, "Seinen");
    assert (genre_chip != null && genre_chip.active);
    genre_chip.active = false;
    dialog.update_genres (genres);
    assert (dialog.get_filters ().genre_ids.length == 0);
    genre_chip = chip_by_label (dialog, "Seinen");
    assert (genre_chip != null && !genre_chip.active);
    dialog.set_filters (filters);
    dialog.update_genres (genres);
    assert (dialog.get_filters ().genre_ids[0] == 7);

    endpoints.pause_genres = true;
    endpoints.genres_arrived = false;
    var stale_dialog = new Kitsune.FilterDialog ();
    stale_dialog.update_genres (genres);
    var client2 = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    client2.get_genres.begin (null, (obj, res) => {
        try {
            stale_dialog.update_genres (client2.get_genres.end (res));
        } catch (GLib.Error error) {
        }
    });
    assert (spin_until (() => endpoints.genres_arrived));
    var fresh_dialog = new Kitsune.FilterDialog ();
    var fresh_filters = new Kitsune.CatalogFilters ();
    fresh_filters.genre_ids = {7};
    fresh_dialog.set_filters (fresh_filters);
    fresh_dialog.update_genres (genres);
    assert (fresh_dialog.get_filters ().genre_ids[0] == 7);
    endpoints.release_delayed_genres ();
    assert (spin_until (() => chip_by_label (stale_dialog, "Late Genres") != null));
    assert (chip_by_label (fresh_dialog, "Late Genres") == null);
    assert (fresh_dialog.get_filters ().genre_ids.length == 1 &&
        fresh_dialog.get_filters ().genre_ids[0] == 7);

    endpoints.pause_year = true;
    endpoints.year_arrived = false;
    var year_dialog = new Kitsune.FilterDialog ();
    var year_filters = new Kitsune.CatalogFilters ();
    year_filters.from_year = 1998;
    year_dialog.set_filters (year_filters);
    client2.get_year_range.begin (null, (obj, res) => {
        try {
            year_dialog.update_year_range (client2.get_year_range.end (res));
        } catch (GLib.Error error) {
        }
    });
    assert (spin_until (() => endpoints.year_arrived));
    assert (year_dialog.get_filters ().from_year == 1998);
    var year_fresh = new Kitsune.FilterDialog ();
    year_fresh.set_filters (year_filters);
    assert (year_fresh.get_filters ().from_year == 1998);
    endpoints.release_delayed_year ();
    assert (spin_until (() => year_dialog.get_filters ().from_year == null, 10000));
    assert (year_fresh.get_filters ().from_year == 1998);
    assert (critical_count == 0);
    window.destroy ();
}

private void test_window_filter_split_close_and_tab_switch () {
    var endpoints = new NavigationEndpoints ();
    var window = show_window (endpoints, null, make_settings ());
    var filter = button_by_tooltip (window, "Filters");
    assert (filter != null);
    filter.clicked ();
    assert (spin_until (() => filter_split_show_sidebar (window)));
    var split = find_descendant (window, typeof (Adw.OverlaySplitView)) as Adw.OverlaySplitView;
    assert (split.sidebar_position == Gtk.PackType.END);
    assert (split.collapsed && split.sidebar is Kitsune.FilterDialog);

    button_by_tooltip (split.sidebar, "Close").clicked ();
    assert (!split.show_sidebar);
    filter.clicked ();
    assert (split.show_sidebar);
    var sidebar = first_listbox (window);
    sidebar.select_row (sidebar.get_row_at_index (1));
    assert (spin_until (() => !split.show_sidebar));
    assert (critical_count == 0);
    window.destroy ();
}

private void test_window_filter_metadata_late_response_generation () {
    var endpoints = new NavigationEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var cache = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-navbar-meta-XXXXXX"));
    var window = new Kitsune.Window (client, new Kitsune.ImageLoader (cache),
        null, make_settings ());
    window.present ();
    var catalog = find_descendant (window, typeof (Kitsune.CatalogView)) as Kitsune.CatalogView;
    var stack = find_descendant (window, typeof (Gtk.Stack)) as Gtk.Stack;
    var filter_btn = button_by_tooltip (window, "Filters");
    assert (catalog != null && stack != null && filter_btn != null);
    assert (stack.visible_child_name == "catalog");
    filter_btn.clicked ();
    assert (spin_until (() => chip_by_label (window, "Seinen") != null, 10000));
    var dialog = find_descendant (window, typeof (Kitsune.FilterDialog)) as Kitsune.FilterDialog;
    assert (dialog != null);
    var chip = chip_by_label (window, "Seinen");
    assert (chip != null);
    chip.active = false;
    assert (dialog.get_filters ().genre_ids.length == 0);

    endpoints.pause_genres = true;
    endpoints.genres_arrived = false;
    filter_btn.clicked ();
    assert (spin_until (() => !filter_split_show_sidebar (window), 10000));
    filter_btn.clicked ();
    assert (spin_until (() => filter_split_show_sidebar (window), 10000));
    assert (spin_until (() => endpoints.delayed_genres_count () == 1, 10000));

    filter_btn.clicked ();
    assert (spin_until (() => !filter_split_show_sidebar (window), 10000));
    filter_btn.clicked ();
    assert (spin_until (() => filter_split_show_sidebar (window), 10000));
    assert (spin_until (() => endpoints.delayed_genres_count () == 2, 10000));

    endpoints.release_delayed_genres ();
    assert (!spin_until (() => chip_by_label (window, "Late Genres") != null, 300));
    assert (chip_by_label (window, "Seinen") != null);
    assert (dialog.get_filters ().genre_ids.length == 0);

    endpoints.release_delayed_genres ("[{\"id\":8,\"name\":\"Current Genres\"}]");
    assert (spin_until (() => chip_by_label (window, "Current Genres") != null, 10000));
    assert (chip_by_label (window, "Late Genres") == null);
    assert (chip_by_label (window, "Seinen") == null);
    assert (dialog.get_filters ().genre_ids.length == 0);
    assert (critical_count == 0);
    window.destroy ();
}

private class FakeTokenStore : Object, Kitsune.TokenStore {
    public string? value = null;
    public async string? load () throws Kitsune.TokenStoreError { return value; }
    public async void save (string token) throws Kitsune.TokenStoreError { value = token; }
    public async void clear () throws Kitsune.TokenStoreError { value = null; }
}

private void test_window_refresh_unknown_and_profile_no_catalog_fallthrough () {
    var directory = GLib.DirUtils.make_tmp ("kitsune-navbar-fallthrough-XXXXXX");
    var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-devel");
    paths.data_dir.make_directory_with_parents ();
    if (!paths.cache_dir.query_exists ()) {
        paths.cache_dir.make_directory_with_parents ();
    }
    var library = new Kitsune.Library (paths);
    var settings = make_settings ();
    var endpoints = new NavigationEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var queue = new Kitsune.PendingQueue (paths.data_dir.get_child ("pending_ops.json"));
    var engine = new Kitsune.SyncEngine (client, library, queue);
    library.writer = engine;
    var store = new FakeTokenStore ();
    store.value = "token";
    var session = new Kitsune.SessionManager (client, store,
        paths.data_dir.get_child ("device_id"), settings, engine);
    engine.set_session (session);
    bool initialized = false;
    session.initialize.begin ((obj, res) => {
        try {
            session.initialize.end (res);
        } catch (GLib.Error error) {
        }
        initialized = true;
    });
    assert (spin_until (() => initialized));
    var cache = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-navbar-fallthrough-cache-XXXXXX"));
    var window = new Kitsune.Window (client, new Kitsune.ImageLoader (cache),
        library, settings, session, engine);
    window.present ();
    assert (spin_until (() => session.is_logged_in));
    assert (spin_until (() => endpoints.queries.length >= 2));
    assert (spin_until (() => catalog_query_count (endpoints) >= 1, 10000));
    var nav = find_descendant (window, typeof (Adw.NavigationView)) as Adw.NavigationView;
    var stack = find_descendant (window, typeof (Gtk.Stack)) as Gtk.Stack;
    assert (nav != null && stack != null);
    var unknown_page = new Adw.NavigationPage (
        new Gtk.Label ("Unknown page") { vexpand = true }, "unknown");
    nav.push (unknown_page);
    assert (spin_until (() => nav.visible_page == unknown_page));
    drain_main_context ();
    var refresh_btn = window_refresh_button (window);
    assert (refresh_btn != null);
    int before_unknown = catalog_query_count (endpoints);
    refresh_btn.clicked ();
    assert (!spin_until (() => catalog_query_count (endpoints) > before_unknown, 300));
    assert (catalog_query_count (endpoints) == before_unknown);
    assert (stack.visible_child_name == "catalog");
    nav.pop ();
    assert (spin_until (() => nav.visible_page != unknown_page));
    nav.pop_to_tag ("main");
    assert (spin_until (() => nav.visible_page.tag == "main"));
    assert (stack.visible_child_name == "catalog");
    drain_main_context ();
    int after_pop = catalog_query_count (endpoints);
    refresh_btn.clicked ();
    assert (spin_until (() => catalog_query_count (endpoints) >= after_pop + 1, 10000));
    int after_refresh = catalog_query_count (endpoints);
    assert (stack.visible_child_name == "catalog");
    var boxes = collect_listboxes (window);
    var auth_sidebar = boxes[1];
    var auth_row = auth_sidebar.get_row_at_index (0) as Adw.ActionRow;
    assert (auth_row != null);
    auth_sidebar.select_row (auth_row);
    assert (spin_until (() => stack.visible_child_name == "profile"));
    drain_main_context ();
    int before_profile = catalog_query_count (endpoints);
    assert (before_profile == after_refresh);
    refresh_btn.clicked ();
    assert (!spin_until (() => catalog_query_count (endpoints) > before_profile, 300));
    assert (catalog_query_count (endpoints) == before_profile);
    assert (stack.visible_child_name == "profile");
    assert (critical_count == 0);
    window.destroy ();
    session.close ();
    engine.close ();
}

private int catalog_query_count (NavigationEndpoints endpoints) {
    int count = 0;
    foreach (var query in endpoints.queries) {
        if (query.contains ("page=1&limit=")) {
            count++;
        }
    }
    return count;
}

private bool filter_split_show_sidebar (Gtk.Widget root) {
    var split = find_descendant (root, typeof (Adw.OverlaySplitView)) as Adw.OverlaySplitView;
    return split != null && split.show_sidebar;
}

private void drain_main_context () {
    while (GLib.MainContext.default ().iteration (false)) {}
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

private Gtk.Button[] collect_nav_buttons (Gtk.Widget root) {
    Gtk.Button[] buttons = {};
    var button = root as Gtk.Button;
    if (button != null && button.has_css_class ("nav-tab")) {
        buttons += button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        foreach (var found in collect_nav_buttons (child)) {
            buttons += found;
        }
    }
    return buttons;
}

private Adw.ActionRow[] narrow_sheet_rows (Gtk.Widget root) {
    Adw.ActionRow[] rows = {};
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var row = child as Adw.ActionRow;
        if (row != null && row.title != "Login" && row.title != "Fox") {
            rows += row;
        }
        foreach (var found in narrow_sheet_rows (child)) {
            rows += found;
        }
    }
    return rows;
}

private Gtk.Button[] collect_sheet_grid_items (Gtk.Widget root) {
    Gtk.Button[] buttons = {};
    var button = root as Gtk.Button;
    if (button != null && button.has_css_class ("sheet-grid-item")) {
        buttons += button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        foreach (var found in collect_sheet_grid_items (child)) {
            buttons += found;
        }
    }
    return buttons;
}

private int critical_count = 0;

private void count_critical (string? domain, GLib.LogLevelFlags level, string message) {
    if ((level & (GLib.LogLevelFlags.LEVEL_CRITICAL | GLib.LogLevelFlags.LEVEL_ERROR)) != 0) {
        critical_count++;
    }
    GLib.Log.default_handler (domain, level, message);
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    GLib.Log.set_default_handler (count_critical);
    GLib.Environment.set_variable ("GSETTINGS_BACKEND", "memory", true);
    GLib.Environment.set_variable ("GTK_A11Y", "none", true);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/navbar/registry-order", test_registry_order_and_complete);
    Test.add_func ("/navbar/registry-settings", test_registry_visible_and_live_settings);
    Test.add_func ("/navbar/window-live-rebuild", test_window_live_rebuild_and_active_retention);
    Test.add_func ("/navbar/window-narrow-sheet", test_window_narrow_sheet_and_styles);
    Test.add_func ("/navbar/window-narrow-adaptive", test_narrow_transition_preserves_current_tab_and_rebuilds_once);
    Test.add_func ("/navbar/window-narrow-rebuild", test_window_narrow_rebuild_from_settings);
    Test.add_func ("/navbar/window-geometry", test_window_geometry_restore_and_non_maximized_save);
    Test.add_func ("/navbar/filter-dialog", test_filter_values_reset_and_snapshot);
    Test.add_func ("/navbar/filter-template", test_filter_template_geometry_and_actions);
    Test.add_func ("/navbar/filter-chip-reset", test_filter_chip_reset_sensitivity_and_auto_apply);
    Test.add_func ("/navbar/filter-year-metadata", test_filter_year_clamping_and_metadata_update);
    Test.add_func ("/navbar/catalog-filters", test_catalog_filter_snapshot_and_late_page);
    Test.add_func ("/navbar/catalog-retry-generation", test_catalog_retry_generation_and_filter_metadata_preservation);
    Test.add_func ("/navbar/window-filter-split", test_window_filter_split_close_and_tab_switch);
    Test.add_func ("/navbar/window-filter-metadata", test_window_filter_metadata_late_response_generation);
    Test.add_func ("/navbar/window-refresh-fallthrough", test_window_refresh_unknown_and_profile_no_catalog_fallthrough);
    Test.add_func ("/navbar/pushed-tag-refresh-retry", test_pushed_tag_refresh_and_retry_stay_on_page);
    Test.add_func ("/navbar/tags-mode", test_tags_mode_persistence_and_lazy_restore);
    Test.add_func ("/navbar/tags-mode-activation", test_tags_card_to_list_activation_and_persistence);
    return Test.run ();
}