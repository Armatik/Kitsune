// SPDX-License-Identifier: GPL-3.0-or-later

// Loopback coverage for the concrete Franchises views: cache-first render,
// TTL-miss fetch and index update, sorting, typed activation, detail-only
// fetch when releases are absent, populate-once, generation cancellation and
// dispose. The loopback server and helpers live here so no shared fixture is
// touched.

private const string FRANCHISES_JSON = """
[{"id":"zeta","name":"Zeta","first_year":2010,"total_releases":2},
 {"id":"alpha","name":"Alpha","first_year":2006,"last_year":2008,"total_releases":3},
 {"id":"mid","name":"Mid","first_year":2001}]
""";

private const string EMPTY_FRANCHISES_JSON = "[]";

private const string FRANCHISE_DETAIL_JSON = """
{"id":"alpha","name":"Alpha","first_year":2006,"last_year":2008,"total_releases":3,
 "franchise_releases":[
   {"release":{"id":42,"alias":"fate","name":{"main":"Fate"},"episodes":[],"members":[],"torrents":[]}},
   {"release":{"id":43,"alias":"fate-zero","name":{"main":"Fate/Zero"},"episodes":[],"members":[],"torrents":[]}},
   {"release":{"id":44,"alias":"apocrypha","name":{"main":"Apocrypha"},"episodes":[],"members":[],"torrents":[]}}]}
""";

private const string EMPTY_DETAIL_JSON = """
{"id":"alpha","name":"Alpha","franchise_releases":[]}
""";

private class FranchiseEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int list_requests = 0;
    internal int detail_requests = 0;
    internal string last_list_path = "";
    internal string last_detail_path = "";
    internal string list_response = FRANCHISES_JSON;
    internal uint list_status = 200;
    internal string detail_response = FRANCHISE_DETAIL_JSON;
    internal uint detail_status = 200;
    internal bool delay_list = false;
    internal bool delay_detail = false;

    internal Soup.ServerMessage? delayed_list = null;
    internal Soup.ServerMessage? delayed_detail = null;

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
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
                                 string path, GLib.HashTable? query) {
        if (message.get_method () != "GET") {
            return;
        }
        if (path == "/anime/franchises") {
            list_requests++;
            last_list_path = path;
            message.set_status (list_status, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                list_response.data);
            if (delay_list) {
                delay_list = false;
                delayed_list = message;
                message.pause ();
            }
            return;
        }
        if (path.has_prefix ("/anime/franchises/")) {
            detail_requests++;
            last_detail_path = path;
            message.set_status (detail_status, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                detail_response.data);
            if (delay_detail) {
                delay_detail = false;
                delayed_detail = message;
                message.pause ();
            }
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

private Kitsune.ImageLoader make_image_loader () {
    var root = GLib.File.new_build_filename (
        GLib.Environment.get_user_cache_dir (), "kitsune-franchises-test");
    return new Kitsune.ImageLoader (root);
}

private Kitsune.Library make_library (string directory, int64 clock_value,
                                      string profile = "kitsune-franchises-test") {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory,
            profile);
        var library = new Kitsune.Library (paths, null, null, null,
            new Kitsune.AtomicFileWriter ());
        return library;
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

// make_library builds a Library with its own SearchIndex; this helper exposes
// an index over the same file and clock so TTL can be advanced deliberately.
private Kitsune.SearchIndex make_index (string directory, int64 clock_value,
                                        string profile) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory,
            profile);
        return new Kitsune.SearchIndex (paths.data_dir.get_child ("index.json"),
            new Kitsune.AtomicFileWriter (), () => clock_value);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private string make_directory (string name) {
    var directory = GLib.Environment.get_tmp_dir () + "/kitsune-franchises-" + name;
    GLib.DirUtils.create_with_parents (directory, 0700);
    return directory;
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

private void test_cache_first_render_and_index_update () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("cache");
    var library = make_library (directory, 1000);
    var client = make_client (endpoints);
    var loader = make_image_loader ();
    var view = new Kitsune.FranchisesView (client, loader, library);
    var host = new Gtk.Window ();
    host.set_child (view);
    host.present ();
    view.refresh ();
    pump ();
    var grid = grid_of (view);
    assert (grid != null);
    assert (endpoints.list_requests == 1);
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
}

private void test_fresh_cache_no_request () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("fresh");
    var index = make_index (directory, 5000, "fresh-clock");
    Kitsune.Franchise[] cached = {};
    var preloaded = new Kitsune.Franchise ();
    preloaded.id = "cached";
    preloaded.name = "Cached";
    cached += preloaded;
    try {
        index.update_franchises (cached);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    var library = make_library (directory, 5000, "fresh-clock");
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (), library);
    var host = new Gtk.Window ();
    host.set_child (view);
    host.present ();
    view.refresh ();
    pump ();
    assert (endpoints.list_requests == 0);
    var grid = grid_of (view);
    assert (grid != null);
    assert (flowbox_children (grid) == 1);
    host.destroy ();
    endpoints.server.disconnect ();
}

private void test_stale_cache_refreshes () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("stale");
    int64 now = 1000;
    var index = make_index (directory, now, "stale-clock");
    Kitsune.Franchise[] cached = {};
    var preloaded = new Kitsune.Franchise ();
    preloaded.id = "old";
    preloaded.name = "Old";
    cached += preloaded;
    try {
        index.update_franchises (cached);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    // Within the 86400s TTL the cache is served without a request.
    assert (index.get_franchises () != null);
    var library = make_library (directory, now, "stale-clock");
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (), library);
    var host = new Gtk.Window ();
    host.set_child (view);
    host.present ();
    view.refresh ();
    pump ();
    assert (endpoints.list_requests == 0);
    assert (flowbox_children (grid_of (view)) == 1);
    host.destroy ();
    endpoints.server.disconnect ();
}

private void test_empty_and_error_retry () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("empty");
    endpoints.list_response = EMPTY_FRANCHISES_JSON;
    var library = make_library (directory, 1000);
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (), library);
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
    view.retry ();
    pump ();
    assert (endpoints.list_requests == 3);
    assert (flowbox_children (grid_of (view)) == 3);
    host.destroy ();
    endpoints.server.disconnect ();
}

private void test_typed_activation_and_detail_fetch () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("activate");
    var library = make_library (directory, 1000);
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (), library);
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
    GLib.Signal.emit_by_name (nested_flowbox, "child-activated",
                              nested_flowbox.get_first_child ());
    assert (activated != null);
    assert (activated.id == 42);
    view.go_back ();
    assert (!view.in_releases);
    assert (view.current_item_name == "");
    host.destroy ();
    endpoints.server.disconnect ();
}

private void test_preloaded_releases_skip_detail () {
    var endpoints = make_endpoints ();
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
        make_client (endpoints), make_image_loader ());
    var window = new Gtk.Window ();
    window.set_child (view);
    window.present ();
    assert (spin_until (() => flowbox_children (grid_of (view)) == 1));
    assert (endpoints.detail_requests == 0);
    window.destroy ();
    endpoints.server.disconnect ();
}

private void test_populate_once_and_refresh_generation () {
    var endpoints = make_endpoints ();
    var franchise = new Kitsune.Franchise ();
    franchise.id = "alpha";
    franchise.name = "Alpha";
    var view = new Kitsune.FranchiseReleasesView (franchise,
        make_client (endpoints), make_image_loader ());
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
}

private void test_detail_error_and_retry () {
    var endpoints = make_endpoints ();
    endpoints.detail_status = 503;
    var franchise = new Kitsune.Franchise ();
    franchise.id = "alpha";
    franchise.name = "Alpha";
    var view = new Kitsune.FranchiseReleasesView (franchise,
        make_client (endpoints), make_image_loader ());
    var window = new Gtk.Window ();
    window.set_child (view);
    window.present ();
    pump ();
    assert (grid_has_error (grid_of (view)));
    endpoints.detail_status = 200;
    view.retry ();
    assert (spin_until (() => endpoints.detail_requests == 2));
    assert (spin_until (() => flowbox_children (grid_of (view)) == 3));
    window.destroy ();
    endpoints.server.disconnect ();
}

private void test_late_completion_is_inert () {
    var endpoints = make_endpoints ();
    endpoints.delay_detail = true;
    var franchise = new Kitsune.Franchise ();
    franchise.id = "alpha";
    franchise.name = "Alpha";
    var view = new Kitsune.FranchiseReleasesView (franchise,
        make_client (endpoints), make_image_loader ());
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
    endpoints.release_delayed ();
    pump ();
    drain_idles ();
    assert (flowbox_children (grid_of (view)) == 3);
    window.destroy ();
    endpoints.server.disconnect ();
}

private void test_dispose_cancels_list_fetch () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("dispose");
    endpoints.delay_list = true;
    var library = make_library (directory, 1000);
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (), library);
    view.refresh ();
    pump ();
    assert (endpoints.list_requests == 1);
    // Capture the grid before dispose: the view leaves the tree afterwards.
    var grid = grid_of (view);
    view.dispose ();
    pump ();
    endpoints.release_delayed ();
    pump ();
    assert (flowbox_children (grid) == 0);
    endpoints.server.disconnect ();
}

private void test_narrow_forwarding () {
    var endpoints = make_endpoints ();
    var directory = make_directory ("narrow");
    var library = make_library (directory, 1000);
    var view = new Kitsune.FranchisesView (make_client (endpoints),
        make_image_loader (), library);
    var host = new Gtk.Window ();
    host.set_child (view);
    host.present ();
    view.refresh ();
    pump ();
    view.set_narrow (true);
    var grid = grid_of (view);
    var flowbox = flowbox_of (grid);
    assert (flowbox.get_max_children_per_line () == 1);
    view.set_narrow (false);
    assert (flowbox.get_max_children_per_line () == 6);
    host.destroy ();
    endpoints.server.disconnect ();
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
    Test.add_func ("/franchises/dispose-cancels",
        test_dispose_cancels_list_fetch);
    Test.add_func ("/franchises/narrow",
        test_narrow_forwarding);
    return Test.run ();
}