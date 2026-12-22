// SPDX-License-Identifier: GPL-3.0-or-later

// Loopback coverage for the concrete genres slice: GenresView TTL cache,
// HTTP miss, error retention, sorting, drill-down and the paginated
// GenreReleasesView. Fixtures live here (shared test fixtures are
// coordinator-owned); the server mirrors tests/vala/api_test_server.vala.

private class GenresEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int genre_requests = 0;
    internal string[] catalog_queries = {};
    internal string genres_response = "[]";
    internal uint genres_status = 200;
    internal bool delay_genres = false;
    internal bool genres_arrived = false;
    internal string catalog_body =
        "{\"data\":[],\"meta\":{\"pagination\":{\"current_page\":1,\"total_pages\":1,\"total\":0}}}";
    internal uint catalog_status = 200;
    internal bool pause_catalog = false;
    internal bool catalog_paused = false;

    private Soup.ServerMessage? delayed_message;
    private string delayed_body = "";

    internal GenresEndpoints () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~GenresEndpoints () {
        release_delayed ();
        server.disconnect ();
    }

    internal void release_delayed () {
        if (delayed_message != null) {
            var message = delayed_message;
            var body = delayed_body;
            delayed_message = null;
            delayed_body = "";
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
            message.unpause ();
        }
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
                                 string path, GLib.HashTable? query) {
        if (path == "/anime/genres") {
            genre_requests++;
            if (delay_genres) {
                delay_genres = false;
                genres_arrived = true;
                delayed_message = message;
                delayed_body = genres_response;
                message.pause ();
                return;
            }
            message.set_status (genres_status, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, genres_response.data);
            return;
        }
        if (path == "/anime/catalog/releases") {
            catalog_queries += message.get_uri ().get_query () ?? "";
            if (pause_catalog) {
                pause_catalog = false;
                catalog_paused = true;
                delayed_message = message;
                delayed_body = catalog_body;
                message.pause ();
                return;
            }
            message.set_status (catalog_status, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, catalog_body.data);
            return;
        }
        message.set_status (404, null);
    }
}

private Kitsune.Genre make_genre (int id, string name, int total = 0) {
    var genre = new Kitsune.Genre ();
    genre.id = id;
    genre.name = name;
    genre.total_releases = total;
    return genre;
}

private Kitsune.Genre[] genre_list () {
    return { make_genre (7, "Драма", 3), make_genre (9, "Экшн", 1) };
}

private string genres_json (Kitsune.Genre[] genres) {
    var builder = new Json.Builder ();
    builder.begin_array ();
    foreach (var genre in genres) {
        builder.begin_object ();
        builder.set_member_name ("id");
        builder.add_int_value (genre.id);
        builder.set_member_name ("name");
        builder.add_string_value (genre.name);
        builder.set_member_name ("total_releases");
        builder.add_int_value (genre.total_releases);
        builder.end_object ();
    }
    builder.end_array ();
    var generator = new Json.Generator ();
    generator.set_root (builder.get_root ());
    return generator.to_data (null);
}

private string catalog_json (int page, int last_page, int count) {
    var builder = new Json.Builder ();
    builder.begin_object ();
    builder.set_member_name ("data");
    builder.begin_array ();
    for (int index = 0; index < count; index++) {
        int id = (page - 1) * 100 + index + 1;
        builder.begin_object ();
        builder.set_member_name ("id");
        builder.add_int_value (id);
        builder.set_member_name ("alias");
        builder.add_string_value ("release-%d".printf (id));
        builder.set_member_name ("name");
        builder.begin_object ();
        builder.set_member_name ("main");
        builder.add_string_value ("Release %d".printf (id));
        builder.end_object ();
        builder.end_object ();
    }
    builder.end_array ();
    builder.set_member_name ("meta");
    builder.begin_object ();
    builder.set_member_name ("pagination");
    builder.begin_object ();
    builder.set_member_name ("current_page");
    builder.add_int_value (page);
    builder.set_member_name ("total_pages");
    builder.add_int_value (last_page);
    builder.set_member_name ("total");
    builder.add_int_value (last_page * 100);
    builder.end_object ();
    builder.end_object ();
    builder.end_object ();
    var generator = new Json.Generator ();
    generator.set_root (builder.get_root ());
    return generator.to_data (null);
}

private Json.Object load_index_object (GLib.File file) throws GLib.Error {
    uint8[] contents;
    string? etag;
    file.load_contents (null, out contents, out etag);
    var parser = new Json.Parser ();
    parser.load_from_data ((string) contents, -1);
    return parser.get_root ().get_object ();
}

private void save_index_object (GLib.File file, Json.Object object) throws GLib.Error {
    var generator = new Json.Generator ();
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (object);
    generator.set_root (node);
    file.replace_contents (generator.to_data (null).data, null, false,
        GLib.FileCreateFlags.REPLACE_DESTINATION, null);
}

private Kitsune.ImageLoader test_image_loader () throws GLib.Error {
    var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-genres-XXXXXX"));
    return new Kitsune.ImageLoader (directory);
}

private Kitsune.Library test_library () throws GLib.Error {
    var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-genres-lib-XXXXXX"));
    var paths = Kitsune.StoragePaths.for_profile (root.get_path (), root.get_path (), "genres-test");
    paths.data_dir.make_directory_with_parents (null);
    return new Kitsune.Library (paths);
}

// A second Library over an existing directory re-reads the on-disk cache.
private Kitsune.Library library_for_directory (Kitsune.StoragePaths paths) {
    return new Kitsune.Library (paths);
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

private Gtk.Widget? find_button (Gtk.Widget root, string label) {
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
    if (label != null && label.label == text) {
        return true;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (has_label (child, text)) {
            return true;
        }
    }
    return false;
}

private Kitsune.ContentGrid grid_of (Gtk.Widget root) {
    return find_descendant (root, typeof (Kitsune.ContentGrid)) as Kitsune.ContentGrid;
}

// The nested releases view owns its own ContentGrid, so nested lookups must
// be scoped to the GenreReleasesView subtree instead of the first ContentGrid
// of the whole view (which is the genres grid).
private Kitsune.ContentGrid releases_grid_of (Gtk.Widget root) {
    var releases = find_descendant (root, typeof (Kitsune.GenreReleasesView));
    assert (releases != null);
    return find_descendant (releases, typeof (Kitsune.ContentGrid)) as Kitsune.ContentGrid;
}

private Gtk.FlowBox flowbox_of (Kitsune.ContentGrid grid) {
    return find_descendant (grid, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
}

private int card_count (Kitsune.ContentGrid grid) {
    int count = 0;
    var flowbox = flowbox_of (grid);
    for (var child = flowbox.get_first_child (); child != null; child = child.get_next_sibling ()) {
        count++;
    }
    return count;
}

private Gtk.Label end_label_of (Kitsune.ContentGrid grid) {
    return find_descendant (grid, typeof (Gtk.Label)) as Gtk.Label;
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

private void spin_for (int milliseconds) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (timer.elapsed () * 1000 < milliseconds) {
        while (GLib.MainContext.default ().iteration (false)) {}
        GLib.Thread.usleep (2000);
    }
}

private Gtk.Window show_view (Gtk.Widget view, int width = 800, int height = 700) {
    var window = new Gtk.Window ();
    window.set_default_size (width, height);
    window.set_child (view);
    window.present ();
    return window;
}

private Kitsune.GenresView genres_view (GenresEndpoints endpoints,
                                        Kitsune.Library? library = null) throws GLib.Error {
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    return new Kitsune.GenresView (client, test_image_loader (), library ?? test_library ());
}

private void fail_test (GLib.Error error) {
    GLib.Test.fail_printf ("%s", error.message);
}

private void run_test_fresh_cache_renders_without_http () {
    var endpoints = new GenresEndpoints ();
    var library = test_library ();
    library.search_index.update_genres (genre_list ());
    var view = genres_view (endpoints, library);
    var window = show_view (view);

    assert (spin_until (() => card_count (grid_of (view)) == 2));
    assert (endpoints.genre_requests == 0);
    var grid = grid_of (view);
    assert (flowbox_of (grid).get_first_child () is Kitsune.GenreCard);
    window.destroy ();
}

private void run_test_cache_miss_fetches_and_updates_index () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    var library = test_library ();
    var view = genres_view (endpoints, library);
    var window = show_view (view);

    assert (spin_until (() => card_count (grid_of (view)) == 2));
    assert (endpoints.genre_requests == 1);
    assert (library.search_index.get_genres () != null);
    assert (library.search_index.get_genres ().length == 2);
    window.destroy ();
}

private void run_test_stale_ttl_refreshes () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    var library = test_library ();
    library.search_index.update_genres (genre_list ());
    var file = library.paths.cache_dir.get_child ("index.json");
    var object = load_index_object (file);
    object.get_object_member ("genres").set_int_member ("fetched_at", 0);
    save_index_object (file, object);
    // SearchIndex caches the parsed JSON in memory; a second instance over
    // the same directory re-reads the aged file from disk.
    var stale_library = library_for_directory (library.paths);
    var view = genres_view (endpoints, stale_library);
    var window = show_view (view);

    // The stale cards render immediately and stay while the refresh is
    // still outstanding.
    assert (spin_until (() => card_count (grid_of (view)) == 2));
    assert (endpoints.genre_requests == 1);

    // The refresh request stays outstanding: the stale cards must remain
    // rendered until its reply lands.
    endpoints.delay_genres = true;
    endpoints.genres_response = genres_json ({
        make_genre (4, "Фэнтези", 2), make_genre (6, "Драма", 1),
    });
    view.refresh ();
    assert (spin_until (() => endpoints.genres_arrived));
    spin_for (100);
    assert (card_count (grid_of (view)) == 2);
    assert (find_button (view, "Retry") == null);

    // Releasing the paused refresh replaces the stale cards with the fresh
    // payload.
    endpoints.release_delayed ();
    spin_for (300);
    assert (spin_until (() => card_count (grid_of (view)) == 2
                         && endpoints.genre_requests == 2));
    var flowbox = flowbox_of (grid_of (view));
    string[] names = {};
    for (var child = flowbox.get_first_child (); child != null;
         child = child.get_next_sibling ()) {
        names += ((Kitsune.GenreCard) child).genre.name;
    }
    assert (names[0] == "Драма");
    assert (names[1] == "Фэнтези");
    window.destroy ();
}

private void run_test_http_error_keeps_cached_content_with_retry () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    var library = test_library ();
    library.search_index.update_genres (genre_list ());
    // TTL-fresh cache: the view renders straight from disk with no HTTP.
    var view = genres_view (endpoints, library);
    var window = show_view (view);
    assert (spin_until (() => card_count (grid_of (view)) == 2));
    assert (endpoints.genre_requests == 0);

    // An explicit refresh forces the HTTP path even while the TTL is fresh.
    endpoints.genres_status = 500;
    view.refresh ();
    assert (spin_until (() => find_button (view, "Retry") != null));
    assert (endpoints.genre_requests == 1);
    // The failed generation keeps the previously rendered cards.
    assert (card_count (grid_of (view)) == 2);

    // Retry re-requests and repopulates with the exact server count.
    endpoints.genres_status = 200;
    endpoints.genres_response = genres_json ({ make_genre (7, "Драма", 3) });
    GLib.Signal.emit_by_name (find_button (view, "Retry"), "clicked");
    assert (spin_until (() => card_count (grid_of (view)) == 1
                         && endpoints.genre_requests == 2));
    assert (find_button (view, "Retry") == null);
    window.destroy ();
}

private void run_test_explicit_refresh_requests_once_and_replaces () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    var library = test_library ();
    library.search_index.update_genres (genre_list ());
    var view = genres_view (endpoints, library);
    var window = show_view (view);
    assert (spin_until (() => card_count (grid_of (view)) == 2));
    assert (endpoints.genre_requests == 0);

    // TTL-fresh cached content is served without any request; the explicit
    // refresh asks once and the new response replaces the cards exactly.
    endpoints.genres_response = genres_json ({
        make_genre (5, "Комедия", 1), make_genre (6, "Драма", 2),
        make_genre (8, "Триллер", 4),
    });
    view.refresh ();
    assert (spin_until (() => card_count (grid_of (view)) == 3
                         && endpoints.genre_requests == 1));
    var flowbox = flowbox_of (grid_of (view));
    string[] names = {};
    for (var child = flowbox.get_first_child (); child != null;
         child = child.get_next_sibling ()) {
        names += ((Kitsune.GenreCard) child).genre.name;
    }
    assert (names.length == 3);
    assert (names[0] == "Драма");
    assert (names[1] == "Комедия");
    assert (names[2] == "Триллер");
    window.destroy ();
}

private void run_test_decode_error_keeps_valid_cards () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    var library = test_library ();
    library.search_index.update_genres (genre_list ());
    var file = library.paths.cache_dir.get_child ("index.json");
    var object = load_index_object (file);
    object.get_object_member ("genres").set_int_member ("fetched_at", 0);
    save_index_object (file, object);
    // SearchIndex caches the parsed JSON in memory; a second instance over
    // the same directory re-reads the aged file from disk.
    var stale_library = library_for_directory (library.paths);
    var view = genres_view (endpoints, stale_library);
    var window = show_view (view);

    assert (spin_until (() => card_count (grid_of (view)) == 2));
    assert (endpoints.genre_requests == 1);

    // A decode error on a refresh must not clear the valid cards: the
    // view keeps its rendered grid and only reports the failure.
    endpoints.genres_response = "{\"not-an-array\":true}";
    view.refresh ();
    assert (spin_until (() => find_button (view, "Retry") != null));
    assert (endpoints.genre_requests == 2);
    assert (card_count (grid_of (view)) == 2);
    // Retry recovers with fresh data.
    endpoints.genres_response = genres_json (genre_list ());
    view.retry ();
    assert (spin_until (() => endpoints.genre_requests == 3));
    assert (card_count (grid_of (view)) == 2);
    window.destroy ();
}

private void run_test_empty_list_shows_plain_end () {
    var endpoints = new GenresEndpoints ();
    var view = genres_view (endpoints);
    var window = show_view (view);

    assert (spin_until (() => end_label_of (grid_of (view)).get_visible ()));
    assert (endpoints.genre_requests == 1);
    assert (card_count (grid_of (view)) == 0);
    window.destroy ();
}

private void run_test_names_sorted () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json ({
        make_genre (3, "Экшн"), make_genre (1, "Драма"), make_genre (2, "Аниме"),
    });
    var view = genres_view (endpoints);
    var window = show_view (view);

    assert (spin_until (() => card_count (grid_of (view)) == 3));
    var flowbox = flowbox_of (grid_of (view));
    string[] names = {};
    for (var child = flowbox.get_first_child (); child != null;
         child = child.get_next_sibling ()) {
        names += ((Kitsune.GenreCard) child).genre.name;
    }
    assert (names[0] == "Аниме");
    assert (names[1] == "Драма");
    assert (names[2] == "Экшн");
    window.destroy ();
}

private void run_test_drill_down_and_back () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    endpoints.catalog_body = catalog_json (1, 1, 2);
    var library = test_library ();
    assert (library.set_membership ("favorites", 1, true));
    var view = genres_view (endpoints, library);
    var window = show_view (view);

    assert (spin_until (() => card_count (grid_of (view)) == 2));
    Kitsune.Release? activated = null;
    view.release_activated.connect ((release) => { activated = release; });
    int navigation_changes = 0;
    view.navigation_changed.connect (() => { navigation_changes++; });

    var genres_flowbox = flowbox_of (grid_of (view));
    GLib.Signal.emit_by_name (genres_flowbox, "child-activated",
                              genres_flowbox.get_first_child ());
    assert (genres_flowbox.get_first_child () != null);
    assert (genres_flowbox.get_child_at_index (0) is Kitsune.GenreCard);
    assert (grid_of (view).get_mapped ());
    assert (view.get_mapped ());
    assert (view.in_releases);
    var stack = find_descendant (view, typeof (Gtk.Stack));
    assert (stack != null && ((Gtk.Stack) stack).get_visible_child_name () == "releases");
    assert (view.current_item_name == "Драма");
    assert (navigation_changes == 1);
    assert (spin_until (() => endpoints.catalog_queries.length == 1));
    assert (endpoints.catalog_queries[0].contains ("f%5Bgenres%5D%5B%5D=7"));
    assert (endpoints.catalog_queries[0].contains ("page=1"));
    assert (endpoints.catalog_queries[0].contains ("limit=20"));

    var releases_grid = releases_grid_of (view);
    assert (spin_until (() => card_count (releases_grid) == 2));
    var release_card = flowbox_of (releases_grid).get_first_child () as Kitsune.ReleaseCard;
    assert (release_card != null);
    assert (has_label (release_card, "⭐"));
    GLib.Signal.emit_by_name (flowbox_of (releases_grid), "child-activated", release_card);
    assert (activated != null && activated.id == 1);

    view.go_back ();
    assert (!view.in_releases);
    assert (view.current_item_name == "");
    assert (navigation_changes == 2);
    window.destroy ();
}

private void run_test_two_page_release_loading () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    var view = genres_view (endpoints);
    var window = show_view (view);
    assert (spin_until (() => card_count (grid_of (view)) == 2));

    var genres_flowbox = flowbox_of (grid_of (view));
    GLib.Signal.emit_by_name (genres_flowbox, "child-activated",
                              genres_flowbox.get_first_child ());
    var releases_grid = releases_grid_of (view);
    endpoints.catalog_body = catalog_json (1, 2, 20);
    assert (spin_until (() => card_count (releases_grid) == 20));
    assert (endpoints.catalog_queries.length == 1);

    endpoints.catalog_body = catalog_json (2, 2, 2);
    GLib.Signal.emit_by_name (releases_grid, "scroll-near-end");
    assert (spin_until (() => card_count (releases_grid) == 22));
    assert (endpoints.catalog_queries.length == 2);
    assert (endpoints.catalog_queries[1].contains ("page=2"));
    assert (end_label_of (releases_grid).get_visible ());

    // End reached: further scrolls must not re-request.
    GLib.Signal.emit_by_name (releases_grid, "scroll-near-end");
    spin_for (50);
    assert (endpoints.catalog_queries.length == 2);
    window.destroy ();
}

private void run_test_release_error_retry () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    endpoints.catalog_status = 500;
    var view = genres_view (endpoints);
    var window = show_view (view);
    assert (spin_until (() => card_count (grid_of (view)) == 2));

    var genres_flowbox = flowbox_of (grid_of (view));
    GLib.Signal.emit_by_name (genres_flowbox, "child-activated",
                              genres_flowbox.get_first_child ());
    var releases_grid = releases_grid_of (view);
    assert (spin_until (() => find_button (releases_grid, "Retry") != null));
    endpoints.catalog_status = 200;
    endpoints.catalog_body = catalog_json (1, 1, 1);
    GLib.Signal.emit_by_name (find_button (releases_grid, "Retry"), "clicked");
    assert (spin_until (() => card_count (releases_grid) == 1));
    assert (find_button (releases_grid, "Retry") == null);
    window.destroy ();
}

private void run_test_late_response_suppressed () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    endpoints.delay_genres = true;
    var view = genres_view (endpoints);
    var window = show_view (view);

    // The delayed generation carries a different payload, so a leaked
    // response would show up in the rendered names, not just the count.
    endpoints.genres_response = genres_json ({ make_genre (11, "Замедленный", 9) });
    assert (spin_until (() => endpoints.genres_arrived));
    endpoints.genres_response = genres_json (genre_list ());
    view.refresh ();
    assert (spin_until (() => card_count (grid_of (view)) == 2));
    endpoints.release_delayed ();
    assert (spin_until (() => find_button (view, "Retry") == null));
    spin_for (100);
    assert (card_count (grid_of (view)) == 2);
    var flowbox = flowbox_of (grid_of (view));
    string[] names = {};
    for (var child = flowbox.get_first_child (); child != null;
         child = child.get_next_sibling ()) {
        names += ((Kitsune.GenreCard) child).genre.name;
    }
    assert (names[0] == "Драма");
    assert (names[1] == "Экшн");
    window.destroy ();
}

private void run_test_narrow_propagates () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    endpoints.catalog_body = catalog_json (1, 1, 1);
    var view = genres_view (endpoints);
    var window = show_view (view);
    assert (spin_until (() => card_count (grid_of (view)) == 2));

    view.set_narrow (true);
    var grid = grid_of (view);
    assert (flowbox_of (grid).get_min_children_per_line () == 1);

    var genres_flowbox = flowbox_of (grid);
    assert (genres_flowbox.get_max_children_per_line () == 2);
    assert (genres_flowbox.get_first_child ().get_first_child ().width_request == 150);
    GLib.Signal.emit_by_name (genres_flowbox, "child-activated",
                              genres_flowbox.get_first_child ());
    var releases_grid = releases_grid_of (view);
    assert (spin_until (() => card_count (releases_grid) == 1));
    assert (flowbox_of (releases_grid).get_min_children_per_line () == 1);

    view.set_narrow (false);
    assert (flowbox_of (grid).get_min_children_per_line () == 2);
    assert (genres_flowbox.get_first_child ().get_first_child ().width_request == 180);
    assert (flowbox_of (releases_grid).get_min_children_per_line () == 2);
    window.destroy ();
}

private void run_test_dispose_cancels_fetch () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    endpoints.delay_genres = true;
    var view = genres_view (endpoints);
    var window = show_view (view);

    assert (spin_until (() => endpoints.genres_arrived));
    window.set_child (null);
    var grid = grid_of (view);
    view.dispose ();
    endpoints.release_delayed ();
    spin_for (100);
    assert (card_count (grid) == 0);
    assert (find_button (grid, "Retry") == null);
    window.destroy ();
}

private void test_abandoned_genres_releases_subscription () {
    try {
        var endpoints = new GenresEndpoints ();
        endpoints.delay_genres = true;
        endpoints.genres_response = genres_json (genre_list ());
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        var library = test_library ();
        var loader = test_image_loader ();
        Kitsune.GenresView? abandoned = new Kitsune.GenresView (client, loader, library);
        var reference = GLib.WeakRef (abandoned);
        assert (spin_until (() => endpoints.genres_arrived));
        var active = new Kitsune.GenresView (client, loader, library);
        var window = show_view (active);
        abandoned = null;
        assert (spin_until (() => reference.get () == null, 1000));
        endpoints.release_delayed ();
        assert (spin_until (() => card_count (grid_of (active)) == 2));
        assert (endpoints.genre_requests == 1);
        assert (client.transport.scheduler.shared == 1);
        window.destroy ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}

private void test_genre_back_cancels_page_and_activation () {
    try {
        var endpoints = new GenresEndpoints ();
        endpoints.genres_response = genres_json (genre_list ());
        endpoints.catalog_body = catalog_json (1, 1, 2);
        endpoints.pause_catalog = true;
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        var view = new Kitsune.GenresView (client, test_image_loader (), test_library ());
        var window = show_view (view);
        var flowbox = flowbox_of (grid_of (view));
        int forwarded = 0;
        view.release_activated.connect (() => { forwarded++; });
        assert (spin_until (() => flowbox.get_first_child () != null));
        GLib.Signal.emit_by_name (flowbox, "child-activated", flowbox.get_first_child ());
        assert (spin_until (() => endpoints.catalog_paused));
        var old = view.nested_releases_view ();
        var old_grid = grid_of (old);
        view.go_back ();
        assert (spin_until (() => client.transport.scheduler.active == 0, 1000));
        old.release_activated (new Kitsune.Release ());
        assert (forwarded == 0);
        endpoints.release_delayed ();
        endpoints.catalog_body = catalog_json (1, 1, 3);
        GLib.Signal.emit_by_name (flowbox, "child-activated", flowbox.get_first_child ());
        var current = view.nested_releases_view ();
        assert (spin_until (() => card_count (grid_of (current)) == 3));
        assert (card_count (old_grid) == 0);
        current.release_activated (new Kitsune.Release ());
        assert (forwarded == 1 && endpoints.catalog_queries.length == 2);
        window.destroy ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}

private void test_genre_refresh_keeps_cards_after_error () {
    try {
        var endpoints = new GenresEndpoints ();
        endpoints.catalog_body = catalog_json (1, 1, 2);
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        var view = new Kitsune.GenreReleasesView (make_genre (7, "Drama"), client, test_image_loader ());
        var window = show_view (view);
        var grid = grid_of (view);
        assert (spin_until (() => card_count (grid) == 2));
        endpoints.catalog_status = 503;
        view.refresh ();
        assert (spin_until (() => find_button (grid, "Retry") != null));
        assert (card_count (grid) == 2);
        endpoints.catalog_status = 200;
        endpoints.catalog_body = catalog_json (1, 1, 3);
        GLib.Signal.emit_by_name (find_button (grid, "Retry"), "clicked");
        assert (spin_until (() => card_count (grid) == 3));
        assert (endpoints.catalog_queries.length == 3);
        foreach (var query in endpoints.catalog_queries) {
            assert (query.contains ("page=1"));
        }
        window.destroy ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}

private void test_release_page_retry_keeps_confirmed_page () {
    try {
        var endpoints = new GenresEndpoints ();
        endpoints.catalog_body = catalog_json (1, 2, 20);
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        var view = new Kitsune.GenreReleasesView (make_genre (7, "Drama"), client, test_image_loader ());
        var window = show_view (view);
        var grid = grid_of (view);
        assert (spin_until (() => card_count (grid) == 20));
        // A replay of page 1 must not append duplicate cards to page 2.
        grid.scroll_near_end ();
        assert (spin_until (() => find_button (grid, "Retry") != null));
        assert (card_count (grid) == 20);
        endpoints.catalog_body = catalog_json (2, 2, 3);
        GLib.Signal.emit_by_name (find_button (grid, "Retry"), "clicked");
        assert (spin_until (() => card_count (grid) == 23));
        assert (endpoints.catalog_queries.length == 3);
        assert (endpoints.catalog_queries[1].contains ("page=2"));
        assert (endpoints.catalog_queries[2].contains ("page=2"));
        window.destroy ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}

private void test_fresh_cache_renders_without_http () {
    try {
        run_test_fresh_cache_renders_without_http ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_cache_miss_fetches_and_updates_index () {
    try {
        run_test_cache_miss_fetches_and_updates_index ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_stale_ttl_refreshes () {
    try {
        run_test_stale_ttl_refreshes ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_explicit_refresh_requests_once_and_replaces () {
    try {
        run_test_explicit_refresh_requests_once_and_replaces ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_http_error_keeps_cached_content_with_retry () {
    try {
        run_test_http_error_keeps_cached_content_with_retry ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_decode_error_keeps_valid_cards () {
    try {
        run_test_decode_error_keeps_valid_cards ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_empty_list_shows_plain_end () {
    try {
        run_test_empty_list_shows_plain_end ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_names_sorted () {
    try {
        run_test_names_sorted ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_drill_down_and_back () {
    try {
        run_test_drill_down_and_back ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_two_page_release_loading () {
    try {
        run_test_two_page_release_loading ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_release_error_retry () {
    try {
        run_test_release_error_retry ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_late_response_suppressed () {
    try {
        run_test_late_response_suppressed ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_narrow_propagates () {
    try {
        run_test_narrow_propagates ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_dispose_cancels_fetch () {
    try {
        run_test_dispose_cancels_fetch ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}

private void run_test_delayed_page_refresh_discards () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    endpoints.catalog_body = catalog_json (1, 2, 20);
    var view = genres_view (endpoints);
    var window = show_view (view);
    assert (spin_until (() => card_count (grid_of (view)) == 2));

    var genres_flowbox = flowbox_of (grid_of (view));
    GLib.Signal.emit_by_name (genres_flowbox, "child-activated",
                              genres_flowbox.get_first_child ());
    var releases_grid = releases_grid_of (view);
    assert (spin_until (() => card_count (releases_grid) == 20));

    // A paused page-2 request is superseded by leaving and re-entering the
    // genre: the fresh nested view renders the new page-1 content while the
    // paused generation must not append to the detached old grid.
    endpoints.pause_catalog = true;
    GLib.Signal.emit_by_name (releases_grid, "scroll-near-end");
    assert (spin_until (() => endpoints.catalog_paused));
    assert (endpoints.catalog_queries.length == 2);
    assert (endpoints.catalog_queries[1].contains ("page=2"));
    endpoints.catalog_body = catalog_json (1, 1, 3);
    view.go_back ();
    view.refresh ();
    assert (spin_until (() => card_count (grid_of (view)) == 2));
    GLib.Signal.emit_by_name (genres_flowbox, "child-activated",
                              genres_flowbox.get_first_child ());
    var fresh_grid = releases_grid_of (view);
    assert (spin_until (() => card_count (fresh_grid) == 3
                         && endpoints.catalog_queries.length == 3));
    endpoints.release_delayed ();
    spin_for (100);
    assert (card_count (fresh_grid) == 3);
    // The detached old grid must not receive the stale page-2 cards.
    assert (card_count (releases_grid) == 20);
    var flowbox = flowbox_of (fresh_grid);
    string[] aliases = {};
    for (var child = flowbox.get_first_child (); child != null;
         child = child.get_next_sibling ()) {
        aliases += ((Kitsune.ReleaseCard) child).release.alias;
    }
    assert (aliases[0] == "release-1");
    assert (aliases[1] == "release-2");
    assert (aliases[2] == "release-3");
    window.destroy ();
}

private void run_test_releases_dispose_cancels_fetch () {
    var endpoints = new GenresEndpoints ();
    endpoints.genres_response = genres_json (genre_list ());
    endpoints.catalog_body = catalog_json (1, 2, 20);
    var view = genres_view (endpoints);
    var window = show_view (view);
    assert (spin_until (() => card_count (grid_of (view)) == 2));

    var genres_flowbox = flowbox_of (grid_of (view));
    GLib.Signal.emit_by_name (genres_flowbox, "child-activated",
                              genres_flowbox.get_first_child ());
    var releases_grid = releases_grid_of (view);
    assert (spin_until (() => card_count (releases_grid) == 20));

    endpoints.pause_catalog = true;
    GLib.Signal.emit_by_name (releases_grid, "scroll-near-end");
    assert (spin_until (() => endpoints.catalog_paused));
    assert (endpoints.catalog_queries.length == 2);
    window.set_child (null);
    view.dispose ();
    endpoints.release_delayed ();
    spin_for (100);
    assert (endpoints.catalog_queries.length == 2);
    assert (card_count (releases_grid) == 20);
    window.destroy ();
}

private void test_delayed_page_refresh_discards () {
    try {
        run_test_delayed_page_refresh_discards ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}
private void test_releases_dispose_cancels_fetch () {
    try {
        run_test_releases_dispose_cancels_fetch ();
    } catch (GLib.Error error) {
        fail_test (error);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/genres-view/abandoned-shared", test_abandoned_genres_releases_subscription);
    Test.add_func ("/genres-view/back-cancel", test_genre_back_cancels_page_and_activation);
    Test.add_func ("/genres-view/refresh-keeps-cards", test_genre_refresh_keeps_cards_after_error);
    Test.add_func ("/genres-view/repeated-page", test_release_page_retry_keeps_confirmed_page);
    Test.add_func ("/genres-view/fresh-cache", test_fresh_cache_renders_without_http);
    Test.add_func ("/genres-view/cache-miss", test_cache_miss_fetches_and_updates_index);
    Test.add_func ("/genres-view/stale-ttl", test_stale_ttl_refreshes);
    Test.add_func ("/genres-view/explicit-refresh", test_explicit_refresh_requests_once_and_replaces);
    Test.add_func ("/genres-view/http-error-retry", test_http_error_keeps_cached_content_with_retry);
    Test.add_func ("/genres-view/decode-error-retains", test_decode_error_keeps_valid_cards);
    Test.add_func ("/genres-view/empty", test_empty_list_shows_plain_end);
    Test.add_func ("/genres-view/sorted", test_names_sorted);
    Test.add_func ("/genres-view/drill-down", test_drill_down_and_back);
    Test.add_func ("/genres-view/two-pages", test_two_page_release_loading);
    Test.add_func ("/genres-view/release-retry", test_release_error_retry);
    Test.add_func ("/genres-view/late-response", test_late_response_suppressed);
    Test.add_func ("/genres-view/delayed-page-refresh", test_delayed_page_refresh_discards);
    Test.add_func ("/genres-view/releases-dispose", test_releases_dispose_cancels_fetch);
    Test.add_func ("/genres-view/narrow", test_narrow_propagates);
    Test.add_func ("/genres-view/dispose", test_dispose_cancels_fetch);
    return Test.run ();
}
