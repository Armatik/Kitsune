// SPDX-License-Identifier: GPL-3.0-or-later

private Kitsune.ReleaseRating rating_with_average (double? average, int votes) {
    var rating = new Kitsune.ReleaseRating ();
    rating.average = average;
    rating.votes = votes;
    for (int score = 0; score < rating.distribution.length; score++) {
        rating.distribution[score] = score % 3 == 0 ? 0 : score;
    }
    return rating;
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

private Gtk.Button? find_rating_button (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.tooltip_text == "Rating") {
            return button;
        }
        var found = find_rating_button (child);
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

private void collect_progress_bars (Gtk.Widget root, GLib.GenericArray<Gtk.ProgressBar> bars) {
    var bar = root as Gtk.ProgressBar;
    if (bar != null) {
        bars.add (bar);
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        collect_progress_bars (child, bars);
    }
}

private void assert_ten_bars (Gtk.Widget container) {
    var bars = new GLib.GenericArray<Gtk.ProgressBar> ();
    collect_progress_bars (container, bars);
    assert (bars.length == 10);
    assert (bars.get (0).fraction == 0.0);
    assert (GLib.Math.fabs (bars.get (1).fraction - 0.125) < 0.001);
    assert (bars.get (3).fraction == 0.0);
    assert (bars.get (8).fraction == 1.0);
}

private Adw.BottomSheet? find_bottom_sheet (Gtk.Widget host) {
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        var sheet = find_descendant (toplevel, typeof (Adw.BottomSheet)) as Adw.BottomSheet;
        if (sheet != null) {
            return sheet;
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

private void test_null_hides_section () {
    var section = new Kitsune.ReleaseRatingSection ();
    section.set_rating (rating_with_average (8.5, 6));
    assert (section.visible);
    section.set_rating (null);
    assert (!section.visible);
}

private void test_zero_votes_has_no_average () {
    var section = new Kitsune.ReleaseRatingSection ();
    section.set_rating (rating_with_average (null, 0));
    assert (section.visible);
    assert (has_label (section, "No ratings yet"));
    assert (!has_label (section, "0.0"));
}

private void test_compact_summary_is_background_free () {
    var section = new Kitsune.ReleaseRatingSection ();
    section.set_rating (rating_with_average (8.5, 6));
    assert (has_label (section, "★ 8.5"));
    assert (has_label (section, "6 votes"));
    var button = find_rating_button (section);
    assert (button != null);
    assert (button.has_css_class ("flat"));
    assert (!button.has_css_class ("pill"));
    assert (!button.has_css_class ("card"));
}

private void test_desktop_popover_contains_distribution () {
    var window = new Adw.ApplicationWindow (null);
    var section = new Kitsune.ReleaseRatingSection ();
    window.set_content (section);
    section.set_rating (rating_with_average (8.5, 6));
    window.present ();
    var button = find_rating_button (section);
    assert (button != null);
    button.clicked ();
    assert (spin_until (() => {
        var opened = find_descendant (section, typeof (Gtk.Popover)) as Gtk.Popover;
        return opened != null && opened.visible;
    }));
    var popover = find_descendant (section, typeof (Gtk.Popover)) as Gtk.Popover;
    assert (popover != null);
    assert (popover.visible);
    assert (has_label (popover, "Rating distribution"));
    assert_ten_bars (popover);
    popover.popdown ();
    window.destroy ();
}

private void test_narrow_bottom_sheet_is_modal () {
    var window = new Adw.ApplicationWindow (null);
    var section = new Kitsune.ReleaseRatingSection ();
    window.set_content (section);
    section.set_rating (rating_with_average (8.5, 6));
    section.set_narrow (true);
    window.present ();
    var button = find_rating_button (section);
    assert (button != null);
    button.clicked ();
    assert (spin_until (() => {
        var opened = find_bottom_sheet (window);
        return opened != null && opened.visible;
    }));
    assert (find_descendant (section, typeof (Gtk.Popover)) == null);
    var sheet = find_bottom_sheet (window);
    assert (sheet != null);
    assert (sheet.visible);
    assert (sheet.modal);
    assert (has_label (sheet, "Rating distribution"));
    assert_ten_bars (sheet);
    sheet.open = false;
    window.destroy ();
}

public int main (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    Adw.init ();

    Test.add_func ("/release-rating/null", test_null_hides_section);
    Test.add_func ("/release-rating/zero-votes", test_zero_votes_has_no_average);
    Test.add_func ("/release-rating/compact-summary", test_compact_summary_is_background_free);
    Test.add_func ("/release-rating/desktop-popover", test_desktop_popover_contains_distribution);
    Test.add_func ("/release-rating/narrow-bottom-sheet", test_narrow_bottom_sheet_is_modal);
    return Test.run ();
}
