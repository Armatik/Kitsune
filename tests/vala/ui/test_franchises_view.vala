// SPDX-License-Identifier: GPL-3.0-or-later

// Loopback coverage for the concrete Franchises views: cache-first render,
// TTL-miss fetch and index update, sorting, typed activation, detail-only
// fetch when releases are absent, populate-once, generation cancellation,
// dispose and card image lifetime. The loopback server and helpers live here
// so no shared fixture is touched.

private const string FRANCHISES_JSON = """
[{"id":"zeta","name":"Zeta","first_year":2010,"total_releases":2},
 {"id":"alpha","name":"Alpha","first_year":2006,"last_year":2008,"total_releases":3},
 {"id":"mid","name":"Mid","first_year":2001}]
""";

private const string EMPTY_FRANCHISES_JSON = "[]";

// Distinguishable from FRANCHISES_JSON: a late list completion carrying this
// body must never reach the grid.
private const string LATE_FRANCHISES_JSON = """
[{"id":"late","name":"Late"}]
""";

private const string FRANCHISE_DETAIL_JSON = """
{"id":"alpha","name":"Alpha","first_year":2006,"last_year":2008,"total_releases":3,
 "franchise_releases":[
   {"release":{"id":42,"alias":"fate","name":{"main":"Fate"},"episodes":[],"members":[],"torrents":[]}},
   {"release":{"id":43,"alias":"fate-zero","name":{"main":"Fate/Zero"},"episodes":[],"members":[],"torrents":[]}},
   {"release":{"id":44,"alias":"apocrypha","name":{"main":"Apocrypha"},"episodes":[],"members":[],"torrents":[]}}]}
""";

// Distinguishable from FRANCHISE_DETAIL_JSON: a late detail completion
// carrying this body must never populate the grid.
private const string LATE_DETAIL_JSON = """
{"id":"alpha","name":"Alpha","franchise_releases":[
   {"release":{"id":99,"alias":"late","name":{"main":"LateRelease"},"episodes":[],"members":[],"torrents":[]}}]}
""";

private const string FRANCHISE_POSTER_URL_PATH = "/franchise-poster.png";

// One valid PNG pixel, served through the loopback server.
private const uint8[] FRANCHISE_POSTER_BYTES = {
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4, 0x89, 0x00, 0x00, 0x00,
    0x0a, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49,
    0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82
};

private class FranchiseEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int list_requests = 0;
    internal int detail_requests = 0;
    internal int image_requests = 0;
    internal string last_list_path = "";
    internal string last_detail_path = "";
    internal string list_response = FRANCHISES_JSON;
    internal uint list_status = 200;
    internal string detail_response = FRANCHISE_DETAIL_JSON;
    internal uint detail_status = 200;
    internal bool delay_list = false;
    internal bool delay_detail = false;
    internal bool delay_image = false;

    internal Soup.ServerMessage? delayed_list = null;
    internal Soup.ServerMessage? delayed_detail = null;
    internal Soup.ServerMessage? delayed_image = null;

    internal FranchiseEndpoints () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Franchises-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~FranchiseEndpoints () {
        release_delayed ();
        server.disconnect ();
    }

    internal string image_url (string path = FRANCHISE_POSTER_URL_PATH) {
        return base_url + path;
    }

    // Replies to the paused requests with their distinguishing payloads.
    internal void release_delayed () {
        if (delayed_list != null) {
            var message = delayed_list;
            delayed_list = null;
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                list_response.data);
            message.unpause ();
        }
        if (delayed_detail != null) {
            var message = delayed_detail;
            delayed_detail = null;
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                detail_response.data);
            message.unpause ();
        }
        if (delayed_image != null) {
            var message = delayed_image;
            delayed_image = null;
            message.set_status (200, null);
            message.set_response ("image/png", Soup.MemoryUse.COPY,
                FRANCHISE_POSTER_BYTES);
            message.unpause ();
        }
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
                                 string path, GLib.HashTable? query) {
        if (message.get_method () != "GET") {
            return;
        }
        if (path.has_prefix ("/franchise-poster")) {
            image_requests++;
            if (delay_image) {
                delay_image = false;
                delayed_image = message;
                message.pause ();
                return;
            }
            message.set_status (200, null);
            message.set_response ("image/png", Soup.MemoryUse.COPY,
                FRANCHISE_POSTER_BYTES);
            return;
        }
        if (path == "/anime/franchises") {
            list_requests++;
            last_list_path = path;
            if (delay_list) {
                delay_list = false;
                delayed_list = message;
                message.pause ();
                return;
            }
            message.set_status (list_status, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                list_response.data);
            return;
        }
        if (path.has_prefix ("/anime/franchises/")) {
            detail_requests++;
            last_detail_path = path;
            if (delay_detail) {
                delay_detail = false;
                delayed_detail = message;
                message.pause ();
                return;
            }
            message.set_status (detail_status, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                detail_response.data);
            return;
        }
        message.set_status (404, null);
    }
}

private FranchiseEndpoints make_endpoints () {
    try {
        return new FranchiseEndpoints ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private Kitsune.ApiClient make_client (FranchiseEndpoints endpoints) {
    var transport = new Kitsune.ApiTransport (endpoints.base_url, "1.0.0");
    return new Kitsune.ApiClient (transport);
}

// Per-test cache roots keep the SearchIndex TTL state and image cache
// hermetic; remove_directory cleans them up afterwards.
private string make_directory (string base_name) {
    try {
        return GLib.DirUtils.make_tmp (
            "kitsune-franchises-%s-XXXXXX".printf (base_name));
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

// GLib.File.delete in this Vala takes no recursive flag, so walk the tree.
private void remove_directory (string path) {
    var file = GLib.File.new_for_path (path);
    try {
        var enumerator = file.enumerate_children (
            GLib.FileAttribute.STANDARD_NAME, 0, null);
        GLib.FileInfo info;
        while ((info = enumerator.next_file (null)) != null) {
            remove_directory (GLib.Path.build_filename (path, info.get_name ()));
        }
    } catch (GLib.Error error) {
    }
    try {
        file.delete (null);
    } catch (GLib.Error error) {
    }
}

private Kitsune.ImageLoader make_image_loader (string directory) {
    var root = GLib.File.new_for_path (directory).get_child ("posters");
    return new Kitsune.ImageLoader (root);
}

// Builds a Library over a private directory. TTL fixtures seed the same
// index.json relative to the wall clock used by Library.search_index.
private Kitsune.Library make_library (string directory) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory,
            "franchises");
        if (!paths.data_dir.query_exists (null)) {
            paths.data_dir.make_directory_with_parents (null);
        }
        return new Kitsune.Library (paths, null, null, null,
            new Kitsune.AtomicFileWriter ());
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

// SearchIndex does not retain its delegate target, so keep the current clock
// alive until the next fixture replaces it.
private ClockedValue? clock_owner = null;

private class ClockedValue : Object {
    public int64 value { get; construct; }
    public ClockedValue (int64 value) {
        Object (value: value);
    }
    public int64 value_of () {
        return value;
    }
}

// A SearchIndex over the Library's own index.json with a fixed clock, so
// fetched_at can be placed deliberately relative to the TTL.
private Kitsune.SearchIndex clocked_index (string directory, int64 clock_value) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory,
            "franchises");
        clock_owner = new ClockedValue (clock_value);
        return new Kitsune.SearchIndex (
            paths.cache_dir.get_child ("index.json"),
            new Kitsune.AtomicFileWriter (), clock_owner.value_of);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private void pump (uint milliseconds = 120) {
    var loop = new GLib.MainLoop (null, false);
    GLib.Timeout.add_once (milliseconds, () => { loop.quit (); });
    loop.run ();
}

// Spin the default main context until the condition holds or the timeout hits.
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

// Drain pending idle callbacks so batched grid appends complete.
private void drain_idles () {
    for (int i = 0; i < 40; i++) {
        pump (5);
    }
}

private Kitsune.ContentGrid? grid_of (Gtk.Widget root) {
    if (root is Kitsune.ContentGrid) {
        return (Kitsune.ContentGrid) root;
    }
    var child = root.get_first_child ();
    while (child != null) {
        var found = grid_of (child);
        if (found != null) {
            return found;
        }
        child = child.get_next_sibling ();
    }
    return null;
}

private bool grid_has_error (Kitsune.ContentGrid grid) {
    return find_label (grid, "Failed to load content") != null;
}

private Gtk.Widget? find_label (Gtk.Widget root, string text) {
    if (root is Gtk.Label && ((Gtk.Label) root).get_label () == text) {
        return root;
    }
    var child = root.get_first_child ();
    while (child != null) {
        var found = find_label (child, text);
        if (found != null) {
            return found;
        }
        child = child.get_next_sibling ();
    }
    return null;
}

private Gtk.Widget? find_button (Gtk.Widget root, string label) {
    if (root is Gtk.Button && ((Gtk.Button) root).get_label () == label) {
        return root;
    }
    var child = root.get_first_child ();
    while (child != null) {
        var found = find_button (child, label);
        if (found != null) {
            return found;
        }
        child = child.get_next_sibling ();
    }
    return null;
}

private Gtk.FlowBox flowbox_of (Kitsune.ContentGrid grid) {
    var flowbox = find_flowbox (grid.get_scrolled_window ());
    assert (flowbox != null);
    return flowbox;
}

private Gtk.FlowBox? find_flowbox (Gtk.Widget root) {
    if (root is Gtk.FlowBox) {
        return (Gtk.FlowBox) root;
    }
    var child = root.get_first_child ();
    while (child != null) {
        var found = find_flowbox (child);
        if (found != null) {
            return found;
        }
        child = child.get_next_sibling ();
    }
    return null;
}

private int flowbox_children (Kitsune.ContentGrid grid) {
    var flowbox = flowbox_of (grid);
    int count = 0;
    var child = flowbox.get_first_child ();
    while (child != null) {
        count++;
        child = child.get_next_sibling ();
    }
    return count;
}

private string[] card_names (Kitsune.ContentGrid grid) {
    string[] names = {};
    var flowbox = flowbox_of (grid);
    var child = flowbox.get_first_child ();
    while (child != null) {
        var card = (Gtk.FlowBoxChild) child;
        names += ((Kitsune.FranchiseCard) card).title_text ();
        child = child.get_next_sibling ();
    }
    return names;
}

// The nested view owns its own ContentGrid, so the retry button in its error
// state must reach FranchiseReleasesView.retry, not the outer grid.
private void click_retry (Kitsune.ContentGrid grid) {
    var button = find_button (grid, "Retry");
    assert (button != null);
    ((Gtk.Button) button).clicked ();
}

private void test_cache_first_render_and_index_update () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("cache");
    var library = make_library (directory);
    var client = make_client (endpoints);
    var loader = make_image_loader (directory);
    var view = new Kitsune.FranchisesView (client, loader, library);
    var host = new Gtk.Window ();
    host.set_child (view);
    host.present ();
    view.refresh ();
    assert (spin_until (() => endpoints.list_requests >= 1, 3000));
    pump ();
    var grid = grid_of (view);
    assert (grid != null);
    assert (endpoints.last_list_path == "/anime/franchises");
    drain_idles ();
    assert (flowbox_children (grid) == 3);
    var names = card_names (grid);
    assert (names[0] == "Alpha");
    assert (names[1] == "Mid");
    assert (names[2] == "Zeta");
    // Index updated after the successful fetch.
    assert (library.search_index.get_franchises () != null);
    host.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private void test_fresh_cache_no_request () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("fresh");
    Kitsune.Franchise[] cached = {};
    var preloaded = new Kitsune.Franchise ();
    preloaded.id = "cached";
    preloaded.name = "Cached";
    cached += preloaded;
    int64 now = GLib.get_real_time () / 1000000;
    make_library (directory);
    try {
        clocked_index (directory, now - 100).update_franchises (cached);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    assert (clocked_index (directory, now).get_franchises () != null);
    var reloaded = make_library (directory);
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (directory), reloaded);
    var host = new Gtk.Window ();
    host.set_child (view);
    host.present ();
    assert (spin_until (() => flowbox_children (grid_of (view)) == 1, 3000));
    pump ();
    assert (endpoints.list_requests == 0);
    var grid = grid_of (view);
    assert (grid != null);
    assert (card_names (grid)[0] == "Cached");
    host.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

// The stale case must prove a real refetch: the cached entry is older than
// the TTL, the request goes out and the index is refreshed.
private void test_stale_cache_refreshes () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("stale");
    endpoints.delay_list = true;
    Kitsune.Franchise[] cached = {};
    var preloaded = new Kitsune.Franchise ();
    preloaded.id = "old";
    preloaded.name = "Old";
    cached += preloaded;
    int64 now = GLib.get_real_time () / 1000000;
    make_library (directory);
    try {
        clocked_index (directory, now - 100000).update_franchises (cached);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    assert (clocked_index (directory, now).get_franchises () == null);
    var reloaded = make_library (directory);
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (directory), reloaded);
    var host = new Gtk.Window ();
    host.set_child (view);
    host.present ();
    var grid = grid_of (view);
    assert (grid != null);
    assert (spin_until (() => endpoints.list_requests == 1 && flowbox_children (grid) == 1));
    assert (card_names (grid)[0] == "Old");
    endpoints.release_delayed ();
    assert (spin_until (() => flowbox_children (grid) == 3));
    assert (endpoints.list_requests == 1);
    // The refreshed index now holds the fetched entries and a fresh stamp.
    var refreshed = reloaded.search_index.get_franchises ();
    assert (refreshed != null);
    assert (refreshed.length == 3);
    host.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private void test_explicit_refresh_keeps_cache_on_failure () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("explicit");
    var library = make_library (directory);
    var cached = new Kitsune.Franchise () { id = "cached", name = "Cached" };
    try {
        library.search_index.update_franchises ({cached});
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (directory), library);
    var host = new Gtk.Window ();
    host.set_child (view);
    host.present ();
    var grid = grid_of (view);
    assert (spin_until (() => flowbox_children (grid) == 1));
    assert (endpoints.list_requests == 0);
    endpoints.list_status = 503;
    view.refresh ();
    assert (spin_until (() => grid_has_error (grid), 1500));
    assert (endpoints.list_requests == 1 && card_names (grid)[0] == "Cached");
    assert (library.search_index.get_franchises ()[0].name == "Cached");
    endpoints.list_status = 200;
    endpoints.list_response = "{}";
    click_retry (grid);
    assert (spin_until (() => endpoints.list_requests == 2 && grid_has_error (grid)));
    assert (card_names (grid)[0] == "Cached");
    endpoints.list_response = FRANCHISES_JSON;
    click_retry (grid);
    assert (spin_until (() => flowbox_children (grid) == 3));
    assert (endpoints.list_requests == 3 && !grid_has_error (grid));
    assert (library.search_index.get_franchises ().length == 3);
    host.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private void test_empty_and_error_retry () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("empty");
    endpoints.list_response = EMPTY_FRANCHISES_JSON;
    var library = make_library (directory);
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (directory), library);
    var host = new Gtk.Window ();
    host.set_child (view);
    host.present ();
    view.refresh ();
    pump ();
    assert (endpoints.list_requests == 1);
    assert (flowbox_children (grid_of (view)) == 0);
    endpoints.list_status = 500;
    endpoints.list_response = "[]";
    view.refresh ();
    pump ();
    assert (endpoints.list_requests == 2);
    var grid = grid_of (view);
    assert (grid != null);
    assert (grid_has_error (grid));
    endpoints.list_status = 200;
    endpoints.list_response = FRANCHISES_JSON;
    click_retry (grid);
    pump ();
    assert (endpoints.list_requests == 3);
    assert (flowbox_children (grid_of (view)) == 3);
    host.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private void test_typed_activation_and_detail_fetch () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("activate");
    var library = make_library (directory);
    assert (library.set_membership ("favorites", 42, true));
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (directory), library);
    var host = new Gtk.Window ();
    host.set_child (view);
    host.present ();
    view.refresh ();
    assert (spin_until (() => flowbox_children (grid_of (view)) == 3));
    Kitsune.Release? activated = null;
    view.release_activated.connect ((release) => { activated = release; });
    // Activate the "Alpha" card through the real FlowBox activation signal.
    var grid = grid_of (view);
    var flowbox = flowbox_of (grid);
    GLib.Signal.emit_by_name (flowbox, "child-activated",
                              flowbox.get_first_child ());
    assert (view.in_releases);
    assert (view.current_item_name == "Alpha");
    assert (spin_until (() => endpoints.detail_requests == 1));
    assert (endpoints.last_detail_path == "/anime/franchises/alpha");
    var nested = view.franchise_releases_view ();
    assert (nested != null);
    assert (spin_until (() => flowbox_children (grid_of (nested)) == 3));
    // Release activation from the nested grid.
    var nested_grid = grid_of (nested);
    var nested_flowbox = flowbox_of (nested_grid);
    assert (find_label (nested_flowbox.get_first_child (), "⭐") != null);
    GLib.Signal.emit_by_name (nested_flowbox, "child-activated",
                              nested_flowbox.get_first_child ());
    assert (activated != null);
    assert (activated.id == 42);
    view.go_back ();
    assert (!view.in_releases);
    assert (view.current_item_name == "");
    host.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private void test_detached_detail_does_not_forward () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("detach");
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (directory), make_library (directory));
    var host = new Gtk.Window ();
    host.set_child (view);
    host.present ();
    var grid = grid_of (view);
    var flowbox = flowbox_of (grid);
    assert (spin_until (() => flowbox_children (grid) == 3));
    int forwarded = 0;
    view.release_activated.connect (() => { forwarded++; });
    endpoints.delay_detail = true;
    GLib.Signal.emit_by_name (flowbox, "child-activated", flowbox.get_first_child ());
    assert (spin_until (() => endpoints.delayed_detail != null));
    var first = view.franchise_releases_view () as Kitsune.FranchiseReleasesView;
    var request = first.fetch_cancellable_snapshot ();
    view.go_back ();
    assert (request.is_cancelled ());
    assert (!view.in_releases && view.franchise_releases_view () == null);
    first.release_activated (new Kitsune.Release ());
    assert (forwarded == 0);
    GLib.Signal.emit_by_name (flowbox, "child-activated", flowbox.get_first_child ());
    var second = view.franchise_releases_view ();
    assert (spin_until (() => flowbox_children (grid_of (second)) == 3));
    assert (endpoints.detail_requests == 2);
    endpoints.detail_response = LATE_DETAIL_JSON;
    endpoints.release_delayed ();
    pump ();
    assert (flowbox_children (grid_of (first)) == 0);
    assert (release_names (grid_of (second))[0] == "Fate");
    second.release_activated (new Kitsune.Release ());
    assert (forwarded == 1);
    // Replacing a nested view must revoke its activation signal as well.
    GLib.Signal.emit_by_name (flowbox, "child-activated", flowbox.get_first_child ());
    second.release_activated (new Kitsune.Release ());
    assert (forwarded == 1);
    var third = view.franchise_releases_view () as Kitsune.FranchiseReleasesView;
    var pending = third.fetch_cancellable_snapshot ();
    host.set_child (null);
    view.dispose ();
    assert (pending.is_cancelled ());
    third.release_activated (new Kitsune.Release ());
    assert (forwarded == 1);
    host.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private void test_abandoned_views_cancel_inflight () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("lifetime");
    var client = make_client (endpoints);
    var loader = make_image_loader (directory);
    endpoints.delay_list = true;
    Kitsune.FranchisesView? view = new Kitsune.FranchisesView (client, loader, make_library (directory));
    var list_ref = GLib.WeakRef (view);
    var list_cancel = view.fetch_cancellable_snapshot ();
    assert (spin_until (() => endpoints.delayed_list != null));
    view = null;
    assert (spin_until (() => list_ref.get () == null, 1000));
    assert (list_cancel.is_cancelled ());
    endpoints.release_delayed ();

    endpoints.delay_detail = true;
    var franchise = new Kitsune.Franchise () { id = "alpha", name = "Alpha" };
    Kitsune.FranchiseReleasesView? detail = new Kitsune.FranchiseReleasesView (franchise, client, loader);
    var detail_ref = GLib.WeakRef (detail);
    var detail_cancel = detail.fetch_cancellable_snapshot ();
    assert (spin_until (() => endpoints.delayed_detail != null));
    detail = null;
    assert (spin_until (() => detail_ref.get () == null, 1000));
    assert (detail_cancel.is_cancelled ());
    endpoints.release_delayed ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private void test_detail_refresh_keeps_cards_on_error () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("detail-refresh");
    var franchise = new Kitsune.Franchise () { id = "alpha", name = "Alpha" };
    var detail = new Kitsune.FranchiseReleasesView (franchise,
        make_client (endpoints), make_image_loader (directory));
    var host = new Gtk.Window ();
    host.set_child (detail);
    host.present ();
    var grid = grid_of (detail);
    assert (spin_until (() => flowbox_children (grid) == 3));
    endpoints.detail_status = 503;
    detail.refresh ();
    assert (spin_until (() => grid_has_error (grid)));
    assert (flowbox_children (grid) == 3);
    endpoints.detail_status = 200;
    endpoints.detail_response = LATE_DETAIL_JSON;
    click_retry (grid);
    assert (spin_until (() => flowbox_children (grid) == 1));
    assert (release_names (grid)[0] == "LateRelease");
    assert (endpoints.detail_requests == 3);
    host.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private void test_failed_refresh_before_map_retains_pending_batch () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("preloaded-refresh");
    var franchise = new Kitsune.Franchise () { id = "alpha", name = "Alpha" };
    Kitsune.Release[] cached = {};
    for (int id = 1; id <= 7; id++) {
        cached += new Kitsune.Release () { id = id, alias = "pre-%d".printf (id) };
    }
    franchise.releases = cached;
    var view = new Kitsune.FranchiseReleasesView (franchise,
        make_client (endpoints), make_image_loader (directory));
    endpoints.detail_status = 503;
    view.refresh ();
    var grid = grid_of (view);
    assert (spin_until (() => grid_has_error (grid)));
    var window = new Gtk.Window ();
    window.set_child (view);
    window.present ();
    assert (spin_until (() => flowbox_children (grid) == cached.length, 1000));
    assert (grid_has_error (grid));
    endpoints.detail_status = 200;
    click_retry (grid);
    assert (spin_until (() => flowbox_children (grid) == 3 && !grid_has_error (grid)));
    window.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private void test_preloaded_releases_skip_detail () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("preloaded");
    var franchise = new Kitsune.Franchise ();
    franchise.id = "pre";
    franchise.name = "Preloaded";
    Kitsune.Release release;
    try {
        release = new Kitsune.Release.from_json (json_node (
            """{"id":7,"alias":"pre","name":{"main":"Pre"},"episodes":[],"members":[],"torrents":[]}"""));
    } catch (Kitsune.CoreError error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
    Kitsune.Release[] preloaded = {};
    preloaded += release;
    franchise.releases = preloaded;
    var view = new Kitsune.FranchiseReleasesView (franchise,
        make_client (endpoints), make_image_loader (directory));
    var window = new Gtk.Window ();
    window.set_child (view);
    window.present ();
    assert (spin_until (() => flowbox_children (grid_of (view)) == 1));
    assert (endpoints.detail_requests == 0);
    window.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private void test_populate_once_and_refresh_generation () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("populate");
    var franchise = new Kitsune.Franchise ();
    franchise.id = "alpha";
    franchise.name = "Alpha";
    var view = new Kitsune.FranchiseReleasesView (franchise,
        make_client (endpoints), make_image_loader (directory));
    var window = new Gtk.Window ();
    window.set_child (view);
    window.present ();
    pump ();
    assert (endpoints.detail_requests == 1);
    drain_idles ();
    assert (flowbox_children (grid_of (view)) == 3);
    // A second refresh repopulates from scratch, never doubling cards.
    view.refresh ();
    assert (spin_until (() => endpoints.detail_requests == 2));
    assert (spin_until (() => flowbox_children (grid_of (view)) == 3));
    window.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private void test_detail_error_and_retry () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("detail-error");
    endpoints.detail_status = 503;
    var franchise = new Kitsune.Franchise ();
    franchise.id = "alpha";
    franchise.name = "Alpha";
    var view = new Kitsune.FranchiseReleasesView (franchise,
        make_client (endpoints), make_image_loader (directory));
    var window = new Gtk.Window ();
    window.set_child (view);
    window.present ();
    pump ();
    var grid = grid_of (view);
    assert (grid_has_error (grid));
    endpoints.detail_status = 200;
    // The nested grid's own retry button must reach its retry().
    click_retry (grid);
    assert (spin_until (() => endpoints.detail_requests == 2));
    assert (spin_until (() => flowbox_children (grid_of (view)) == 3));
    window.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

// The late detail reply carries a distinguishable body; the grid must still
// show exactly the three cards from the winning request.
private void test_late_completion_is_inert () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("late");
    endpoints.delay_detail = true;
    var franchise = new Kitsune.Franchise ();
    franchise.id = "alpha";
    franchise.name = "Alpha";
    var view = new Kitsune.FranchiseReleasesView (franchise,
        make_client (endpoints), make_image_loader (directory));
    var window = new Gtk.Window ();
    window.set_child (view);
    window.present ();
    pump ();
    assert (endpoints.detail_requests == 1);
    // Refresh replaces the in-flight detail request; the late one must not
    // populate the grid.
    view.refresh ();
    assert (spin_until (() => endpoints.detail_requests == 2));
    assert (spin_until (() => flowbox_children (grid_of (view)) == 3));
    endpoints.detail_response = LATE_DETAIL_JSON;
    endpoints.release_delayed ();
    pump ();
    drain_idles ();
    assert (flowbox_children (grid_of (view)) == 3);
    var names = release_names (grid_of (view));
    assert (names[0] == "Fate");
    window.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private string[] release_names (Kitsune.ContentGrid grid) {
    string[] names = {};
    var flowbox = flowbox_of (grid);
    var child = flowbox.get_first_child ();
    while (child != null) {
        var card = (Kitsune.ReleaseCard) child;
        names += card.release.name.main;
        child = child.get_next_sibling ();
    }
    return names;
}

private void test_list_refresh_late_completion_is_inert () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("late-list");
    endpoints.delay_list = true;
    var library = make_library (directory);
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (directory), library);
    var host = new Gtk.Window ();
    host.set_child (view);
    host.present ();
    view.refresh ();
    assert (spin_until (() => endpoints.list_requests == 1));
    view.refresh ();
    assert (spin_until (() => endpoints.list_requests == 2));
    assert (spin_until (() => flowbox_children (grid_of (view)) == 3));
    endpoints.list_response = LATE_FRANCHISES_JSON;
    endpoints.release_delayed ();
    pump ();
    drain_idles ();
    var names = card_names (grid_of (view));
    assert (names.length == 3);
    assert (names[0] == "Alpha");
    host.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

// Dispose must cancel the in-flight list request (observable through the
// cancellable snapshot) and the late reply must not reach the grid.
private void test_dispose_cancels_list_fetch () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("dispose");
    endpoints.delay_list = true;
    var library = make_library (directory);
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (directory), library);
    view.refresh ();
    pump ();
    assert (endpoints.list_requests == 1);
    var cancellable = view.fetch_cancellable_snapshot ();
    assert (cancellable != null);
    // Capture the grid before dispose: the view leaves the tree afterwards.
    var grid = grid_of (view);
    view.dispose ();
    assert (cancellable.is_cancelled ());
    assert (view.fetch_cancellable_snapshot () == null);
    pump ();
    endpoints.list_response = LATE_FRANCHISES_JSON;
    endpoints.release_delayed ();
    pump ();
    assert (flowbox_children (grid) == 0);
    endpoints.server.disconnect ();
    remove_directory (directory);
}

// Dispose must cancel the in-flight detail request too.
private void test_dispose_cancels_detail_fetch () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("dispose-detail");
    endpoints.delay_detail = true;
    var franchise = new Kitsune.Franchise ();
    franchise.id = "alpha";
    franchise.name = "Alpha";
    var view = new Kitsune.FranchiseReleasesView (franchise,
        make_client (endpoints), make_image_loader (directory));
    var window = new Gtk.Window ();
    window.set_child (view);
    window.present ();
    pump ();
    assert (endpoints.detail_requests == 1);
    var cancellable = view.fetch_cancellable_snapshot ();
    assert (cancellable != null);
    window.set_child (null);
    view.dispose ();
    assert (cancellable.is_cancelled ());
    assert (view.fetch_cancellable_snapshot () == null);
    endpoints.detail_response = LATE_DETAIL_JSON;
    endpoints.release_delayed ();
    pump ();
    window.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

// The shared loader serves the second card from memory, and a delayed image
// completion cannot update a card after disposal.
private void test_card_image_lifetime () {
    var endpoints = make_endpoints ();
    string? previous_media_base = GLib.Environment.get_variable ("KITSUNE_MEDIA_BASE_URL");
    GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", endpoints.base_url, true);
    var directory = make_directory ("card-image");
    var loader = make_image_loader (directory);
    var franchise = new Kitsune.Franchise ();
    franchise.id = "img";
    franchise.name = "Img";
    franchise.image = endpoints.image_url ();
    var card = new Kitsune.FranchiseCard (franchise, loader);
    var flowbox = new Gtk.FlowBox ();
    flowbox.append (card);
    var window = new Gtk.Window ();
    window.set_child (flowbox);
    window.present ();
    assert (spin_until (() => card.poster_loaded ()));
    assert (endpoints.image_requests == 1);
    var second = new Kitsune.FranchiseCard (franchise, loader);
    flowbox.remove (card);
    flowbox.append (second);
    assert (spin_until (() => second.poster_loaded ()));
    pump ();
    assert (endpoints.image_requests == 1);

    var late = new Kitsune.Franchise ();
    late.id = "late-image";
    late.name = "Late image";
    late.image = endpoints.image_url ("/franchise-poster-late.png");
    endpoints.delay_image = true;
    var late_card = new Kitsune.FranchiseCard (late, loader);
    flowbox.remove (second);
    flowbox.append (late_card);
    assert (spin_until (() => endpoints.image_requests == 2));
    assert (!late_card.poster_loaded ());
    flowbox.remove (late_card);
    late_card.dispose ();
    endpoints.release_delayed ();
    pump ();
    assert (late_card.image_update_count () == 0);
    assert (endpoints.image_requests == 2);
    window.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
    if (previous_media_base == null) {
        GLib.Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
    } else {
        GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", previous_media_base, true);
    }
}


// The card layout must match the 1.0.0 franchise_card.blp template: 180x250
// poster inside a clamped overlay, 6px margins/spacing, heading title and
// caption subtitle inside a fixed 60px title area.
private void test_card_layout_matches_template () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("layout");
    var loader = make_image_loader (directory);
    var franchise = new Kitsune.Franchise ();
    franchise.id = "layout";
    franchise.name = "Layout";
    franchise.first_year = 2006;
    franchise.last_year = 2008;
    franchise.total_releases = 3;
    var card = new Kitsune.FranchiseCard (franchise, loader);

    // The blueprint puts margins, width and spacing on the card's root box.
    var root = card.get_first_child () as Gtk.Box;
    assert (root != null);
    assert (root.get_margin_start () == 6);
    assert (root.get_margin_end () == 6);
    assert (root.get_margin_top () == 6);
    assert (root.get_margin_bottom () == 6);
    assert (root.width_request == 180);
    assert (root.get_orientation () == Gtk.Orientation.VERTICAL);
    assert (root.get_spacing () == 6);

    var media_clamp = root.get_first_child () as Adw.Clamp;
    assert (media_clamp != null);
    assert (media_clamp.get_maximum_size () == 180);
    assert (media_clamp.get_valign () == Gtk.Align.START);
    var overlay = media_clamp.get_child () as Gtk.Overlay;
    assert (overlay != null);
    assert (overlay.width_request == 180);
    assert (overlay.height_request == 250);
    var ambilight = overlay.get_child () as Gtk.Picture;
    assert (ambilight != null);
    assert (ambilight.has_css_class ("card-ambilight"));
    assert (!ambilight.can_target);
    var picture = ambilight.get_next_sibling () as Gtk.Picture;
    assert (picture != null);
    assert (picture.width_request == 180);
    assert (picture.height_request == 250);
    assert (picture.get_content_fit () == Gtk.ContentFit.COVER);
    assert (picture.has_css_class ("card"));
    assert (picture.has_css_class ("card-hover-glow"));

    // The shared helper adds the ambilight below the original poster and overlays.
    var first_overlay = picture.get_next_sibling ();
    assert (first_overlay is Gtk.Image);
    var placeholder_image = first_overlay as Gtk.Image;
    assert (placeholder_image.get_icon_name ()
        == "net.armatik.Kitsune.image-missing-symbolic");
    assert (placeholder_image.get_pixel_size () == 48);
    assert (placeholder_image.get_halign () == Gtk.Align.CENTER);
    assert (placeholder_image.get_valign () == Gtk.Align.CENTER);
    assert (placeholder_image.get_visible ());
    assert (placeholder_image.has_css_class ("dim-label"));
    var second_overlay = first_overlay.get_next_sibling ();
    assert (second_overlay is Adw.Spinner);
    assert (second_overlay.get_next_sibling () == null);

    var title_clamp = root.get_last_child () as Adw.Clamp;
    assert (title_clamp != null);
    assert (title_clamp.get_maximum_size () == 180);
    assert (title_clamp.get_valign () == Gtk.Align.START);
    var title_box = title_clamp.get_child () as Gtk.Box;
    assert (title_box != null);
    assert (title_box.height_request == 60);
    var title_label = title_box.get_first_child () as Gtk.Label;
    assert (title_label != null);
    assert (title_label.get_label () == "Layout");
    assert (title_label.get_wrap ());
    assert (title_label.get_max_width_chars () == 14);
    assert (title_label.get_lines () == 2);
    assert (title_label.get_ellipsize () == Pango.EllipsizeMode.END);
    assert (title_label.get_xalign () == 0);
    assert (title_label.get_valign () == Gtk.Align.START);
    assert (title_label.has_css_class ("heading"));
    var subtitle_label = title_box.get_last_child () as Gtk.Label;
    assert (subtitle_label != null);
    assert (subtitle_label.get_label () == "2006–2008 / 3 titles");
    assert (subtitle_label.get_xalign () == 0);
    assert (subtitle_label.get_ellipsize () == Pango.EllipsizeMode.END);
    assert (subtitle_label.get_max_width_chars () == 18);
    assert (subtitle_label.get_valign () == Gtk.Align.START);
    assert (subtitle_label.get_visible ());
    assert (subtitle_label.has_css_class ("dim-label"));
    assert (subtitle_label.has_css_class ("caption"));

    card.dispose ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}


private void test_narrow_forwarding () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("narrow");
    var library = make_library (directory);
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (directory), library);
    var host = new Gtk.Window ();
    host.set_default_size (420, 700);
    host.set_child (view);
    view.set_narrow (true);
    host.present ();
    view.refresh ();
    var grid = grid_of (view);
    var flowbox = flowbox_of (grid);
    assert (flowbox.get_max_children_per_line () == 2);
    assert (spin_until (() => flowbox_children (grid) == 3 && flowbox.get_last_child ().get_width () > 0));
    var first = flowbox.get_first_child ();
    var second = first.get_next_sibling ();
    assert (first.get_first_child ().width_request == 150);
    Gtk.Allocation one, two, three;
    first.get_allocation (out one);
    second.get_allocation (out two);
    flowbox.get_last_child ().get_allocation (out three);
    assert (one.y == two.y && three.y > one.y);
    view.set_narrow (false);
    assert (flowbox.get_max_children_per_line () == 6);
    assert (first.get_first_child ().width_request == 180);
    host.destroy ();
    endpoints.server.disconnect ();
    remove_directory (directory);
}

private Json.Node json_node (string text) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (text);
        return parser.get_root ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();
    Test.add_func ("/franchises/refresh-keeps-cards", test_explicit_refresh_keeps_cache_on_failure);
    Test.add_func ("/franchises/detail-refresh-keeps-cards", test_detail_refresh_keeps_cards_on_error);
    Test.add_func ("/franchises/detached-detail", test_detached_detail_does_not_forward);
    Test.add_func ("/franchises/abandoned-views", test_abandoned_views_cancel_inflight);
    Test.add_func ("/franchises/preloaded-failed-refresh", test_failed_refresh_before_map_retains_pending_batch);
    Test.add_func ("/franchises/cache-first-render",
        test_cache_first_render_and_index_update);
    Test.add_func ("/franchises/fresh-cache-no-request",
        test_fresh_cache_no_request);
    Test.add_func ("/franchises/stale-cache-refreshes",
        test_stale_cache_refreshes);
    Test.add_func ("/franchises/empty-and-error-retry",
        test_empty_and_error_retry);
    Test.add_func ("/franchises/typed-activation",
        test_typed_activation_and_detail_fetch);
    Test.add_func ("/franchises/preloaded-skips-detail",
        test_preloaded_releases_skip_detail);
    Test.add_func ("/franchises/populate-once",
        test_populate_once_and_refresh_generation);
    Test.add_func ("/franchises/detail-error-retry",
        test_detail_error_and_retry);
    Test.add_func ("/franchises/late-completion-inert",
        test_late_completion_is_inert);
    Test.add_func ("/franchises/list-refresh-late-completion-inert",
        test_list_refresh_late_completion_is_inert);
    Test.add_func ("/franchises/dispose-cancels",
        test_dispose_cancels_list_fetch);
    Test.add_func ("/franchises/dispose-cancels-detail",
        test_dispose_cancels_detail_fetch);
    Test.add_func ("/franchises/card-image-lifetime",
        test_card_image_lifetime);
    Test.add_func ("/franchises/card-layout",
        test_card_layout_matches_template);
    Test.add_func ("/franchises/narrow",
        test_narrow_forwarding);
    return Test.run ();
}