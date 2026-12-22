// SPDX-License-Identifier: GPL-3.0-or-later

private const string RELEASE_1_JSON = """
{"id":1,"alias":"release-1","name":{"main":"Cached title"},"episodes":[],"members":[],"torrents":[]}
""";
private const string RELEASE_2_JSON = """
{"id":2,"alias":"release-2","name":{"main":"Fetched title"},"episodes":[],"members":[],"torrents":[]}
""";

private class TagEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int release_requests = 0;
    internal int non_get_requests = 0;
    internal bool fail_release_2 = false;
    internal bool wrong_release = false;
    internal bool extend_catalog = false;

    internal TagEndpoints () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Tags-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~TagEndpoints () {
        server.disconnect ();
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        if (message.get_method () != "GET") {
            non_get_requests++;
        }
        if (path == "/offline") {
            try {
                message.get_socket ().close ();
            } catch (GLib.Error error) {
            }
            return;
        }
        if (path == "/online") {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, "{}".data);
            return;
        }
        if (extend_catalog && path.has_prefix ("/anime/releases/")) {
            int id = int.parse (path.substring ("/anime/releases/".length));
            release_requests++;
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, release_json (id).data);
            return;
        }
        if (path == "/anime/releases/1") {
            release_requests++;
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, RELEASE_1_JSON.data);
            return;
        }
        if (path == "/anime/releases/2") {
            release_requests++;
            if (fail_release_2) {
                message.set_status (503, null);
                return;
            }
            message.set_status (200, null);
            string body = wrong_release ? RELEASE_1_JSON : RELEASE_2_JSON;
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
            return;
        }
        message.set_status (404, null);
    }
}

private class WithheldTagEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int release_requests = 0;
    internal int non_get_requests = 0;
    private Soup.ServerMessage[] pending = {};

    internal WithheldTagEndpoints () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Tags-Withheld-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~WithheldTagEndpoints () {
        server.disconnect ();
    }

    internal void finish_request () {
        foreach (var message in pending) {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, RELEASE_2_JSON.data);
            message.unpause ();
        }
        pending = {};
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        if (message.get_method () != "GET") {
            non_get_requests++;
        }
        if (path.has_prefix ("/anime/releases/")) {
            release_requests++;
            message.pause ();
            pending += message;
            return;
        }
        message.set_status (404, null);
    }
}

private Kitsune.Library make_library (string directory) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-test");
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

private Kitsune.Tag seed_custom_tag (Kitsune.Library library, int[] members) {
    var tag = library.create_tag ("Smoke tag", "emoji", "🦊");
    assert (tag != null);
    foreach (var release_id in members) {
        assert (library.set_membership (tag.id, release_id, true));
    }
    return library.tags_snapshot ().find (tag.id);
}

private void seed_cache (Kitsune.Library library, int release_id, string json) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (json, -1);
        library.release_cache.save (release_id, parser.get_root ());
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
}

private string release_json (int id) {
    return """{"id":%d,"alias":"release-%d","name":{"main":"Release %d"},"episodes":[],"members":[],"torrents":[]}""".printf (id, id, id);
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

private Gtk.Widget? find_visible_descendant (Gtk.Widget root, GLib.Type type) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type && child.get_mapped ()) {
            return child;
        }
        var found = find_visible_descendant (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.FlowBox tag_flowbox (Kitsune.TagsView view) {
    return find_descendant (view, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
}

private int count_cards (Gtk.FlowBox flowbox, GLib.Type type) {
    int count = 0;
    for (var child = flowbox.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type) {
            count++;
        }
    }
    return count;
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

private Gtk.Window show_widget (Gtk.Widget widget) {
    var window = new Gtk.Window ();
    window.set_default_size (900, 700);
    window.child = widget;
    window.present ();
    return window;
}

private void test_cards_grid_and_cache_first_releases () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1, 2});
    seed_cache (library, 1, RELEASE_1_JSON);
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path (directory));
    var view = new Kitsune.TagsView (library, client, loader);
    var window = show_widget (view);

    // 6 builtins + 1 custom + add-card.
    assert (spin_until (() => tag_flowbox (view).get_first_child () != null));
    assert (count_cards (tag_flowbox (view), typeof (Kitsune.TagCard)) == 7);

    Kitsune.Release? activated = null;
    view.release_activated.connect ((release) => { activated = release; });
    var card = tag_flowbox (view).get_first_child ();
    while (card != null && !(card is Kitsune.TagCard && (card as Kitsune.TagCard).tag.id == tag.id)) {
        card = card.get_next_sibling ();
    }
    assert (card != null);
    GLib.Signal.emit_by_name (tag_flowbox (view), "child-activated", card);
    assert (view.in_releases);
    assert (view.current_tag_name == "Smoke tag");

    // Cache-first: id 1 from cache, id 2 fetched exactly once, then cached.
    var releases_view = find_descendant (view, typeof (Kitsune.TagReleasesView)) as Kitsune.TagReleasesView;
    assert (releases_view != null);
    var releases_flowbox = find_descendant (releases_view, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => count_cards (releases_flowbox, typeof (Kitsune.ReleaseCard)) == 2));
    assert (endpoints.release_requests == 1);
    assert (endpoints.non_get_requests == 0);
    assert (library.release_cache.get (2) != null);

    // Activating a release card forwards the typed release.
    var release_card = releases_flowbox.get_first_child ();
    GLib.Signal.emit_by_name (releases_flowbox, "child-activated", release_card);
    assert (spin_until (() => activated != null));
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_offline_grid_uses_only_cache () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1, 2});
    seed_cache (library, 1, RELEASE_1_JSON);
    seed_cache (library, 2, RELEASE_2_JSON);
    // Unreachable loopback API: bind a port, close it, point the client at it.
    var endpoints = new TagEndpoints ();
    string dead_url = endpoints.base_url;
    endpoints.server.disconnect ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (dead_url));
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path (directory));
    var releases = new Kitsune.TagReleasesView (tag, library, client, loader);
    var window = show_widget (releases);
    var flowbox = find_descendant (releases, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => count_cards (flowbox, typeof (Kitsune.ReleaseCard)) == 2));
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_cached_subset_is_visible_while_get_is_withheld () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1, 2});
    seed_cache (library, 1, RELEASE_1_JSON);
    var endpoints = new WithheldTagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path (directory));
    var releases = new Kitsune.TagReleasesView (tag, library, client, loader);
    var window = show_widget (releases);
    var flowbox = find_descendant (releases, typeof (Gtk.FlowBox)) as Gtk.FlowBox;

    assert (spin_until (() => endpoints.release_requests == 1));
    assert (count_cards (flowbox, typeof (Kitsune.ReleaseCard)) == 1);
    assert (find_visible_descendant (releases, typeof (Adw.Spinner)) != null);
    assert (endpoints.non_get_requests == 0);

    endpoints.finish_request ();
    assert (spin_until (() => count_cards (flowbox, typeof (Kitsune.ReleaseCard)) == 2));
    assert (spin_until (() => find_visible_descendant (releases, typeof (Adw.Spinner)) == null));
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_cached_subset_remains_visible_when_get_fails () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1, 2});
    seed_cache (library, 1, RELEASE_1_JSON);
    var endpoints = new TagEndpoints ();
    endpoints.fail_release_2 = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path (directory));
    var releases = new Kitsune.TagReleasesView (tag, library, client, loader);
    var window = show_widget (releases);
    var flowbox = find_descendant (releases, typeof (Gtk.FlowBox)) as Gtk.FlowBox;

    assert (spin_until (() => endpoints.release_requests == 1));
    assert (count_cards (flowbox, typeof (Kitsune.ReleaseCard)) == 1);
    assert (spin_until (() => find_visible_descendant (releases, typeof (Adw.Spinner)) == null));
    assert (endpoints.non_get_requests == 0);
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_map_reloads_membership_with_pending_batch () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1, 2, 3, 4, 5});
    for (int id = 1; id <= 6; id++) {
        seed_cache (library, id, release_json (id));
    }
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path (directory));
    var releases = new Kitsune.TagReleasesView (tag, library, client, loader);
    var stack = new Gtk.Stack ();
    stack.add_named (releases, "releases");
    stack.add_named (new Gtk.Label ("elsewhere"), "other");
    stack.visible_child_name = "other";
    var window = show_widget (stack);
    var flowbox = find_descendant (releases, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => !releases.get_mapped ()));

    assert (library.set_membership (tag.id, 6, true));
    stack.visible_child_name = "releases";
    assert (spin_until (() => count_cards (flowbox, typeof (Kitsune.ReleaseCard)) == 6));
    assert (endpoints.release_requests == 0);
    assert (endpoints.non_get_requests == 0);
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_map_reloads_changed_membership () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1});
    seed_cache (library, 1, RELEASE_1_JSON);
    seed_cache (library, 2, RELEASE_2_JSON);
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path (directory));
    var releases = new Kitsune.TagReleasesView (tag, library, client, loader);
    var stack = new Gtk.Stack ();
    stack.add_named (releases, "releases");
    stack.add_named (new Gtk.Label ("elsewhere"), "other");
    var window = show_widget (stack);
    var flowbox = find_descendant (releases, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => count_cards (flowbox, typeof (Kitsune.ReleaseCard)) == 1));

    // Membership changes while the view is unmapped (detail-page visit).
    assert (library.set_membership (tag.id, 2, true));
    stack.visible_child_name = "other";
    assert (spin_until (() => !releases.get_mapped ()));
    stack.visible_child_name = "releases";
    assert (spin_until (() => count_cards (flowbox, typeof (Kitsune.ReleaseCard)) == 2));
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// Adw.AlertDialog is hosted inside its parent window, not a Gtk.Window
// toplevel: search the host tree, then toplevel trees as a fallback.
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

private void test_delete_current_tag_confirms_and_returns () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1});
    seed_cache (library, 1, RELEASE_1_JSON);
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path (directory));
    var view = new Kitsune.TagsView (library, client, loader);
    var window = show_widget (view);
    assert (spin_until (() => tag_flowbox (view).get_first_child () != null));
    var card = tag_flowbox (view).get_first_child ();
    while (card != null && !(card is Kitsune.TagCard && (card as Kitsune.TagCard).tag.id == tag.id)) {
        card = card.get_next_sibling ();
    }
    GLib.Signal.emit_by_name (tag_flowbox (view), "child-activated", card);
    assert (view.in_releases);

    view.delete_current_tag ();
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    assert (spin_until (() => !view.in_releases));
    assert (library.tags_snapshot ().find (tag.id) == null);
    dialog.close ();
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_delete_failure_keeps_current_tag_visible () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1});
    seed_cache (library, 1, RELEASE_1_JSON);
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path (directory));
    var view = new Kitsune.TagsView (library, client, loader);
    var window = show_widget (view);
    assert (spin_until (() => tag_flowbox (view).get_first_child () != null));
    var card = tag_flowbox (view).get_first_child ();
    while (card != null && !(card is Kitsune.TagCard && (card as Kitsune.TagCard).tag.id == tag.id)) {
        card = card.get_next_sibling ();
    }
    GLib.Signal.emit_by_name (tag_flowbox (view), "child-activated", card);
    assert (view.in_releases);
    assert (GLib.FileUtils.chmod (GLib.Path.build_filename (directory, "kitsune-test"), 0500) == 0);

    view.delete_current_tag ();
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    assert (view.in_releases);
    assert (view.current_tag_name == "Smoke tag");
    assert (library.tags_snapshot ().find (tag.id) != null);
    assert (endpoints.non_get_requests == 0);
    GLib.FileUtils.chmod (GLib.Path.build_filename (directory, "kitsune-test"), 0700);
    dialog.close ();
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private Adw.ExpanderRow? expander_by_title (Gtk.Widget root, string title) {
    var row = root as Adw.ExpanderRow;
    if (row != null && row.title == title) {
        return row;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = expander_by_title (child, title);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Label? label_with_text (Gtk.Widget root, string text) {
    var label = root as Gtk.Label;
    if (label != null && label.label == text) {
        return label;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = label_with_text (child, text);
        if (found != null) {
            return found;
        }
    }
    return null;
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

private int count_named_widgets (Gtk.Widget root, string icon_name) {
    int count = 0;
    var image = root as Gtk.Image;
    var button = root as Gtk.Button;
    if ((image != null && image.icon_name == icon_name) ||
        (button != null && button.icon_name == icon_name)) {
        count++;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        count += count_named_widgets (child, icon_name);
    }
    return count;
}

private int count_buttons_with_css (Gtk.Widget root, string css_class) {
    int count = 0;
    var button = root as Gtk.Button;
    if (button != null && button.has_css_class (css_class)) {
        count++;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        count += count_buttons_with_css (child, css_class);
    }
    return count;
}

private Gtk.Widget? mini_card (Gtk.Widget root, int release_id) {
    if (root.get_data<int> ("tag-release-id") == release_id) {
        return root;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = mini_card (child, release_id);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.GestureClick? first_click_gesture (Gtk.Widget root) {
    var controllers = root.observe_controllers ();
    for (uint index = 0; index < controllers.get_n_items (); index++) {
        var gesture = controllers.get_item (index) as Gtk.GestureClick;
        if (gesture != null) {
            return gesture;
        }
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = first_click_gesture (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.ScrolledWindow? ancestor_scroller (Gtk.Widget widget) {
    for (var parent = widget.get_parent (); parent != null; parent = parent.get_parent ()) {
        var scrolled = parent as Gtk.ScrolledWindow;
        if (scrolled != null) {
            return scrolled;
        }
    }
    return null;
}

private void test_list_rows_expand_cache_and_preserve_refresh_state () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1, 2});
    seed_cache (library, 1, RELEASE_1_JSON);
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path (directory));
    Kitsune.TagCard.synced = true;
    var view = new Kitsune.TagsView (library, client, loader);
    view.set_view_mode (true);
    var window = show_widget (view);
    window.set_default_size (900, 500);

    var custom = expander_by_title (view, "Smoke tag");
    var favorites = expander_by_title (view, "Favorites");
    assert (custom != null && favorites != null);
    assert (label_with_text (custom, "2") != null);
    assert (label_with_text (favorites, "0") != null);
    assert (count_buttons_with_css (favorites, "error") == 0);
    assert (count_named_widgets (favorites, "net.armatik.Kitsune.cloud-filled-symbolic") == 1);
    assert (count_buttons_with_css (custom, "error") == 1);
    assert (count_named_widgets (custom, "net.armatik.Kitsune.cloud-filled-symbolic") == 0);

    var planned = expander_by_title (view, "Planned");
    planned.expanded = true;
    var empty = action_row_by_title (planned, "No releases");
    assert (empty != null);
    planned.expanded = false;

    custom.expanded = true;
    var cached = mini_card (custom, 1);
    assert (cached != null);
    assert (label_with_text (cached, "Cached title") != null);
    assert (find_descendant (cached, typeof (Gtk.Picture)) != null);
    assert (mini_card (custom, 2) == null);
    assert (endpoints.release_requests == 0);

    var scroller = ancestor_scroller (custom);
    assert (scroller != null);
    var adjustment = scroller.get_vadjustment ();
    assert (spin_until (() => adjustment.get_upper () - adjustment.get_page_size () >= 35.0));
    double target = 35.0;
    adjustment.set_value (target);
    assert (adjustment.get_value () == target);
    view.refresh ();
    custom = expander_by_title (view, "Smoke tag");
    assert (custom != null);
    assert (spin_until (() => custom.expanded && mini_card (custom, 1) != null));
    assert (spin_until (() => adjustment.get_value () == target));
    assert (endpoints.release_requests == 0);

    int activations = 0;
    view.release_activated.connect ((release) => {
        assert (release.id == 1);
        activations++;
    });
    cached = mini_card (custom, 1);
    var gesture = first_click_gesture (cached);
    assert (gesture != null);
    GLib.Signal.emit_by_name (gesture, "released", 1, 0.0, 0.0);
    assert (activations == 1);
    Kitsune.TagCard.synced = false;
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_tags_changed_subscription_does_not_retain_view () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    seed_custom_tag (library, new int[] {1});
    seed_cache (library, 1, RELEASE_1_JSON);
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path (directory));
    Kitsune.TagsView? view = new Kitsune.TagsView (library, client, loader);
    view.set_view_mode (true);
    Gtk.Window? window = show_widget (view);
    var row = expander_by_title (view, "Smoke tag");
    row.expanded = true;
    row = null;
    var weak_ref = GLib.WeakRef (view);
    window.destroy ();
    window = null;
    view = null;
    assert (spin_until (() => weak_ref.get () == null));
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_add_card_creates_tag () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path (directory));
    var view = new Kitsune.TagsView (library, client, loader);
    var window = show_widget (view);
    assert (spin_until (() => tag_flowbox (view).get_first_child () != null));
    // The add-card is the last FlowBoxChild and is not a TagCard.
    var last = tag_flowbox (view).get_last_child ();
    assert (!(last is Kitsune.TagCard));
    GLib.Signal.emit_by_name (tag_flowbox (view), "child-activated", last);
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    var entry = find_descendant (dialog, typeof (Adw.EntryRow)) as Adw.EntryRow;
    entry.text = "Created from grid";
    GLib.Signal.emit_by_name (dialog, "response", "create");
    assert (spin_until (() => count_cards (tag_flowbox (view), typeof (Kitsune.TagCard)) == 7));
    bool found = false;
    foreach (var t in library.tags_snapshot ().get_tags ()) {
        if (t.name == "Created from grid") {
            found = true;
        }
    }
    assert (found);
    dialog.close ();
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_indexed_cards_do_not_read_raw_files () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1, 2});
    seed_cache (library, 1, RELEASE_1_JSON);
    seed_cache (library, 2, RELEASE_2_JSON);
    // Title 1 was evicted from the raw cache, but both summaries are valid.
    try {
        library.paths.cache_dir.get_child ("releases/1.json").delete ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (File.new_for_path (directory));
    var releases = new Kitsune.TagReleasesView (tag, library, client, loader);
    var window = show_widget (releases);
    var flow = find_descendant (releases, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => count_cards (flow, typeof (Kitsune.ReleaseCard)) == 2));
    var first = flow.get_first_child () as Kitsune.ReleaseCard;
    assert (first.release.name.main == "Cached title");
    assert (first.release.alias == "release-1");
    assert (library.release_cache.hits == 0 && endpoints.release_requests == 0);
    window.destroy ();

    var view = new Kitsune.TagsView (library, client, loader);
    view.set_view_mode (true);
    window = show_widget (view);
    var row = expander_by_title (view, "Smoke tag");
    row.expanded = true;
    assert (mini_card (row, 1) != null && mini_card (row, 2) != null);
    assert (library.release_cache.hits == 0 && endpoints.release_requests == 0);
    window.destroy ();
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void test_legacy_raw_cache_without_index () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1});
    seed_cache (library, 1, RELEASE_1_JSON);
    try {
        library.search_index.clear_releases ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (File.new_for_path (directory));
    var releases = new Kitsune.TagReleasesView (tag, library, client, loader);
    assert (library.release_cache.hits == 0);
    var window = show_widget (releases);
    var flow = find_descendant (releases, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => count_cards (flow, typeof (Kitsune.ReleaseCard)) == 1));
    assert (endpoints.release_requests == 0);
    window.destroy ();

    var view = new Kitsune.TagsView (library, client, loader);
    view.set_view_mode (true);
    window = show_widget (view);
    var row = expander_by_title (view, "Smoke tag");
    row.expanded = true;
    assert (spin_until (() => mini_card (row, 1) != null));
    assert (endpoints.release_requests == 0);
    window.destroy ();
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void test_pending_request_limit_and_disposal () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13});
    var endpoints = new WithheldTagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (File.new_for_path (directory));
    Kitsune.TagReleasesView? view = new Kitsune.TagReleasesView (tag, library, client, loader);
    Gtk.Window? window = show_widget (view);
    var scheduler = client.transport.scheduler;
    assert (spin_until (() => endpoints.release_requests == Kitsune.RequestScheduler.BACKGROUND_LIMIT));
    assert (scheduler.queued == 0 && scheduler.active == Kitsune.RequestScheduler.BACKGROUND_LIMIT);
    var reference = WeakRef (view);
    window.destroy ();
    window = null;
    view = null;
    assert (spin_until (() => reference.get () == null && scheduler.active == 0, 1000));
    endpoints.finish_request ();
    assert (endpoints.release_requests == Kitsune.RequestScheduler.BACKGROUND_LIMIT);
    assert (library.release_cache.get_count () == 0);
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void test_pre_logout_request_is_detached () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {2});
    var endpoints = new WithheldTagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    client.transport.token = "session-a";
    var loader = new Kitsune.ImageLoader (File.new_for_path (directory));
    var view = new Kitsune.TagReleasesView (tag, library, client, loader);
    var window = show_widget (view);
    var flow = find_descendant (view, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => endpoints.release_requests == 1));
    client.transport.token = null;
    assert (spin_until (() => client.transport.scheduler.active == 0, 1000));
    endpoints.finish_request ();
    assert (count_cards (flow, typeof (Kitsune.ReleaseCard)) == 0);
    assert (library.release_cache.get_count () == 0);
    assert (endpoints.release_requests == 1);
    window.destroy ();
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void test_wrong_response_does_not_replace_missing_title () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {2});
    var endpoints = new TagEndpoints ();
    endpoints.wrong_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (File.new_for_path (directory));
    var view = new Kitsune.TagReleasesView (tag, library, client, loader);
    var window = show_widget (view);
    var flow = find_descendant (view, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => endpoints.release_requests == 1 &&
        find_visible_descendant (view, typeof (Adw.Spinner)) == null));
    assert (count_cards (flow, typeof (Kitsune.ReleaseCard)) == 0);
    assert (library.release_cache.get_count () == 0);
    endpoints.wrong_release = false;
    view.refresh ();
    assert (spin_until (() => count_cards (flow, typeof (Kitsune.ReleaseCard)) == 1));
    assert (library.release_cache.get (2) != null);
    window.destroy ();
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void change_network_state (Kitsune.ApiTransport transport, bool offline) {
    bool done = false;
    transport.request_json.begin ("GET", offline ? "/offline" : "/online", null, null,
        (obj, result) => {
            try {
                transport.request_json.end (result);
            } catch (Kitsune.ApiError error) {
            }
            done = true;
        });
    assert (spin_until (() => done));
    assert (transport.offline == offline);
}

private void test_offline_miss_waits_for_recovery () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1, 2});
    seed_cache (library, 1, RELEASE_1_JSON);
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    change_network_state (client.transport, true);
    var loader = new Kitsune.ImageLoader (File.new_for_path (directory));
    var view = new Kitsune.TagReleasesView (tag, library, client, loader);
    var window = show_widget (view);
    var flow = find_descendant (view, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => count_cards (flow, typeof (Kitsune.ReleaseCard)) >= 1 &&
        find_visible_descendant (view, typeof (Adw.Spinner)) == null));
    assert (endpoints.release_requests == 0 && client.transport.offline);
    change_network_state (client.transport, false);
    assert (spin_until (() => count_cards (flow, typeof (Kitsune.ReleaseCard)) == 2));
    assert (endpoints.release_requests == 1);
    window.destroy ();
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void test_index_poster_compatibility () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1, 2});
    const string OLD_URL = "https://127.0.0.1/old.png";
    const string NEW_URL = "https://127.0.0.1/new.png";
    var root = File.new_for_path (directory);
    try {
        foreach (var url in new string[] {OLD_URL, NEW_URL}) {
            string hash = Checksum.compute_for_string (ChecksumType.SHA256, url);
            var file = root.get_child (hash.substring (0, 16) + ".png");
            var pixbuf = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 2, 1);
            pixbuf.fill ((uint32) 0xe02030ff);
            pixbuf.save (file.get_path (), "png");
        }
        // An older version-1 index has neither "poster" nor "alias".
        StoreTest.write_file (library.paths.cache_dir.get_child ("index.json"),
            """{"version":1,"releases":{"1":{"main":"Original","poster_preview":"%s","is_adult":true}}}"""
                .printf (OLD_URL));
        library = new Kitsune.Library (library.paths);
        seed_cache (library, 2, """{"id":2,"name":{"main":"New"},"poster":{"src":"%s"}}""".printf (NEW_URL));
        library = new Kitsune.Library (library.paths);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (root);
    var view = new Kitsune.TagReleasesView (tag, library, client, loader);
    var window = show_widget (view);
    var flow = find_descendant (view, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => count_cards (flow, typeof (Kitsune.ReleaseCard)) == 2));
    var old = flow.get_first_child () as Kitsune.ReleaseCard;
    var current = flow.get_last_child () as Kitsune.ReleaseCard;
    assert (old.release.poster == OLD_URL && old.release.alias == "" && old.release.is_adult);
    assert (current.release.poster == NEW_URL && current.release.poster_preview == null);
    assert (spin_until (() => loader.disk_hits == 2));
    assert (endpoints.release_requests == 0 && library.release_cache.hits == 0);
    window.destroy ();
    StoreTest.remove_tree (root);
}

private void test_mapped_membership_cancels_stale_fetch () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1, 2});
    seed_cache (library, 1, RELEASE_1_JSON);
    var endpoints = new WithheldTagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (File.new_for_path (directory));
    var view = new Kitsune.TagReleasesView (tag, library, client, loader);
    var window = show_widget (view);
    var flow = find_descendant (view, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => endpoints.release_requests == 1));
    assert (library.set_membership (tag.id, 2, false));
    assert (spin_until (() => client.transport.scheduler.active == 0 &&
        find_visible_descendant (view, typeof (Adw.Spinner)) == null));
    endpoints.finish_request ();
    assert (count_cards (flow, typeof (Kitsune.ReleaseCard)) == 1);
    assert (library.release_cache.get (2) == null);
    assert (endpoints.release_requests == 1);
    window.destroy ();
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void test_remap_uses_current_summary () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var tag = seed_custom_tag (library, new int[] {1});
    seed_cache (library, 1, RELEASE_1_JSON);
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (File.new_for_path (directory));
    var view = new Kitsune.TagReleasesView (tag, library, client, loader);
    var stack = new Gtk.Stack ();
    stack.add_named (view, "tag");
    stack.add_named (new Gtk.Label ("Release"), "detail");
    var window = show_widget (stack);
    assert (spin_until (() => label_with_text (view, "Cached title") != null));
    stack.visible_child_name = "detail";
    assert (spin_until (() => !view.get_mapped ()));
    seed_cache (library, 1, RELEASE_1_JSON.replace ("Cached title", "Updated title"));
    stack.visible_child_name = "tag";
    assert (spin_until (() => label_with_text (view, "Updated title") != null, 1000));
    assert (endpoints.release_requests == 0 && library.release_cache.hits == 0);
    window.destroy ();
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void test_all_bounded_batches_finish_once () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    int[] ids = {};
    for (int id = 1; id <= 17; id++) {
        ids += id;
    }
    var tag = seed_custom_tag (library, ids);
    var endpoints = new TagEndpoints ();
    endpoints.extend_catalog = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (File.new_for_path (directory));
    var view = new Kitsune.TagReleasesView (tag, library, client, loader);
    var window = show_widget (view);
    var flow = find_descendant (view, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
    assert (spin_until (() => count_cards (flow, typeof (Kitsune.ReleaseCard)) == ids.length &&
        find_visible_descendant (view, typeof (Adw.Spinner)) == null));
    assert (endpoints.release_requests == ids.length);
    assert (library.release_cache.get_count () == ids.length);
    assert (library.search_index.get_count () == ids.length);
    var seen = new HashTable<int, bool> (direct_hash, direct_equal);
    for (var child = flow.get_first_child (); child != null; child = child.get_next_sibling ()) {
        int id = ((Kitsune.ReleaseCard) child).release.id;
        assert (!seen.contains (id));
        seen[id] = true;
    }
    view.refresh ();
    assert (spin_until (() => count_cards (flow, typeof (Kitsune.ReleaseCard)) == ids.length));
    assert (endpoints.release_requests == ids.length && library.release_cache.hits == 0);
    window.destroy ();
    StoreTest.remove_tree (File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();
    Test.add_func ("/tags-view/cards-cache-first", test_cards_grid_and_cache_first_releases);
    Test.add_func ("/tags-view/offline-cache", test_offline_grid_uses_only_cache);
    Test.add_func ("/tags-view/cached-withheld-get", test_cached_subset_is_visible_while_get_is_withheld);
    Test.add_func ("/tags-view/cached-failed-get", test_cached_subset_remains_visible_when_get_fails);
    Test.add_func ("/tags-view/map-pending-batch-reload", test_map_reloads_membership_with_pending_batch);
    Test.add_func ("/tags-view/map-reload", test_map_reloads_changed_membership);
    Test.add_func ("/tags-view/delete-confirm", test_delete_current_tag_confirms_and_returns);
    Test.add_func ("/tags-view/delete-blocked", test_delete_failure_keeps_current_tag_visible);
    Test.add_func ("/tags-view/list-expand-refresh-activate", test_list_rows_expand_cache_and_preserve_refresh_state);
    Test.add_func ("/tags-view/weak-subscription", test_tags_changed_subscription_does_not_retain_view);
    Test.add_func ("/tags-view/add-card-create", test_add_card_creates_tag);
    Test.add_func ("/tags-view/index-only", test_indexed_cards_do_not_read_raw_files);
    Test.add_func ("/tags-view/legacy-raw", test_legacy_raw_cache_without_index);
    Test.add_func ("/tags-view/pending-limit-dispose", test_pending_request_limit_and_disposal);
    Test.add_func ("/tags-view/pre-logout", test_pre_logout_request_is_detached);
    Test.add_func ("/tags-view/wrong-release", test_wrong_response_does_not_replace_missing_title);
    Test.add_func ("/tags-view/offline-recovery", test_offline_miss_waits_for_recovery);
    Test.add_func ("/tags-view/poster-compatibility", test_index_poster_compatibility);
    Test.add_func ("/tags-view/membership-changed", test_mapped_membership_cancels_stale_fetch);
    Test.add_func ("/tags-view/summary-changed", test_remap_uses_current_summary);
    Test.add_func ("/tags-view/bounded-batches", test_all_bounded_batches_finish_once);
    return Test.run ();
}
