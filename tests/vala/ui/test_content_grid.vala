// SPDX-License-Identifier: GPL-3.0-or-later

// Display tests for Kitsune.ContentGrid, ported from the Python oracle
// tests/test_content_grid.py plus the scroll/error/retry behavior of
// src/kitsune/ui/widgets/content_grid.py. Template children are private,
// so the tests resolve them through the widget tree instead.

private int critical_count = 0;

private void count_critical (string? domain, GLib.LogLevelFlags level, string message) {
    if ((level & (GLib.LogLevelFlags.LEVEL_CRITICAL | GLib.LogLevelFlags.LEVEL_ERROR)) != 0) {
        critical_count++;
    }
    GLib.Log.default_handler (domain, level, message);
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

private Gtk.Widget? direct_child_of_type (Gtk.Widget parent, GLib.Type type) {
    for (var child = parent.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type) {
            return child;
        }
    }
    return null;
}

private Gtk.FlowBox flowbox_of (Kitsune.ContentGrid grid) {
    return find_descendant (grid, typeof (Gtk.FlowBox)) as Gtk.FlowBox;
}

private Gtk.Box content_box_of (Kitsune.ContentGrid grid) {
    return flowbox_of (grid).get_parent () as Gtk.Box;
}

private Gtk.Overlay overlay_of (Kitsune.ContentGrid grid) {
    return grid.get_first_child () as Gtk.Overlay;
}

private Adw.Spinner spinner_of (Kitsune.ContentGrid grid) {
    return direct_child_of_type (content_box_of (grid), typeof (Adw.Spinner)) as Adw.Spinner;
}

private Adw.Spinner initial_spinner_of (Kitsune.ContentGrid grid) {
    return direct_child_of_type (overlay_of (grid), typeof (Adw.Spinner)) as Adw.Spinner;
}

private Gtk.Label end_label_of (Kitsune.ContentGrid grid) {
    return find_descendant (grid, typeof (Gtk.Label)) as Gtk.Label;
}

private Gtk.Revealer pull_refresh_revealer_of (Kitsune.ContentGrid grid) {
    return find_descendant (grid.get_scrolled_window (), typeof (Gtk.Revealer)) as Gtk.Revealer;
}

private Gtk.Revealer scroll_up_revealer_of (Kitsune.ContentGrid grid) {
    return direct_child_of_type (overlay_of (grid), typeof (Gtk.Revealer)) as Gtk.Revealer;
}

private Gtk.Adjustment vadjustment_of (Kitsune.ContentGrid grid) {
    var scrolled = find_descendant (grid, typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
    return scrolled.get_vadjustment ();
}

private Gtk.Window show_grid (Kitsune.ContentGrid grid) {
    var window = new Gtk.Window ();
    window.set_default_size (480, 320);
    window.set_child (grid);
    window.present ();
    return window;
}

private void populate (Kitsune.ContentGrid grid, int count) {
    for (int i = 0; i < count; i++) {
        var label = new Gtk.Label ("item %d".printf (i));
        label.set_size_request (-1, 60);
        grid.append_child (label);
    }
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

private void test_template_no_criticals () {
    critical_count = 0;
    var grid = new Kitsune.ContentGrid ();
    assert (grid != null);
    assert (critical_count == 0);
}

private void test_default_columns () {
    var grid = new Kitsune.ContentGrid ();
    var flowbox = flowbox_of (grid);
    assert (flowbox.get_min_children_per_line () == 2);
    assert (flowbox.get_max_children_per_line () == 6);
}

private void test_narrow_toggle () {
    var grid = new Kitsune.ContentGrid ();
    var flowbox = flowbox_of (grid);
    var content_box = content_box_of (grid);
    grid.set_narrow (true);
    assert (flowbox.get_min_children_per_line () == 1);
    assert (flowbox.get_max_children_per_line () == 2);
    assert (content_box.get_margin_bottom () == 52);
    grid.set_narrow (false);
    assert (flowbox.get_min_children_per_line () == 2);
    assert (flowbox.get_max_children_per_line () == 6);
    assert (content_box.get_margin_bottom () == 0);
}

private void test_append_child_hides_initial_spinner () {
    var grid = new Kitsune.ContentGrid ();
    assert (!grid.has_content ());
    grid.set_spinner_visible (true);
    assert (initial_spinner_of (grid).get_visible ());
    grid.append_child (new Gtk.Label ("test"));
    assert (grid.has_content ());
    assert (!initial_spinner_of (grid).get_visible ());
    assert (flowbox_of (grid).get_first_child () != null);
}

private void test_spinner_routing () {
    var grid = new Kitsune.ContentGrid ();
    grid.set_spinner_visible (true);
    assert (initial_spinner_of (grid).get_visible ());
    assert (!spinner_of (grid).get_visible ());
    grid.append_child (new Gtk.Label ("test"));
    grid.set_spinner_visible (true);
    assert (spinner_of (grid).get_visible ());
    assert (!initial_spinner_of (grid).get_visible ());
    grid.set_spinner_visible (false);
    assert (!spinner_of (grid).get_visible ());
}

private void test_show_end () {
    var grid = new Kitsune.ContentGrid ();
    var end_label = end_label_of (grid);
    grid.set_spinner_visible (true);
    grid.show_end ();
    assert (!spinner_of (grid).get_visible ());
    assert (!initial_spinner_of (grid).get_visible ());
    assert (end_label.get_visible ());
    grid.show_end ("Custom end");
    assert (end_label.get_label () == "Custom end");
}

private void test_clear_resets_state () {
    var grid = new Kitsune.ContentGrid ();
    var end_label = end_label_of (grid);
    grid.append_child (new Gtk.Label ("test"));
    grid.show_end ();
    grid.clear ();
    assert (!grid.has_content ());
    assert (!end_label.get_visible ());
    assert (flowbox_of (grid).get_first_child () == null);
}

private void test_child_activated_signal () {
    var grid = new Kitsune.ContentGrid ();
    Gtk.FlowBoxChild? received = null;
    grid.child_activated.connect ((child) => { received = child; });
    grid.append_child (new Gtk.Label ("test"));
    var flowbox = flowbox_of (grid);
    var child = flowbox.get_first_child () as Gtk.FlowBoxChild;
    assert (child != null);
    GLib.Signal.emit_by_name (flowbox, "child-activated", child);
    assert (received == child);
}

private void test_show_error_without_content () {
    var grid = new Kitsune.ContentGrid ();
    grid.set_spinner_visible (true);
    grid.show_error ();
    assert (!spinner_of (grid).get_visible ());
    assert (!initial_spinner_of (grid).get_visible ());
    var error = direct_child_of_type (overlay_of (grid), typeof (Gtk.Box)) as Gtk.Box;
    assert (error != null);
    assert (error.get_orientation () == Gtk.Orientation.VERTICAL);
    var image = find_descendant (error, typeof (Gtk.Image)) as Gtk.Image;
    assert (image != null);
    assert (image.get_icon_name () == "net.armatik.Kitsune.cross-large-symbolic");
    assert (image.get_pixel_size () == 48);
    var label = find_descendant (error, typeof (Gtk.Label)) as Gtk.Label;
    assert (label != null);
    assert (label.get_label () == "Failed to load content");
    // No retry handler connected: Python parity omits the Retry button.
    assert (find_descendant (error, typeof (Gtk.Button)) == null);
    grid.clear_error ();
    assert (direct_child_of_type (overlay_of (grid), typeof (Gtk.Box)) == null);
}

private void test_show_error_replaces_previous () {
    var grid = new Kitsune.ContentGrid ();
    grid.show_error ();
    grid.show_error ();
    int boxes = 0;
    var overlay = overlay_of (grid);
    for (var child = overlay.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == typeof (Gtk.Box)) {
            boxes++;
        }
    }
    assert (boxes == 1);
    grid.clear_error ();
}

private void test_show_error_with_content_and_retry () {
    var grid = new Kitsune.ContentGrid ();
    grid.append_child (new Gtk.Label ("test"));
    int retry_count = 0;
    grid.retry.connect (() => { retry_count++; });
    grid.show_error ();
    var error = direct_child_of_type (content_box_of (grid), typeof (Gtk.Box)) as Gtk.Box;
    assert (error != null);
    assert (error.get_margin_top () == 24);
    assert (error.get_margin_bottom () == 24);
    assert (error.get_prev_sibling () == spinner_of (grid));
    var button = find_descendant (error, typeof (Gtk.Button)) as Gtk.Button;
    assert (button != null);
    assert (button.get_label () == "Retry");
    GLib.Signal.emit_by_name (button, "clicked");
    assert (retry_count == 1);
    grid.clear_error ();
    assert (direct_child_of_type (content_box_of (grid), typeof (Gtk.Box)) == null);
}

private void test_pull_refresh_revealer () {
    var grid = new Kitsune.ContentGrid ();
    var revealer = pull_refresh_revealer_of (grid);
    var window = show_grid (grid);
    grid.width_request = 1760;
    populate (grid, 60);
    assert (spin_until (() => grid.get_width () > 1600 && flowbox_of (grid).get_width () > 0));
    int cards_width = flowbox_of (grid).get_width ();
    assert (!revealer.get_reveal_child ());
    grid.set_pull_refresh_active (true);
    assert (spin_until (() => revealer.child_revealed && revealer.child.get_width () > 0));
    var viewport = revealer.get_ancestor (typeof (Gtk.Viewport));
    assert (revealer.child.get_width () == viewport.get_width ());
    assert (cards_width < viewport.get_width () && flowbox_of (grid).get_width () == cards_width);
    Graphene.Rect spinner;
    assert (revealer.child.get_first_child ().compute_bounds (viewport, out spinner));
    assert (Math.fabs (spinner.origin.x + spinner.size.width / 2 - viewport.get_width () / 2.0) <= 1);
    grid.set_pull_refresh_active (false);
    assert (spin_until (() => !revealer.child_revealed));
    window.destroy ();
}

private void test_scroll_revealer_and_near_end () {
    var grid = new Kitsune.ContentGrid ();
    var window = show_grid (grid);
    populate (grid, 200);
    var adj = vadjustment_of (grid);
    assert (spin_until (() => adj.get_upper () > adj.get_page_size () + 400));
    int near_end_count = 0;
    grid.scroll_near_end.connect (() => { near_end_count++; });
    adj.set_value (700);
    assert (scroll_up_revealer_of (grid).get_reveal_child ());
    assert (near_end_count == 0);
    adj.set_value (0);
    assert (!scroll_up_revealer_of (grid).get_reveal_child ());
    adj.set_value (adj.get_upper () - adj.get_page_size ());
    assert (near_end_count >= 1);
    window.destroy ();
}

private void test_scroll_up_button () {
    var grid = new Kitsune.ContentGrid ();
    var window = show_grid (grid);
    populate (grid, 200);
    var adj = vadjustment_of (grid);
    assert (spin_until (() => adj.get_upper () > adj.get_page_size () + 400));
    adj.set_value (800);
    var button = find_descendant (scroll_up_revealer_of (grid), typeof (Gtk.Button)) as Gtk.Button;
    assert (button != null);
    GLib.Signal.emit_by_name (button, "clicked");
    assert (adj.get_value () == 0);
    window.destroy ();
}

private void test_clear_resets_scroll () {
    var grid = new Kitsune.ContentGrid ();
    var window = show_grid (grid);
    populate (grid, 200);
    var adj = vadjustment_of (grid);
    assert (spin_until (() => adj.get_upper () > adj.get_page_size () + 400));
    adj.set_value (500);
    grid.clear ();
    assert (adj.get_value () == 0);
    window.destroy ();
}

private void test_clear_preserves_scroll () {
    var grid = new Kitsune.ContentGrid ();
    var window = show_grid (grid);
    populate (grid, 200);
    var adj = vadjustment_of (grid);
    assert (spin_until (() => adj.get_upper () > adj.get_page_size () + 400));
    adj.set_value (500);
    grid.clear (true);
    populate (grid, 200);
    assert (spin_until (() => adj.get_upper () > adj.get_page_size () + 400));
    spin_for (100);
    assert (adj.get_value () == 500);
    window.destroy ();
}

// ---------------------------------------------------------------------------
// ItemsGridView shared-base regression fixture (audit findings 2 and 8).
// ---------------------------------------------------------------------------

private int flowbox_child_count (Gtk.FlowBox flowbox) {
    int count = 0;
    for (var child = flowbox.get_first_child (); child != null; child = child.get_next_sibling ()) {
        count++;
    }
    return count;
}

private Gtk.Label end_label_in_content_box (Kitsune.ContentGrid grid) {
    for (var child = content_box_of (grid).get_first_child (); child != null;
            child = child.get_next_sibling ()) {
        if (child.get_type () == typeof (Gtk.Label)) {
            return child as Gtk.Label;
        }
    }
    return null;
}

private class FakeItem : Object {
    public string name { get; set; default = ""; }

    public FakeItem (string name) {
        this.name = name;
    }
}

private class FakeReleasesView : Kitsune.NestedReleasesView {
    public int retry_count = 0;
    public int narrow_count = 0;

    public override void refresh () {
    }

    public override void retry () {
        retry_count++;
    }

    public override void set_narrow (bool narrow) {
        narrow_count++;
    }
}

private class FakeItemsGridView : Kitsune.ItemsGridView {
    public Object[] next_items = {};
    public bool fail_next = false;
    public int load_count = 0;
    public FakeReleasesView nested;

    public Kitsune.ContentGrid the_grid {
        get { return grid; }
    }

    public override void refresh () {
        load ();
    }

    protected override void load_items () {
        load_count++;
        if (fail_next) {
            fail_next = false;
            items_failed ();
            return;
        }
        items_loaded (next_items);
    }

    protected override Gtk.Widget create_card (Object item) {
        string name = "";
        if (item is FakeItem) {
            name = ((FakeItem) item).name;
        }
        return new Gtk.Label (name);
    }

    protected override Object? item_from_card (Gtk.Widget card) {
        // Production contract: the base passes the FlowBoxChild itself;
        // the card widget is its child.
        Gtk.Widget widget = card;
        if (card is Gtk.FlowBoxChild) {
            widget = ((Gtk.FlowBoxChild) card).get_child ();
        }
        foreach (var item in next_items) {
            if (((Gtk.Label) widget).get_text () == ((FakeItem) item).name) {
                return item;
            }
        }
        return null;
    }

    protected override string item_name_of (Object item) {
        if (item is FakeItem) {
            return ((FakeItem) item).name;
        }
        return "";
    }

    protected override void show_item_releases (Object item) {
        // Production navigation path: the base swaps in the nested view.
        show_releases (item, nested);
    }
}

private Gtk.Window show_view (Gtk.Widget view) {
    var window = new Gtk.Window ();
    window.set_default_size (480, 320);
    window.set_child (view);
    window.present ();
    return window;
}

private void test_items_grid_reload_replaces_content () {
    var view = new FakeItemsGridView ();
    view.next_items = { new FakeItem ("a"), new FakeItem ("b"), new FakeItem ("c"), new FakeItem ("d"), new FakeItem ("e"), new FakeItem ("f") };
    var window = show_view (view);
    view.refresh ();
    // Retry while the first snapshot is only partially rendered: the reload
    // boundary must cancel pending batching, not just drain it.
    assert (spin_until (() => {
        int count = flowbox_child_count (flowbox_of (view.the_grid));
        return count > 0 && count < 6;
    }));
    view.retry ();
    assert (view.load_count == 2);
    assert (spin_until (() => flowbox_child_count (flowbox_of (view.the_grid)) == 6));
    spin_for (100);
    // No stale cards from the cancelled partial batch remain.
    assert (flowbox_child_count (flowbox_of (view.the_grid)) == 6);
    window.destroy ();
}

private void test_items_grid_reload_empty_terminal_state () {
    var view = new FakeItemsGridView ();
    view.next_items = { new FakeItem ("a"), new FakeItem ("b"), new FakeItem ("c") };
    var window = show_view (view);
    view.refresh ();
    assert (spin_until (() => flowbox_child_count (flowbox_of (view.the_grid)) == 3));
    // Nonempty → empty reload: cards removed and explicit end state shown.
    view.next_items = {};
    view.retry ();
    assert (spin_until (() => flowbox_child_count (flowbox_of (view.the_grid)) == 0));
    var end_label = end_label_in_content_box (view.the_grid);
    assert (end_label != null);
    assert (end_label.get_visible ());
    assert (end_label.get_label () == "No items");
    window.destroy ();
}

private void test_items_grid_initial_empty_shows_end_state () {
    var view = new FakeItemsGridView ();
    view.next_items = {};
    var window = show_view (view);
    view.refresh ();
    assert (flowbox_child_count (flowbox_of (view.the_grid)) == 0);
    var end_label = end_label_in_content_box (view.the_grid);
    assert (end_label != null);
    assert (end_label.get_visible ());
    assert (end_label.get_label () == "No items");
    window.destroy ();
}

private void test_items_grid_failure_then_retry_success () {
    var view = new FakeItemsGridView ();
    view.next_items = { new FakeItem ("a"), new FakeItem ("b"), new FakeItem ("c") };
    view.fail_next = true;
    var window = show_view (view);
    view.refresh ();
    assert (flowbox_child_count (flowbox_of (view.the_grid)) == 0);
    var error = direct_child_of_type (overlay_of (view.the_grid), typeof (Gtk.Box)) as Gtk.Box;
    assert (error != null);
    // Failure → retry-success: error cleared, new snapshot rendered once.
    view.retry ();
    assert (view.load_count == 2);
    assert (spin_until (() => flowbox_child_count (flowbox_of (view.the_grid)) == 3));
    assert (direct_child_of_type (overlay_of (view.the_grid), typeof (Gtk.Box)) == null);
    window.destroy ();
}

private void test_items_grid_nested_forwarding_contract () {
    var view = new FakeItemsGridView ();
    view.next_items = { new FakeItem ("a") };
    var window = show_view (view);
    view.refresh ();
    assert (spin_until (() => flowbox_child_count (flowbox_of (view.the_grid)) == 1));
    var releases = new FakeReleasesView ();
    view.nested = releases;
    // Navigate through the real production path: card activation.
    var flowbox = flowbox_of (view.the_grid);
    GLib.Signal.emit_by_name (flowbox, "child-activated", flowbox.get_first_child ());
    assert (view.in_releases);
    // Retry while nested forwards to the releases view and does not reload.
    view.retry ();
    assert (releases.retry_count == 1);
    assert (view.load_count == 1);
    // Narrow forwarding reaches the nested view (swap already applied narrow).
    view.set_narrow (true);
    assert (releases.narrow_count == 2);
    // Nested release activation is forwarded as the base signal.
    Kitsune.Release? received = null;
    view.release_activated.connect ((release) => { received = release; });
    var release = new Kitsune.Release ();
    releases.release_activated (release);
    assert (received == release);
    window.destroy ();
}

private void test_genre_card_has_poster_ambilight () {
    var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-genre-card-XXXXXX"));
    var genre = new Kitsune.Genre () {
        id = 1,
        name = "Drama",
        total_releases = 3
    };
    var card = new Kitsune.GenreCard (genre, new Kitsune.ImageLoader (directory));
    var overlay = find_descendant (card, typeof (Gtk.Overlay)) as Gtk.Overlay;
    var ambilight = overlay.get_child () as Gtk.Picture;
    assert (ambilight != null);
    assert (ambilight.has_css_class ("card-ambilight"));
    assert (!ambilight.can_target);
    var poster = ambilight.get_next_sibling () as Gtk.Picture;
    assert (poster != null);
    assert (poster.has_css_class ("card"));
    assert (poster.has_css_class ("card-hover-glow"));
    assert (card.has_css_class ("card-hover-cell"));
    try {
        directory.delete (null);
    } catch (GLib.Error error) {
    }
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    GLib.Log.set_default_handler (count_critical);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/content-grid/template", test_template_no_criticals);
    Test.add_func ("/content-grid/default-columns", test_default_columns);
    Test.add_func ("/content-grid/narrow-toggle", test_narrow_toggle);
    Test.add_func ("/content-grid/append-child", test_append_child_hides_initial_spinner);
    Test.add_func ("/content-grid/spinner-routing", test_spinner_routing);
    Test.add_func ("/content-grid/show-end", test_show_end);
    Test.add_func ("/content-grid/clear", test_clear_resets_state);
    Test.add_func ("/content-grid/child-activated", test_child_activated_signal);
    Test.add_func ("/content-grid/error-without-content", test_show_error_without_content);
    Test.add_func ("/content-grid/error-replaces-previous", test_show_error_replaces_previous);
    Test.add_func ("/content-grid/error-with-content-retry", test_show_error_with_content_and_retry);
    Test.add_func ("/content-grid/pull-refresh", test_pull_refresh_revealer);
    Test.add_func ("/content-grid/scroll-revealer-near-end", test_scroll_revealer_and_near_end);
    Test.add_func ("/content-grid/scroll-up-button", test_scroll_up_button);
    Test.add_func ("/content-grid/clear-resets-scroll", test_clear_resets_scroll);
    Test.add_func ("/content-grid/clear-preserves-scroll", test_clear_preserves_scroll);
    Test.add_func ("/content-grid/items-grid/reload-replaces-content",
        test_items_grid_reload_replaces_content);
    Test.add_func ("/content-grid/items-grid/reload-empty-terminal-state",
        test_items_grid_reload_empty_terminal_state);
    Test.add_func ("/content-grid/items-grid/initial-empty-end-state",
        test_items_grid_initial_empty_shows_end_state);
    Test.add_func ("/content-grid/items-grid/failure-then-retry-success",
        test_items_grid_failure_then_retry_success);
    Test.add_func ("/content-grid/items-grid/nested-forwarding-contract",
        test_items_grid_nested_forwarding_contract);
    Test.add_func ("/content-grid/genre-card-ambilight", test_genre_card_has_poster_ambilight);
    return Test.run ();
}
