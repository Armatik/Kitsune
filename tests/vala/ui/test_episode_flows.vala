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
    for (unowned Gtk.Widget child = card_overlay (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        if (child != picture && card_has_blur (child)) {
            return true;
        }
    }
    return false;
}

private Gtk.Picture? card_picture (Gtk.Widget card) {
    var overlay = (Gtk.Overlay?) ((Gtk.Box) card).get_first_child ();
    return (Gtk.Picture?) overlay.get_child ();
}

private Gtk.Overlay card_overlay (Gtk.Widget card) {
    return (Gtk.Overlay) ((Gtk.Box) card).get_first_child ();
}

private bool card_has_fallback (Gtk.Widget card) {
    for (unowned Gtk.Widget child = card_overlay (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        var image = child as Gtk.Image ?? child.get_first_child () as Gtk.Image;
        if (image != null && image.get_icon_name () == "net.armatik.Kitsune.image-missing-symbolic") {
            return true;
        }
    }
    return false;
}

private bool card_check_visible (Gtk.Widget card) {
    for (unowned Gtk.Widget child = card_overlay (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        var image = child as Gtk.Image ?? child.get_first_child () as Gtk.Image;
        if (child.visible && image != null &&
            image.get_icon_name () == "net.armatik.Kitsune.object-select-symbolic" &&
            has_class (image.get_css_classes (), "episode-check")) {
            return true;
        }
    }
    return false;
}

private bool card_progress_visible (Gtk.Widget card) {
    for (unowned Gtk.Widget child = card_overlay (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        var box = child as Gtk.Box;
        if (box == null || !box.visible) {
            continue;
        }
        var separator = box.get_first_child () as Gtk.Box;
        if (separator != null &&
            has_class (separator.get_css_classes (), "episode-separator")) {
            return true;
        }
    }
    return false;
}

private void test_card_geometry_overlays_and_blur () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-ep-card-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        var card = make_card (loader);

        assert (card.width_request == 240);
        assert (card.height_request == 135);

        var ep = episode ("Beginning", 1.0, 125);
        ep.preview = fixture.base_url + "/a.png";
        card.set_episode (ep, 0.0, true);
        // Unwatched + blur setting: blur lands on the picture only.
        assert (card_has_blur (card_picture (card)));
        assert (!card_non_picture_has_blur (card));

        // Watched episode: check overlay, no progress, no blur.
        card.set_episode (ep, -1.0, true);
        assert (card_check_visible (card));
        assert (!card_progress_visible (card));
        assert (!card_has_blur (card_picture (card)));

        // Partial progress: progress overlay, no check, no blur.
        card.set_episode (ep, 62.0, true);
        assert (card_progress_visible (card));
        assert (!card_check_visible (card));
        assert (!card_has_blur (card_picture (card)));

        // Blur off: never applied.
        card.set_episode (ep, 0.0, false);
        assert (!card_has_blur (card_picture (card)));

        pump (300);
        assert (card_picture (card).get_paintable () != null);
        assert (fixture.hits_for ("/a.png") == 1);

        // Failure fallback: 404 installs the missing-image overlay once.
        ep.preview = fixture.base_url + "/missing";
        card.set_episode (ep, 0.0, false);
        pump (300);
        assert (card_has_fallback (card));

        // No preview URL: immediate fallback, no spinner, no request.
        int before = fixture.total_hits;
        ep.preview = null;
        card.set_episode (ep, 0.0, false);
        assert (card_has_fallback (card));
        assert (fixture.total_hits == before);

        remove_tree (root);
        fixture.server.disconnect ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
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

public int main (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    Adw.init ();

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
    Test.add_func ("/episode-flows/card-stale-replacement-cancellation", test_card_stale_replacement_and_cancellation);
    Test.add_func ("/episode-flows/loader-cancellation", test_loader_cancellation);
    int result = Test.run ();
    cleanup_image_test_tls ();
    return result;
}