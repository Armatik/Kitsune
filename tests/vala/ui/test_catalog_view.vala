// SPDX-License-Identifier: GPL-3.0-or-later

private class CatalogEndpoints : Object {
    internal ApiTestServer fixture;
    internal int[] pages = {};
    internal int[] limits = {};
    internal int last_page = 1;
    internal int page_one_count = 2;
    internal int page_two_count = 2;
    internal bool fail_next = false;
    internal int fail_page = 0;
    internal bool pause_next = false;
    internal bool delayed_request_arrived = false;

    private Soup.ServerMessage? delayed_message;
    private int delayed_page = 0;

    internal CatalogEndpoints () throws GLib.Error {
        fixture = new ApiTestServer ();
        fixture.server.add_handler ("/anime/catalog/releases", handle_catalog);
    }

    ~CatalogEndpoints () {
        release_delayed ();
    }

    internal void release_delayed () {
        if (delayed_message != null) {
            var message = delayed_message;
            delayed_message = null;
            respond (message, delayed_page);
        }
    }

    private static string response_body (int page, int last_page, int count) {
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

    private void respond (Soup.ServerMessage message, int page) {
        int count = page == 1 ? page_one_count : page_two_count;
        if (page > 1 && page == last_page) {
            count = page_two_count;
        } else if (page > 1) {
            count = 2;
        }
        string body = response_body (page, last_page, count);
        message.set_status (200, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
        message.unpause ();
    }

    private void handle_catalog (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        int page = 0;
        int limit = 0;
        try {
            var params = GLib.Uri.parse_params (message.get_uri ().get_query () ?? "", -1, "&", GLib.UriParamsFlags.NONE);
            page = int.parse (params.get ("page") ?? "0");
            limit = int.parse (params.get ("limit") ?? "0");
        } catch (GLib.UriError error) {
        }
        pages += page;
        limits += limit;
        if (fail_next || page == fail_page) {
            fail_next = false;
            fail_page = 0;
            message.set_status (500, null);
            return;
        }
        if (pause_next) {
            pause_next = false;
            delayed_request_arrived = true;
            delayed_message = message;
            delayed_page = page;
            message.pause ();
            return;
        }
        respond (message, page);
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

private void find_descendants (Gtk.Widget root, GLib.Type type, ref GLib.GenericArray<Gtk.Widget> found) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type) {
            found.add (child);
        }
        find_descendants (child, type, ref found);
    }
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

private Gtk.FlowBox flowbox_of (Kitsune.CatalogView view) {
    return find_descendant (view, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
}

private int card_count (Kitsune.CatalogView view) {
    int count = 0;
    var flowbox = flowbox_of (view);
    for (var child = flowbox.get_first_child (); child != null; child = child.get_next_sibling ()) {
        count++;
    }
    return count;
}

private Kitsune.ReleaseCard? first_card (Kitsune.CatalogView view) {
    return flowbox_of (view).get_first_child () as Kitsune.ReleaseCard;
}

private Gtk.Label end_label_of (Kitsune.CatalogView view) {
    var grid = find_descendant (view, typeof (Kitsune.ContentGrid)) as Kitsune.ContentGrid;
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

private bool spin_until_stepped (owned GLib.SourceFunc condition, int timeout_ms = 5000) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (!condition ()) {
        if (timer.elapsed () * 1000 > timeout_ms) {
            return false;
        }
        GLib.MainContext.default ().iteration (false);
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

private Kitsune.ImageLoader test_image_loader () {
    var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-catalog-view-XXXXXX"));
    return new Kitsune.ImageLoader (directory);
}

private Kitsune.CatalogView catalog_view (CatalogEndpoints endpoints, Kitsune.Library? library = null) {
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));
    return new Kitsune.CatalogView (client, test_image_loader (), library);
}

private Kitsune.Library catalog_library () {
    try {
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-catalog-lib-XXXXXX"));
        var paths = Kitsune.StoragePaths.for_profile (root.get_path (), root.get_path (), "catalog-test");
        paths.data_dir.make_directory_with_parents (null);
        return new Kitsune.Library (paths);
    } catch (GLib.Error error) {
        GLib.error ("Could not create library fixture: %s", error.message);
    }
}

private Gtk.Window show_view (Kitsune.CatalogView view, int width = 800, int height = 700) {
    var window = new Gtk.Window ();
    window.set_default_size (width, height);
    window.set_child (view);
    window.present ();
    return window;
}

private void test_two_pages_viewport_limit_and_activation () {
    var endpoints = new CatalogEndpoints ();
    endpoints.last_page = 2;
    endpoints.page_one_count = 12;
    endpoints.page_two_count = 4;
    var view = catalog_view (endpoints);
    var window = show_view (view, 1152, 1000);

    assert (spin_until (() => endpoints.pages.length == 2 && card_count (view) == 16));
    assert (endpoints.pages[0] == 1);
    assert (endpoints.pages[1] == 2);
    assert (endpoints.limits[0] == 12);
    assert (endpoints.limits[1] == 24);
    assert (first_card (view).release.id == 1);

    Kitsune.Release? activated = null;
    view.release_activated.connect ((release) => { activated = release; });
    GLib.Signal.emit_by_name (flowbox_of (view), "child-activated", first_card (view));
    assert (activated != null);
    assert (activated.id == 1);
    window.destroy ();
}

private void test_error_then_retry_requests_same_page () {
    var endpoints = new CatalogEndpoints ();
    endpoints.fail_next = true;
    var view = catalog_view (endpoints);
    var window = show_view (view);

    assert (spin_until (() => find_button (view, "Retry") != null));
    assert (endpoints.pages.length == 1);
    GLib.Signal.emit_by_name (find_button (view, "Retry"), "clicked");
    assert (spin_until (() => card_count (view) == 2));
    assert (endpoints.pages.length == 2);
    assert (endpoints.pages[1] == 1);
    assert (find_button (view, "Retry") == null);
    window.destroy ();
}

private void test_retry_after_later_page_failure_reloads_failed_page () {
    var endpoints = new CatalogEndpoints ();
    endpoints.last_page = 2;
    endpoints.page_one_count = 12;
    endpoints.page_two_count = 2;
    endpoints.fail_page = 2;
    var view = catalog_view (endpoints);
    var grid = find_descendant (view, typeof (Kitsune.ContentGrid)) as Kitsune.ContentGrid;
    var adjustment = grid.get_scrolled_window ().get_vadjustment ();
    uint value_changed_id = GLib.Signal.lookup ("value-changed", typeof (Gtk.Adjustment));
    GLib.SignalHandler.block_matched (adjustment, GLib.SignalMatchType.ID, value_changed_id, 0, null, null, null);
    var window = show_view (view, 800, 700);
    assert (spin_until (() => find_button (view, "Retry") != null));
    assert (endpoints.pages.length == 2);
    assert (endpoints.pages[1] == 2);

    GLib.Signal.emit_by_name (find_button (view, "Retry"), "clicked");
    assert (spin_until (() => card_count (view) == 14));
    assert (endpoints.pages.length == 3);
    assert (endpoints.pages[0] == 1);
    assert (endpoints.pages[1] == 2);
    assert (endpoints.pages[2] == 2);
    assert (find_button (view, "Retry") == null);

    var seen = new GLib.HashTable<int, bool> (GLib.direct_hash, null);
    var flowbox = flowbox_of (view);
    for (var child = flowbox.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var card = child as Kitsune.ReleaseCard;
        if (card == null) {
            continue;
        }
        assert (!seen.contains (card.release.id));
        seen[card.release.id] = true;
    }
    assert (seen.size () == 14);
    window.destroy ();
}

private void test_empty_catalog_shows_plain_end () {
    var endpoints = new CatalogEndpoints ();
    endpoints.page_one_count = 0;
    var view = catalog_view (endpoints);
    var window = show_view (view);

    assert (spin_until (() => end_label_of (view).get_visible ()));
    assert (end_label_of (view).get_label () == "That's all!");
    assert (card_count (view) == 0);
    assert (find_button (view, "Retry") == null);
    window.destroy ();
}

private void test_refresh_cancellation_does_not_corrupt_fresh_page () {
    var endpoints = new CatalogEndpoints ();
    endpoints.last_page = 2;
    endpoints.pause_next = true;
    var view = catalog_view (endpoints);
    var window = show_view (view);
    assert (spin_until (() => endpoints.delayed_request_arrived));

    endpoints.pause_next = true;
    endpoints.delayed_request_arrived = false;
    view.refresh ();
    assert (spin_until (() => endpoints.delayed_request_arrived && endpoints.pages.length == 2));
    spin_for (50);
    assert (find_button (view, "Retry") == null);

    endpoints.release_delayed ();
    assert (spin_until (() => endpoints.pages.length == 3 && card_count (view) == 4));
    assert (endpoints.pages[0] == 1);
    assert (endpoints.pages[1] == 1);
    assert (endpoints.pages[2] == 2);
    assert (find_button (view, "Retry") == null);
    window.destroy ();
}

private void test_batches_pause_while_unmapped_and_resume_on_map () {
    var endpoints = new CatalogEndpoints ();
    endpoints.page_one_count = 6;
    endpoints.pause_next = true;
    var view = catalog_view (endpoints);
    var window = show_view (view);
    assert (spin_until (() => endpoints.delayed_request_arrived));
    window.hide ();
    endpoints.release_delayed ();
    spin_for (50);
    assert (card_count (view) == 0);

    window.present ();
    assert (spin_until (() => card_count (view) == 6));
    window.destroy ();
}

private void test_scroll_near_end_waits_for_pending_batches () {
    var endpoints = new CatalogEndpoints ();
    endpoints.last_page = 2;
    endpoints.page_one_count = 12;
    endpoints.page_two_count = 2;
    var view = catalog_view (endpoints);
    var grid = find_descendant (view, typeof (Kitsune.ContentGrid)) as Kitsune.ContentGrid;
    var adjustment = grid.get_scrolled_window ().get_vadjustment ();
    uint value_changed_id = GLib.Signal.lookup ("value-changed", typeof (Gtk.Adjustment));
    GLib.SignalHandler.block_matched (adjustment, GLib.SignalMatchType.ID, value_changed_id, 0, null, null, null);
    var window = show_view (view, 480, 200);
    assert (spin_until_stepped (() => card_count (view) == 4 && endpoints.pages.length == 1));

    endpoints.pause_next = true;
    GLib.Signal.emit_by_name (grid, "scroll-near-end");
    spin_for (50);
    assert (endpoints.pages.length == 1);
    assert (card_count (view) == 12);

    GLib.Signal.emit_by_name (grid, "scroll-near-end");
    assert (spin_until (() => endpoints.pages.length == 2 && endpoints.delayed_request_arrived));
    endpoints.release_delayed ();
    assert (spin_until (() => card_count (view) == 14));
    window.destroy ();
}

private void test_narrow_delegates_to_grid () {
    var endpoints = new CatalogEndpoints ();
    endpoints.pause_next = true;
    var view = catalog_view (endpoints);
    view.set_narrow (true);
    assert (flowbox_of (view).get_min_children_per_line () == 1);
    assert (flowbox_of (view).get_max_children_per_line () == 1);
    view.set_narrow (false);
    assert (flowbox_of (view).get_min_children_per_line () == 2);
    assert (flowbox_of (view).get_max_children_per_line () == 6);
    endpoints.release_delayed ();
}

private void test_catalog_cards_render_library_badges () {
    var endpoints = new CatalogEndpoints ();
    var library = catalog_library ();
    assert (library.set_membership ("favorites", 1, true));
    var view = catalog_view (endpoints, library);
    var window = show_view (view);
    assert (spin_until (() => card_count (view) == 2));
    var badges = new GLib.GenericArray<Gtk.Widget> ();
    find_descendants (first_card (view), typeof (Gtk.Label), ref badges);
    bool found_favorite = false;
    for (uint index = 0; index < badges.length; index++) {
        found_favorite = found_favorite || ((Gtk.Label) badges.get (index)).label == "⭐";
    }
    assert (found_favorite);
    window.destroy ();
}



private void test_filtered_empty_shows_nothing_matches () {
    var endpoints = new CatalogEndpoints ();
    endpoints.page_one_count = 0;
    var view = catalog_view (endpoints);
    var filters = new Kitsune.CatalogFilters ();
    filters.genre_ids = { 3 };
    view.apply_filters (filters);
    var window = show_view (view);

    assert (spin_until (() => end_label_of (view).get_visible ()));
    assert (end_label_of (view).get_label () == "Nothing matches the current filters");
    assert (card_count (view) == 0);
    window.destroy ();
}

private void test_pull_refresh_on_edge_overshot () {
    var endpoints = new CatalogEndpoints ();
    endpoints.page_one_count = 2;
    var view = catalog_view (endpoints);
    var grid = find_descendant (view, typeof (Kitsune.ContentGrid)) as Kitsune.ContentGrid;
    var revealer = find_descendant (grid, typeof (Gtk.Revealer)) as Gtk.Revealer;
    var window = show_view (view);
    assert (spin_until (() => card_count (view) == 2));

    // Touchpad overshoot at the top edge arms the pull refresh and the
    // one-second deliberate hold before the request fires.
    GLib.Signal.emit_by_name (grid.get_scrolled_window (), "edge-overshot", Gtk.PositionType.TOP);
    assert (revealer.get_reveal_child ());
    spin_for (100);
    assert (endpoints.pages.length == 1);
    assert (spin_until (() => endpoints.pages.length == 2, 3000));
    assert (spin_until (() => !revealer.get_reveal_child (), 3000));

    // A second overshoot within the two-second debounce window is ignored.
    GLib.Signal.emit_by_name (grid.get_scrolled_window (), "edge-overshot", Gtk.PositionType.TOP);
    spin_for (1200);
    assert (endpoints.pages.length == 2);

    // Overshoots on the bottom edge never trigger a refresh.
    spin_for (1000);
    GLib.Signal.emit_by_name (grid.get_scrolled_window (), "edge-overshot", Gtk.PositionType.BOTTOM);
    spin_for (1200);
    assert (endpoints.pages.length == 2);
    window.destroy ();
}

private void test_pull_refresh_rejected_for_mouse_and_loading () {
    var endpoints = new CatalogEndpoints ();
    endpoints.page_one_count = 2;
    var view = catalog_view (endpoints);
    var grid = find_descendant (view, typeof (Kitsune.ContentGrid)) as Kitsune.ContentGrid;
    var revealer = find_descendant (grid, typeof (Gtk.Revealer)) as Gtk.Revealer;
    var window = show_view (view);
    assert (spin_until (() => card_count (view) == 2));

    // Mouse-wheel overshoots are accidental: track a MOUSE source, then overshoot.
    view.track_scroll_source (Gdk.InputSource.MOUSE);
    GLib.Signal.emit_by_name (grid.get_scrolled_window (), "edge-overshot", Gtk.PositionType.TOP);
    spin_for (1200);
    assert (endpoints.pages.length == 1);
    assert (!revealer.get_reveal_child ());

    // Overshoot while a request is loading is ignored.
    endpoints.pause_next = true;
    view.refresh ();
    assert (spin_until (() => endpoints.delayed_request_arrived));
    GLib.Signal.emit_by_name (grid.get_scrolled_window (), "edge-overshot", Gtk.PositionType.TOP);
    spin_for (1200);
    assert (endpoints.pages.length == 2);
    endpoints.release_delayed ();
    assert (spin_until (() => card_count (view) == 2));

    // A non-mouse source arms the pull refresh; unmap cancels the pending fire.
    view.track_scroll_source (Gdk.InputSource.TOUCHPAD);
    spin_for (2100);
    GLib.Signal.emit_by_name (grid.get_scrolled_window (), "edge-overshot", Gtk.PositionType.TOP);
    assert (spin_until (() => revealer.get_reveal_child ()));
    window.hide ();
    spin_for (1200);
    assert (endpoints.pages.length == 2);
    window.destroy ();
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/catalog-view/two-pages-viewport-activation", test_two_pages_viewport_limit_and_activation);
    Test.add_func ("/catalog-view/error-retry", test_error_then_retry_requests_same_page);
    Test.add_func ("/catalog-view/retry-after-later-page-failure", test_retry_after_later_page_failure_reloads_failed_page);
    Test.add_func ("/catalog-view/empty", test_empty_catalog_shows_plain_end);
    Test.add_func ("/catalog-view/refresh-cancellation", test_refresh_cancellation_does_not_corrupt_fresh_page);
    Test.add_func ("/catalog-view/unmap-batch", test_batches_pause_while_unmapped_and_resume_on_map);
    Test.add_func ("/catalog-view/scroll-during-batch", test_scroll_near_end_waits_for_pending_batches);
    Test.add_func ("/catalog-view/library-badges", test_catalog_cards_render_library_badges);
    Test.add_func ("/catalog-view/narrow", test_narrow_delegates_to_grid);
    Test.add_func ("/catalog-view/filtered-empty", test_filtered_empty_shows_nothing_matches);
    Test.add_func ("/catalog-view/pull-refresh", test_pull_refresh_on_edge_overshot);
    Test.add_func ("/catalog-view/pull-refresh-reject", test_pull_refresh_rejected_for_mouse_and_loading);
    return Test.run ();
}
