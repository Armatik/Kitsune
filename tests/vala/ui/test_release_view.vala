// SPDX-License-Identifier: GPL-3.0-or-later

private const string FULL_RELEASE_JSON = """
{
  "id": 42,
  "alias": "fixture-release",
  "name": {"main": "Fixture title", "english": "Fixture English"},
  "description": "Fixture description",
  "genres": [{"id": 1, "name": "Drama"}, {"id": 2, "name": "Comedy"}],
  "episodes": [
    {"id": "episode-1", "name": "Beginning", "ordinal": 1, "sort_order": 1, "duration": 1440},
    {"id": "episode-2", "ordinal": 2, "sort_order": 2, "duration": 1500}
  ],
  "members": [{"id": "member-1", "nickname": "Alice", "role": {"description": "Director"}}],
  "torrents": [{"id": 7, "size": 1073741824, "label": "Complete", "quality": {"value": "1080p"}, "description": "1-2", "seeders": 5}]
}
""";

private const string EMPTY_RELEASE_JSON = """
{"id": 43, "alias": "empty-release", "name": {"main": "Empty title"}, "episodes": [], "members": [], "torrents": []}
""";

private class ReleaseEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal bool fail_release = false;
    internal bool with_franchise = false;
    internal int release_requests = 0;

    internal ReleaseEndpoints () throws GLib.Error {
        server = new Soup.Server (null);
        server.add_handler ("/anime", handle_request);
        server.listen_local (0, 0);
        var uris = server.get_uris ();
        base_url = "http://127.0.0.1:%u".printf (uris.data.get_port ());
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        if (path.has_prefix ("/anime/releases/")) {
            release_requests++;
            if (fail_release) {
                message.set_status (500, null);
                return;
            }
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, FULL_RELEASE_JSON.data);
            return;
        }
        if (path.has_prefix ("/anime/franchises/release/")) {
            message.set_status (200, null);
            string body = with_franchise
                ? "[{\"id\":\"franchise\",\"name\":\"Fixture franchise\",\"franchise_releases\":[{\"release\":{\"id\":42,\"name\":{\"main\":\"Fixture title\"}}},{\"release\":{\"id\":44,\"name\":{\"main\":\"Related title\"}}}]}]"
                : "[]";
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
            return;
        }
        message.set_status (404, null);
    }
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

private Gtk.Button? find_button (Gtk.Widget root, string label) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.get_label () == label) {
            return button;
        }
        var found = find_button (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private bool has_label (Gtk.Widget root, string text) {
    var label = root as Gtk.Label;
    if (label != null && label.get_label () == text) {
        return true;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (has_label (child, text)) {
            return true;
        }
    }
    return false;
}

private int count_list_rows (Gtk.Widget root, int expected_index = 0) {
    int index = 0;
    return count_list_rows_inner (root, ref index, expected_index);
}

private int count_list_rows_inner (Gtk.Widget root, ref int index, int expected_index) {
    var list = root as Gtk.ListBox;
    if (list != null) {
        if (index == expected_index) {
            int count = 0;
            for (var row = list.get_first_child (); row != null; row = row.get_next_sibling ()) {
                count++;
            }
            return count;
        }
        index++;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        int result = count_list_rows_inner (child, ref index, expected_index);
        if (result >= 0) {
            return result;
        }
    }
    return -1;
}

private Adw.ActionRow? find_action_row (Gtk.Widget root, string title) {
    var row = root as Adw.ActionRow;
    if (row != null && row.title == title) {
        return row;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_action_row (child, title);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Picture? find_poster (Gtk.Widget root) {
    var picture = root as Gtk.Picture;
    int width;
    int height;
    if (picture != null) {
        picture.get_size_request (out width, out height);
        if (width == 250) {
            return picture;
        }
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_poster (child);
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

private Kitsune.Release release_from_json (string source) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (source, -1);
        return new Kitsune.Release.from_json (parser.get_root ());
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private Kitsune.ImageLoader test_image_loader () {
    var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-view-XXXXXX"));
    return new Kitsune.ImageLoader (directory);
}

private Adw.ApplicationWindow show_view (Kitsune.ReleaseView view, int width = 900) {
    var window = new Adw.ApplicationWindow (null);
    var navigation = new Adw.NavigationView ();
    window.set_content (navigation);
    window.set_default_size (width, 700);
    navigation.push (view);
    window.present ();
    return window;
}

private void test_fixture_population () {
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (FULL_RELEASE_JSON);
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());

    assert (view.title == "Fixture title");
    assert (has_label (view, "Fixture title"));
    assert (has_label (view, "Fixture English"));
    assert (has_label (view, "Drama"));
    assert (has_label (view, "Comedy"));
    assert (has_label (view, "1. Beginning"));
    assert (has_label (view, "24 min"));
    assert (has_label (view, "Episode 2"));
    assert (has_label (view, "25 min"));
    assert (has_label (view, "Alice"));
    assert (has_label (view, "Director"));
    assert (has_label (view, "Episodes: 1-2"));
    assert (count_list_rows (view, 0) == 2);
    assert (count_list_rows (view, 2) == 1);
    assert (count_list_rows (view, 3) == 1);
}

private void test_refresh_error_then_retry () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (EMPTY_RELEASE_JSON);
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());
    var window = show_view (view);

    assert (spin_until (() => find_button (view, "Retry") != null));
    assert (endpoints.release_requests == 1);
    endpoints.fail_release = false;
    var retry = find_button (view, "Retry");
    GLib.Signal.emit_by_name (retry, "clicked");
    assert (spin_until (() => has_label (view, "1. Beginning")));
    assert (endpoints.release_requests == 2);
    assert (find_button (view, "Retry") == null);
    window.destroy ();
}

private void test_empty_tabs_hidden () {
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (EMPTY_RELEASE_JSON);
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());
    var toggles = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
    assert (toggles != null);
    assert (toggles.toggles.get_n_items () == 1);
    var toggle = toggles.toggles.get_item (0) as Adw.Toggle;
    assert (toggle.name == "episodes");
}

private void test_related_loads_and_activates () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.with_franchise = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (FULL_RELEASE_JSON);
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());
    var window = show_view (view);
    assert (spin_until (() => find_action_row (view, "Related title") != null));
    var toggles = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
    assert (toggles.toggles.get_n_items () == 4);
    Kitsune.Release? activated = null;
    view.related_activated.connect ((related) => { activated = related; });
    var row = find_action_row (view, "Related title");
    GLib.Signal.emit_by_name (row, "activated");
    assert (activated != null);
    assert (activated.id == 44);
    window.destroy ();
}

private void test_narrow_breakpoint () {
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (FULL_RELEASE_JSON);
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());
    var window = show_view (view, 400);
    var toolbar = find_descendant (view, typeof (Adw.ToolbarView)) as Adw.ToolbarView;
    var poster = find_poster (view);
    assert (toolbar != null);
    assert (poster != null);
    assert (spin_until (() => !poster.get_visible ()));
    assert (toolbar.extend_content_to_top_edge);
    window.set_default_size (900, 700);
    window.set_size_request (900, 700);
    assert (spin_until (() => poster.get_visible ()));
    assert (!toolbar.extend_content_to_top_edge);
    window.destroy ();
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/release-view/fixture-population", test_fixture_population);
    Test.add_func ("/release-view/refresh-error-retry", test_refresh_error_then_retry);
    Test.add_func ("/release-view/empty-tabs", test_empty_tabs_hidden);
    Test.add_func ("/release-view/related-activation", test_related_loads_and_activates);
    Test.add_func ("/release-view/narrow-breakpoint", test_narrow_breakpoint);
    return Test.run ();
}
