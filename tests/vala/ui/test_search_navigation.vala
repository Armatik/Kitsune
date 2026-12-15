// SPDX-License-Identifier: GPL-3.0-or-later

[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend navigation_memory_settings_backend ();

private delegate bool NavigationCondition ();

private bool navigation_spin_until (owned NavigationCondition condition, int timeout_ms = 5000) {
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

private void navigation_spin_for (int milliseconds) {
    navigation_spin_until (() => false, milliseconds);
}

private const string NAVIGATION_RELEASE_JSON = """
{"id":42,"alias":"fox","name":{"main":"Fox Anime","english":"Fox English"},
 "description":"fox description","type":{"value":"TV"},"year":2024,
 "age_rating":{"value":"R16_PLUS","is_adult":false},"episodes_total":3,
 "is_ongoing":true,"genres":[{"id":7,"name":"Fox Genre","total_releases":3}],
 "episodes":[{"id":"ep1","ordinal":1.0,"duration":1000,"sort_order":1},
             {"id":"ep2","ordinal":2.0,"duration":1000,"sort_order":2},
             {"id":"ep3","ordinal":3.0,"duration":1000,"sort_order":3}],
 "members":[],"torrents":[]}
""";

private const string NAVIGATION_ADULT_RELEASE_JSON = """
{"id":42,"alias":"fox","name":{"main":"Fox Anime","english":"Fox English"},
 "description":"fox description","type":{"value":"TV"},"year":2024,
 "age_rating":{"value":"R18_PLUS","is_adult":true},"episodes_total":3,
 "is_ongoing":true,"genres":[{"id":7,"name":"Fox Genre","total_releases":3}],
 "episodes":[{"id":"ep1","ordinal":1.0,"duration":1000,"sort_order":1},
             {"id":"ep2","ordinal":2.0,"duration":1000,"sort_order":2},
             {"id":"ep3","ordinal":3.0,"duration":1000,"sort_order":3}],
 "members":[],"torrents":[]}
""";

private class HeldFullRelease : Object {
    public int release_id { get; construct; }
    public Soup.ServerMessage message { get; construct; }

    public HeldFullRelease (int release_id, Soup.ServerMessage message) {
        Object (release_id: release_id, message: message);
    }
}

private class NavigationEndpoints : Object {
    internal ApiTestServer api;
    internal int full_release_requests = 0;

    private GLib.GenericArray<HeldFullRelease> held = new GLib.GenericArray<HeldFullRelease> ();

    internal NavigationEndpoints () throws GLib.Error {
        api = new ApiTestServer ();
        api.server.add_handler ("/anime/releases/42", handle_full_release);
        api.server.add_handler ("/anime/releases/42/comments", handle_comments);
    }

    ~NavigationEndpoints () {
        while (held.length > 0) {
            release_at (0, 200, NAVIGATION_RELEASE_JSON);
        }
    }

    internal int full_release_pending () {
        return held.length;
    }

    internal void release_full_release (int release_id, uint status = 200,
                                        string body = NAVIGATION_RELEASE_JSON) {
        for (uint index = 0; index < held.length; index++) {
            if (held.get (index).release_id == release_id) {
                release_at (index, status, body);
                return;
            }
        }
        GLib.Test.fail_printf ("No held full-release response for %d", release_id);
    }

    private void release_at (uint index, uint status, string body) {
        var pending = held.get (index);
        held.remove_index (index);
        pending.message.set_status (status, null);
        pending.message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
        pending.message.unpause ();
    }

    private void handle_comments (Soup.Server server, Soup.ServerMessage message,
                                  string path, GLib.HashTable? query) {
        message.set_status (200, null);
        string body = "{\"data\":[],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":0}}";
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
    }

    private void handle_full_release (Soup.Server server, Soup.ServerMessage message,
                                      string path, GLib.HashTable? query) {
        full_release_requests++;
        api.requests += "%s %s".printf (message.get_method (), path);
        api.queries += message.get_uri ().get_query () ?? "";
        held.add (new HeldFullRelease (42, message));
        message.pause ();
    }
}

private class SearchNavigationFixture : Object {
    internal string directory;
    internal NavigationEndpoints endpoints;
    internal Kitsune.ApiClient client;
    internal Kitsune.ImageLoader images;
    internal Kitsune.Library? library;
    internal GLib.Settings settings;
    internal Kitsune.Window window;
    internal Kitsune.SearchDialog? dialog = null;

    private string?[] old_xdg = {};
    private bool cleaned = false;

    internal SearchNavigationFixture (bool with_library = true, bool with_position = true) throws GLib.Error {
        directory = GLib.DirUtils.make_tmp ("kitsune-search-navigation-XXXXXX");
        string[] names = { "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME" };
        string[] paths = {
            GLib.Path.build_filename (directory, "data"),
            GLib.Path.build_filename (directory, "cache"),
            GLib.Path.build_filename (directory, "config")
        };
        for (int index = 0; index < names.length; index++) {
            old_xdg += GLib.Environment.get_variable (names[index]);
            GLib.Environment.set_variable (names[index], paths[index], true);
        }

        endpoints = new NavigationEndpoints ();
        client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.api.base_url));
        images = new Kitsune.ImageLoader (GLib.File.new_for_path (paths[1]).get_child ("images"));
        settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
            navigation_memory_settings_backend ());
        settings.set_boolean ("auto-collections-watch-events", false);
        settings.set_boolean ("auto-collections-idle-scan", false);
        settings.set_boolean ("adult-warning-disabled", false);
        if (with_library) {
            var storage = Kitsune.StoragePaths.for_profile (paths[0], paths[1], "kitsune-devel");
            storage.data_dir.make_directory_with_parents ();
            storage.cache_dir.make_directory_with_parents ();
            library = new Kitsune.Library (storage, null, settings);
            populate_library (library, with_position);
        }
        window = new Kitsune.Window (client, images, library, settings);
        window.present ();
        assert (navigation_spin_until (() => window.get_mapped ()));
    }

    ~SearchNavigationFixture () {
        cleanup ();
    }

    internal void cleanup () {
        if (cleaned) {
            return;
        }
        cleaned = true;

        var pending_dialog = dialog;
        var pending_window = window;
        dialog = null;
        window = null;
        if (pending_dialog != null) {
            pending_dialog.close ();
        }
        if (pending_window != null) {
            pending_window.destroy ();
        }
        assert (navigation_spin_until (() => {
            if (pending_dialog != null && pending_dialog.get_mapped ()) {
                return false;
            }
            foreach (var toplevel in Gtk.Window.list_toplevels ()) {
                if (pending_window != null && toplevel == pending_window) {
                    return false;
                }
                if (pending_dialog != null && navigation_dialog_in (toplevel) != null) {
                    return false;
                }
            }
            return true;
        }, 5000));

        string[] names = { "XDG_DATA_HOME", "XDG_CACHE_HOME", "XDG_CONFIG_HOME" };
        for (int index = 0; index < names.length; index++) {
            if (old_xdg[index] == null) {
                GLib.Environment.unset_variable (names[index]);
            } else {
                GLib.Environment.set_variable (names[index], old_xdg[index], true);
            }
        }
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    }

    internal void cache_full_release (string raw = NAVIGATION_RELEASE_JSON) throws GLib.Error {
        var parser = new Json.Parser ();
        parser.load_from_data (raw);
        library.release_cache.save (42, parser.get_root ());
    }

    internal Kitsune.SearchDialog open_search () {
        window.activate_action ("search", null);
        assert (navigation_spin_until (() => {
            dialog = navigation_presented_dialog ();
            return dialog != null;
        }));
        return dialog;
    }

    private static void populate_library (Kitsune.Library library, bool with_position) throws GLib.Error {
        var parser = new Json.Parser ();
        parser.load_from_data (NAVIGATION_RELEASE_JSON);
        library.search_index.index_release (42, parser.get_root ());

        var genre = new Kitsune.Genre ();
        genre.id = 7;
        genre.name = "Fox Genre";
        genre.total_releases = 3;
        Kitsune.Genre[] genres = { genre };
        library.search_index.update_genres (genres);

        var franchise = new Kitsune.Franchise ();
        franchise.id = "fox-franchise";
        franchise.name = "Fox Franchise";
        franchise.first_year = 2020;
        franchise.last_year = 2024;
        franchise.total_releases = 2;
        Kitsune.Franchise[] franchises = { franchise };
        library.search_index.update_franchises (franchises);

        var tag = new Kitsune.Tag ("fox-tag", "Fox Tag", "emoji", "F", false, 0, { 42 });
        library.tags_store.save (new Kitsune.TagsSnapshot ({ tag }));
        if (with_position) {
            library.positions.save_position (42, 2.0, 120.0, "ep2");
        }
    }
}

private SearchNavigationFixture navigation_fixture (bool with_library = true,
                                                     bool with_position = true) {
    try {
        return new SearchNavigationFixture (with_library, with_position);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private Gtk.Widget? navigation_find (Gtk.Widget root, GLib.Type type) {
    if (root.get_type () == type) {
        return root;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = navigation_find (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Kitsune.SearchDialog? navigation_dialog_in (Gtk.Widget root) {
    var dialog = root as Kitsune.SearchDialog;
    if (dialog != null && dialog.get_mapped ()) {
        return dialog;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = navigation_dialog_in (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Kitsune.SearchDialog? navigation_presented_dialog () {
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        var found = navigation_dialog_in (toplevel);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private int navigation_dialog_count () {
    int count = 0;
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        if (navigation_dialog_in (toplevel) != null) {
            count++;
        }
    }
    return count;
}

private Adw.NavigationView navigation_view (Kitsune.Window window) {
    return navigation_find (window, typeof (Adw.NavigationView)) as Adw.NavigationView;
}

private string navigation_page_types (Kitsune.Window window) {
    string[] types = {};
    var pages = navigation_view (window).navigation_stack;
    for (uint index = 0; index < pages.get_n_items (); index++) {
        var page = pages.get_item (index) as Adw.NavigationPage;
        if (page.tag == "main") {
            types += "main";
        } else if (page is Kitsune.ReleaseView) {
            types += "ReleaseView";
        } else if (page is Kitsune.PlayerView) {
            types += "PlayerView";
        } else {
            var content = page.child;
            var toolbar = content as Adw.ToolbarView;
            if (toolbar != null) {
                content = toolbar.content;
            }
            if (content is Kitsune.GenreReleasesView) {
                types += "GenreReleasesView";
            } else if (content is Kitsune.FranchiseReleasesView) {
                types += "FranchiseReleasesView";
            } else if (content is Kitsune.TagReleasesView) {
                types += "TagReleasesView";
            } else {
                types += page.get_type ().name ();
            }
        }
    }
    return string.joinv (",", types);
}

private Gtk.SearchEntry navigation_entry (Kitsune.SearchDialog dialog) {
    return navigation_find (dialog, typeof (Gtk.SearchEntry)) as Gtk.SearchEntry;
}

private bool navigation_entry_focused (Kitsune.SearchDialog dialog) {
    var entry = navigation_entry (dialog);
    var focus = dialog.get_focus ();
    return focus == entry || (focus != null && focus.is_ancestor (entry));
}

private Gtk.ListBox navigation_list (Kitsune.SearchDialog dialog) {
    return navigation_find (dialog, typeof (Gtk.ListBox)) as Gtk.ListBox;
}

private Gtk.ListBoxRow? navigation_row (Kitsune.SearchDialog dialog, string category,
                                        string? id = null) {
    var list = navigation_list (dialog);
    for (var row = list.get_first_child () as Gtk.ListBoxRow; row != null;
         row = row.get_next_sibling () as Gtk.ListBoxRow) {
        if (row.get_data<string> ("kitsune-search-category") == category &&
            (id == null || row.get_data<string> ("kitsune-search-id") == id)) {
            return row;
        }
    }
    return null;
}

private string navigation_sections (Kitsune.SearchDialog dialog) {
    string[] sections = {};
    var list = navigation_list (dialog);
    for (var row = list.get_first_child () as Gtk.ListBoxRow; row != null;
         row = row.get_next_sibling () as Gtk.ListBoxRow) {
        if (row.get_data<bool> ("kitsune-search-header")) {
            sections += row.get_data<string> ("kitsune-search-category");
        }
    }
    return string.joinv (",", sections);
}

private Gtk.Button? navigation_button (Gtk.Widget root, string label) {
    var button = root as Gtk.Button;
    if (button != null && button.get_label () == label) {
        return button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = navigation_button (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button navigation_quick_play_button (Kitsune.SearchDialog dialog) {
    var queue = new GLib.Queue<Gtk.Widget> ();
    queue.push_tail (dialog);
    while (!queue.is_empty ()) {
        var widget = queue.pop_head ();
        if (widget.has_css_class ("search-episode-btn")) {
            return widget as Gtk.Button;
        }
        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            queue.push_tail (child);
        }
    }
    GLib.Test.fail_printf ("No quick-play button");
    assert_not_reached ();
}

private int navigation_quick_play_count (Kitsune.SearchDialog dialog) {
    int count = 0;
    var queue = new GLib.Queue<Gtk.Widget> ();
    queue.push_tail (dialog);
    while (!queue.is_empty ()) {
        var widget = queue.pop_head ();
        if (widget.has_css_class ("search-episode-btn")) {
            count++;
        }
        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            queue.push_tail (child);
        }
    }
    return count;
}

private Gtk.Label? navigation_label (Gtk.Widget root, string text) {
    var label = root as Gtk.Label;
    if (label != null && label.get_label () == text) {
        return label;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = navigation_label (child, text);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Adw.Banner? navigation_banner_ancestor (Gtk.Widget widget) {
    for (Gtk.Widget? current = widget; current != null; current = current.get_parent ()) {
        var banner = current as Adw.Banner;
        if (banner != null) {
            return banner;
        }
    }
    return null;
}

private Gtk.Button navigation_back_button (Kitsune.Window window) {
    var queue = new GLib.Queue<Gtk.Widget> ();
    queue.push_tail (window);
    while (!queue.is_empty ()) {
        var widget = queue.pop_head ();
        var button = widget as Gtk.Button;
        if (button != null && button.tooltip_text == "Back" && button.visible) {
            return button;
        }
        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            queue.push_tail (child);
        }
    }
    GLib.Test.fail_printf ("No visible Back button");
    assert_not_reached ();
}

private Gtk.EventControllerKey navigation_dialog_keys (Kitsune.SearchDialog dialog) {
    var controllers = dialog.observe_controllers ();
    for (uint index = 0; index < controllers.get_n_items (); index++) {
        var controller = controllers.get_item (index) as Gtk.EventControllerKey;
        if (controller != null) {
            return controller;
        }
    }
    assert_not_reached ();
}

private void navigation_escape (Kitsune.SearchDialog dialog) {
    bool handled = false;
    GLib.Signal.emit_by_name (navigation_dialog_keys (dialog), "key-pressed",
        Gdk.Key.Escape, 0, (Gdk.ModifierType) 0, out handled);
    assert (handled);
}

private Gtk.Shortcut navigation_search_shortcut (Kitsune.Window window) {
    var controllers = window.observe_controllers ();
    for (uint index = 0; index < controllers.get_n_items (); index++) {
        var shortcuts = controllers.get_item (index) as Gtk.ShortcutController;
        if (shortcuts == null) {
            continue;
        }
        var model = shortcuts as GLib.ListModel;
        for (uint item = 0; item < model.get_n_items (); item++) {
            var shortcut = model.get_item (item) as Gtk.Shortcut;
            if (shortcut != null && shortcut.get_trigger ().to_string () == "<Control>f") {
                return shortcut;
            }
        }
    }
    assert_not_reached ();
}

private void navigation_activate_ctrl_f (Kitsune.Window window) {
    var shortcut = navigation_search_shortcut (window);
    assert (shortcut.get_action ().activate ((Gtk.ShortcutActionFlags) 0, window, null));
}

private Adw.AlertDialog? navigation_alert_in (Gtk.Widget root) {
    var dialog = root as Adw.AlertDialog;
    if (dialog != null && dialog.get_mapped ()) {
        return dialog;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = navigation_alert_in (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Adw.AlertDialog? navigation_alert () {
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        var found = navigation_alert_in (toplevel);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void test_all_result_routes_close_before_transition_and_reopen () {
    string[] categories = { "anime", "genre", "franchise", "tag" };
    string[] ids = { "42", "7", "fox-franchise", "fox-tag" };
    string[] page_types = {
        "main,ReleaseView", "main,GenreReleasesView",
        "main,FranchiseReleasesView", "main,TagReleasesView"
    };
    for (int index = 0; index < categories.length; index++) {
        var f = navigation_fixture ();
        var dialog = f.open_search ();
        dialog.set_query ("fox");
        var nav = navigation_view (f.window);
        int closed_count = 0;
        bool closed_before_transition = false;
        dialog.closed.connect (() => { closed_count++; });
        nav.pushed.connect (() => {
            closed_before_transition = closed_count > 0 || !dialog.get_mapped ();
        });

        if (index == 0) {
            navigation_quick_play_button (dialog).clicked ();
            assert (navigation_spin_until (() => f.endpoints.full_release_pending () == 1));
            uint generation = f.window.quick_play_generation;
            navigation_list (dialog).row_activated (navigation_row (dialog, categories[index], ids[index]));
            assert (f.window.quick_play_generation == generation + 1);
            f.endpoints.release_full_release (42);
            navigation_spin_for (50);
        } else {
            navigation_list (dialog).row_activated (navigation_row (dialog, categories[index], ids[index]));
        }

        assert (closed_before_transition);
        assert (navigation_spin_until (() => navigation_page_types (f.window) == page_types[index]));
        assert (navigation_spin_until (() => navigation_presented_dialog () == null));
        assert (navigation_entry (dialog).get_text () == "fox");
        assert (navigation_row (dialog, "anime", "42") != null);
        assert (navigation_page_types (f.window) == page_types[index]);

        f.settings.set_string ("search-category-order", "[\"tags\",\"anime\"]");
        navigation_spin_for (20);
        assert (navigation_sections (dialog) == "anime,genres,franchises,tags");
        navigation_back_button (f.window).clicked ();
        assert (navigation_spin_until (() => navigation_view (f.window).visible_page.tag == "main" &&
            navigation_presented_dialog () == dialog));
        assert (navigation_entry_focused (dialog));
        assert (navigation_sections (dialog) == "tags,anime");
        f.settings.set_string ("search-category-order", "[\"anime\",\"tags\"]");
        assert (navigation_spin_until (() => navigation_sections (dialog) == "anime,tags"));
        assert (navigation_dialog_count () == 1);
        f.cleanup ();
    }
}

private void test_repeated_shortcut_and_action_reuse_one_focused_dialog () {
    var f = navigation_fixture ();
    navigation_activate_ctrl_f (f.window);
    assert (navigation_spin_until (() => navigation_presented_dialog () != null));
    var dialog = navigation_presented_dialog ();
    f.dialog = dialog;
    assert (navigation_entry_focused (dialog));

    navigation_list (dialog).grab_focus ();
    f.window.activate_action ("search", null);
    assert (navigation_spin_until (() => navigation_entry_focused (dialog)));
    navigation_list (dialog).grab_focus ();
    navigation_activate_ctrl_f (f.window);
    assert (navigation_spin_until (() => navigation_entry_focused (dialog)));
    assert (navigation_presented_dialog () == dialog);
    assert (navigation_dialog_count () == 1);
    uint generation = f.window.quick_play_generation;
    navigation_button (dialog, "Cancel").clicked ();
    assert (navigation_spin_until (() => navigation_presented_dialog () == null));
    assert (f.window.quick_play_generation == generation + 1);
    f.cleanup ();
}

private void test_explicit_close_cancels_quick_play_and_never_reopens_on_back () {
    for (int mode = 0; mode < 2; mode++) {
        var f = navigation_fixture ();
        var dialog = f.open_search ();
        dialog.set_query ("fox");
        navigation_list (dialog).row_activated (navigation_row (dialog, "anime", "42"));
        assert (navigation_spin_until (() => navigation_view (f.window).visible_page is Kitsune.ReleaseView));

        f.window.activate_action ("search", null);
        assert (navigation_spin_until (() => navigation_presented_dialog () == dialog));
        dialog.set_query ("fox");
        navigation_quick_play_button (dialog).clicked ();
        assert (navigation_spin_until (() => f.endpoints.full_release_pending () == 1));
        uint generation = f.window.quick_play_generation;
        if (mode == 0) {
            navigation_button (dialog, "Cancel").clicked ();
        } else {
            navigation_escape (dialog);
        }
        assert (navigation_spin_until (() => navigation_presented_dialog () == null));
        assert (f.window.quick_play_generation == generation + 1);
        assert (navigation_entry (dialog).get_text () == "");
        assert (navigation_list (dialog).get_first_child () == null);
        f.endpoints.release_full_release (42);
        navigation_spin_for (50);
        assert (navigation_page_types (f.window) == "main,ReleaseView");

        f.settings.set_string ("search-category-order", "[\"tags\",\"anime\"]");
        navigation_back_button (f.window).clicked ();
        assert (navigation_spin_until (() => navigation_view (f.window).visible_page.tag == "main"));
        navigation_spin_for (30);
        assert (navigation_presented_dialog () == null);

        f.window.activate_action ("search", null);
        assert (navigation_spin_until (() => navigation_presented_dialog () == dialog));
        assert (navigation_entry (dialog).get_text () == "");
        dialog.set_query ("fox");
        assert (navigation_sections (dialog) == "tags,anime");
        f.settings.set_string ("search-category-order", "[\"anime\",\"tags\"]");
        assert (navigation_spin_until (() => navigation_sections (dialog) == "anime,tags"));
        f.cleanup ();
    }
}

private void test_query_edit_invalidates_delayed_quick_play () {
    for (int mode = 0; mode < 2; mode++) {
        var f = navigation_fixture ();
        var dialog = f.open_search ();
        dialog.set_query ("fox");
        int invalidated = 0;
        dialog.request_invalidated.connect (() => { invalidated++; });
        navigation_quick_play_button (dialog).clicked ();
        assert (navigation_spin_until (() => f.endpoints.full_release_pending () == 1));
        uint generation = f.window.quick_play_generation;

        if (mode == 0) {
            dialog.set_query ("new");
        } else {
            navigation_entry (dialog).set_text ("new");
        }
        assert (navigation_spin_until (() => invalidated == 1));
        navigation_spin_for (30);
        assert (invalidated == 1);
        assert (f.window.quick_play_generation == generation + 1);
        assert (navigation_presented_dialog () == dialog);
        assert (navigation_view (f.window).visible_page.tag == "main");

        f.endpoints.release_full_release (42);
        navigation_spin_for (100);
        assert (navigation_page_types (f.window) == "main");
        assert (navigation_presented_dialog () == dialog);
        assert (f.library.release_cache.get (42) == null);
        f.cleanup ();
    }
}

private void test_api_continue_quick_play_builds_stack_and_gates_adult_once () {
    var f = navigation_fixture ();
    var dialog = f.open_search ();
    dialog.set_query ("fox");
    var nav = navigation_view (f.window);
    int closed_count = 0;
    bool release_closed_before_push = false;
    bool player_closed_before_push = false;
    dialog.closed.connect (() => { closed_count++; });
    nav.pushed.connect (() => {
        var stack = nav.navigation_stack;
        var page = stack.get_item (stack.get_n_items () - 1) as Adw.NavigationPage;
        if (page is Kitsune.ReleaseView) {
            release_closed_before_push = closed_count > 0 || dialog.closed_by_navigation || !dialog.get_mapped ();
        } else if (page is Kitsune.PlayerView) {
            player_closed_before_push = closed_count > 0 || dialog.closed_by_navigation || !dialog.get_mapped ();
        }
    });
    assert (navigation_label (dialog, "Episode 2") != null);
    uint generation = f.window.quick_play_generation;
    navigation_quick_play_button (dialog).clicked ();
    assert (f.window.quick_play_generation == generation + 1);
    assert (navigation_spin_until (() => f.endpoints.full_release_pending () == 1));
    assert (navigation_page_types (f.window) == "main");
    assert (navigation_presented_dialog () == dialog);

    f.endpoints.release_full_release (42, 200, NAVIGATION_ADULT_RELEASE_JSON);
    assert (navigation_spin_until (() => navigation_page_types (f.window) == "main" &&
        navigation_alert () != null));
    assert (!release_closed_before_push);
    assert (!player_closed_before_push);
    assert (navigation_spin_until (() => navigation_presented_dialog () == null));
    var alert = navigation_alert ();
    GLib.Signal.emit_by_name (alert, "response", "continue");
    alert.close ();
    assert (navigation_spin_until (() => navigation_page_types (f.window) == "main,ReleaseView,PlayerView"));
    assert (release_closed_before_push);
    assert (player_closed_before_push);
    assert (navigation_label (nav.visible_page, "Fox Anime — Episode 2") != null);
    assert (navigation_spin_until (() => navigation_alert () == null));
    assert (f.library.release_cache.get (42) != null);

    navigation_back_button (f.window).clicked ();
    assert (navigation_spin_until (() => navigation_view (f.window).visible_page is Kitsune.ReleaseView));
    var retained_release = navigation_view (f.window).visible_page as Kitsune.ReleaseView;
    assert (retained_release != null && retained_release.release.id == 42);
    assert (navigation_spin_until (() => navigation_presented_dialog () == null));
    navigation_back_button (f.window).clicked ();
    assert (navigation_spin_until (() => navigation_view (f.window).visible_page.tag == "main" &&
        navigation_presented_dialog () == dialog));
    assert (navigation_entry (dialog).get_text () == "fox");
    assert (navigation_row (dialog, "anime", "42") != null);
    assert (navigation_dialog_count () == 1);
    f.cleanup ();
}

private void test_cached_new_episode_uses_exact_ordinal_without_api () {
    var f = navigation_fixture (true, false);
    try {
        f.library.positions.mark_completed (42, 1.0, "ep1");
        f.cache_full_release ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    var dialog = f.open_search ();
    dialog.set_query ("fox");
    assert (navigation_label (dialog, "New episode 2") != null);
    uint generation = f.window.quick_play_generation;
    navigation_quick_play_button (dialog).clicked ();
    assert (navigation_spin_until (() => navigation_page_types (f.window) == "main,ReleaseView,PlayerView"));
    assert (f.window.quick_play_generation == generation + 2);
    assert (navigation_label (navigation_view (f.window).visible_page, "Fox Anime — Episode 2") != null);
    assert (f.endpoints.full_release_requests == 0);

    navigation_back_button (f.window).clicked ();
    assert (navigation_spin_until (() => navigation_view (f.window).visible_page is Kitsune.ReleaseView));
    navigation_back_button (f.window).clicked ();
    assert (navigation_spin_until (() => navigation_presented_dialog () == dialog));
    f.cleanup ();
}

private void test_failure_stays_retryable_and_null_data_has_no_quick_play () {
    var f = navigation_fixture ();
    var dialog = f.open_search ();
    dialog.set_query ("fox");
    navigation_quick_play_button (dialog).clicked ();
    assert (navigation_spin_until (() => f.endpoints.full_release_pending () == 1));
    f.endpoints.release_full_release (42, 500);
    assert (navigation_spin_until (() => {
        var label = navigation_label (dialog, "Unable to start playback. Try again.");
        var banner = label == null ? null : navigation_banner_ancestor (label);
        return banner != null && banner.revealed;
    }));
    assert (navigation_page_types (f.window) == "main");
    assert (navigation_presented_dialog () == dialog);

    navigation_quick_play_button (dialog).clicked ();
    assert (navigation_spin_until (() => f.endpoints.full_release_requests == 2 &&
        f.endpoints.full_release_pending () == 1));
    f.endpoints.release_full_release (42);
    assert (navigation_spin_until (() => navigation_page_types (f.window) == "main,ReleaseView,PlayerView"));

    var no_library = navigation_fixture (false);
    var api_dialog = no_library.open_search ();
    api_dialog.set_query ("fox");
    assert (navigation_row (api_dialog, "anime", "42") == null);
    assert (navigation_quick_play_count (api_dialog) == 0);
    assert (navigation_spin_until (() => navigation_row (api_dialog, "anime", "1") != null));
    assert (navigation_quick_play_count (api_dialog) == 0);
    no_library.cleanup ();

    var null_tags = navigation_fixture ();
    var tags_path = null_tags.library.paths.data_dir.get_child ("tags.json");
    assert (GLib.FileUtils.remove (tags_path.get_path ()) == 0);
    assert (GLib.DirUtils.create_with_parents (tags_path.get_path (), 0700) == 0);
    assert (null_tags.library.tags_snapshot () == null);
    var local_dialog = null_tags.open_search ();
    local_dialog.set_query ("fox");
    assert (navigation_presented_dialog () == local_dialog);
    assert (navigation_row (local_dialog, "anime", "42") != null);
    assert (navigation_row (local_dialog, "genre", "7") != null);
    assert (navigation_row (local_dialog, "franchise", "fox-franchise") != null);
    assert (navigation_row (local_dialog, "tag", "fox-tag") == null);
    assert (navigation_quick_play_count (local_dialog) == 0);
    null_tags.cleanup ();
    f.cleanup ();
}

public int main (string[] args) {
    GLib.Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    string? display = GLib.Environment.get_variable ("DISPLAY");
    GLib.Environment.set_variable ("GSETTINGS_BACKEND", "memory", true);
    GLib.Environment.set_variable ("GTK_A11Y", "none", true);
    var dbus = new GLib.TestDBus (GLib.TestDBusFlags.NONE);
    dbus.up ();
    if (display != null) {
        GLib.Environment.set_variable ("DISPLAY", display, true);
    }
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    GLib.Test.add_func ("/search-navigation/result-routes-preserved-reopen",
        test_all_result_routes_close_before_transition_and_reopen);
    GLib.Test.add_func ("/search-navigation/single-focused-dialog",
        test_repeated_shortcut_and_action_reuse_one_focused_dialog);
    GLib.Test.add_func ("/search-navigation/explicit-close-cancels-no-back-reopen",
        test_explicit_close_cancels_quick_play_and_never_reopens_on_back);
    GLib.Test.add_func ("/search-navigation/query-edit-invalidates-delayed-quick-play",
        test_query_edit_invalidates_delayed_quick_play);
    GLib.Test.add_func ("/search-navigation/api-continue-stack-single-adult-gate",
        test_api_continue_quick_play_builds_stack_and_gates_adult_once);
    GLib.Test.add_func ("/search-navigation/cache-new-episode-no-api",
        test_cached_new_episode_uses_exact_ordinal_without_api);
    GLib.Test.add_func ("/search-navigation/failure-retry-null-guards",
        test_failure_stays_retryable_and_null_data_has_no_quick_play);
    int result = GLib.Test.run ();
    dbus.down ();
    return result;
}
