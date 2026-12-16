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

private Gtk.Image? find_icon (Gtk.Widget root, string resource) {
    var image = root as Gtk.Image;
    if (image != null && image.name == resource) {
        return image;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_icon (child, resource);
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

private void assert_ten_vertical_columns (Gtk.Widget container, bool bottom_sheet = false) {
    var bars = new GLib.GenericArray<Gtk.ProgressBar> ();
    collect_progress_bars (container, bars);
    assert (bars.length == 10);
    int[] expected_counts = { 0, 1, 2, 0, 4, 5, 0, 7, 8, 0 };
    var columns = bars.get (0).get_parent ().get_parent () as Gtk.Box;
    assert (columns != null && columns.orientation == Gtk.Orientation.HORIZONTAL);
    assert (columns.homogeneous);
    int column_count = 0;
    for (var child = columns.get_first_child (); child != null; child = child.get_next_sibling ()) {
        column_count++;
    }
    assert (column_count == 10);
    for (int index = 0; index < 10; index++) {
        var bar = bars.get (index);
        assert (bar.orientation == Gtk.Orientation.VERTICAL);
        assert (bar.inverted);
        assert (bar.vexpand);
        assert (!bottom_sheet || bar.height_request >= 112);
        var column = bar.get_parent () as Gtk.Box;
        assert (column != null && column.orientation == Gtk.Orientation.VERTICAL);
        assert (column.get_parent () == columns);
        var count = column.get_first_child () as Gtk.Label;
        assert (count != null && count.label == expected_counts[index].to_string ());
        assert (count.xalign == 0.5f);
        assert (count.has_css_class ("caption") == bottom_sheet);
        assert (count.get_next_sibling () == bar);
        var footer = bar.get_next_sibling () as Gtk.Box;
        assert (footer != null && footer.orientation == Gtk.Orientation.HORIZONTAL);
        var score = footer.get_first_child () as Gtk.Label;
        assert (score != null && score.label == (index + 1).to_string ());
        assert (score.has_css_class ("caption") == bottom_sheet);
        assert (score.xalign == 0.0f);
        assert (footer.halign == Gtk.Align.CENTER);
        var star = score.get_next_sibling () as Gtk.Label;
        assert (star != null && star.label == "★");
        assert (star.has_css_class ("caption") == bottom_sheet);
        assert (star.has_css_class ("rating-distribution-star"));
        assert (star.get_next_sibling () == null);
        assert (footer.get_next_sibling () == null);
    }
    assert (bars.get (0).fraction == 0.0);
    assert (GLib.Math.fabs (bars.get (1).fraction - 0.125) < 0.001);
    assert (bars.get (3).fraction == 0.0);
    assert (bars.get (8).fraction == 1.0);
}

private Adw.Dialog? find_bottom_sheet_dialog (Gtk.Widget host) {
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        var dialog = find_descendant (toplevel, typeof (Adw.Dialog)) as Adw.Dialog;
        if (dialog != null && dialog.get_mapped ()) {
            return dialog;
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

private void spin_for (int milliseconds) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (timer.elapsed () * 1000 < milliseconds) {
        while (GLib.MainContext.default ().iteration (false)) {}
        GLib.Thread.usleep (2000);
    }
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
    assert (find_icon (section, "community-rating-star").has_css_class ("rating-summary-neutral"));
}

private void test_compact_summary_is_background_free () {
    var section = new Kitsune.ReleaseRatingSection ();
    section.set_rating (rating_with_average (8.5, 6));
    assert (has_label (section, "8.5"));
    assert (has_label (section, "6 votes"));
    var button = find_rating_button (section);
    assert (button != null);
    assert (button.has_css_class ("flat"));
    assert (!button.has_css_class ("pill"));
    assert (!button.has_css_class ("card"));
    assert (button.has_css_class ("rating-summary-button"));
    var icon = find_icon (section, "/net/armatik/Kitsune/rating-community-symbolic.svg");
    assert (icon == null);
    assert (button.has_css_class ("rating-summary-high"));
    var star = find_icon (section, "community-rating-star");
    assert (star != null && star.has_css_class ("rating-summary-high"));
    var paintable = Gtk.IconTheme.get_for_display (Gdk.Display.get_default ()).lookup_icon (
        "net.armatik.Kitsune.starred-symbolic", null, 16, 1, Gtk.TextDirection.NONE, 0);
    assert (paintable is Gtk.SymbolicPaintable);
    assert (section.margin_top == 0 && section.margin_bottom == 0);
    assert (section.margin_start == 0 && section.margin_end == 0);
    assert (button.margin_top == 0 && button.margin_bottom == 0);
    assert (button.margin_start == 0 && button.margin_end == 0);
}

private void assert_summary_tone (Kitsune.ReleaseRatingSection section, string tone) {
    assert (find_rating_button (section).has_css_class (tone));
    assert (find_icon (section, "community-rating-star").has_css_class (tone));
}

private void test_summary_palette_ranges () {
    var section = new Kitsune.ReleaseRatingSection ();
    section.set_rating (rating_with_average (3.5, 10));
    assert_summary_tone (section, "rating-summary-low");
    section.set_rating (rating_with_average (5.5, 10));
    assert_summary_tone (section, "rating-summary-neutral");
    section.set_rating (rating_with_average (8.5, 10));
    assert_summary_tone (section, "rating-summary-high");
    section.set_rating (rating_with_average (10.0, 10));
    assert_summary_tone (section, "rating-summary-perfect");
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
    assert (has_label (popover, "AniLiberty rating"));
    assert (!has_label (popover, "Rating distribution"));
    assert_ten_vertical_columns (popover);
    var desktop_content = popover.child as Gtk.Box;
    assert (desktop_content != null);
    assert (desktop_content.margin_top == 12 && desktop_content.margin_bottom == 12);
    assert (desktop_content.margin_start == 12 && desktop_content.margin_end == 12);
    popover.popdown ();
    window.destroy ();
}

private void test_desktop_popover_reopens_after_external_dismissal () {
    var window = new Adw.ApplicationWindow (null);
    var section = new Kitsune.ReleaseRatingSection ();
    window.set_content (section);
    section.set_rating (rating_with_average (8.5, 6));
    window.present ();
    var button = find_rating_button (section);
    button.clicked ();
    assert (spin_until (() => {
        var opened = find_descendant (section, typeof (Gtk.Popover)) as Gtk.Popover;
        return opened != null && opened.visible;
    }));
    var popover = find_descendant (section, typeof (Gtk.Popover)) as Gtk.Popover;
    popover.popdown ();
    assert (spin_until (() => !popover.visible));
    button.clicked ();
    assert (spin_until (() => {
        var reopened = find_descendant (section, typeof (Gtk.Popover)) as Gtk.Popover;
        return reopened != null && reopened.visible;
    }));
    popover = find_descendant (section, typeof (Gtk.Popover)) as Gtk.Popover;
    assert_ten_vertical_columns (popover);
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
    assert (spin_until (() => find_bottom_sheet_dialog (window) != null));
    assert (find_descendant (section, typeof (Gtk.Popover)) == null);
    var dialog = find_bottom_sheet_dialog (window);
    assert (dialog.presentation_mode == Adw.DialogPresentationMode.BOTTOM_SHEET);
    assert (!(dialog.child is Adw.BottomSheet));
    assert (has_label (dialog, "AniLiberty rating"));
    assert (!has_label (dialog, "ANILIBERTY RATING"));
    var content = dialog.child as Gtk.Box;
    assert (content != null);
    var handle = content.get_first_child () as Gtk.Box;
    assert (handle != null && handle.has_css_class ("rating-drag-handle"));
    assert (handle.width_request == 36 && handle.height_request == 4);
    assert (handle.halign == Gtk.Align.CENTER);
    var heading = handle.get_next_sibling () as Gtk.Label;
    assert (heading != null && heading.label == "AniLiberty rating");
    assert (heading.halign == Gtk.Align.CENTER && heading.xalign == 0.5f);
    assert (heading.has_css_class ("title-2"));
    assert (!heading.has_css_class ("heading"));
    int minimum_width = 0;
    int natural_width = 0;
    int minimum_baseline = 0;
    int natural_baseline = 0;
    content.measure (Gtk.Orientation.HORIZONTAL, -1, out minimum_width, out natural_width,
        out minimum_baseline, out natural_baseline);
    GLib.print ("Narrow distribution natural width: %d px\n", natural_width);
    assert (natural_width <= 350);
    assert_ten_vertical_columns (dialog, true);
    assert (content.margin_top == 12);
    assert (content.margin_start == 8 && content.margin_end == 8);
    assert (content.margin_bottom == 12);
    dialog.close ();
    assert (spin_until (() => find_bottom_sheet_dialog (window) == null));
    window.destroy ();
}

private void test_narrow_bottom_sheet_reopens_after_external_dismissal () {
    var window = new Adw.ApplicationWindow (null);
    var section = new Kitsune.ReleaseRatingSection ();
    window.set_content (section);
    section.set_rating (rating_with_average (8.5, 6));
    section.set_narrow (true);
    window.present ();
    var button = find_rating_button (section);
    button.clicked ();
    assert (spin_until (() => find_bottom_sheet_dialog (window) != null));
    var dialog = find_bottom_sheet_dialog (window);
    assert (dialog != null);
    dialog.close ();
    assert (spin_until (() => find_bottom_sheet_dialog (window) == null));
    button.clicked ();
    assert (spin_until (() => find_bottom_sheet_dialog (window) != null));
    dialog = find_bottom_sheet_dialog (window);
    assert (!(dialog.child is Adw.BottomSheet));
    assert_ten_vertical_columns (dialog, true);
    dialog = find_bottom_sheet_dialog (window);
    dialog.close ();
    assert (spin_until (() => find_bottom_sheet_dialog (window) == null));
    section.set_narrow (false);
    window.destroy ();
}

private void test_mode_switch_cancels_pending_bottom_sheet () {
    var window = new Adw.ApplicationWindow (null);
    var section = new Kitsune.ReleaseRatingSection ();
    window.set_content (section);
    section.set_rating (rating_with_average (8.5, 6));
    section.set_narrow (true);
    window.present ();
    find_rating_button (section).clicked ();
    section.set_narrow (false);
    spin_for (100);
    assert (find_bottom_sheet_dialog (window) == null);
    window.destroy ();
}

public int main (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/release-rating/null", test_null_hides_section);
    Test.add_func ("/release-rating/zero-votes", test_zero_votes_has_no_average);
    Test.add_func ("/release-rating/compact-summary", test_compact_summary_is_background_free);
    Test.add_func ("/release-rating/summary-palette", test_summary_palette_ranges);
    Test.add_func ("/release-rating/desktop-popover", test_desktop_popover_contains_distribution);
    Test.add_func ("/release-rating/desktop-reopen", test_desktop_popover_reopens_after_external_dismissal);
    Test.add_func ("/release-rating/narrow-bottom-sheet", test_narrow_bottom_sheet_is_modal);
    Test.add_func ("/release-rating/narrow-reopen", test_narrow_bottom_sheet_reopens_after_external_dismissal);
    Test.add_func ("/release-rating/pending-mode-switch", test_mode_switch_cancels_pending_bottom_sheet);
    return Test.run ();
}
