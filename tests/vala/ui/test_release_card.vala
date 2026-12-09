// SPDX-License-Identifier: GPL-3.0-or-later

private const string PNG_1X1_BASE64 =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";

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

private Gtk.Label title_of (Kitsune.ReleaseCard card) {
    return find_descendant (card, typeof (Gtk.Label)) as Gtk.Label;
}

private Gtk.Label subtitle_of (Kitsune.ReleaseCard card) {
    var labels = new GLib.GenericArray<Gtk.Widget> ();
    find_descendants (card, typeof (Gtk.Label), ref labels);
    return labels.get (1) as Gtk.Label;
}

private Gtk.Picture poster_of (Kitsune.ReleaseCard card) {
    var pictures = new GLib.GenericArray<Gtk.Widget> ();
    find_descendants (card, typeof (Gtk.Picture), ref pictures);
    return pictures.get (1) as Gtk.Picture;
}

private Gtk.Picture ambilight_of (Kitsune.ReleaseCard card) {
    return find_descendant (card, typeof (Gtk.Picture)) as Gtk.Picture;
}

private Gtk.Image placeholder_of (Kitsune.ReleaseCard card) {
    return find_descendant (card, typeof (Gtk.Image)) as Gtk.Image;
}

private Adw.Spinner spinner_of (Kitsune.ReleaseCard card) {
    return find_descendant (card, typeof (Adw.Spinner)) as Adw.Spinner;
}

private Gtk.Box tag_badges_of (Kitsune.ReleaseCard card) {
    for (var child = card.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var boxes = new GLib.GenericArray<Gtk.Widget> ();
        find_descendants (child, typeof (Gtk.Box), ref boxes);
        for (uint index = 0; index < boxes.length; index++) {
            var box = boxes.get (index) as Gtk.Box;
            if (box.halign == Gtk.Align.END && box.valign == Gtk.Align.START && !box.visible) {
                return box;
            }
        }
    }
    assert_not_reached ();
}

private Kitsune.Release release_with_title (string title, int year = 2026, string type = "TV") {
    var release = new Kitsune.Release ();
    release.name.main = title;
    release.year = year;
    release.type = type;
    return release;
}

private GLib.File temporary_cache () {
    try {
        return GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-card-XXXXXX"));
    } catch (GLib.Error error) {
        GLib.error ("Could not create image cache: %s", error.message);
    }
}

private void cache_fixture_poster (GLib.File cache_root, string url) {
    string hash = GLib.Checksum.compute_for_string (GLib.ChecksumType.SHA256, url);
    var file = cache_root.get_child (hash.substring (0, 16) + ".png");
    try {
        file.replace_contents (GLib.Base64.decode (PNG_1X1_BASE64), null, false,
            GLib.FileCreateFlags.REPLACE_DESTINATION, null, null);
    } catch (GLib.Error error) {
        GLib.error ("Could not prepare poster fixture: %s", error.message);
    }
}

private void remove_tree (GLib.File file) {
    try {
        var enumerator = file.enumerate_children ("standard::name,standard::type",
            GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        GLib.FileInfo? info;
        while ((info = enumerator.next_file (null)) != null) {
            var child = file.get_child (info.get_name ());
            if (info.get_file_type () == GLib.FileType.DIRECTORY) {
                remove_tree (child);
            } else {
                child.delete (null);
            }
        }
        file.delete (null);
    } catch (GLib.Error error) {
    }
}

private bool spin_until (owned GLib.SourceFunc condition, int timeout_ms = 2000) {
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

private void test_title_subtitle_and_hidden_badges () {
    var cache = temporary_cache ();
    var release = release_with_title ("Test release");
    var card = new Kitsune.ReleaseCard (release, new Kitsune.ImageLoader (cache));

    assert (card.release == release);
    assert (title_of (card).label == "Test release");
    assert (subtitle_of (card).label == "2026 • TV");
    assert (subtitle_of (card).visible);
    assert (!tag_badges_of (card).visible);
    assert (!spinner_of (card).visible);
    assert (placeholder_of (card).visible);
    remove_tree (cache);
}

private void test_subtitle_parts_and_empty () {
    var cache = temporary_cache ();
    var loader = new Kitsune.ImageLoader (cache);

    var year_only = release_with_title ("Year", 1999, "");
    var year_card = new Kitsune.ReleaseCard (year_only, loader);
    assert (subtitle_of (year_card).label == "1999");
    assert (subtitle_of (year_card).visible);

    var type_only = release_with_title ("Type", 0, "Movie");
    var type_card = new Kitsune.ReleaseCard (type_only, loader);
    assert (subtitle_of (type_card).label == "Movie");
    assert (subtitle_of (type_card).visible);

    var empty = release_with_title ("Empty", 0, "");
    var empty_card = new Kitsune.ReleaseCard (empty, loader);
    assert (!subtitle_of (empty_card).visible);
    remove_tree (cache);
}

private void test_cached_poster_replaces_spinner () {
    var cache = temporary_cache ();
    string url = "https://example.invalid/poster.png";
    cache_fixture_poster (cache, url);
    var release = release_with_title ("Poster");
    release.poster = url;
    var card = new Kitsune.ReleaseCard (release, new Kitsune.ImageLoader (cache));
    var poster = poster_of (card);

    assert (spin_until (() => poster.paintable != null));
    assert (poster.paintable.get_intrinsic_width () == 1);
    assert (poster.paintable.get_intrinsic_height () == 1);
    assert (ambilight_of (card).paintable == poster.paintable);
    assert (!spinner_of (card).visible);
    assert (!placeholder_of (card).visible);
    remove_tree (cache);
}

private void test_preview_is_used_and_poster_error_keeps_it () {
    var cache = temporary_cache ();
    string preview_url = "https://example.invalid/preview.png";
    cache_fixture_poster (cache, preview_url);
    var release = release_with_title ("Preview");
    release.poster_preview = preview_url;
    release.poster = "not-a-url";
    var card = new Kitsune.ReleaseCard (release, new Kitsune.ImageLoader (cache));
    var poster = poster_of (card);

    assert (spin_until (() => poster.paintable != null && !spinner_of (card).visible));
    assert (poster.paintable.get_intrinsic_width () == 1);
    assert (!placeholder_of (card).visible);
    remove_tree (cache);
}

private void test_poster_error_shows_placeholder () {
    var cache = temporary_cache ();
    var release = release_with_title ("Broken poster");
    release.poster = "not-a-url";
    var card = new Kitsune.ReleaseCard (release, new Kitsune.ImageLoader (cache));

    assert (spin_until (() => !spinner_of (card).visible));
    assert (poster_of (card).paintable == null);
    assert (placeholder_of (card).visible);
    remove_tree (cache);
}

public int main (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/release-card/title-subtitle-badges", test_title_subtitle_and_hidden_badges);
    Test.add_func ("/release-card/subtitle-parts", test_subtitle_parts_and_empty);
    Test.add_func ("/release-card/cached-poster", test_cached_poster_replaces_spinner);
    Test.add_func ("/release-card/preview-fallback", test_preview_is_used_and_poster_error_keeps_it);
    Test.add_func ("/release-card/poster-error", test_poster_error_shows_placeholder);
    return Test.run ();
}
