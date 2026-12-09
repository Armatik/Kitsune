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
    return direct_child_of_type (content_box_of (grid), typeof (Gtk.Revealer)) as Gtk.Revealer;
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
    assert (flowbox.get_max_children_per_line () == 1);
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
    assert (!revealer.get_reveal_child ());
    grid.set_pull_refresh_active (true);
    assert (revealer.get_reveal_child ());
    grid.set_pull_refresh_active (false);
    assert (!revealer.get_reveal_child ());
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
    return Test.run ();
}
