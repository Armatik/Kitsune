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

private Gtk.EventController? mobile_find_controller (Gtk.Widget root, GLib.Type type) {
    var controllers = root.observe_controllers ();
    for (uint index = 0; index < controllers.get_n_items (); index++) {
        var controller = controllers.get_item (index) as Gtk.EventController;
        if (controller != null && controller.get_type () == type) {
            return controller;
        }
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = mobile_find_controller (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private bool mobile_emit_key (Gtk.Widget root, uint keyval) {
    var controller = mobile_find_controller (root, typeof (Gtk.EventControllerKey)) as Gtk.EventControllerKey;
    assert (controller != null);
    bool handled = false;
    GLib.Signal.emit_by_name (controller, "key-pressed", keyval, 0, 0, out handled);
    return handled;
}

private void test_release_details_and_poster_fallback () {
    var release = mobile_release ();
    var editor = new Kitsune.MobileRatingEditor (release, mobile_image_loader (), null);
    assert (!mobile_has_label (editor, "Rate release"));
    assert (mobile_has_label (editor, "Fixture release"));
    assert (mobile_has_label (editor, "2024"));
    var poster = mobile_find_descendant (editor, typeof (Gtk.Picture)) as Gtk.Picture;
    assert (poster != null && poster.paintable == null);
    var summary = poster.get_parent () as Gtk.Box;
    assert (summary != null && summary.orientation == Gtk.Orientation.VERTICAL);
    assert (summary.get_first_child () == poster);
    var title = poster.get_next_sibling () as Gtk.Label;
    assert (title != null && title.label == "Fixture release");
    assert (poster.width_request >= 140 && poster.height_request > poster.width_request);
    var remove = mobile_find_button (editor, "Remove rating");
    assert (remove != null && !remove.sensitive);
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
        var poster = mobile_find_descendant (editor, typeof (Gtk.Picture)) as Gtk.Picture;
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

private void test_neighbor_selection_is_preview_only_until_confirm () {
    var editor = new Kitsune.MobileRatingEditor (mobile_release (), mobile_image_loader (), 7);
    int confirmed = 0;
    int removed = 0;
    editor.score_confirmed.connect ((score) => { confirmed = score; });
    editor.remove_requested.connect (() => { removed++; });
    mobile_score_button (editor, 8).clicked ();
    assert (confirmed == 0 && removed == 0);
    assert (mobile_has_label (editor, "Very good"));
    assert (!mobile_has_label (editor, "8/10 · Very good"));
    var confirm = mobile_find_button (editor, "Set rating");
    assert (confirm != null && confirm.has_css_class ("suggested-action"));
    assert (confirm.hexpand);
    confirm.clicked ();
    assert (confirmed == 8 && removed == 0);
}

private bool mobile_wait_for_position (Adw.Carousel carousel, double position) {
    var timer = new GLib.Timer ();
    while (GLib.Math.fabs (carousel.position - position) > 0.01 && timer.elapsed () < 2.0) {
        while (GLib.MainContext.default ().iteration (false)) {}
    }
    return GLib.Math.fabs (carousel.position - position) <= 0.01;
}

private bool mobile_wait_for_label (Gtk.Widget root, string text) {
    var timer = new GLib.Timer ();
    while (!mobile_has_label (root, text) && timer.elapsed () < 2.0) {
        while (GLib.MainContext.default ().iteration (false)) {}
    }
    return mobile_has_label (root, text);
}

private void test_native_carousel_keyboard_and_clamping () {
    var editor = new Kitsune.MobileRatingEditor (mobile_release (), mobile_image_loader (), 1);
    var window = new Adw.ApplicationWindow (null) { default_width = 360, default_height = 640 };
    window.content = editor;
    window.present ();
    var carousel = mobile_find_descendant (editor, typeof (Adw.Carousel)) as Adw.Carousel;
    assert (carousel != null && carousel.interactive);
    assert (carousel.hexpand && carousel.halign == Gtk.Align.FILL);
    assert (carousel.n_pages == 10);
    mobile_score_button (editor, 2).clicked ();
    assert (mobile_wait_for_position (carousel, 1.0));
    assert (mobile_wait_for_label (editor, "Very bad"));
    assert (mobile_emit_key (editor, 0xff51));
    assert (mobile_wait_for_position (carousel, 0.0));
    assert (mobile_wait_for_label (editor, "Terrible"));
    assert (mobile_emit_key (editor, 0xff51));
    assert (mobile_wait_for_position (carousel, 0.0));
    assert (mobile_emit_key (editor, 0xff53));
    assert (mobile_wait_for_position (carousel, 1.0));
    assert (mobile_wait_for_label (editor, "Very bad"));
    window.destroy ();
}

private void test_carousel_scales_smoothly_with_position () {
    var editor = new Kitsune.MobileRatingEditor (mobile_release (), mobile_image_loader (), 1);
    var window = new Adw.ApplicationWindow (null) { default_width = 360, default_height = 640 };
    window.content = editor;
    window.present ();
    var carousel = mobile_find_descendant (editor, typeof (Adw.Carousel)) as Adw.Carousel;
    var first = mobile_score_button (editor, 1);
    var second = mobile_score_button (editor, 2);
    bool intermediate_seen = false;
    carousel.notify["position"].connect (() => {
        if (carousel.position > 0.4 && carousel.position < 0.6) {
            intermediate_seen = true;
            assert (first.width_request > 56 && first.width_request < 104);
            assert (second.width_request > 56 && second.width_request < 104);
            assert ((first.width_request - second.width_request).abs () <= 2);
        }
    });
    second.clicked ();
    assert (mobile_wait_for_position (carousel, 1.0));
    assert (intermediate_seen);
    assert (second.width_request == 104);
    assert (first.width_request == 56);
    assert (second.get_parent ().width_request == 112);
    assert (first.get_parent ().width_request == 112);
    window.destroy ();
}

private void test_remove_is_separate_from_confirmation () {
    var editor = new Kitsune.MobileRatingEditor (mobile_release (), mobile_image_loader (), 7);
    int confirmed = 0;
    int removed = 0;
    editor.score_confirmed.connect ((score) => { confirmed = score; });
    editor.remove_requested.connect (() => { removed++; });
    var remove = mobile_find_button (editor, "Remove rating");
    assert (remove != null && remove.sensitive);
    remove.clicked ();
    assert (removed == 1 && confirmed == 0);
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
    assert (editor.vexpand);
    assert (editor.height_request == -1);
    assert (editor.margin_top == 0 && editor.margin_bottom == 16);
    var handle = editor.get_first_child () as Gtk.Box;
    assert (handle != null && handle.has_css_class ("rating-drag-handle"));
    assert (mobile_find_descendant (editor, typeof (Gtk.ScrolledWindow)) != null);
    assert (mobile_find_descendant (editor, typeof (Adw.Clamp)) != null);
    assert (mobile_find_descendant (editor, typeof (Adw.Carousel)) != null);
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
    Test.add_func ("/mobile-rating/preview-confirm", test_neighbor_selection_is_preview_only_until_confirm);
    Test.add_func ("/mobile-rating/native-carousel-keyboard-clamp", test_native_carousel_keyboard_and_clamping);
    Test.add_func ("/mobile-rating/carousel-continuous-scale", test_carousel_scales_smoothly_with_position);
    Test.add_func ("/mobile-rating/remove", test_remove_is_separate_from_confirmation);
    Test.add_func ("/mobile-rating/poster-cancellation", test_delayed_poster_is_cancelled_on_dispose);
    Test.add_func ("/mobile-rating/360-dispose", test_360px_layout_and_dispose);
    int result = Test.run ();
    cleanup_image_test_tls ();
    return result;
}
