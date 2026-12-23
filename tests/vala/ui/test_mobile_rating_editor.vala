// SPDX-License-Identifier: GPL-3.0-or-later

private Gtk.Widget? mobile_find_descendant (Gtk.Widget root, GLib.Type type) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type) {
            return child;
        }
        var found = mobile_find_descendant (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Picture? mobile_poster (Gtk.Widget root) {
    var picture = root as Gtk.Picture;
    if (picture != null && picture.name == "rating-poster") {
        return picture;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = mobile_poster (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Picture? mobile_ambilight (Gtk.Widget root) {
    var picture = root as Gtk.Picture;
    if (picture != null && picture.has_css_class ("card-ambilight")) {
        return picture;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = mobile_ambilight (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? mobile_find_button (Gtk.Widget root, string label) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.label == label) {
            return button;
        }
        var found = mobile_find_button (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? mobile_score_button (Gtk.Widget root, int score) {
    string tooltip = "Rate %d".printf (score);
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.tooltip_text == tooltip) {
            return button;
        }
        var found = mobile_score_button (child, score);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private bool mobile_has_label (Gtk.Widget root, string text) {
    var label = root as Gtk.Label;
    if (label != null && label.label == text) {
        return true;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (mobile_has_label (child, text)) {
            return true;
        }
    }
    return false;
}

private Kitsune.Release mobile_release () {
    var release = new Kitsune.Release ();
    release.id = 42;
    release.name.main = "Fixture release";
    release.year = 2024;
    return release;
}

private Kitsune.ImageLoader mobile_image_loader () {
    return new Kitsune.ImageLoader (GLib.File.new_for_path ("/tmp/kitsune-mobile-rating-test"));
}

private void test_release_details_and_poster_fallback () {
    var release = mobile_release ();
    var editor = new Kitsune.MobileRatingEditor (release, mobile_image_loader (), null);
    assert (!mobile_has_label (editor, "Rate release"));
    assert (mobile_has_label (editor, "Fixture release"));
    assert (mobile_has_label (editor, "2024"));
    var poster = mobile_poster (editor);
    assert (poster != null && poster.paintable == null);
    assert (poster.content_fit == Gtk.ContentFit.COVER);
    var surface = poster.get_parent () as Gtk.Overlay;
    assert (surface != null && surface.overflow == Gtk.Overflow.HIDDEN);
    assert (surface.has_css_class ("rating-poster"));
    assert (!mobile_has_label (editor, "With the same rating"));
    assert (mobile_find_descendant (editor, typeof (Adw.NavigationSplitView)) == null);
    assert (!poster.has_css_class ("card"));
    assert (mobile_find_button (editor, "Remove rating") == null);
}

private void test_empty_poster_uses_nonempty_preview () {
    try {
        var fixture = new ImageTestServer ();
        var release = mobile_release ();
        release.poster = "";
        release.poster_preview = fixture.base_url + "/preview.png";
        var loader = new Kitsune.ImageLoader (
            GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-mobile-rating-XXXXXX")), test_session ());
        var editor = new Kitsune.MobileRatingEditor (release, loader, null);
        var poster = mobile_poster (editor);
        var timer = new GLib.Timer ();
        while (poster.paintable == null && timer.elapsed () < 2.0) {
            while (GLib.MainContext.default ().iteration (false)) {}
        }
        assert (fixture.hits_for ("/preview.png") == 1);
        assert (poster.paintable != null);
        fixture.server.disconnect ();
        remove_tree (loader.cache_root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_grid_selection_is_preview_only_until_confirm () {
    var editor = new Kitsune.MobileRatingEditor (mobile_release (), mobile_image_loader (), 7);
    int confirmed = 0;
    int removed = 0;
    editor.score_confirmed.connect ((score) => { confirmed = score; });
    editor.remove_requested.connect (() => { removed++; });
    mobile_score_button (editor, 8).clicked ();
    assert (confirmed == 0 && removed == 0);
    assert (!mobile_has_label (editor, "Very good"));
    assert (!mobile_has_label (editor, "8/10 · Very good"));
    var confirm = mobile_find_button (editor, "Set rating");
    assert (confirm != null && confirm.has_css_class ("suggested-action"));
    assert (confirm.has_css_class ("pill"));
    confirm.clicked ();
    assert (confirmed == 8 && removed == 0);
}

private void test_offline_disables_confirmation_but_preserves_preview () {
    var editor = new Kitsune.MobileRatingEditor (mobile_release (), mobile_image_loader (), 7);
    int confirmed = 0;
    editor.score_confirmed.connect ((score) => { confirmed = score; });
    editor.set_server_actions_available (false);
    var score = mobile_score_button (editor, 8);
    var confirm = mobile_find_button (editor, "Set rating");
    assert (score.sensitive);
    assert (!confirm.sensitive);
    score.clicked ();
    confirm.clicked ();
    assert (confirmed == 0);
    assert (((Gtk.ToggleButton) score).active);
    editor.set_server_actions_available (true);
    assert (confirm.sensitive);
    confirm.clicked ();
    assert (confirmed == 8);
}

private void test_offline_unrated_confirmation_still_dismisses () {
    var editor = new Kitsune.MobileRatingEditor (mobile_release (), mobile_image_loader (), null);
    int dismissed = 0;
    editor.dismiss_requested.connect (() => { dismissed++; });
    editor.set_server_actions_available (false);
    var confirm = mobile_find_button (editor, "Do not rate");
    assert (confirm.sensitive);
    confirm.clicked ();
    assert (dismissed == 1);
}

private void test_unrated_action_dismisses_without_mutation () {
    var editor = new Kitsune.MobileRatingEditor (mobile_release (), mobile_image_loader (), null);
    int confirmed = 0;
    int removed = 0;
    int dismissed = 0;
    editor.score_confirmed.connect ((score) => { confirmed = score; });
    editor.remove_requested.connect (() => { removed++; });
    editor.dismiss_requested.connect (() => { dismissed++; });
    assert (((Gtk.ToggleButton) mobile_score_button (editor, 5)).active);
    assert (mobile_find_descendant (editor, typeof (Adw.Carousel)) == null);
    var confirm = mobile_find_button (editor, "Do not rate");
    assert (confirm != null);
    assert (!confirm.has_css_class ("suggested-action"));
    confirm.clicked ();
    assert (dismissed == 1 && confirmed == 0 && removed == 0);
}

private void test_action_removes_existing_rating () {
    var editor = new Kitsune.MobileRatingEditor (mobile_release (), mobile_image_loader (), 7);
    int confirmed = 0;
    int removed = 0;
    int dismissed = 0;
    editor.score_confirmed.connect ((score) => { confirmed = score; });
    editor.remove_requested.connect (() => { removed++; });
    editor.dismiss_requested.connect (() => { dismissed++; });
    mobile_score_button (editor, 9).clicked ();
    var confirm = mobile_find_button (editor, "Do not rate");
    assert (confirm != null);
    confirm.clicked ();
    assert (removed == 1 && dismissed == 0 && confirmed == 0);
}

private void test_score_color_ranges () {
    var editor = new Kitsune.MobileRatingEditor (mobile_release (), mobile_image_loader (), null);
    for (int score = 1; score <= 4; score++) {
        assert (mobile_score_button (editor, score).has_css_class ("own-rating-low"));
    }
    for (int score = 5; score <= 6; score++) {
        assert (mobile_score_button (editor, score).has_css_class ("own-rating-neutral"));
    }
    for (int score = 7; score <= 9; score++) {
        assert (mobile_score_button (editor, score).has_css_class ("own-rating-high"));
    }
    assert (mobile_score_button (editor, 10).has_css_class ("own-rating-perfect"));
}

private void test_ambilight_strengthens_for_high_scores () {
    var editor = new Kitsune.MobileRatingEditor (mobile_release (), mobile_image_loader (), 7);
    var glow = mobile_ambilight (editor);
    assert (glow != null && glow.content_fit == Gtk.ContentFit.COVER);
    assert (!glow.has_css_class ("rating-ambilight-8"));
    assert (!glow.has_css_class ("rating-ambilight-9"));
    assert (!glow.has_css_class ("rating-ambilight-10"));
    mobile_score_button (editor, 8).clicked ();
    assert (glow.has_css_class ("rating-ambilight-8"));
    assert (!glow.has_css_class ("rating-ambilight-9"));
    mobile_score_button (editor, 9).clicked ();
    assert (!glow.has_css_class ("rating-ambilight-8"));
    assert (glow.has_css_class ("rating-ambilight-9"));
    mobile_score_button (editor, 10).clicked ();
    assert (!glow.has_css_class ("rating-ambilight-9"));
    assert (glow.has_css_class ("rating-ambilight-10"));
    mobile_score_button (editor, 4).clicked ();
    assert (!glow.has_css_class ("rating-ambilight-10"));
}

private void test_delayed_poster_is_cancelled_on_dispose () {
    try {
        var fixture = new ImageTestServer ();
        var release = mobile_release ();
        release.poster = fixture.base_url + "/slow";
        var loader = new Kitsune.ImageLoader (
            GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-mobile-rating-XXXXXX")), test_session ());
        var editor = new Kitsune.MobileRatingEditor (release, loader, 7);
        var timer = new GLib.Timer ();
        while (!fixture.paused && timer.elapsed () < 2.0) {
            while (GLib.MainContext.default ().iteration (false)) {}
        }
        assert (fixture.paused);
        var weak_editor = GLib.WeakRef (editor);
        editor.dispose ();
        editor = null;
        fixture.release ();
        while (GLib.MainContext.default ().iteration (false)) {}
        assert (weak_editor.get () == null);
        fixture.server.disconnect ();
        remove_tree (loader.cache_root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_360px_layout_and_dispose () {
    var editor = new Kitsune.MobileRatingEditor (mobile_release (), mobile_image_loader (), 7);
    var window = new Adw.ApplicationWindow (null) { default_width = 360, default_height = 640 };
    window.content = editor;
    window.present ();
    int minimum = 0;
    int natural = 0;
    int minimum_baseline = 0;
    int natural_baseline = 0;
    editor.measure (Gtk.Orientation.HORIZONTAL, -1, out minimum, out natural,
        out minimum_baseline, out natural_baseline);
    assert (minimum <= 360 && natural <= 360);
    var handle = editor.child.get_first_child () as Gtk.Box;
    assert (handle != null && handle.has_css_class ("rating-drag-handle"));
    assert (handle.margin_top == 8);
    assert (mobile_find_descendant (editor, typeof (Gtk.ScrolledWindow)) != null);
    assert (mobile_find_descendant (editor, typeof (Adw.Clamp)) != null);
    for (int score = 1; score <= 10; score++) {
        var button = mobile_score_button (editor, score);
        var grid = button.get_parent () as Gtk.Grid;
        assert (grid.get_child_at ((score - 1) % 5, score > 5 ? 0 : 1) == button);
    }
    window.destroy ();
    window = null;
    var weak_editor = GLib.WeakRef (editor);
    editor = null;
    while (GLib.MainContext.default ().iteration (false)) {}
    assert (weak_editor.get () == null);
}

public int main (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    Adw.init ();
    try {
        prepare_image_test_tls ();
    } catch (GLib.Error error) {
        GLib.error ("Unable to prepare test TLS: %s", error.message);
    }
    Test.add_func ("/mobile-rating/details-fallback", test_release_details_and_poster_fallback);
    Test.add_func ("/mobile-rating/empty-poster-preview", test_empty_poster_uses_nonempty_preview);
    Test.add_func ("/mobile-rating/preview-confirm", test_grid_selection_is_preview_only_until_confirm);
    Test.add_func ("/mobile-rating/offline-preview", test_offline_disables_confirmation_but_preserves_preview);
    Test.add_func ("/mobile-rating/offline-unrated-dismiss", test_offline_unrated_confirmation_still_dismisses);
    Test.add_func ("/mobile-rating/unrated-action", test_unrated_action_dismisses_without_mutation);
    Test.add_func ("/mobile-rating/action-removes-existing", test_action_removes_existing_rating);
    Test.add_func ("/mobile-rating/color-ranges", test_score_color_ranges);
    Test.add_func ("/mobile-rating/ambilight", test_ambilight_strengthens_for_high_scores);
    Test.add_func ("/mobile-rating/poster-cancellation", test_delayed_poster_is_cancelled_on_dispose);
    Test.add_func ("/mobile-rating/360-dispose", test_360px_layout_and_dispose);
    int result = Test.run ();
    cleanup_image_test_tls ();
    return result;
}
