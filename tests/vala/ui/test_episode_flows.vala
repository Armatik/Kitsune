// SPDX-License-Identifier: GPL-3.0-or-later

private Kitsune.Episode episode (string name, double ordinal, int? duration = null) {
    var ep = new Kitsune.Episode ();
    ep.name = name;
    ep.ordinal = ordinal;
    ep.duration = duration;
    return ep;
}

private GLib.HashTable<double?, double?> positions () {
    return new GLib.HashTable<double?, double?> (GLib.double_hash, GLib.double_equal);
}

private void test_filter_watch_before_text_and_casefold () {
    var first = episode ("Beginning", 1.5, 10);
    var second = episode ("Финал", 2.0, 20);
    var pos = positions ();
    pos.insert (1.5, -1.0);

    var result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "ФИН", false, pos);
    assert (result.length == 1 && result[0] == second);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "watched", "", true, pos);
    assert (result.length == 1 && result[0] == first);

    // Watched is excluded before text matching: "1.5" matches the
    // unwatched first episode's ordinal, but the filter drops it first.
    result = Kitsune.EpisodeFlows.filter ({first, second}, "unwatched", "1.5", false, pos);
    assert (result.length == 0);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "", true, pos);
    assert (result.length == 2 && result[0] == second && result[1] == first);
}

private void test_filter_ordinal_and_name_search () {
    var first = episode ("Beginning", 1.5, 10);
    var second = episode ("Финал", 2.0, 20);
    var pos = positions ();

    // Casefold folds both ASCII and non-ASCII cases (GLib and Python agree).
    var result = Kitsune.EpisodeFlows.filter ({new Kitsune.Episode () {name = "Финал", ordinal = 9.0}}, "all", "ФИНАЛ", false, pos);
    assert (result.length == 1);

    result = Kitsune.EpisodeFlows.filter ({new Kitsune.Episode () {name = "Beginning", ordinal = 9.0}}, "all", "gIn", false, pos);
    assert (result.length == 1);

    // "1" also matches the first episode's ordinal "1.5"; only "Фин" is unique.
    result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "Фин", false, pos);
    assert (result.length == 1 && result[0] == second);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "нет такого", false, pos);
    assert (result.length == 0);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "  финал  ", false, pos);
    assert (result.length == 1 && result[0] == second);
}

private void test_filter_zero_and_unset_positions_are_unwatched () {
    var first = episode ("A", 1.0, 10);
    var second = episode ("B", 2.0, 10);
    var pos = positions ();
    pos.insert (1.0, 0.0);
    pos.insert (2.0, -1.0);

    var result = Kitsune.EpisodeFlows.filter ({first, second}, "unwatched", "", false, pos);
    assert (result.length == 1 && result[0] == first);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "watched", "", false, pos);
    assert (result.length == 1 && result[0] == second);

    // Missing entries behave as unwatched even with zero duration.
    var third = episode ("C", 3.0, 0);
    result = Kitsune.EpisodeFlows.filter ({first, second, third}, "unwatched", "", false, pos);
    assert (result.length == 2 && result[0] == first && result[1] == third);
}

private void test_filter_newest_first_is_reversal_only () {
    var first = episode ("A", 1.0, 10);
    var second = episode ("B", 2.0, 10);
    var third = episode ("C", 3.0, 10);
    var pos = positions ();

    var result = Kitsune.EpisodeFlows.filter ({first, second, third}, "all", "", false, pos);
    assert (result.length == 3 && result[0] == first && result[2] == third);

    result = Kitsune.EpisodeFlows.filter ({first, second, third}, "all", "", true, pos);
    assert (result.length == 3 && result[0] == third && result[1] == second && result[2] == first);
}

private void test_title_formatting () {
    assert (Kitsune.EpisodeFlows.title (episode ("Beginning", 1.0)) == "1. Beginning");
    assert (Kitsune.EpisodeFlows.title (episode ("Финал", 2.5)) == "2.5. Финал");
    assert (Kitsune.EpisodeFlows.title (episode ("", 3.0)) == "Episode 3");
    // null name must not trip the non-null property assertion.
    assert (Kitsune.EpisodeFlows.title (new Kitsune.Episode () {ordinal = 5.0}) == "Episode 5");
}

private void test_subtitle_formatting () {
    // Completed via sentinel -1 with duration.
    // Completed subtitle uses the standalone "min" msgid, not "min)".
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), -1.0) == "Watched (2 min)");
    // Completed via sentinel without duration.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, null), -1.0) == "Watched");
    // Completed via 90% threshold.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 100), 95.0) == "Watched (1 min)");
    // Partial progress.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), 62.0) == "Remaining: 1 min of 2 min");
    // Zero position with duration: plain duration, not remaining.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), 0.0) == "2 min");
    // Zero position without duration: empty.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, null), 0.0) == "");
    // Qualities follow Python truthiness: null and empty are both absent.
    var mixed = episode ("A", 1.0, 125);
    mixed.hls_1080 = "";
    mixed.hls_720 = "720";
    mixed.hls_480 = null;
    assert (Kitsune.EpisodeFlows.subtitle (mixed, 0.0) == "2 min — 720p");
    var empty_all = episode ("A", 1.0, 125);
    empty_all.hls_1080 = "";
    empty_all.hls_720 = "";
    empty_all.hls_480 = "";
    assert (Kitsune.EpisodeFlows.subtitle (empty_all, 0.0) == "2 min");
    var full = episode ("A", 1.0, 125);
    full.hls_1080 = "1080";
    full.hls_720 = "720";
    full.hls_480 = "480";
    assert (Kitsune.EpisodeFlows.subtitle (full, 0.0) == "2 min — 1080p / 720p / 480p");
}

private void test_ordinal_formatting_parity () {
    // Fractional ordinals use the shortest round-tripping representation,
    // matching Python 1.0.0 str(float) rather than raw binary noise.
    assert (Kitsune.EpisodeFlows.title (episode ("A", 0.1)) == "0.1. A");
    assert (Kitsune.EpisodeFlows.title (episode ("A", 1e15)) == "1000000000000000. A");
    assert (Kitsune.EpisodeFlows.title (episode ("A", 1e15 + 2)) == "1000000000000002. A");
    // The decimal separator must be a dot regardless of the active locale.
    GLib.Environment.set_variable ("LC_NUMERIC", "de_DE.UTF-8", true);
    assert (Kitsune.EpisodeFlows.title (episode ("A", 2.5)) == "2.5. A");
    GLib.Environment.set_variable ("LC_NUMERIC", "C.UTF-8", true);
}

private void test_gettext_msgids () {
    // The msgids must match upstream 1.0.0 exactly: "Episode {}",
    // "Remaining: {} min of {} min", and a standalone "min".
    GLib.Environment.set_variable ("LC_MESSAGES", "C", true);
    assert (Kitsune.EpisodeFlows.title (new Kitsune.Episode () {ordinal = 7.0}) == "Episode 7");
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), 62.0) == "Remaining: 1 min of 2 min");
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), -1.0) == "Watched (2 min)");
    // The Russian catalog is only loaded when the app initializes gettext
    // (approved Phase 6C scope), so the pure suite asserts the msgid-bearing
    // English behavior and the standalone "min" msgid instead.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), -1.0) == "Watched (2 min)");
}


// --- E2: EpisodePreviewCard and cancellable ImageLoader -----------------

private void pump (int64 milliseconds) {
    int64 deadline = GLib.get_monotonic_time () + milliseconds * 1000;
    var context = GLib.MainContext.default ();
    while (GLib.get_monotonic_time () < deadline) {
        context.iteration (false);
    }
}

private void pump_until (GLib.SourceFunc condition, int64 timeout_ms) {
    int64 deadline = GLib.get_monotonic_time () + timeout_ms * 1000;
    var context = GLib.MainContext.default ();
    while (!condition () && GLib.get_monotonic_time () < deadline) {
        context.iteration (true);
    }
}

private Kitsune.EpisodePreviewCard make_card (Kitsune.ImageLoader loader) {
    var card = new Kitsune.EpisodePreviewCard (loader);
    var window = new Gtk.Window ();
    window.set_child (card);
    window.show ();
    return card;
}

private bool has_class (string[] classes, string name) {
    foreach (var entry in classes) {
        if (entry == name) {
            return true;
        }
    }
    return false;
}

private bool card_has_blur (Gtk.Widget widget) {
    if (has_class (widget.get_css_classes (), "episode-blur")) {
        return true;
    }
    for (unowned Gtk.Widget child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (card_has_blur (child)) {
            return true;
        }
    }
    return false;
}

private bool card_non_picture_has_blur (Gtk.Widget card) {
    var picture = card_picture (card);
    for (unowned Gtk.Widget child = card_surface (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        if (child != picture && card_has_blur (child)) {
            return true;
        }
    }
    return false;
}

private Gtk.Picture? card_ambilight (Gtk.Widget card) {
    return (Gtk.Picture?) card_overlay (card).get_child ();
}

private Gtk.Picture? card_picture (Gtk.Widget card) {
    for (unowned Gtk.Widget child = card_surface (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        var picture = child as Gtk.Picture;
        if (picture != null && !has_class (picture.get_css_classes (), "card-ambilight")) {
            return picture;
        }
    }
    return null;
}

private Gtk.Overlay card_overlay (Gtk.Widget card) {
    var clamp = (Adw.Clamp?) ((Gtk.Box) card).get_first_child ();
    return (Gtk.Overlay) (clamp != null ? clamp.get_child () : ((Gtk.Box) card).get_first_child ());
}

private Gtk.Overlay card_surface (Gtk.Widget card) {
    var outer = card_overlay (card);
    for (unowned Gtk.Widget child = outer.get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        var overlay = child as Gtk.Overlay;
        if (overlay != null && overlay != outer &&
            overlay.get_overflow () == Gtk.Overflow.HIDDEN &&
            overlay.has_css_class ("episode-card")) {
            return overlay;
        }
    }
    return outer;
}

private Gtk.Widget? card_label_box (Gtk.Widget card) {
    var overlay = card_surface (card);
    for (unowned Gtk.Widget child = overlay.get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        if (child is Gtk.Box && child.valign == Gtk.Align.END && child.get_margin_bottom () == 8) {
            return child;
        }
    }
    return null;
}

private Gtk.Widget? card_fallback (Gtk.Widget card) {
    for (unowned Gtk.Widget child = card_surface (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        var image = child as Gtk.Image ?? child.get_first_child () as Gtk.Image;
        if (image != null && image.get_icon_name () == "net.armatik.Kitsune.image-missing-symbolic") {
            return image;
        }
    }
    return null;
}

private bool card_has_fallback (Gtk.Widget card) {
    return card_fallback (card) != null;
}

private bool card_check_visible (Gtk.Widget card) {
    for (unowned Gtk.Widget child = card_surface (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        var image = child as Gtk.Image ?? child.get_last_child () as Gtk.Image;
        if (child.visible && image != null && image.visible &&
            image.get_icon_name () == "net.armatik.Kitsune.object-select-symbolic" &&
            has_class (image.get_css_classes (), "episode-check")) {
            return true;
        }
    }
    return false;
}

private bool card_progress_visible (Gtk.Widget card) {
    return card_progress_bar (card) != null;
}

private Gtk.Box? card_progress_box (Gtk.Widget card) {
    for (unowned Gtk.Widget child = card_surface (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        var box = child as Gtk.Box;
        if (box == null || !box.visible) {
            continue;
        }
        var separator = box.get_first_child () as Gtk.Box;
        if (separator != null &&
            has_class (separator.get_css_classes (), "episode-separator")) {
            return box;
        }
    }
    return null;
}

private Gtk.ProgressBar? card_progress_bar (Gtk.Widget card) {
    var box = card_progress_box (card);
    return box == null ? null : box.get_first_child ().get_next_sibling () as Gtk.ProgressBar;
}

private void test_card_geometry_overlays_and_blur () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-ep-card-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        var card = make_card (loader);

        // Upstream 1.0.0 returns Gtk.Box(VERTICAL) -> Adw.Clamp -> Overlay.
        // The rounded card belongs to the displayed overlay, not the outer box.
        var root_box = card as Gtk.Box;
        assert (root_box != null && root_box.orientation == Gtk.Orientation.VERTICAL);
        assert (!card.has_css_class ("episode-card"));
        assert (card.width_request == -1);
        assert (card.height_request == -1);
        var clamp = (Adw.Clamp?) card.get_first_child ();
        assert (clamp != null);
        assert (clamp.get_next_sibling () == null);
        assert (clamp.maximum_size == 240);
        assert (!card_overlay (card).has_css_class ("episode-card"));
        assert (card_overlay (card).has_css_class ("card-hover-cell"));
        assert (card_overlay (card).get_overflow () == Gtk.Overflow.VISIBLE);
        assert (card_overlay (card).width_request == 240);
        assert (card_overlay (card).height_request == 135);
        assert (card_surface (card) != card_overlay (card));
        assert (card_surface (card).has_css_class ("episode-card"));
        assert (card_surface (card).get_overflow () == Gtk.Overflow.HIDDEN);
        assert (card_picture (card).width_request == 240);
        assert (card_picture (card).height_request == 135);
        assert (card_picture (card).get_overflow () == Gtk.Overflow.HIDDEN);
        assert (card_picture (card).has_css_class ("episode-card"));
        assert (card_picture (card).can_shrink);
        assert (card_ambilight (card) != card_picture (card));
        assert (card_ambilight (card).has_css_class ("card-ambilight"));
        assert (!card_ambilight (card).can_target);

        var ep = episode ("Beginning", 1.0, 125);
        ep.preview = fixture.base_url + "/a.png";
        card.set_episode (ep, 0.0, true);
        assert (card_label_box (card) is Gtk.Box);
        assert (!card_label_box (card).hexpand);
        assert (!card_progress_visible (card));
        // Unwatched + blur setting: blur lands on the picture only.
        assert (card_has_blur (card_picture (card)));
        assert (!card_non_picture_has_blur (card));
        assert (!card_has_label (card, "Remaining: 2 min"));
        assert (card_has_label (card, "2:05"));

        // Watched episode: check overlay and a full progress bar, no blur.
        card.set_episode (ep, -1.0, true);
        assert (card_check_visible (card));
        assert (card_progress_visible (card));
        assert (card_progress_bar (card).fraction == 1.0);
        assert (!card_has_blur (card_picture (card)));

        // Partial progress: proportional overlay, no check, no blur.
        card.set_episode (ep, 62.0, true);
        assert (card_progress_visible (card));
        assert (card_progress_bar (card).fraction == 62.0 / 125.0);
        assert (card_has_label (card, "Remaining: 1 min"));
        assert (!card_check_visible (card));
        assert (!card_has_blur (card_picture (card)));

        // Blur off: never applied.
        card.set_episode (ep, 0.0, false);
        assert (!card_has_blur (card_picture (card)));

        pump (300);
        assert (card_picture (card).get_paintable () != null);
        assert (card_ambilight (card).get_paintable () == card_picture (card).get_paintable ());
        assert (fixture.hits_for ("/a.png") == 1);

        // Failure fallback: the actual visible fallback stays sharp; only the
        // (now empty) picture carries the upstream unstarted blur class.
        ep.preview = fixture.base_url + "/missing";
        card.set_episode (ep, 0.0, true);
        assert (card_has_blur (card_picture (card)));
        pump (300);
        assert (card_has_fallback (card));
        assert (!card_has_blur (card_fallback (card)));

        // No preview URL: immediate sharp fallback, no spinner, no request.
        int before = fixture.total_hits;
        ep.preview = null;
        card.set_episode (ep, 0.0, true);
        assert (card_has_fallback (card));
        assert (!card_has_blur (card_fallback (card)));
        assert (card_has_blur (card_picture (card)));
        assert (fixture.total_hits == before);

        remove_tree (root);
        fixture.server.disconnect ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void assert_inside_surface_bottom_and_width (Gtk.Widget widget, Gtk.Widget card,
                                                       Graphene.Rect surface_bounds) {
    Graphene.Rect bounds;
    assert (widget.compute_bounds (card, out bounds));
    assert (bounds.origin.x >= surface_bounds.origin.x - 0.01);
    assert (bounds.origin.x + bounds.size.width <=
            surface_bounds.origin.x + surface_bounds.size.width + 0.01);
    assert (bounds.origin.y + bounds.size.height <=
            surface_bounds.origin.y + surface_bounds.size.height + 0.01);
}

private void test_card_time_fits_with_large_text () {
    var settings = Gtk.Settings.get_default ();
    int dpi = settings.gtk_xft_dpi;
    var card = new Kitsune.EpisodePreviewCard ();
    var window = new Gtk.Window () { decorated = false, child = card, default_width = 240, default_height = 135 };
    try {
        settings.gtk_xft_dpi = 192 * 1024;
        var ep = episode ("A long name for a partially watched episode", 13, 1440);
        ep.id = "73fb165a-044e-4392-8dcb-e8ff4bfb1958";
        var parser = new Json.Parser ();
        parser.load_from_data ("""{"page":99,"watching":15,"episodes":{"%s":12}}""".printf (ep.id));
        var counts = new Kitsune.WatchingCounts.from_json (parser.get_root ());
        window.present ();
        for (int i = 0; i < 2; i++) {
            if (i == 1) {
                ep.name = null;
            }
            card.set_episode (ep, 540, false);
            card.viewers.update (counts);
            pump (80);
            assert (card_has_label (card, "Episode 13") && card_has_label (card, "−15:00"));
            Graphene.Rect surface, labels, badge;
            assert (card_surface (card).compute_bounds (card, out surface));
            assert (surface.size.width == 240);
            assert_inside_surface_bottom_and_width (card_label_box (card), card, surface);
            assert (card_label_box (card).compute_bounds (card, out labels));
            assert (card.viewers.compute_bounds (card, out badge));
            assert (labels.origin.y >= badge.origin.y + badge.size.height);
        }
        settings.gtk_xft_dpi = 96 * 1024;
        assert (card_has_label (card, "Remaining: 15 min"));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    } finally {
        window.destroy ();
        settings.gtk_xft_dpi = dpi;
    }
}

private void test_card_inner_surface_clips_progress_bounds () {
    var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-ep-clip-XXXXXX"));
    var loader = new Kitsune.ImageLoader (root, test_session ());
    var card = make_card (loader);
    var ep = episode ("Beginning", 1.0, 125);
    card.set_episode (ep, 62.0, false);

    var outer = card_overlay (card);
    var surface = card_surface (card);
    assert (outer.get_overflow () == Gtk.Overflow.VISIBLE);
    assert (outer.has_css_class ("card-hover-cell"));
    assert (card_ambilight (card) != null);
    if (surface == outer) {
        GLib.Test.fail_printf ("episode overlays are not on a separate clipping surface");
        ((Gtk.Window) card.get_root ()).destroy ();
        remove_tree (root);
        return;
    }
    assert (surface.has_css_class ("episode-card"));
    assert (surface.get_overflow () == Gtk.Overflow.HIDDEN);

    pump_until (() => surface.get_width () > 0 && surface.get_height () > 0, 2000);
    Graphene.Rect surface_bounds;
    assert (surface.compute_bounds (card, out surface_bounds));
    assert (surface_bounds.size.width > 0 && surface_bounds.size.height > 0);
    assert_inside_surface_bottom_and_width (card_progress_box (card), card, surface_bounds);
    assert_inside_surface_bottom_and_width (card_progress_bar (card), card, surface_bounds);

    ((Gtk.Window) card.get_root ()).destroy ();
    remove_tree (root);
}

private void test_card_stale_replacement_and_cancellation () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-ep-card-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        var card = make_card (loader);

        var first = episode ("A", 1.0, 125);
        first.preview = fixture.base_url + "/slow";
        var second = episode ("B", 2.0, 125);
        second.preview = fixture.base_url + "/b.png";

        // Pause response A, switch to episode B, release A.
        card.set_episode (first, 0.0, false);
        pump_until (() => fixture.paused, 2000);
        assert (fixture.paused);
        card.set_episode (second, 0.0, false);
        pump_until (() => fixture.hits_for ("/b.png") == 1, 2000);
        fixture.release ();
        pump (300);

        // Exactly one completion updated the card: B's texture is installed.
        assert (card_picture (card).get_paintable () != null);
        assert (!card_has_fallback (card));
        assert (fixture.hits_for ("/slow") == 1);
        assert (fixture.hits_for ("/b.png") == 1);
        assert (!bytes_equal (new GLib.Bytes (png_bytes ()), new GLib.Bytes (png_b_bytes ())));
        var actual = (Gdk.Texture) card_picture (card).get_paintable ();
        var expected = Gdk.Texture.from_bytes (new GLib.Bytes (png_b_bytes ()));
        var actual_pixels = new uint8[actual.get_width () * actual.get_height () * 4];
        var expected_pixels = new uint8[expected.get_width () * expected.get_height () * 4];
        actual.download (actual_pixels, actual.get_width () * 4);
        expected.download (expected_pixels, expected.get_width () * 4);
        assert (actual.get_width () == expected.get_width ());
        assert (actual.get_height () == expected.get_height ());
        assert (bytes_equal (new GLib.Bytes (actual_pixels), new GLib.Bytes (expected_pixels)));

        // Disposal cancels the in-flight request and no stale completion lands.
        var third = episode ("C", 3.0, 125);
        third.preview = fixture.base_url + "/slow";
        card.set_episode (third, 0.0, false);
        pump_until (() => fixture.paused, 2000);
        card.unparent ();
        pump (100);
        fixture.release ();
        pump (200);
        assert (card_picture (card).get_paintable () == null);

        remove_tree (root);
        fixture.server.disconnect ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_loader_cancellation () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-ep-card-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());

        var cancellable = new GLib.Cancellable ();
        int completions = 0;
        Gdk.Texture? result = null;
        loader.load_with.begin (fixture.base_url + "/slow-read", cancellable, (source, task) => {
            try {
                result = loader.load_with.end (task);
            } catch (GLib.Error error) {
                result = null;
            }
            completions++;
        });
        pump_until (() => fixture.midbody_started, 2000);
        assert (fixture.midbody_started);
        cancellable.cancel ();
        pump_until (() => completions == 1, 2000);
        assert (completions == 1);
        assert (result == null);
        assert (!disk_path (root, fixture.base_url + "/slow-read", ".jpg").query_exists (null));
        fixture.release_midbody ();

        // Pre-cancelled request completes without any server hit.
        int before = fixture.total_hits;
        var cancelled = new GLib.Cancellable ();
        cancelled.cancel ();
        int completions2 = 0;
        loader.load_with.begin (fixture.base_url + "/b.png", cancelled, (source, task) => {
            completions2++;
        });
        pump_until (() => completions2 == 1, 2000);
        assert (completions2 == 1);
        assert (fixture.total_hits == before);

        remove_tree (root);
        fixture.server.disconnect ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

// --- E3: ReleaseView episode controls integration ------------------------

[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

private const string E3_RELEASE_JSON = """
{
  "id": 42,
  "alias": "fixture-release",
  "name": {"main": "Fixture title", "english": "Fixture English"},
  "description": "Fixture description",
  "type": {"value": "TV"},
  "year": 2024,
  "season": {"value": "winter"},
  "age_rating": {"value": "R0_PLUS"},
  "episodes_total": 3,
  "is_ongoing": false,
  "genres": [],
  "episodes": [
    {"id": "episode-1", "name": "Beginning", "ordinal": 1, "sort_order": 1, "duration": 125,
     "preview": {"optimized": {"preview": "/preview-1.png"}}},
    {"id": "episode-2", "name": "Middle", "ordinal": 2, "sort_order": 2, "duration": 130},
    {"id": "episode-3", "name": "Finale", "ordinal": 3, "sort_order": 3, "duration": 135}
  ],
  "members": [],
  "torrents": []
}
""";

private const string E3_PNG_RED =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";

private class E3Endpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int release_requests = 0;
    internal int preview_requests = 0;

    internal E3Endpoints () {
        server = new Soup.Server ("server-header", "Kitsune-Test");
        server.add_handler ("/", handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
                                 string path, GLib.HashTable<string, string>? query) {
        if (path == "/") {
            release_requests++;
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                                  E3_RELEASE_JSON.data);
            return;
        }
        if (path.has_prefix ("/preview-")) {
            preview_requests++;
            message.set_status (200, null);
            message.set_response ("image/png", Soup.MemoryUse.COPY,
                                  GLib.Base64.decode (E3_PNG_RED));
            return;
        }
        message.set_status (404, null);
    }
}

private GLib.Settings e3_settings () {
    return new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, new_memory_settings_backend ());
}

private string e3_temp_dir (string prefix) {
    return GLib.File.new_for_path (GLib.DirUtils.make_tmp (prefix)).get_path ();
}

private Kitsune.Library? e3_library (string directory) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-test");
        paths.data_dir.make_directory_with_parents (null);
        return new Kitsune.Library (paths);
    } catch (GLib.Error error) {
        return null;
    }
}

private class E3Fixture : Object {
    internal E3Endpoints endpoints;
    internal Kitsune.ApiClient client;
    internal string data_dir;
    internal string cache_dir;
    internal Kitsune.ImageLoader loader;
    internal GLib.Settings settings;

    internal E3Fixture (GLib.Settings? settings = null,
                        Kitsune.Library? library = null, string document = E3_RELEASE_JSON) {
        endpoints = new E3Endpoints ();
        client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        data_dir = e3_temp_dir ("kitsune-e3-data-XXXXXX");
        cache_dir = e3_temp_dir ("kitsune-e3-cache-XXXXXX");
        loader = new Kitsune.ImageLoader (GLib.File.new_for_path (cache_dir));
        this.settings = settings ?? e3_settings ();
        release = release_from_string (document);
        view = new Kitsune.ReleaseView (release, client, loader, library,
                                        this.settings, loader);
        window = new Adw.ApplicationWindow (null);
        window.set_content (new Adw.NavigationView ());
        ((Adw.NavigationView) window.get_content ()).push (view);
        window.set_default_size (1200, 900);
        window.present ();
    }

    internal Kitsune.Release release;
    internal Kitsune.ReleaseView view;
    internal Adw.ApplicationWindow window;

    internal void cleanup () {
        window.destroy ();
        endpoints.server.disconnect ();
        remove_tree (GLib.File.new_for_path (data_dir));
        remove_tree (GLib.File.new_for_path (cache_dir));
    }
}

private Kitsune.Release? release_from_string (string source) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (source, -1);
        return new Kitsune.Release.from_json (parser.get_root ());
    } catch (GLib.Error error) {
        return null;
    }
}

private Gtk.ListBox? e3_list (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var list = child as Gtk.ListBox;
        if (list != null && list.get_selection_mode () == Gtk.SelectionMode.NONE &&
            list.get_parent () != null && list.get_parent () is Gtk.Box) {
            return list;
        }
        var found = e3_list (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.FlowBox? e3_grid (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child is Gtk.FlowBox) {
            return child as Gtk.FlowBox;
        }
        var found = e3_grid (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Kitsune.EpisodePreviewCard? grid_card_for_ordinal (Gtk.FlowBox grid, double ordinal) {
    string wanted = "Episode " + Kitsune.EpisodeFlows.format_ordinal (ordinal);
    for (var child = grid.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var card = ((Gtk.FlowBoxChild) child).get_child () as Kitsune.EpisodePreviewCard;
        if (card == null) {
            continue;
        }
        if (card_has_label (card, wanted)) {
            return card;
        }
    }
    return null;
}

private bool card_has_label (Gtk.Widget widget, string wanted) {
    var text = widget as Gtk.Label;
    if (text != null && text.get_label () == wanted) {
        return true;
    }
    for (unowned Gtk.Widget child = widget.get_first_child (); child != null;
        child = child.get_next_sibling ()) {
        if (card_has_label (child, wanted)) {
            return true;
        }
    }
    return false;
}

private bool card_has_label_prefix (Gtk.Widget widget, string prefix) {
    var text = widget as Gtk.Label;
    if (text != null && text.get_label ().has_prefix (prefix)) {
        return true;
    }
    for (unowned Gtk.Widget child = widget.get_first_child (); child != null;
        child = child.get_next_sibling ()) {
        if (card_has_label_prefix (child, prefix)) {
            return true;
        }
    }
    return false;
}

private Gtk.SearchEntry? e3_search (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child is Gtk.SearchEntry) {
            return child as Gtk.SearchEntry;
        }
        var found = e3_search (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.MenuButton? e3_menu_button (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child is Gtk.MenuButton) {
            return child as Gtk.MenuButton;
        }
        var found = e3_menu_button (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? e3_sort_button (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.get_icon_name () != null &&
            button.get_icon_name ().has_prefix ("view-sort-")) {
            return button;
        }
        var found = e3_sort_button (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Label? e3_empty_label (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var label = child as Gtk.Label;
        if (label != null && label.get_css_classes ().length > 0) {
            bool titled = false;
            foreach (var css in label.get_css_classes ()) {
                if (css == "title-3") {
                    titled = true;
                }
            }
            if (titled) {
                return label;
            }
        }
        var found = e3_empty_label (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private int e3_list_row_count (Gtk.Widget root) {
    var list = e3_list (root);
    int count = 0;
    if (list == null) {
        return -1;
    }
    for (var row = list.get_first_child (); row != null; row = row.get_next_sibling ()) {
        count++;
    }
    return count;
}

private string? e3_first_row_title (Gtk.Widget root) {
    var list = e3_list (root);
    if (list == null) {
        return null;
    }
    var row = list.get_row_at_index (0) as Adw.ActionRow;
    return row == null ? null : row.title;
}

private int e3_grid_child_count (Gtk.Widget root) {
    var grid = e3_grid (root);
    if (grid == null) {
        return -1;
    }
    int count = 0;
    for (var child = grid.get_first_child (); child != null; child = child.get_next_sibling ()) {
        count++;
    }
    return count;
}

private Gtk.ToggleButton? e3_find_toggle (Gtk.Widget root, string name) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var toggle = child as Gtk.ToggleButton;
        if (toggle != null && toggle.get_icon_name () == null) {
            if (toggle.get_label ().down () == name) {
                return toggle;
            }
        }
        var found = e3_find_toggle (child, name);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.ToggleButton? e3_find_view_toggle (Gtk.Widget root, string name) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var toggle = child as Gtk.ToggleButton;
        if (toggle != null && toggle.get_icon_name () != null &&
            toggle.get_icon_name () == "net.armatik.Kitsune.view-" + name + "-symbolic") {
            return toggle;
        }
        var found = e3_find_view_toggle (child, name);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void e3_show_view (E3Fixture fixture) {
    fixture.view.shown ();
    pump (200);
}

private Gtk.Widget? find_descendant_type (Gtk.Widget root, GLib.Type type) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type) {
            return child;
        }
        var found = find_descendant_type (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void test_view_search_and_filter_composition () {
    var fixture = new E3Fixture ();
    e3_show_view (fixture);
    var search = e3_search (fixture.view);
    assert (search != null && search.get_visible ());

    search.set_text ("fin");
    pump (100);
    assert (e3_list_row_count (fixture.view) == 1);
    assert (e3_first_row_title (fixture.view) == "3. Finale");

    var watched = e3_find_toggle (fixture.view, "watched");
    assert (watched != null);
    watched.set_active (true);
    pump (100);
    assert (e3_list_row_count (fixture.view) == 0);

    var unwatched = e3_find_toggle (fixture.view, "unwatched");
    unwatched.set_active (true);
    pump (100);
    assert (e3_list_row_count (fixture.view) == 1);

    var all = e3_find_toggle (fixture.view, "all");
    all.set_active (true);
    search.set_text ("");
    pump (100);
    assert (e3_list_row_count (fixture.view) == 3);
    fixture.cleanup ();
}

private void test_view_sort_toggle () {
    var fixture = new E3Fixture ();
    e3_show_view (fixture);
    assert (e3_first_row_title (fixture.view) == "1. Beginning");
    var sort = e3_sort_button (fixture.view);
    assert (sort != null);
    sort.clicked ();
    pump (100);
    assert (e3_first_row_title (fixture.view) == "3. Finale");
    assert (sort.get_icon_name () == "view-sort-ascending-symbolic");
    sort.clicked ();
    pump (100);
    assert (e3_first_row_title (fixture.view) == "1. Beginning");
    assert (sort.get_icon_name () == "view-sort-descending-symbolic");
    fixture.cleanup ();
}

private void test_view_mode_persistence_and_fallback () {
    var settings = e3_settings ();
    settings.set_string ("episodes-view", "grid");
    var fixture = new E3Fixture (settings);
    e3_show_view (fixture);
    assert (e3_grid_child_count (fixture.view) == 3);
    assert (!e3_list (fixture.view).get_visible ());
    assert (e3_grid (fixture.view).get_visible ());
    assert (e3_find_view_toggle (fixture.view, "grid").active);
    var grid_width = e3_grid (fixture.view).get_width ();
    assert (grid_width > 830);

    e3_find_view_toggle (fixture.view, "list").set_active (true);
    pump (100);
    assert (settings.get_string ("episodes-view") == "list");
    assert (e3_list (fixture.view).get_width () == grid_width);
    assert (e3_list (fixture.view).get_visible ());
    assert (e3_list_row_count (fixture.view) == 3);

    // Invalid persisted value falls back to list mode. The memory backend
    // rejects the enum-invalid value at set time, so seed the invalid value
    // out-of-band through a real keyfile backend instead.
    var keyfile_dir = e3_temp_dir ("kitsune-e3-keyfile-XXXXXX");
    var keyfile_path = GLib.Path.build_filename (keyfile_dir, "settings.ini");
    var seed = new GLib.KeyFile ();
    seed.set_string ("org.gnome.Settings", "episodes-view", "carousel");
    try {
        seed.save_to_file (keyfile_path);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("keyfile seed failed: %s", error.message);
    }
    var backend = GLib.SettingsBackend.keyfile_settings_backend_new (
        keyfile_path, "/net/armatik/Kitsune/", "org.gnome.Settings");
    var invalid = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID, backend);
    var fallback = new E3Fixture (invalid);
    e3_show_view (fallback);
    assert (e3_list (fallback.view).get_visible ());
    assert (!e3_grid (fallback.view).get_visible ());
    assert (e3_find_view_toggle (fallback.view, "list").active);
    fallback.cleanup ();
    fixture.cleanup ();
    remove_tree (GLib.File.new_for_path (keyfile_dir));
}

private void test_view_empty_filter_label () {
    var fixture = new E3Fixture ();
    fixture.window.set_default_size (360, 740);
    e3_show_view (fixture);
    var search = e3_search (fixture.view);
    search.set_text ("нет такого");
    pump (100);
    var label = e3_empty_label (fixture.view);
    assert (label != null && label.get_visible ());
    assert (label.get_label () == "No episodes match your search or filter");
    assert (!e3_list (fixture.view).get_visible ());
    var viewport = label.get_ancestor (typeof (Gtk.Viewport));
    assert (fixture.view.get_width () == 360 && viewport.get_width () <= fixture.view.get_width ());
    assert (label.get_layout ().is_wrapped ());
    e3_find_view_toggle (fixture.view, "grid").active = true;
    pump (100);
    assert (label.get_mapped () && !e3_grid (fixture.view).get_visible ());
    assert (viewport.get_width () <= fixture.view.get_width ());
    e3_find_view_toggle (fixture.view, "list").active = true;
    search.set_text ("");
    pump (100);
    assert (!label.get_visible ());
    assert (e3_list (fixture.view).get_visible ());
    fixture.cleanup ();
}

private void test_view_preview_cards_and_ownership () {
    var fixture = new E3Fixture ();
    e3_show_view (fixture);
    e3_find_view_toggle (fixture.view, "grid").set_active (true);
    pump (300);
    var grid = e3_grid (fixture.view);
    assert (grid.get_visible ());
    assert (grid.get_visible ());
    assert (e3_grid_child_count (fixture.view) == 3);
    var first = ((Gtk.FlowBoxChild) grid.get_first_child ()).get_child () as Kitsune.EpisodePreviewCard;
    assert (first != null);
    assert (card_overlay (first).width_request == Kitsune.EpisodePreviewCard.CARD_WIDTH);
    assert (card_overlay (first).height_request == Kitsune.EpisodePreviewCard.CARD_HEIGHT);

    Kitsune.Episode? activated = null;
    Kitsune.Release? activated_release = null;
    fixture.view.episode_activated.connect ((r, e) => {
        activated_release = r;
        activated = e;
    });
    // Activating the card through its signal must surface the matching
    // release/episode pair owned by the view.
    first.episode_activated (fixture.view.release.episodes[2]);
    assert (activated != null && activated == fixture.view.release.episodes[2]);
    assert (activated_release != null && activated_release == fixture.view.release);

    // The card owns its preview lifecycle: replacing the episode re-requests
    // the preview and the card survives the window teardown.
    var card = first as Kitsune.EpisodePreviewCard;
    assert (card != null);
    card.set_episode (fixture.view.release.episodes[1], 0.0, true);
    pump (100);
    assert (card.get_visible ());

    // The view owns the card: destroying the window must not leave the
    // preview request dangling on a disposed card.
    fixture.cleanup ();
    pump (200);
}

private void test_episode_viewers_in_both_layouts () {
    const string first_id = "73fb165a-044e-4392-8dcb-e8ff4bfb1958";
    const string second_id = "4cdc4fa3-d07b-4af9-9b2b-a03de21d260a";
    var directory = e3_temp_dir ("kitsune-episode-viewers-XXXXXX");
    var library = e3_library (directory);
    try {
        library.positions.mark_completed (42, 1, first_id);
        library.positions.save_position (42, 2, 60, second_id);
        var fixture = new E3Fixture (e3_settings (), library, E3_RELEASE_JSON
            .replace ("episode-1", first_id).replace ("episode-2", second_id));
        e3_show_view (fixture);
        var view = fixture.view;
        var list = e3_list (view);
        var row = list.get_row_at_index (0);
        var badge = find_descendant_type (row, typeof (Kitsune.WatchingIndicator)) as Kitsune.WatchingIndicator;
        assert (badge != null && !badge.visible);
        var parser = new Json.Parser ();
        parser.load_from_data ("""{"page":99,"watching":15,"episodes":{"%s":12,"%s":3}}"""
            .printf (first_id, second_id));
        var counts = new Kitsune.WatchingCounts.from_json (parser.get_root ());
        view.set_watching_counts (counts);
        assert (list.get_row_at_index (0) == row && badge.viewer_count == 12);
        var check = badge.get_next_sibling () as Gtk.Image;
        assert (check != null && check.icon_name == "net.armatik.Kitsune.object-select-symbolic");
        var partial = list.get_row_at_index (1);
        var progress = find_descendant_type (partial, typeof (Gtk.ProgressBar));
        var other = find_descendant_type (partial, typeof (Kitsune.WatchingIndicator)) as Kitsune.WatchingIndicator;
        assert (other.viewer_count == 3 && progress != null);
        pump_until (() => other.get_width () > 0 && progress.get_width () > 0 && !other.has_css_class ("viewer-enter"), 1000);
        Graphene.Rect viewers, bar;
        assert (other.compute_bounds (partial, out viewers));
        assert (progress.compute_bounds (partial, out bar));
        assert (viewers.origin.x + viewers.size.width < bar.origin.x);
        assert (Math.fabs (viewers.origin.y + viewers.size.height / 2 -
            bar.origin.y - bar.size.height / 2) <= 1);
        assert (!find_descendant_type (list.get_row_at_index (2), typeof (Kitsune.WatchingIndicator)).visible);

        // A phone keeps the same row and the viewer count to the left
        // while leaving more room for the episode title.
        fixture.window.set_default_size (360, 740);
        pump_until (() => view.get_width () == 360, 1500);
        pump (100);
        assert (list.get_row_at_index (1) == partial && other.viewer_count == 3);
        assert (progress.get_width () > 0 && progress.get_width () < bar.size.width);
        assert (other.compute_bounds (partial, out viewers));
        assert (progress.compute_bounds (partial, out bar));
        assert (viewers.origin.x + viewers.size.width < bar.origin.x);
        assert (bar.origin.x + bar.size.width <= partial.get_width ());
        fixture.window.set_default_size (1200, 900);
        pump (100);

        e3_find_view_toggle (view, "grid").active = true;
        var grid = e3_grid (view);
        var first = grid_card_for_ordinal (grid, 1);
        var second = grid_card_for_ordinal (grid, 2);
        assert (first.viewers.viewer_count == 12 && card_check_visible (first));
        assert (second.viewers.viewer_count == 3 && !card_check_visible (second));
        pump_until (() => first.viewers.get_width () > 0, 1000);
        Graphene.Rect number, tick;
        assert (first.viewers.compute_bounds (first, out number));
        assert (first.viewers.get_next_sibling ().compute_bounds (first, out tick));
        assert (number.origin.x + number.size.width < tick.origin.x);
        assert (Math.fabs (number.origin.y - tick.origin.y) < 1);
        view.set_watching_counts (null);
        assert (!first.viewers.visible && !second.viewers.visible && card_check_visible (first));
        assert (grid_card_for_ordinal (grid, 1) == first);
        view.set_watching_counts (counts);
        e3_search (view).set_text ("Middle");
        assert (grid_card_for_ordinal (grid, 2).viewers.viewer_count == 3);
        e3_find_view_toggle (view, "list").active = true;
        var filtered = find_descendant_type (e3_list (view), typeof (Kitsune.WatchingIndicator));
        assert (((Kitsune.WatchingIndicator) filtered).viewer_count == 3);
        fixture.cleanup ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    } finally {
        remove_tree (File.new_for_path (directory));
    }
}

private void test_view_grid_cards_keep_upstream_bounds () {
    var settings = e3_settings ();
    settings.set_string ("episodes-view", "grid");
    var fixture = new E3Fixture (settings);
    e3_show_view (fixture);
    var grid = e3_grid (fixture.view);
    var cell = grid.get_first_child () as Gtk.FlowBoxChild;
    assert (cell != null);
    var card = cell.get_child () as Kitsune.EpisodePreviewCard;
    assert (card != null);
    assert (grid.homogeneous);
    assert (!card.hexpand && !card.vexpand);

    pump_until (() => card.get_width () > 0 && card_overlay (card).get_width () > 0, 2000);
    // A homogeneous FlowBox lets the invisible outer box fill its cell. The
    // visible preview surface is clamped, exactly as in upstream 1.0.0.
    assert (card_overlay (card).get_width () <= Kitsune.EpisodePreviewCard.CARD_WIDTH);
    assert (card_overlay (card).get_height () == Kitsune.EpisodePreviewCard.CARD_HEIGHT);

    fixture.window.set_default_size (400, 800);
    fixture.window.set_size_request (400, 800);
    pump (300);
    assert (grid.min_children_per_line == 1 && grid.max_children_per_line == 1);
    assert (card_overlay (card).get_width () <= Kitsune.EpisodePreviewCard.CARD_WIDTH);
    assert (card_overlay (card).get_height () == Kitsune.EpisodePreviewCard.CARD_HEIGHT);
    fixture.cleanup ();
}

private void test_view_empty_library_grid_has_zero_positions () {
    var directory = e3_temp_dir ("kitsune-e3-empty-lib-XXXXXX");
    var library = e3_library (directory);
    assert (library != null);
    var settings = e3_settings ();
    settings.set_string ("episodes-view", "grid");
    var fixture = new E3Fixture (settings, library);
    e3_show_view (fixture);

    string[] durations = { "2:05", "2:10", "2:15" };
    for (int iteration = 0; iteration < 16; iteration++) {
        if (iteration > 0) {
            e3_find_view_toggle (fixture.view, "list").set_active (true);
            pump (30);
            e3_find_view_toggle (fixture.view, "grid").set_active (true);
            pump (30);
        }
        var grid = e3_grid (fixture.view);
        assert (grid != null && e3_grid_child_count (fixture.view) == 3);
        for (int index = 0; index < 3; index++) {
            var card = grid_card_for_ordinal (grid, index + 1.0);
            assert (card != null);
            if (card_progress_visible (card) || card_has_label_prefix (card, "Remaining:") ||
                !card_has_label (card, durations[index])) {
                GLib.Test.fail_printf (
                    "empty Library produced nonzero position on populate %d, episode %d",
                    iteration, index + 1);
            }
        }
    }

    fixture.cleanup ();
    remove_tree (GLib.File.new_for_path (directory));
}

private void test_view_positions_and_settings_live_refresh () {
    var directory = e3_temp_dir ("kitsune-e3-lib-XXXXXX");
    var library = e3_library (directory);
    assert (library != null);
    var fixture = new E3Fixture (e3_settings (), library);
    e3_show_view (fixture);
    assert (e3_list_row_count (fixture.view) == 3);

    try {
        library.positions.save_position (42, 2.0, 62.0, "episode-2");
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
    pump (200);
    assert (e3_list_row_count (fixture.view) == 3);
    var watched = e3_find_toggle (fixture.view, "watched");
    watched.set_active (true);
    pump (100);
    assert (e3_list_row_count (fixture.view) == 1);
    assert (e3_first_row_title (fixture.view) == "2. Middle");

    e3_find_toggle (fixture.view, "all").set_active (true);
    pump (100);
    e3_find_view_toggle (fixture.view, "grid").set_active (true);
    pump (300);
    var grid = e3_grid (fixture.view);
    var middle = grid_card_for_ordinal (grid, 2.0);
    assert (middle != null);
    // Partial position: progress overlay, no blur.
    assert (card_progress_visible (middle));
    assert (!card_has_blur (card_picture (middle)));

    // blur-unwatched-episodes off: the unwatched card loses the blur class.
    // The view only repopulates the grid when its view mode is "grid"; the
    // toggle round-trip drives that repopulate through the real handler.
    fixture.settings.set_boolean ("blur-unwatched-episodes", false);
    pump (300);
    e3_find_view_toggle (fixture.view, "list").set_active (true);
    pump (200);
    e3_find_view_toggle (fixture.view, "grid").set_active (true);
    pump (300);
    var grid_after_off = e3_grid (fixture.view);
    assert (grid_after_off != null);
    var first_off = grid_card_for_ordinal (grid_after_off, 1.0);
    assert (first_off != null);
    assert (!card_has_blur (card_picture (first_off)));
    var middle_off = grid_card_for_ordinal (grid_after_off, 2.0);
    assert (middle_off != null);
    assert (card_progress_visible (middle_off));

    // blur-unwatched-episodes on again: the blur comes back on the same card.
    fixture.settings.set_boolean ("blur-unwatched-episodes", true);
    pump (300);
    e3_find_view_toggle (fixture.view, "list").set_active (true);
    pump (200);
    e3_find_view_toggle (fixture.view, "grid").set_active (true);
    pump (300);
    var grid_after_on = e3_grid (fixture.view);
    assert (grid_after_on != null);
    var first_on = grid_card_for_ordinal (grid_after_on, 1.0);
    assert (first_on != null);
    assert (card_has_blur (card_picture (first_on)));
    var middle_on = grid_card_for_ordinal (grid_after_on, 2.0);
    assert (middle_on != null);
    assert (card_progress_visible (middle_on));

    fixture.cleanup ();
    remove_tree (GLib.File.new_for_path (directory));
}

private void test_view_narrow_compact_controls () {
    var fixture = new E3Fixture ();
    fixture.window.set_default_size (400, 800);
    e3_show_view (fixture);
    pump (200);
    var toggle = e3_find_toggle (fixture.view, "all");
    assert (toggle != null && toggle.get_visible ());
    var menu = e3_menu_button (fixture.view);
    assert (menu != null && menu.get_visible ());
    var popover = menu.get_popover ();
    assert (popover != null && popover.get_child () is Gtk.ListBox);

    // Activate the real "Unwatched" menu row and verify the wide toggle and
    // the menu checkmark both follow.
    var menu_list = popover.get_child () as Gtk.ListBox;
    var unwatched_row = menu_list.get_row_at_index (2) as Adw.ActionRow;
    assert (unwatched_row != null && unwatched_row.title == "Unwatched");
    menu_list.row_activated (unwatched_row);
    pump (100);
    var wide_toggle = e3_find_toggle (fixture.view, "unwatched");
    assert (wide_toggle != null && wide_toggle.active);
    var check_rows = menu_list.get_first_child ();
    for (int index = 0; index < 2 && check_rows != null; index++) {
        check_rows = check_rows.get_next_sibling ();
    }
    assert (check_rows != null);
    var check_image = find_descendant_type (check_rows, typeof (Gtk.Image)) as Gtk.Image;
    assert (check_image != null && check_image.get_visible ());

    fixture.cleanup ();
}

public int main (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    try {
        prepare_image_test_tls ();
    } catch (GLib.Error error) {
        GLib.error ("Could not prepare TLS anchors: %s", error.message);
    }
    Test.add_func ("/episode-flows/watch-before-text-and-casefold", test_filter_watch_before_text_and_casefold);
    Test.add_func ("/episode-flows/ordinal-and-name-search", test_filter_ordinal_and_name_search);
    Test.add_func ("/episode-flows/zero-and-unset-positions", test_filter_zero_and_unset_positions_are_unwatched);
    Test.add_func ("/episode-flows/newest-first-reversal", test_filter_newest_first_is_reversal_only);
    Test.add_func ("/episode-flows/title-formatting", test_title_formatting);
    Test.add_func ("/episode-flows/subtitle-formatting", test_subtitle_formatting);
    Test.add_func ("/episode-flows/ordinal-formatting-parity", test_ordinal_formatting_parity);
    Test.add_func ("/episode-flows/gettext-msgids", test_gettext_msgids);
    Test.add_func ("/episode-flows/card-geometry-overlays-blur", test_card_geometry_overlays_and_blur);
    Test.add_func ("/episode-flows/card-inner-surface-clips-progress-bounds", test_card_inner_surface_clips_progress_bounds);
    Test.add_func ("/episode-flows/card-large-text", test_card_time_fits_with_large_text);
    Test.add_func ("/episode-flows/card-stale-replacement-cancellation", test_card_stale_replacement_and_cancellation);
    Test.add_func ("/episode-flows/loader-cancellation", test_loader_cancellation);
    Test.add_func ("/episode-flows/view-search-filter-composition", test_view_search_and_filter_composition);
    Test.add_func ("/episode-flows/view-sort-toggle", test_view_sort_toggle);
    Test.add_func ("/episode-flows/view-mode-persistence-fallback", test_view_mode_persistence_and_fallback);
    Test.add_func ("/episode-flows/view-empty-filter-label", test_view_empty_filter_label);
    Test.add_func ("/episode-flows/view-preview-cards-ownership", test_view_preview_cards_and_ownership);
    Test.add_func ("/episode-flows/viewers", test_episode_viewers_in_both_layouts);
    Test.add_func ("/episode-flows/view-grid-upstream-bounds", test_view_grid_cards_keep_upstream_bounds);
    Test.add_func ("/episode-flows/view-empty-library-grid-zero-positions", test_view_empty_library_grid_has_zero_positions);
    Test.add_func ("/episode-flows/view-positions-settings-refresh", test_view_positions_and_settings_live_refresh);
    Test.add_func ("/episode-flows/view-narrow-compact-controls", test_view_narrow_compact_controls);
    int result = Test.run ();
    cleanup_image_test_tls ();
    return result;
}
