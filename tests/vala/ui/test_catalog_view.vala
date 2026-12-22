// SPDX-License-Identifier: GPL-3.0-or-later

private class CatalogEndpoints : Object {
    internal ApiTestServer fixture;
    internal int[] pages = {};
    internal int[] limits = {};
    internal int last_page = 1;
    internal int page_one_count = 2;
    internal int page_two_count = 2;
    internal string? page_one_body;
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
        string body = page == 1 && page_one_body != null ? page_one_body
            : response_body (page, last_page, count);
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
    return grid.get_template_child (typeof (Kitsune.ContentGrid), "end_label") as Gtk.Label;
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
    // The initial request precedes allocation. Changing its page size on
    // page two would skip releases 13..24 on this wide viewport.
    assert (endpoints.limits[1] == 12);
    assert (first_card (view).release.id == 1);

    Kitsune.Release? activated = null;
    view.release_activated.connect ((release) => { activated = release; });
    GLib.Signal.emit_by_name (flowbox_of (view), "child-activated", first_card (view));
    assert (activated != null);
    assert (activated.id == 1);

    // A new query can use the allocated viewport and retain it across pages.
    view.refresh ();
    assert (spin_until (() => endpoints.pages.length == 4 && card_count (view) == 16));
    assert (endpoints.limits[2] == 24 && endpoints.limits[3] == 24);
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
    var window = show_view (view, 800, 700);
    // Page one may fill the viewport before GTK reports the new allocation.
    // Ask for page two explicitly, regardless of automatic prefetch timing.
    assert (spin_until (() => card_count (view) == 12));
    grid.scroll_near_end ();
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

private Gtk.Label? favorite_badge (Kitsune.ReleaseCard card) {
    var labels = new GLib.GenericArray<Gtk.Widget> ();
    find_descendants (card, typeof (Gtk.Label), ref labels);
    for (uint index = 0; index < labels.length; index++) {
        var label = (Gtk.Label) labels.get (index);
        if (label.label == "⭐") {
            return label;
        }
    }
    return null;
}

private void test_catalog_cards_render_library_badges () {
    var endpoints = new CatalogEndpoints ();
    var library = catalog_library ();
    assert (library.set_membership ("favorites", 1, true));
    var view = catalog_view (endpoints, library);
    var window = show_view (view);
    assert (spin_until (() => card_count (view) == 2));
    var first = first_card (view);
    var second = (Kitsune.ReleaseCard) flowbox_of (view).get_child_at_index (1);
    assert (spin_until (() => favorite_badge (first) != null));
    var star = favorite_badge (first);
    assert (star != null && favorite_badge (second) == null);

    // Per-release notifications leave unrelated cards untouched.
    assert (library.set_membership ("favorites", 2, true));
    assert (spin_until (() => favorite_badge (second) != null));
    assert (favorite_badge (first) == star);

    // A burst is coalesced, even if a global invalidation follows it.
    assert (library.set_membership ("favorites", 1, false));
    library.tags_changed (0);
    assert (favorite_badge (first) == star);
    assert (spin_until (() => favorite_badge (first) == null));
    assert (favorite_badge (second) != null);

    // Changes while another page is open must be applied on return.
    view.visible = false;
    assert (library.set_membership ("favorites", 2, false));
    assert (library.set_membership ("favorites", 1, true));
    view.visible = true;
    assert (spin_until (() => favorite_badge (second) == null && favorite_badge (first) != null));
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

private void test_narrow_viewport_keeps_cached_pagination_limit () {
    var endpoints = new CatalogEndpoints ();
    endpoints.last_page = 2;
    var library = catalog_library ();
    var view = catalog_view (endpoints, library);
    var window = show_view (view, 480, 200);
    var grid = find_descendant (view, typeof (Kitsune.ContentGrid)) as Kitsune.ContentGrid;
    assert (spin_until (() => card_count (view) >= 2));
    grid.scroll_near_end ();
    assert (spin_until (() => card_count (view) == 4));
    assert (endpoints.limits.length == 2);
    assert (endpoints.limits[0] == 12 && endpoints.limits[1] == 12);

    // An allocated refresh requests six. It must not reuse twelve-item pages.
    endpoints.fail_next = true;
    view.refresh ();
    assert (spin_until (() => find_button (view, "Retry") != null));
    assert (card_count (view) == 0 && endpoints.limits[2] == 6);
    window.destroy ();
}

private void test_abandoned_view_releases_pending_request () {
    var endpoints = new CatalogEndpoints ();
    endpoints.pause_next = true;
    Kitsune.CatalogView? view = catalog_view (endpoints, catalog_library ());
    var client = view.client;
    var reference = WeakRef (view);
    assert (spin_until (() => endpoints.delayed_request_arrived));
    view = null;
    assert (spin_until (() => reference.get () == null && client.transport.scheduler.active == 0, 1000));
    endpoints.release_delayed ();
}

private File[] catalog_cache_files (Kitsune.Library library) throws Error {
    var directory = library.paths.cache_dir.resolve_relative_path ("public-v1/catalog");
    var enumerator = directory.enumerate_children (FileAttribute.STANDARD_NAME,
        FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
    File[] files = {};
    FileInfo? info;
    while ((info = enumerator.next_file ()) != null) {
        if (info.get_name ().has_suffix (".json")) {
            files += directory.get_child (info.get_name ());
        }
    }
    return files;
}

private void test_invalid_cache_and_bounded_retention () {
    var endpoints = new CatalogEndpoints ();
    var library = catalog_library ();
    var view = catalog_view (endpoints, library);
    var window = show_view (view);
    assert (spin_until (() => card_count (view) == 2));
    window.destroy ();
    try {
        var entries = catalog_cache_files (library);
        assert (entries.length == 1);
        var file = entries[0];
        uint8[] original;
        file.load_contents (null, out original, null);
        // A syntactically valid entry with changed public content must fail integrity checks.
        string data = (string) original;
        assert (data.contains ("Release 1"));
        file.replace_contents (data.replace ("Release 1", "Tampered").data, null, false,
            FileCreateFlags.REPLACE_DESTINATION, null);
        endpoints.fail_next = true;
        view = catalog_view (endpoints, library);
        window = show_view (view);
        assert (spin_until (() => find_button (view, "Retry") != null));
        assert (card_count (view) == 0);
        window.destroy ();

        file.replace_contents (original, null, false,
            FileCreateFlags.REPLACE_DESTINATION, null);
        file.set_attribute_uint64 (FileAttribute.TIME_MODIFIED, 1, FileQueryInfoFlags.NONE);
        endpoints.fail_next = true;
        view = catalog_view (endpoints, library);
        window = show_view (view);
        assert (spin_until (() => find_button (view, "Retry") != null));
        assert (card_count (view) == 0);
        window.destroy ();

        // Cleanup must never delete unrelated files, even if the name has
        // the same length and suffix as an entry.
        var unknown = file.get_parent ().get_child (string.nfill (64, 'x') + ".json");
        unknown.replace_contents ("unrelated".data, null, false, FileCreateFlags.NONE, null);
        unknown.set_attribute_uint64 (FileAttribute.TIME_MODIFIED, 1, FileQueryInfoFlags.NONE);
        // Exercise the file cap without issuing 65 HTTP calls.
        for (int i = 0; i < 65; i++) {
            var name = Checksum.compute_for_string (ChecksumType.SHA256, i.to_string ()) + ".json";
            var old = file.get_parent ().get_child (name);
            old.replace_contents (original, null, false, FileCreateFlags.NONE, null);
        }
        view = catalog_view (endpoints, library);
        window = show_view (view);
        assert (spin_until (() => card_count (view) == 2));
        assert (unknown.query_exists ());
        assert (catalog_cache_files (library).length <= 65);
        assert (file.query_exists ());
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("Cache validation: %s", error.message);
    }
}

private void test_cache_clear_during_request () {
    var endpoints = new CatalogEndpoints ();
    var library = catalog_library ();
    endpoints.pause_next = true;
    var view = catalog_view (endpoints, library);
    var window = show_view (view);
    try {
        assert (spin_until (() => endpoints.delayed_request_arrived));
        var directory = library.paths.cache_dir.resolve_relative_path ("public-v1/catalog");
        library.release_cache.clear_all ();
        endpoints.release_delayed ();
        assert (spin_until (() => card_count (view) == 2));
        // A late response can satisfy this view, never repopulate the disk.
        assert (Kitsune.StorageUsage.file_count (directory) == 0);
        window.destroy ();
        view = catalog_view (endpoints, library);
        window = show_view (view);
        assert (spin_until (() => card_count (view) == 2));
        assert (catalog_cache_files (library).length == 1);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
    window.destroy ();
}

private void test_cache_first_revalidation_and_fallback () {
    var endpoints = new CatalogEndpoints ();
    var library = catalog_library ();
    var view = catalog_view (endpoints, library);
    var window = show_view (view);
    assert (spin_until (() => card_count (view) == 2));
    window.destroy ();

    uint64 hits = Kitsune.PublicReleaseCache.catalog_hits;
    endpoints.page_one_count = 3;
    endpoints.pause_next = true;
    view = catalog_view (endpoints, library);
    window = show_view (view);
    assert (spin_until (() => endpoints.delayed_request_arrived));
    assert (card_count (view) == 2);
    assert (Kitsune.PublicReleaseCache.catalog_hits == hits + 1);
    endpoints.release_delayed ();
    assert (spin_until (() => card_count (view) == 3));
    assert (first_card (view).release.id == 1);
    window.destroy ();

    endpoints.fail_next = true;
    view = catalog_view (endpoints, library);
    window = show_view (view);
    assert (spin_until (() => endpoints.pages.length == 3 &&
        view.client.transport.scheduler.active == 0));
    assert (card_count (view) == 3);
    assert (find_button (view, "Retry") == null);
    window.destroy ();
}

private void test_filtered_cache_key_and_generation () {
    var endpoints = new CatalogEndpoints ();
    var library = catalog_library ();
    var filters = new Kitsune.CatalogFilters ();
    filters.genre_ids = { 7, 42 };
    filters.sorting = "RATING_DESC";
    filters.from_year = 1985;
    var view = catalog_view (endpoints, library);
    view.apply_filters (filters);
    var window = show_view (view);
    assert (spin_until (() => card_count (view) == 2));
    window.destroy ();

    endpoints.pause_next = true;
    view = catalog_view (endpoints, library);
    view.apply_filters (filters);
    window = show_view (view);
    assert (spin_until (() => endpoints.delayed_request_arrived));
    assert (card_count (view) == 2);
    // A changed sort must neither hit the first cache nor subscribe to its delayed refresh.
    filters.sorting = "YEAR_ASC";
    endpoints.fail_next = true;
    view.apply_filters (filters);
    assert (spin_until (() => find_button (view, "Retry") != null));
    endpoints.release_delayed ();
    spin_for (50);
    assert (card_count (view) == 0);
    window.destroy ();

    var other = new CatalogEndpoints ();
    other.fail_next = true;
    view = catalog_view (other, library);
    filters.sorting = "RATING_DESC";
    view.apply_filters (filters);
    window = show_view (view);
    assert (spin_until (() => find_button (view, "Retry") != null));
    assert (card_count (view) == 0);
    window.destroy ();
}

private void test_cached_second_page_replaced_once () {
    var endpoints = new CatalogEndpoints ();
    endpoints.last_page = 2;
    var library = catalog_library ();
    var view = catalog_view (endpoints, library);
    var window = show_view (view);
    assert (spin_until (() => card_count (view) == 4));
    window.destroy ();

    endpoints.page_two_count = 3;
    view = catalog_view (endpoints, library);
    window = show_view (view);
    assert (spin_until_stepped (() => endpoints.pages.length == 3));
    endpoints.pause_next = true;
    assert (spin_until (() => endpoints.delayed_request_arrived));
    assert (card_count (view) == 4);
    endpoints.release_delayed ();
    assert (spin_until (() => card_count (view) == 5));
    int[] ids = { 1, 2, 101, 102, 103 };
    var child = flowbox_of (view).get_first_child ();
    foreach (int id in ids) {
        assert (((Kitsune.ReleaseCard) child).release.id == id);
        child = child.get_next_sibling ();
    }
    assert (endpoints.pages.length == 4);
    window.destroy ();
}

private void test_fallback_after_page_boundary_moves () {
    var endpoints = new CatalogEndpoints ();
    endpoints.last_page = 2;
    var library = catalog_library ();
    var view = catalog_view (endpoints, library);
    var window = show_view (view);
    assert (spin_until (() => card_count (view) == 4));
    window.destroy ();

    // A release moves from the second page onto the first. The revalidated
    // first page must win over the older cached fallback for the second.
    endpoints.page_one_body = """
        {"data":[{"id":1,"name":{"main":"Release 1"}},
                 {"id":101,"name":{"main":"New title"}}],
         "meta":{"pagination":{"current_page":1,"total_pages":2,"total":3}}}
    """;
    endpoints.fail_page = 2;
    view = catalog_view (endpoints, library);
    window = show_view (view);
    assert (spin_until (() => endpoints.pages.length == 4 && end_label_of (view).visible));
    assert (card_count (view) == 3);
    var flow = flowbox_of (view);
    assert (((Kitsune.ReleaseCard) flow.get_child_at_index (1)).release.name.main == "New title");
    assert (((Kitsune.ReleaseCard) flow.get_child_at_index (2)).release.id == 102);
    window.destroy ();
}

private void test_invalid_revalidation_keeps_cached_page () {
    var endpoints = new CatalogEndpoints ();
    var library = catalog_library ();
    var view = catalog_view (endpoints, library);
    var window = show_view (view);
    assert (spin_until (() => card_count (view) == 2));
    window.destroy ();

    // An HTTP 200 without a catalog payload cannot confirm an empty page.
    string[] invalid = {
        """{"error":"unavailable"}""",
        """{"data":null}""",
        """{"data":[null]}""",
        """{"data":[{"id":98,"name":{"main":"Wrong page"}}],
            "meta":{"pagination":{"current_page":2,"total_pages":2}}}"""
    };
    foreach (var body in invalid) {
        endpoints.page_one_body = body;
        view = catalog_view (endpoints, library);
        window = show_view (view);
        assert (spin_until (() => end_label_of (view).visible));
        assert (card_count (view) == 2 && first_card (view).release.id == 1);
        window.destroy ();
    }
    endpoints.fail_next = true;
    view = catalog_view (endpoints, library);
    window = show_view (view);
    assert (spin_until (() => end_label_of (view).visible));
    assert (card_count (view) == 2);
    window.destroy ();
}

private void test_session_change_drops_catalog_rows () {
    var endpoints = new CatalogEndpoints ();
    var library = catalog_library ();
    var transport = new Kitsune.ApiTransport (endpoints.fixture.base_url);
    transport.token = "account-A";
    var view = new Kitsune.CatalogView (new Kitsune.ApiClient (transport), test_image_loader (), library);
    var window = show_view (view);
    assert (spin_until (() => card_count (view) == 2));
    endpoints.pause_next = true;
    transport.token = null;
    assert (spin_until (() => endpoints.delayed_request_arrived));
    assert (card_count (view) == 0);
    endpoints.page_one_count = 3;
    endpoints.release_delayed ();
    assert (spin_until (() => card_count (view) == 3));
    endpoints.fail_next = true;
    transport.token = "account-B";
    assert (spin_until (() => find_button (view, "Retry") != null));
    assert (card_count (view) == 0);
    window.destroy ();
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/catalog-view/cache-narrow-pagination", test_narrow_viewport_keeps_cached_pagination_limit);
    Test.add_func ("/catalog-view/cache-abandoned", test_abandoned_view_releases_pending_request);
    Test.add_func ("/catalog-view/cache-validation", test_invalid_cache_and_bounded_retention);
    Test.add_func ("/catalog-view/cache-clear-delayed", test_cache_clear_during_request);
    Test.add_func ("/catalog-view/cache-revalidation", test_cache_first_revalidation_and_fallback);
    Test.add_func ("/catalog-view/cache-filters", test_filtered_cache_key_and_generation);
    Test.add_func ("/catalog-view/cache-second-page", test_cached_second_page_replaced_once);
    Test.add_func ("/catalog-view/cache-page-overlap", test_fallback_after_page_boundary_moves);
    Test.add_func ("/catalog-view/cache-invalid-revalidation", test_invalid_revalidation_keeps_cached_page);
    Test.add_func ("/catalog-view/cache-session", test_session_change_drops_catalog_rows);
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
