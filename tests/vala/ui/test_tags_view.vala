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
            message.set_response ("application/json", Soup.MemoryUse.COPY, RELEASE_2_JSON.data);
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
            server.unpause_message (message);
        }
        pending = {};
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        if (message.get_method () != "GET") {
            non_get_requests++;
        }
        if (path == "/anime/releases/2") {
            release_requests++;
            server.pause_message (message);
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

private void test_tags_changed_subscription_does_not_retain_view () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var endpoints = new TagEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path (directory));
    Kitsune.TagsView? view = new Kitsune.TagsView (library, client, loader);
    Gtk.Window? window = show_widget (view);
    var weak_ref = GLib.WeakRef (view);
    window.destroy ();
    window = null;
    view = null;
    assert (weak_ref.get () == null);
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
    Test.add_func ("/tags-view/weak-subscription", test_tags_changed_subscription_does_not_retain_view);
    Test.add_func ("/tags-view/add-card-create", test_add_card_creates_tag);
    return Test.run ();
}
