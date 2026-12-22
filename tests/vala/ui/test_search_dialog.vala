// SPDX-License-Identifier: GPL-3.0-or-later

[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend search_dialog_memory_settings_backend ();

private class HeldSearch : Object {
    public string query { get; construct; }
    public Soup.ServerMessage message { get; construct; }

    public HeldSearch (string query, Soup.ServerMessage message) {
        Object (query: query, message: message);
    }
}

private class SearchDialogServer : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int search_count = 0;
    internal string[] queries = {};
    internal bool hold_searches = true;
    internal uint status = 200;
    internal string body = "[]";
    internal int disconnected_count = 0;
    internal int genres_count = 0;
    internal int franchises_count = 0;
    internal string genres_body = "[]";
    internal string franchises_body = "[]";
    internal int release_count = 0;
    internal string[] release_ids = {};
    internal GLib.HashTable<string, string> release_bodies = new GLib.HashTable<string, string> (str_hash, str_equal);
    internal bool hold_releases = true;
    internal uint release_status = 200;

    private GLib.GenericArray<HeldSearch> held = new GLib.GenericArray<HeldSearch> ();
    private GLib.GenericArray<HeldSearch> held_releases = new GLib.GenericArray<HeldSearch> ();

    internal SearchDialogServer () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Search-Dialog-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~SearchDialogServer () {
        while (held.length > 0) {
            release_at (0, 200, "[]");
        }
        while (held_releases.length > 0) {
            release_held_at (0, 200, "{}");
        }
        server.disconnect ();
    }

    internal int pending_count () {
        return held.length;
    }

    internal bool release_disconnected (string id) {
        for (uint i = 0; i < held_releases.length; i++) {
            var pending = held_releases.get (i);
            if (pending.query == id) {
                var socket = pending.message.get_socket ();
                if (socket == null || socket.is_closed ()) {
                    return true;
                }
                var cond = socket.condition_check (IOCondition.IN | IOCondition.HUP | IOCondition.ERR);
                return cond != 0 && socket.get_available_bytes () == 0;
            }
        }
        return false;
    }

    internal int pending_release_count () {
        return held_releases.length;
    }

    internal void release_response (string query, string response = "[]", uint response_status = 200) {
        for (uint index = 0; index < held.length; index++) {
            if (held.get (index).query == query) {
                release_at (index, response_status, response);
                return;
            }
        }
        GLib.Test.fail_printf ("No held search for %s", query);
    }

    internal void release_release_response (string id, string response = "{}", uint response_status = 200) {
        for (uint index = 0; index < held_releases.length; index++) {
            if (held_releases.get (index).query == id) {
                release_held_at (index, response_status, response);
                return;
            }
        }
        GLib.Test.fail_printf ("No held release for %s", id);
    }

    private void release_at (uint index, uint response_status, string response) {
        var pending = held.get (index);
        held.remove_index (index);
        pending.message.set_status (response_status, null);
        pending.message.set_response ("application/json", Soup.MemoryUse.COPY, response.data);
        pending.message.unpause ();
    }

    private void release_held_at (uint index, uint response_status, string response) {
        var pending = held_releases.get (index);
        held_releases.remove_index (index);
        pending.message.set_status (response_status, null);
        pending.message.set_response ("application/json", Soup.MemoryUse.COPY, response.data);
        pending.message.unpause ();
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
                                 string path, GLib.HashTable? query) {
        server.request_aborted.connect ((aborted) => {
            if (aborted == message) {
                disconnected_count++;
            }
        });
        if (path == "/app/search/releases") {
            search_count++;
            string raw_query = message.get_uri ().get_query () ?? "";
            string value = raw_query.has_prefix ("query=") ? raw_query.substring (6) : "";
            string decoded = GLib.Uri.unescape_string (value) ?? value;
            queries += decoded;
            if (hold_searches) {
                held.add (new HeldSearch (decoded, message));
                message.pause ();
                return;
            }
            message.set_status (status, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
            return;
        }
        if (path == "/anime/genres") {
            genres_count++;
            if (hold_searches) {
                held.add (new HeldSearch ("genres", message));
                message.pause ();
                return;
            }
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, genres_body.data);
            return;
        }
        if (path == "/anime/franchises") {
            franchises_count++;
            if (hold_searches) {
                held.add (new HeldSearch ("franchises", message));
                message.pause ();
                return;
            }
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, franchises_body.data);
            return;
        }
        if (path.has_prefix ("/anime/releases/")) {
            string id = path.substring ("/anime/releases/".length);
            release_count++;
            release_ids += id;
            if (hold_releases) {
                held_releases.add (new HeldSearch (id, message));
                message.pause ();
                return;
            }
            string? response = release_bodies.get (id);
            message.set_status (release_status, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                (response ?? "{}").data);
            return;
        }
        message.set_status (404, null);
    }
}

private class SearchDialogFixture : Object {
    internal string directory;
    internal SearchDialogServer server;
    internal Kitsune.ApiClient client;
    internal Kitsune.ImageLoader images;
    internal Kitsune.Library? library;
    internal GLib.Settings settings;
    internal Kitsune.SearchDialog dialog;
    internal Gtk.Window host;

    internal SearchDialogFixture (bool with_library = true, bool populate = true,
                                  bool embedded = false) throws GLib.Error {
        directory = GLib.DirUtils.make_tmp ("kitsune-search-dialog-XXXXXX");
        server = new SearchDialogServer ();
        client = new Kitsune.ApiClient (new Kitsune.ApiTransport (server.base_url));
        images = new Kitsune.ImageLoader (GLib.File.new_for_path (directory).get_child ("images"));
        settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
            search_dialog_memory_settings_backend ());
        if (with_library) {
            library = new Kitsune.Library (Kitsune.StoragePaths.for_profile (
                directory, directory, "search-dialog-test"));
            if (populate) {
                populate_library (library);
            }
        }
        dialog = new Kitsune.SearchDialog (client, images, library, settings);
        host = embedded ? new Adw.Window () : new Gtk.Window ();
        host.present ();
        dialog.prepare_for_present ();
        dialog.present (host);
        assert (search_dialog_spin_until (() => dialog.get_mapped ()));
    }

    ~SearchDialogFixture () {
        if (dialog != null && dialog.get_mapped ()) {
            dialog.close_for_navigation ();
        }
        if (host != null) {
            host.destroy ();
        }
        search_dialog_remove_tree (GLib.File.new_for_path (directory));
    }

    private static void populate_library (Kitsune.Library library) throws GLib.Error {
        string raw = """
        {"id":42,"alias":"fox","name":{"main":"Fox Anime","english":"Fox English"},
         "description":"fox description",
         "type":{"value":"TV"},"year":2024,"age_rating":{"value":"PG","is_adult":false},
         "episodes_total":2,"is_ongoing":true,
         "genres":[{"id":7,"name":"Fox Genre"}],
         "episodes":[{"id":"ep1","ordinal":1.0,"duration":1000,"sort_order":1},
                     {"id":"ep2","ordinal":2.0,"duration":1000,"sort_order":2}]}
        """;
        var parser = new Json.Parser ();
        parser.load_from_data (raw);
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
        var snapshot = new Kitsune.TagsSnapshot ({ tag });
        library.tags_store.save (snapshot);
    }
}

private delegate bool SearchDialogCondition ();

private bool search_dialog_spin_until (owned SearchDialogCondition condition, int timeout_ms = 5000) {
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

private void search_dialog_spin_for (int milliseconds) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (timer.elapsed () * 1000 < milliseconds) {
        while (GLib.MainContext.default ().iteration (false)) {}
        GLib.Thread.usleep (2000);
    }
}

private Gtk.Widget? search_dialog_find (Gtk.Widget root, GLib.Type type) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type) {
            return child;
        }
        var found = search_dialog_find (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.SearchEntry search_dialog_entry (Kitsune.SearchDialog dialog) {
    return search_dialog_find (dialog, typeof (Gtk.SearchEntry)) as Gtk.SearchEntry;
}

private bool search_dialog_entry_focused (Kitsune.SearchDialog dialog) {
    var entry = search_dialog_entry (dialog);
    var focus = dialog.get_focus ();
    return focus == entry || (focus != null && focus.is_ancestor (entry));
}

private Gtk.Stack search_dialog_stack (Kitsune.SearchDialog dialog) {
    return search_dialog_find (dialog, typeof (Gtk.Stack)) as Gtk.Stack;
}

private Gtk.ListBox search_dialog_list (Kitsune.SearchDialog dialog) {
    return search_dialog_find (dialog, typeof (Gtk.ListBox)) as Gtk.ListBox;
}

private Gtk.Button? search_dialog_button (Gtk.Widget root, string label) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.get_label () == label) {
            return button;
        }
        var found = search_dialog_button (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Adw.Banner? search_dialog_banner (Gtk.Widget widget) {
    for (Gtk.Widget? current = widget; current != null; current = current.get_parent ()) {
        var banner = current as Adw.Banner;
        if (banner != null) {
            return banner;
        }
    }
    return null;
}

private Gtk.Label? search_dialog_label_containing (Gtk.Widget root, string text) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var label = child as Gtk.Label;
        if (label != null && label.get_label ().contains (text)) {
            return label;
        }
        var found = search_dialog_label_containing (child, text);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.ListBoxRow? search_dialog_row (Kitsune.SearchDialog dialog, string category,
                                           string? id = null) {
    var list = search_dialog_list (dialog);
    for (var row = list.get_first_child () as Gtk.ListBoxRow; row != null;
         row = row.get_next_sibling () as Gtk.ListBoxRow) {
        if (row.get_data<string> ("kitsune-search-category") != category) {
            continue;
        }
        if (id == null || row.get_data<string> ("kitsune-search-id") == id) {
            return row;
        }
    }
    return null;
}

private string search_dialog_section_order (Kitsune.SearchDialog dialog) {
    string[] result = {};
    var list = search_dialog_list (dialog);
    for (var row = list.get_first_child () as Gtk.ListBoxRow; row != null;
         row = row.get_next_sibling () as Gtk.ListBoxRow) {
        if (row.get_data<bool> ("kitsune-search-header")) {
            result += row.get_data<string> ("kitsune-search-category");
        }
    }
    return string.joinv (",", result);
}

private string search_dialog_tab_order (Kitsune.SearchDialog dialog, bool visible_only = false) {
    string[] result = {};
    var stack = new GLib.Queue<Gtk.Widget> ();
    stack.push_tail (dialog);
    while (!stack.is_empty ()) {
        var widget = stack.pop_head ();
        var toggle = widget as Gtk.ToggleButton;
        if (toggle != null && toggle.has_css_class ("search-tab") &&
            (!visible_only || toggle.get_visible ())) {
            result += toggle.get_data<string> ("kitsune-search-category");
        }
        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            stack.push_tail (child);
        }
    }
    return string.joinv (",", result);
}

private int search_dialog_quick_play_button_count (Kitsune.SearchDialog dialog) {
    int count = 0;
    var stack = new GLib.Queue<Gtk.Widget> ();
    stack.push_tail (dialog.get_child ());
    while (!stack.is_empty ()) {
        var widget = stack.pop_head ();
        if (widget.has_css_class ("search-episode-btn")) {
            count++;
        }
        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            stack.push_tail (child);
        }
    }
    return count;
}

private Gtk.EventControllerKey search_dialog_keys (Kitsune.SearchDialog dialog) {
    var controllers = dialog.observe_controllers ();
    for (uint index = 0; index < controllers.get_n_items (); index++) {
        var controller = controllers.get_item (index) as Gtk.EventControllerKey;
        if (controller != null) {
            return controller;
        }
    }
    assert_not_reached ();
}

private bool search_dialog_key (Kitsune.SearchDialog dialog, uint keyval,
                                Gdk.ModifierType state = (Gdk.ModifierType) 0) {
    bool handled = false;
    GLib.Signal.emit_by_name (search_dialog_keys (dialog), "key-pressed", keyval, 0,
        state, out handled);
    return handled;
}

private SearchDialogFixture search_dialog_fixture (bool with_library = true, bool populate = true,
                                                  bool embedded = false) {
    try {
        return new SearchDialogFixture (with_library, populate, embedded);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private void search_dialog_remove_tree (GLib.File file) {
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
                search_dialog_remove_tree (child);
            } else {
                child.delete ();
            }
        }
        file.delete ();
    } catch (GLib.Error error) {
        GLib.warning ("Search dialog test cleanup failed: %s", error.message);
    }
}

private const string SEARCH_API_OLD = """
[{"id":99,"alias":"old","name":{"main":"Old Only"},"type":{"value":"TV"},
  "year":2020,"age_rating":{"value":"PG","is_adult":false},"genres":[]}]
""";

private const string SEARCH_API_NEW = """
[{"id":43,"alias":"new","name":{"main":"New Fox"},"type":{"value":"TV"},
  "year":2025,"age_rating":{"value":"PG","is_adult":false},"genres":[]}]
""";

private const string SEARCH_API_FOX_42 = """
[{"id":42,"alias":"fox","name":{"main":"Fox Anime","english":"Fox English"},
 "description":"fox description","type":{"value":"TV"},"year":2024,
 "age_rating":{"value":"PG","is_adult":false},"episodes_total":2,
 "is_ongoing":true,"genres":[{"id":7,"name":"Fox Genre"}],
 "episodes":[{"id":"ep1","ordinal":1.0,"duration":1000,"sort_order":1},
             {"id":"ep2","ordinal":2.0,"duration":1000,"sort_order":2}]}
]
""";

private const string SEARCH_API_FOX_42_44 = """
[{"id":42,"alias":"fox","name":{"main":"Fox Anime","english":"Fox English"},
 "description":"fox description","type":{"value":"TV"},"year":2024,
 "age_rating":{"value":"PG","is_adult":false},"episodes_total":2,
 "is_ongoing":true,"genres":[{"id":7,"name":"Fox Genre"}],
 "episodes":[{"id":"ep1","ordinal":1.0,"duration":1000,"sort_order":1},
             {"id":"ep2","ordinal":2.0,"duration":1000,"sort_order":2}]},
 {"id":44,"alias":"fox2","name":{"main":"Fox Two"},"type":{"value":"TV"},
  "year":2024,"age_rating":{"value":"PG","is_adult":false},"episodes_total":1,
  "is_ongoing":true,"genres":[],
  "episodes":[{"id":"f2e1","ordinal":1.0,"duration":1000,"sort_order":1}]}
]
""";

private const string GENRES_API = """
[{"id":7,"name":"Fox Genre","total_releases":3}]
""";

private const string FRANCHISES_API = """
[{"id":"fox-franchise","name":"Fox Franchise","first_year":2020,
  "last_year":2024,"total_releases":2}]
""";

private const string RELEASE_43_RAW = """
{"id":43,"alias":"new","name":{"main":"New Fox"},"type":{"value":"TV"},
 "year":2025,"age_rating":{"value":"PG","is_adult":false},
 "episodes_total":1,"is_ongoing":false,
 "genres":[{"id":9,"name":"Drama"}],
 "episodes":[{"id":"e1","ordinal":1.0,"duration":1000,"sort_order":1}]}
""";

private const string RELEASE_42_RAW = """
{"id":42,"alias":"fox","name":{"main":"Fox Anime","english":"Fox English"},
 "description":"fox description","type":{"value":"TV"},"year":2024,
 "age_rating":{"value":"PG","is_adult":false},"episodes_total":2,
 "is_ongoing":true,"genres":[{"id":7,"name":"Fox Genre"}],
 "episodes":[{"id":"ep1","ordinal":1.0,"duration":1000,"sort_order":1},
             {"id":"ep2","ordinal":2.0,"duration":1000,"sort_order":2}]}
""";

private const string RELEASE_44_RAW = """
{"id":44,"alias":"fox2","name":{"main":"Fox Two"},"type":{"value":"TV"},
 "year":2024,"age_rating":{"value":"PG","is_adult":false},"episodes_total":1,
 "is_ongoing":true,"genres":[],
 "episodes":[{"id":"f2e1","ordinal":1.0,"duration":1000,"sort_order":1}]}
""";

private void test_oracle_structure_and_css () {
    var f = search_dialog_fixture ();
    assert (search_dialog_entry (f.dialog) != null);
    assert (search_dialog_button (f.dialog, "Cancel") != null);
    assert (search_dialog_stack (f.dialog).get_visible_child_name () == "empty");
    var hint = search_dialog_label_containing (f.dialog, "Search anime, genres, franchises and tags");
    assert (hint != null && hint.has_css_class ("dim-label") && hint.opacity == 1.0);
    assert (search_dialog_list (f.dialog).has_css_class ("search-dialog-list"));
    assert (search_dialog_quick_play_button_count (f.dialog) == 0);
    assert (f.server.search_count == 0);

    f.dialog.set_query ("fox");
    var row = search_dialog_row (f.dialog, "anime", "42");
    assert (row != null);
    assert (row.get_child ().has_css_class ("search-result"));
    assert (search_dialog_find (row, typeof (Adw.Clamp)) != null);
    assert (search_dialog_label_containing (row, "Fox Anime") != null);
    assert (search_dialog_label_containing (row, "TV") != null);
    assert (search_dialog_label_containing (row, "Fox Genre") != null);
    assert (search_dialog_quick_play_button_count (f.dialog) == 0);
}

private void test_broad_search () {
    var f = search_dialog_fixture ();
    var items = new Kitsune.Franchise[2000];
    for (int i = 0; i < items.length; i++) {
        items[i] = new Kitsune.Franchise () {
            id = i.to_string (), name = "Z series %d".printf (i),
            first_year = 2010, last_year = 2022, total_releases = 8
        };
    }
    try {
        f.library.search_index.update_franchises (items);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
    int64 start = get_monotonic_time ();
    f.dialog.set_query ("z");
    GLib.Test.message ("Query returned in %.2f ms", (get_monotonic_time () - start) / 1000.0);
    assert (search_dialog_row (f.dialog, "franchise", "0") != null);
    assert (search_dialog_row (f.dialog, "franchise", "1999") == null);
    var list = search_dialog_list (f.dialog);
    var scrolled = (Gtk.ScrolledWindow) list.get_ancestor (typeof (Gtk.ScrolledWindow));
    var adjustment = scrolled.get_vadjustment ();
    assert (search_dialog_spin_until (() => adjustment.upper > adjustment.page_size && adjustment.page_size > 0));
    assert (search_dialog_spin_until (() => {
        adjustment.value = adjustment.upper - adjustment.page_size;
        return search_dialog_row (f.dialog, "franchise", "32") != null;
    }));
    adjustment.value = adjustment.upper - adjustment.page_size;
    f.dialog.set_query ("f");
    search_dialog_spin_for (80);
    assert (search_dialog_row (f.dialog, "anime", "42") != null);
    assert (search_dialog_row (f.dialog, "franchise", "0") == null);
}

private void test_debounce_local_one_character_and_signals () {
    var f = search_dialog_fixture ();
    int query_count = 0;
    int invalidated_count = 0;
    string last_query = "";
    f.dialog.query_changed.connect ((query) => { query_count++; last_query = query; });
    f.dialog.request_invalidated.connect (() => { invalidated_count++; });

    f.dialog.set_query (" f ");
    assert (query_count == 1 && invalidated_count == 1 && last_query == "f");
    assert (search_dialog_row (f.dialog, "anime", "42") != null);
    assert (search_dialog_stack (f.dialog).get_visible_child_name () == "results");
    f.dialog.set_query ("ф");
    assert (query_count == 2 && invalidated_count == 2);
    assert (search_dialog_row (f.dialog, "anime", "42") == null);
    search_dialog_spin_for (350);
    assert (f.server.search_count == 0);

    f.dialog.set_query (" fox ");
    assert (query_count == 3 && invalidated_count == 3 && last_query == "fox");
    assert (search_dialog_row (f.dialog, "anime", "42") != null);
    assert (search_dialog_stack (f.dialog).get_visible_child_name () == "results");
    search_dialog_spin_for (250);
    assert (f.server.search_count == 0);
    search_dialog_spin_for (100);
    assert (f.server.search_count == 1);
    assert (f.server.queries[0] == "fox");
    search_dialog_spin_for (350);
    assert (f.server.search_count == 1);
}

private void test_real_entry_edit_emits_once_without_set_text_reentry () {
    var f = search_dialog_fixture ();
    int query_count = 0;
    int invalidated_count = 0;
    f.dialog.query_changed.connect ((query) => { query_count++; assert (query == "fox"); });
    f.dialog.request_invalidated.connect (() => { invalidated_count++; });
    search_dialog_entry (f.dialog).set_text (" fox ");
    assert (search_dialog_spin_until (() => query_count == 1 && invalidated_count == 1));
    search_dialog_spin_for (100);
    assert (query_count == 1 && invalidated_count == 1);
    f.dialog.set_query ("fox");
    assert (query_count == 2 && invalidated_count == 2);
}

private void test_replacement_cancels_and_stale_response_is_inert () {
    var f = search_dialog_fixture ();
    f.dialog.set_query ("fo");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 2));
    f.server.release_response ("fox", SEARCH_API_NEW);
    assert (search_dialog_spin_until (() => search_dialog_row (f.dialog, "anime", "43") != null));
    f.server.release_response ("fo", SEARCH_API_OLD);
    search_dialog_spin_for (100);
    assert (search_dialog_row (f.dialog, "anime", "99") == null);
    assert (search_dialog_row (f.dialog, "anime", "43") != null);
}

private void test_api_error_retains_local_rows_and_retry () {
    var f = search_dialog_fixture ();
    f.server.hold_searches = false;
    f.server.status = 500;
    f.server.body = "{}";
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    assert (search_dialog_spin_until (() => search_dialog_button (f.dialog, "Retry") != null &&
        search_dialog_banner (search_dialog_button (f.dialog, "Retry")).revealed));
    assert (search_dialog_row (f.dialog, "anime", "42") != null);
    assert (search_dialog_stack (f.dialog).get_visible_child_name () == "results");

    f.server.status = 200;
    f.server.body = SEARCH_API_NEW;
    var retry_button = search_dialog_button (f.dialog, "Retry");
    retry_button.clicked ();
    assert (search_dialog_spin_until (() => f.server.search_count == 2));
    assert (search_dialog_spin_until (() => search_dialog_row (f.dialog, "anime", "43") != null));
    var retry = search_dialog_button (f.dialog, "Retry");
    assert (retry == null || !search_dialog_banner (retry).revealed);
    assert (search_dialog_row (f.dialog, "anime", "42") != null);
}

private void test_null_library_api_and_error_retry () {
    var f = search_dialog_fixture (false);
    f.server.hold_searches = false;
    f.server.status = 500;
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    assert (search_dialog_spin_until (() => search_dialog_button (f.dialog, "Retry") != null &&
        search_dialog_banner (search_dialog_button (f.dialog, "Retry")).revealed));
    assert (search_dialog_stack (f.dialog).get_visible_child_name () == "no-results");
    assert (search_dialog_quick_play_button_count (f.dialog) == 0);

    f.server.status = 200;
    f.server.body = SEARCH_API_NEW;
    var retry_button = search_dialog_button (f.dialog, "Retry");
    retry_button.clicked ();
    assert (search_dialog_spin_until (() => search_dialog_row (f.dialog, "anime", "43") != null));
    assert (search_dialog_quick_play_button_count (f.dialog) == 0);
}

private void test_null_tags_do_not_block_index_or_api () {
    var f = search_dialog_fixture ();
    f.library.paths.data_dir.get_child ("tags.json").replace_contents ("broken".data,
        null, false, GLib.FileCreateFlags.REPLACE_DESTINATION, null);
    f.server.hold_searches = false;
    f.server.body = SEARCH_API_NEW;
    f.dialog.set_query ("fox");
    assert (search_dialog_row (f.dialog, "anime", "42") != null);
    assert (search_dialog_row (f.dialog, "genre", "7") != null);
    assert (search_dialog_row (f.dialog, "tag", "fox-tag") == null);
    assert (search_dialog_quick_play_button_count (f.dialog) == 0);
    assert (search_dialog_spin_until (() => search_dialog_row (f.dialog, "anime", "43") != null));
}

private void test_category_order_visibility_and_live_rebuild () {
    var f = search_dialog_fixture ();
    f.dialog.set_query ("fox");
    assert (search_dialog_section_order (f.dialog) == "anime,genres,franchises,tags");
    f.dialog.prepare_for_present ();
    f.dialog.prepare_for_present ();
    assert (search_dialog_tab_order (f.dialog) == "anime,genres,franchises,tags");

    f.settings.set_string ("search-category-order", "[\"tags\",\"anime\"]");
    assert (search_dialog_spin_until (() => search_dialog_section_order (f.dialog) == "tags,anime"));
    assert (search_dialog_tab_order (f.dialog) == "tags,anime");
    assert (search_dialog_row (f.dialog, "genre", "7") == null);
    f.settings.set_string ("search-category-order", "[\"genres\",\"tags\"]");
    assert (search_dialog_spin_until (() => search_dialog_section_order (f.dialog) == "genres,tags"));
    assert (search_dialog_tab_order (f.dialog) == "genres,tags");
}

private void assert_navigation_close (Kitsune.SearchDialog dialog, Gtk.ListBoxRow row,
                                      string category) {
    int closed_count = 0;
    bool closed_before_signal = false;
    dialog.closed.connect (() => { closed_count++; });
    switch (category) {
        case "anime":
            dialog.release_activated.connect ((meta) => {
                assert (meta.id == 42);
                closed_before_signal = closed_count > 0 || !dialog.get_mapped ();
            });
            break;
        case "genre":
            dialog.genre_activated.connect ((genre) => {
                assert (genre.id == 7);
                closed_before_signal = closed_count > 0 || !dialog.get_mapped ();
            });
            break;
        case "franchise":
            dialog.franchise_activated.connect ((franchise) => {
                assert (franchise.id == "fox-franchise");
                closed_before_signal = closed_count > 0 || !dialog.get_mapped ();
            });
            break;
        case "tag":
            dialog.tag_activated.connect ((tag) => {
                assert (tag.id == "fox-tag");
                closed_before_signal = closed_count > 0 || !dialog.get_mapped ();
            });
            break;
    }
    search_dialog_list (dialog).row_activated (row);
    assert (closed_before_signal);
    assert (dialog.closed_by_navigation);
    assert (dialog.consume_navigation_close ());
    assert (!dialog.consume_navigation_close ());
    assert (search_dialog_entry (dialog).get_text () == "fox");
    assert (search_dialog_row (dialog, "anime", "42") != null);
}

private void test_all_four_navigation_rows_preserve_query_and_results () {
    string[] categories = { "anime", "genre", "franchise", "tag" };
    string[] ids = { "42", "7", "fox-franchise", "fox-tag" };
    for (int index = 0; index < categories.length; index++) {
        var f = search_dialog_fixture ();
        f.dialog.set_query ("fox");
        var row = search_dialog_row (f.dialog, categories[index], ids[index]);
        assert (row != null);
        assert_navigation_close (f.dialog, row, categories[index]);
        assert (search_dialog_spin_until (() => !f.dialog.get_mapped ()));
        search_dialog_spin_for (350);
        assert (f.server.search_count == 0);
    }
}

private void test_navigation_reopen_reorders_once_and_resubscribes () {
    var f = search_dialog_fixture ();
    f.dialog.set_query ("fox");
    search_dialog_list (f.dialog).row_activated (search_dialog_row (f.dialog, "tag", "fox-tag"));
    assert (search_dialog_spin_until (() => !f.dialog.get_mapped ()));
    f.settings.set_string ("search-category-order", "[\"tags\",\"anime\"]");
    assert (search_dialog_section_order (f.dialog) == "anime,genres,franchises,tags");
    f.dialog.prepare_for_present ();
    assert (search_dialog_section_order (f.dialog) == "tags,anime");
    f.dialog.prepare_for_present ();
    assert (search_dialog_tab_order (f.dialog) == "tags,anime");
    f.settings.set_string ("search-category-order", "[\"anime\",\"tags\"]");
    assert (search_dialog_spin_until (() => search_dialog_section_order (f.dialog) == "anime,tags"));
    assert (search_dialog_tab_order (f.dialog) == "anime,tags");
}

private void test_cancel_clears_cancels_and_reopen_is_empty () {
    var f = search_dialog_fixture ();
    f.dialog.set_query ("fo");
    search_dialog_button (f.dialog, "Cancel").clicked ();
    assert (!f.dialog.closed_by_navigation);
    assert (!f.dialog.consume_navigation_close ());
    assert (search_dialog_entry (f.dialog).get_text () == "");
    assert (search_dialog_list (f.dialog).get_first_child () == null);
    assert (search_dialog_stack (f.dialog).get_visible_child_name () == "empty");
    search_dialog_spin_for (350);
    assert (f.server.search_count == 0);
    f.settings.set_string ("search-category-order", "[\"tags\"]");
    f.dialog.prepare_for_present ();
    assert (search_dialog_entry (f.dialog).get_text () == "");
    f.dialog.set_query ("fox");
    assert (search_dialog_section_order (f.dialog) == "tags");
    f.settings.set_string ("search-category-order", "[\"anime\",\"tags\"]");
    assert (search_dialog_spin_until (() => search_dialog_section_order (f.dialog) == "anime,tags"));
}

private void test_escape_clears_and_late_response_is_inert () {
    var f = search_dialog_fixture ();
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    assert (search_dialog_key (f.dialog, Gdk.Key.Escape));
    assert (!f.dialog.closed_by_navigation);
    assert (search_dialog_entry (f.dialog).get_text () == "");
    assert (search_dialog_list (f.dialog).get_first_child () == null);
    f.server.release_response ("fox", SEARCH_API_NEW);
    search_dialog_spin_for (100);
    assert (search_dialog_row (f.dialog, "anime", "43") == null);
    assert (search_dialog_stack (f.dialog).get_visible_child_name () == "empty");
}

private void test_navigation_close_cancels_held_http_and_late_response () {
    var f = search_dialog_fixture ();
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    f.dialog.close_for_navigation ();
    assert (f.dialog.consume_navigation_close ());
    assert (search_dialog_entry (f.dialog).get_text () == "fox");
    f.server.release_response ("fox", SEARCH_API_NEW);
    search_dialog_spin_for (100);
    assert (search_dialog_row (f.dialog, "anime", "43") == null);
    assert (search_dialog_row (f.dialog, "anime", "42") != null);
}

private void test_arrows_switch_visible_tabs_and_printable_focuses_entry () {
    var f = search_dialog_fixture ();
    f.settings.set_string ("search-category-order", "[\"tags\",\"anime\"]");
    f.dialog.set_query ("fox");
    var list = search_dialog_list (f.dialog);
    list.grab_focus ();
    assert (search_dialog_key (f.dialog, Gdk.Key.Right));
    var toggles = new GLib.GenericArray<Gtk.ToggleButton> ();
    var queue = new GLib.Queue<Gtk.Widget> ();
    queue.push_tail (f.dialog);
    while (!queue.is_empty ()) {
        var widget = queue.pop_head ();
        var toggle = widget as Gtk.ToggleButton;
        if (toggle != null && toggle.has_css_class ("search-tab") && toggle.get_visible ()) {
            toggles.add (toggle);
        }
        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            queue.push_tail (child);
        }
    }
    assert (toggles.length == 2);
    assert (toggles.get (1).get_active ());
    assert (search_dialog_key (f.dialog, Gdk.Key.Left));
    assert (toggles.get (0).get_active ());
    list.grab_focus ();
    assert (!search_dialog_key (f.dialog, Gdk.Key.x));
    assert (search_dialog_entry_focused (f.dialog));
    f.dialog.focus_search_entry ();
    assert (search_dialog_entry_focused (f.dialog));
    list.grab_focus ();
    assert (search_dialog_key (f.dialog, Gdk.Key.BackSpace));
    assert (search_dialog_entry (f.dialog).get_text () == "fo");
    assert (search_dialog_entry_focused (f.dialog));
    f.dialog.set_query ("ф");
    list.grab_focus ();
    assert (search_dialog_key (f.dialog, Gdk.Key.BackSpace));
    assert (search_dialog_entry (f.dialog).get_text () == "");
    assert (search_dialog_entry_focused (f.dialog));
}

private void test_quick_play_decision_navigation_and_error () {
    var f = search_dialog_fixture ();
    f.library.positions.save_position (42, 1.0, 120.0, "ep1");
    f.dialog.set_query ("fox");
    assert (search_dialog_quick_play_button_count (f.dialog) == 1);
    int quick_count = 0;
    f.dialog.quick_play_requested.connect ((meta, ordinal) => {
        quick_count++;
        assert (meta.id == 42 && ordinal == 1.0);
    });
    var queue = new GLib.Queue<Gtk.Widget> ();
    queue.push_tail (f.dialog);
    while (!queue.is_empty ()) {
        var widget = queue.pop_head ();
        if (widget.has_css_class ("search-episode-btn")) {
            ((Gtk.Button) widget).clicked ();
            break;
        }
        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            queue.push_tail (child);
        }
    }
    assert (quick_count == 1);
    assert (f.dialog.get_mapped ());
    assert (!f.dialog.consume_navigation_close ());
    assert (search_dialog_entry (f.dialog).get_text () == "fox");
    assert (search_dialog_row (f.dialog, "anime", "42") != null);

    f.dialog.prepare_for_present ();
    f.dialog.show_quick_play_error ();
    var error_label = search_dialog_label_containing (f.dialog, "Unable to start playback");
    assert (error_label != null && search_dialog_banner (error_label).revealed);
    f.dialog.set_query ("fox");
    assert (!search_dialog_banner (error_label).revealed);
}

private void test_opening_preload_genres_and_franchises () {
    // Empty discovery cache: opening the dialog must preload genres and
    // franchises once, and not repeat the fetch on re-prepare.
    var f = search_dialog_fixture (true, false);
    assert (f.library.search_index.get_genres () == null);
    assert (f.library.search_index.get_franchises () == null);
    f.server.hold_searches = false;
    f.server.genres_body = GENRES_API;
    f.server.franchises_body = FRANCHISES_API;
    f.dialog.prepare_for_present ();
    assert (search_dialog_spin_until (() => f.server.genres_count == 1));
    assert (search_dialog_spin_until (() => f.server.franchises_count == 1));
    assert (search_dialog_spin_until (() => f.library.search_index.get_genres () != null));
    assert (search_dialog_spin_until (() => f.library.search_index.get_franchises () != null));
    f.dialog.prepare_for_present ();
    search_dialog_spin_for (150);
    assert (f.server.genres_count == 1);
    assert (f.server.franchises_count == 1);
    // Preload failures stay inert: no rows, no crash, index untouched.
    var f2 = search_dialog_fixture (true, false);
    f2.server.hold_searches = false;
    f2.server.status = 500;
    f2.dialog.prepare_for_present ();
    search_dialog_spin_for (150);
    assert (f2.library.search_index.get_genres () == null);
    assert (f2.server.search_count == 0);
}

private void test_lazy_cache_and_genre_enrichment () {
    // API-only release 43 (not in the search index) must be fetched raw,
    // saved into the release cache + search index, and its genres rendered.
    var f = search_dialog_fixture ();
    f.server.hold_releases = false;
    f.server.release_bodies.set ("43", RELEASE_43_RAW);
    // Genre 9 must be resolvable for the lazy enrichment label to render.
    var genre9 = new Kitsune.Genre ();
    genre9.id = 9;
    genre9.name = "Drama";
    genre9.total_releases = 1;
    Kitsune.Genre[] genre_list = { genre9 };
    f.library.search_index.update_genres (genre_list);
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    f.server.release_response ("fox", SEARCH_API_NEW);
    assert (search_dialog_spin_until (() => f.server.release_count == 1));
    assert (f.server.release_ids[0] == "43");
    assert (search_dialog_spin_until (() => f.library.release_cache.get (43) != null));
    assert (search_dialog_spin_until (() => f.library.search_index.get_release_meta (43) != null));
    assert (search_dialog_spin_until (() => search_dialog_row (f.dialog, "anime", "43") != null));
    var row = search_dialog_row (f.dialog, "anime", "43");
    assert (row != null);
    assert (search_dialog_spin_until (() => search_dialog_label_containing (f.dialog, "Drama") != null));
    // Already-indexed releases are not re-fetched lazily.
    f.dialog.set_query ("fox anime");
    assert (search_dialog_spin_until (() => f.server.search_count == 2));
    f.server.release_response ("fox anime", "[]");
    search_dialog_spin_for (150);
    assert (f.server.release_count == 1);
}

private void test_ongoing_refresh_once_per_lifetime () {
    // Ongoing release 42 with all episodes completed: one raw refresh per
    // dialog lifetime; explicit close clears the dedup set, navigation close
    // does not.
    var f = search_dialog_fixture (true, true, true);
    f.library.positions.save_position (42, 1.0, 1000.0, "ep1");
    f.library.positions.save_position (42, 2.0, 1000.0, "ep2");
    f.server.hold_releases = false;
    f.server.release_bodies.set ("42", RELEASE_42_RAW);
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    f.server.release_response ("fox", SEARCH_API_FOX_42);
    assert (search_dialog_spin_until (() => f.server.release_count == 1));
    assert (f.server.release_ids[0] == "42");
    assert (search_dialog_spin_until (() => f.library.release_cache.get (42) != null));
    // Re-query: no second refresh for the same lifetime.
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 2));
    f.server.release_response ("fox", SEARCH_API_FOX_42);
    search_dialog_spin_for (150);
    assert (f.server.release_count == 1);
    // Explicit close clears refreshed ids: re-open fetches again.
    search_dialog_button (f.dialog, "Cancel").clicked ();
    assert (search_dialog_spin_until (() => !f.dialog.get_mapped ()));
    f.dialog.prepare_for_present ();
    f.dialog.present (f.host);
    assert (search_dialog_spin_until (() => f.dialog.get_mapped ()));
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 3));
    f.server.release_response ("fox", SEARCH_API_FOX_42);
    assert (search_dialog_spin_until (() => f.server.release_count == 2));
    // Navigation close does not clear: re-open must not re-fetch.
    search_dialog_list (f.dialog).row_activated (search_dialog_row (f.dialog, "anime", "42"));
    assert (search_dialog_spin_until (() => !f.dialog.get_mapped ()));
    f.dialog.prepare_for_present ();
    f.dialog.present (f.host);
    assert (search_dialog_spin_until (() => f.dialog.get_mapped ()));
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 4));
    f.server.release_response ("fox", SEARCH_API_FOX_42);
    search_dialog_spin_for (150);
    assert (f.server.release_count == 2);
    // A refresh cancelled before it lands is retried on the next render, so a
    // transient close does not permanently skip the ongoing refresh.
    search_dialog_button (f.dialog, "Cancel").clicked ();
    assert (search_dialog_spin_until (() => !f.dialog.get_mapped ()));
    f.dialog.prepare_for_present ();
    f.dialog.present (f.host);
    assert (search_dialog_spin_until (() => f.dialog.get_mapped ()));
    f.server.hold_releases = true;
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 5));
    f.server.release_response ("fox", SEARCH_API_FOX_42);
    assert (search_dialog_spin_until (() => f.server.release_count == 3));
    assert (f.server.pending_release_count () == 1);
    f.dialog.close_for_navigation ();
    assert (search_dialog_spin_until (() => f.server.disconnected_count >= 1));
    f.server.release_release_response ("42", RELEASE_42_RAW);
    search_dialog_spin_for (150);
}

private void test_close_cancels_lazy_and_ongoing_responses () {
    // Held lazy/ongoing raw responses released after close are inert: no
    // cache writes, no rows.
    var f = search_dialog_fixture ();
    f.library.positions.save_position (42, 1.0, 1000.0, "ep1");
    f.library.positions.save_position (42, 2.0, 1000.0, "ep2");
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    f.server.release_response ("fox", SEARCH_API_FOX_42);
    assert (search_dialog_spin_until (() => f.server.release_count == 1));
    assert (f.server.pending_release_count () == 1);
    f.dialog.close_for_navigation ();
    assert (search_dialog_spin_until (() => f.server.disconnected_count >= 1));
    f.server.release_release_response ("42", RELEASE_42_RAW);
    search_dialog_spin_for (150);
    assert (f.library.release_cache.get (42) == null);
}

private void test_multiple_ongoing_and_lazy_coexist () {
    // The indexed ongoing release and the uncached result load concurrently.
    var f = search_dialog_fixture ();
    f.library.positions.save_position (42, 1.0, 1000.0, "ep1");
    f.library.positions.save_position (42, 2.0, 1000.0, "ep2");
    f.library.positions.save_position (44, 1.0, 1000.0, "f2e1");
    f.server.release_bodies.set ("42", RELEASE_42_RAW);
    f.server.release_bodies.set ("44", RELEASE_44_RAW);
    f.server.release_bodies.set ("43", RELEASE_43_RAW);
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count >= 1, 8000));
    f.server.release_response ("fox", SEARCH_API_FOX_42_44);
    // 42 is indexed and completed. 44 needs its initial metadata.
    assert (search_dialog_spin_until (() => f.server.release_count >= 2, 8000));
    assert (f.server.pending_release_count () >= 2);
    // Complete just the initial metadata request.
    f.server.release_release_response ("44", RELEASE_44_RAW);
    assert (search_dialog_spin_until (() => f.library.release_cache.get (44) != null));
    // The ongoing refresh and the lazy fetch must have coexisted: at least
    // two distinct raw requests were in flight at once.
    assert (f.server.release_ids.length >= 2);
    // Keep the response paused until the server observes the cancellation.
    assert (f.server.release_count == 2);
    assert (!f.server.release_disconnected ("42"));
    f.dialog.close_for_navigation ();
    assert (search_dialog_spin_until (() => f.server.release_disconnected ("42")));
    f.server.release_release_response ("42", RELEASE_42_RAW);
    assert (search_dialog_spin_until (() => f.client.transport.scheduler.active == 0));
    assert (f.library.release_cache.get (42) == null);
}

private void test_api_only_ongoing_uses_indexed_episodes () {
    // A release that only exists in the API response (meta.episodes empty)
    // still refreshes when the search index holds its completed episodes.
    var f = search_dialog_fixture ();
    f.library.positions.save_position (42, 1.0, 1000.0, "ep1");
    f.library.positions.save_position (42, 2.0, 1000.0, "ep2");
    f.server.hold_releases = false;
    f.server.release_bodies.set ("42", RELEASE_42_RAW);
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    f.server.release_response ("fox", SEARCH_API_FOX_42);
    assert (search_dialog_spin_until (() => f.server.release_count == 1));
    assert (search_dialog_spin_until (() => f.library.release_cache.get (42) != null));
}

private void test_clear_cancels_pending_metadata_write () {
    var f = search_dialog_fixture ();
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    f.server.release_response ("fox", SEARCH_API_NEW);
    assert (search_dialog_spin_until (() => f.server.pending_release_count () == 1));
    try {
        f.library.release_cache.clear_all ();
    } catch (Error error) {
        assert_not_reached ();
    }
    f.server.release_release_response ("43", RELEASE_43_RAW);
    assert (search_dialog_spin_until (() => f.client.transport.scheduler.active == 0));
    search_dialog_spin_for (100);
    assert (f.library.release_cache.get (43) == null);
    assert (f.library.search_index.get_release_meta (43) == null);
}

private void test_abandoned_dialog_detaches_preload () {
    var f = search_dialog_fixture ();
    try {
        var empty = new Kitsune.Library (Kitsune.StoragePaths.for_profile (
            f.directory, f.directory, "preload"));
        Kitsune.SearchDialog? dialog = new Kitsune.SearchDialog (f.client, f.images, empty, f.settings);
        dialog.prepare_for_present ();
        assert (search_dialog_spin_until (() => f.server.pending_count () == 2));
        var reference = WeakRef (dialog);
        dialog = null;
        assert (search_dialog_spin_until (() =>
            reference.get () == null && f.client.transport.scheduler.active == 0, 1000));
        f.server.release_response ("genres", GENRES_API);
        f.server.release_response ("franchises", FRANCHISES_API);
        search_dialog_spin_for (50);
        assert (empty.search_index.get_genres () == null && empty.search_index.get_franchises () == null);
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_abandoned_dialog_detaches_metadata () {
    var f = search_dialog_fixture ();
    Kitsune.SearchDialog? dialog = new Kitsune.SearchDialog (f.client, f.images, f.library, f.settings);
    dialog.prepare_for_present ();
    dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    f.server.release_response ("fox", SEARCH_API_NEW);
    assert (search_dialog_spin_until (() => f.server.pending_release_count () == 1));
    var reference = WeakRef (dialog);
    dialog = null;
    assert (search_dialog_spin_until (() =>
        reference.get () == null && f.client.transport.scheduler.active == 0, 1000));
    f.server.release_release_response ("43", RELEASE_43_RAW);
    search_dialog_spin_for (50);
    assert (f.library.release_cache.get (43) == null);
}

private void test_abandoned_dialog_detaches_search () {
    var f = search_dialog_fixture ();
    f.library.positions.save_position (42, 1.0, 120.0, "ep1");
    Kitsune.SearchDialog? dialog = new Kitsune.SearchDialog (f.client, f.images, f.library, f.settings);
    dialog.prepare_for_present ();
    dialog.set_query ("fox");
    assert (search_dialog_quick_play_button_count (dialog) == 1);
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    var reference = WeakRef (dialog);
    dialog = null;
    assert (search_dialog_spin_until (() =>
        reference.get () == null && f.client.transport.scheduler.active == 0, 1000));
    f.server.release_response ("fox", SEARCH_API_NEW);
    search_dialog_spin_for (50);
    assert (f.server.release_count == 0);
}

private void test_dispose_cancels_and_ignores_late_response () {
    var f = search_dialog_fixture ();
    // Dispose a standalone dialog. GTK owns the fixture's presented dialog
    // until it has fully unparented it.
    var dialog = new Kitsune.SearchDialog (f.client, f.images, f.library, f.settings);
    dialog.prepare_for_present ();
    dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    dialog.dispose ();
    f.server.release_response ("fox", SEARCH_API_NEW);
    assert (search_dialog_spin_until (() => f.server.disconnected_count >= 1));
    assert (f.server.release_count == 0);
}

private void test_cached_thumbnail_survives_query_replacement () {
    var f = search_dialog_fixture ();
    string url = "https://127.0.0.1:1/poster.png";
    var digest = Checksum.compute_for_string (ChecksumType.SHA256, url);
    try {
        f.images.cache_root.make_directory_with_parents ();
        var file = f.images.cache_root.get_child (digest.substring (0, 16) + ".png");
        var png = Base64.decode (
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==");
        file.replace_contents (png, null, false, FileCreateFlags.NONE, null);
    } catch (Error error) {
        Test.fail_printf ("Poster fixture: %s", error.message);
        return;
    }
    f.dialog.set_query ("old");
    f.dialog.set_query ("new");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    f.server.release_response ("new", """
        [{"id":99,"name":{"main":"Public title"},"poster":{"preview":"https://127.0.0.1:1/poster.png"}}]
    """);
    assert (search_dialog_spin_until (() => search_dialog_row (f.dialog, "anime", "99") != null));
    var row = search_dialog_row (f.dialog, "anime", "99");
    var picture = search_dialog_find (row, typeof (Gtk.Picture)) as Gtk.Picture;
    assert (picture != null && search_dialog_spin_until (() => picture.get_paintable () != null, 1000));
    assert (f.images.disk_hits == 1);
    f.dialog.set_query ("new");
    assert (search_dialog_spin_until (() => f.server.search_count == 2));
    assert (search_dialog_spin_until (() => f.images.memory_hits > 0));
    assert (search_dialog_row (f.dialog, "anime", "99") != null);
    f.server.release_response ("new");
    assert (search_dialog_spin_until (() => search_dialog_row (f.dialog, "anime", "99") == null));
}

private void test_search_cache_persists_only_public_fields () {
    var f = search_dialog_fixture ();
    string query = "sensitive-search-marker";
    f.dialog.set_query (query);
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    string body = """
        [{"id":99,"name":{"main":"Public title"},"account":{"token":"auth-private"},
          "episodes":[{"id":"ep1","hls_480":"https://127.0.0.1:1/secret-stream"}],
          "poster":{"preview":"https://127.0.0.1:1/poster?token=private-image"}}]
    """;
    f.server.release_response (query, body);
    assert (search_dialog_spin_until (() => search_dialog_row (f.dialog, "anime", "99") != null));
    try {
        var directory = f.library.paths.cache_dir.resolve_relative_path ("public-v1/search");
        var enumerator = directory.enumerate_children (FileAttribute.STANDARD_NAME,
            FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        var info = enumerator.next_file ();
        assert (info != null && !info.get_name ().contains (query));
        uint8[] contents;
        directory.get_child (info.get_name ()).load_contents (null, out contents, null);
        string data = (string) contents;
        assert (data.contains ("Public title"));
        assert (!data.contains (query) && !data.contains ("auth-private"));
        assert (!data.contains ("secret-stream") && !data.contains ("private-image"));
        assert (enumerator.next_file () == null);
    } catch (Error error) {
        Test.fail_printf ("Search cache: %s", error.message);
    }

    // The safe disk projection lacks this signed poster. Even an otherwise
    // unchanged revalidation has to restore the current online thumbnail.
    uint64 hits = Kitsune.PublicReleaseCache.search_hits;
    f.dialog.set_query (query);
    assert (search_dialog_spin_until (() => f.server.search_count == 2));
    var row = search_dialog_row (f.dialog, "anime", "99");
    assert (row != null && search_dialog_find (row, typeof (Gtk.Picture)) == null);
    assert (Kitsune.PublicReleaseCache.search_hits == hits + 1);
    f.server.release_response (query, body);
    assert (search_dialog_spin_until (() =>
        search_dialog_find (search_dialog_row (f.dialog, "anime", "99"), typeof (Gtk.Picture)) != null, 1000));
}

private void test_cached_rows_replaced_and_local_rows_retained () {
    var f = search_dialog_fixture ();
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    f.server.release_response ("fox", SEARCH_API_OLD);
    assert (search_dialog_spin_until (() => search_dialog_row (f.dialog, "anime", "99") != null));
    f.dialog.set_query (" fox ");
    assert (search_dialog_row (f.dialog, "anime", "42") != null);
    assert (search_dialog_spin_until (() => f.server.search_count == 2));
    assert (search_dialog_row (f.dialog, "anime", "99") != null);
    f.server.release_response ("fox", SEARCH_API_NEW);
    assert (search_dialog_spin_until (() => search_dialog_row (f.dialog, "anime", "43") != null));
    assert (search_dialog_row (f.dialog, "anime", "99") == null);
    assert (search_dialog_row (f.dialog, "anime", "42") != null);

    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 3));
    f.server.release_response ("fox", "{}", 503);
    assert (search_dialog_spin_until (() => f.client.transport.scheduler.active == 0));
    assert (search_dialog_row (f.dialog, "anime", "43") != null);
    assert (search_dialog_row (f.dialog, "anime", "42") != null);
    f.dialog.set_query ("another");
    assert (search_dialog_spin_until (() => f.server.search_count == 4));
    assert (search_dialog_row (f.dialog, "anime", "43") == null);
    f.server.release_response ("another");
}

private void test_cache_preserves_local_quick_play () {
    var f = search_dialog_fixture ();
    f.library.positions.save_position (42, 1.0, 120.0, "ep1");
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    var first_row = search_dialog_row (f.dialog, "anime", "42");
    f.server.release_response ("fox", SEARCH_API_FOX_42);
    assert (search_dialog_spin_until (() =>
        search_dialog_row (f.dialog, "anime", "42") != first_row));

    uint64 hits = Kitsune.PublicReleaseCache.search_hits;
    f.dialog.set_query ("fox");
    assert (search_dialog_quick_play_button_count (f.dialog) == 1);
    assert (search_dialog_spin_until (() => f.server.search_count == 2));
    assert (Kitsune.PublicReleaseCache.search_hits == hits + 1);
    f.server.release_response ("fox", "{}", 503);
    assert (search_dialog_spin_until (() => f.client.transport.scheduler.active == 0));
    assert (search_dialog_quick_play_button_count (f.dialog) == 1);
}

private void test_account_switch_drops_pending_entry_text () {
    var f = search_dialog_fixture ();
    f.client.transport.token = "account-A";
    var entry = search_dialog_entry (f.dialog);
    // GTK defers search-changed after an edit. Change identity while the
    // entry already contains text but the dialog has no committed query.
    entry.set_search_delay (100);
    entry.set_text ("pending-private-search");
    f.client.transport.token = "account-B";
    search_dialog_spin_for (600);
    assert (f.server.search_count == 0);
    assert (entry.get_text () == "");
    assert (search_dialog_stack (f.dialog).get_visible_child_name () == "empty");
}

private void test_account_results_never_populate_public_search () {
    var f = search_dialog_fixture ();
    f.client.transport.token = "account-A";
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 1));
    f.server.release_response ("fox", SEARCH_API_OLD);
    assert (search_dialog_spin_until (() => search_dialog_row (f.dialog, "anime", "99") != null));
    bool invalidated = false;
    f.dialog.request_invalidated.connect (() => { invalidated = true; });
    f.client.transport.token = null;
    assert (invalidated);
    assert (search_dialog_row (f.dialog, "anime", "99") == null);
    // Session transitions cannot silently replay the old term under a new identity.
    search_dialog_spin_for (400);
    assert (f.server.search_count == 1);
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 2));
    assert (search_dialog_row (f.dialog, "anime", "99") == null);
    f.server.release_response ("fox", SEARCH_API_NEW);
    assert (search_dialog_spin_until (() => search_dialog_row (f.dialog, "anime", "43") != null));
    f.client.transport.token = "account-B";
    f.dialog.set_query ("fox");
    assert (search_dialog_spin_until (() => f.server.search_count == 3));
    assert (search_dialog_row (f.dialog, "anime", "43") == null);
    assert (search_dialog_row (f.dialog, "anime", "42") != null);
    f.server.release_response ("fox");
}

public int main (string[] args) {
    GLib.Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    GLib.Environment.set_variable ("GSETTINGS_BACKEND", "memory", true);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();
    SearchResultsTests.register_tests ();
    Kitsune.QuickPlaySelectorTestCases.register_tests ();
    GLib.Test.add_func ("/search-dialog/broad", test_broad_search);
    GLib.Test.add_func ("/search-dialog/oracle-structure-css", test_oracle_structure_and_css);
    GLib.Test.add_func ("/search-dialog/debounce-local-one-character-signals", test_debounce_local_one_character_and_signals);
    GLib.Test.add_func ("/search-dialog/entry-edit-signals-once", test_real_entry_edit_emits_once_without_set_text_reentry);
    GLib.Test.add_func ("/search-dialog/cache-thumbnail", test_cached_thumbnail_survives_query_replacement);
    GLib.Test.add_func ("/search-dialog/cache-privacy", test_search_cache_persists_only_public_fields);
    GLib.Test.add_func ("/search-dialog/cache-revalidation", test_cached_rows_replaced_and_local_rows_retained);
    GLib.Test.add_func ("/search-dialog/cache-preserve-quick-play", test_cache_preserves_local_quick_play);
    GLib.Test.add_func ("/search-dialog/cache-session-pending-text", test_account_switch_drops_pending_entry_text);
    GLib.Test.add_func ("/search-dialog/cache-session", test_account_results_never_populate_public_search);
    GLib.Test.add_func ("/search-dialog/replacement-stale-inert", test_replacement_cancels_and_stale_response_is_inert);
    GLib.Test.add_func ("/search-dialog/error-retains-local-retry", test_api_error_retains_local_rows_and_retry);
    GLib.Test.add_func ("/search-dialog/null-library-api-error-retry", test_null_library_api_and_error_retry);
    GLib.Test.add_func ("/search-dialog/null-tags-index-api", test_null_tags_do_not_block_index_or_api);
    GLib.Test.add_func ("/search-dialog/category-order-live-rebuild", test_category_order_visibility_and_live_rebuild);
    GLib.Test.add_func ("/search-dialog/four-navigation-rows", test_all_four_navigation_rows_preserve_query_and_results);
    GLib.Test.add_func ("/search-dialog/navigation-reopen-settings", test_navigation_reopen_reorders_once_and_resubscribes);
    GLib.Test.add_func ("/search-dialog/cancel-clear-reopen", test_cancel_clears_cancels_and_reopen_is_empty);
    GLib.Test.add_func ("/search-dialog/escape-clear-late-inert", test_escape_clears_and_late_response_is_inert);
    GLib.Test.add_func ("/search-dialog/navigation-close-held-http", test_navigation_close_cancels_held_http_and_late_response);
    GLib.Test.add_func ("/search-dialog/keyboard-focus-arrows", test_arrows_switch_visible_tabs_and_printable_focuses_entry);
    GLib.Test.add_func ("/search-dialog/quick-play-error", test_quick_play_decision_navigation_and_error);
    GLib.Test.add_func ("/search-dialog/opening-preload", test_opening_preload_genres_and_franchises);
    GLib.Test.add_func ("/search-dialog/lazy-cache-enrichment", test_lazy_cache_and_genre_enrichment);
    GLib.Test.add_func ("/search-dialog/ongoing-refresh-lifetime", test_ongoing_refresh_once_per_lifetime);
    GLib.Test.add_func ("/search-dialog/close-cancels-lazy-ongoing", test_close_cancels_lazy_and_ongoing_responses);
    GLib.Test.add_func ("/search-dialog/multiple-ongoing-and-lazy-coexist", test_multiple_ongoing_and_lazy_coexist);
    GLib.Test.add_func ("/search-dialog/api-only-ongoing-indexed-episodes", test_api_only_ongoing_uses_indexed_episodes);
    GLib.Test.add_func ("/search-dialog/clear-before-metadata", test_clear_cancels_pending_metadata_write);
    GLib.Test.add_func ("/search-dialog/abandoned-preload", test_abandoned_dialog_detaches_preload);
    GLib.Test.add_func ("/search-dialog/cache-abandoned-metadata", test_abandoned_dialog_detaches_metadata);
    GLib.Test.add_func ("/search-dialog/abandoned-cache-request", test_abandoned_dialog_detaches_search);
    GLib.Test.add_func ("/search-dialog/dispose-late-inert", test_dispose_cancels_and_ignores_late_response);
    return GLib.Test.run ();
}
