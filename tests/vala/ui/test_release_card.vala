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
            if (box.halign == Gtk.Align.END && box.valign == Gtk.Align.START
                    && box.margin_top == 6 && box.margin_end == 6) {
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

private void cache_colored_poster (GLib.File cache_root, string url) {
    string hash = GLib.Checksum.compute_for_string (GLib.ChecksumType.SHA256, url);
    var file = cache_root.get_child (hash.substring (0, 16) + ".png");
    var pixbuf = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 2, 1);
    pixbuf.fill ((uint32) 0xe02030ff);
    unowned uint8[] pixels = pixbuf.get_pixels ();
    int blue = pixbuf.get_n_channels ();
    pixels[blue] = 0x20;
    pixels[blue + 1] = 0x40;
    pixels[blue + 2] = 0xe0;
    try {
        uint8[] png;
        pixbuf.save_to_bufferv (out png, "png", {}, {});
        file.replace_contents (png, null, false,
            GLib.FileCreateFlags.REPLACE_DESTINATION, null, null);
    } catch (GLib.Error error) {
        GLib.error ("Could not prepare colored poster fixture: %s", error.message);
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

private bool texture_has_saturated_pixel (Gdk.Texture texture) {
    int width = texture.get_width ();
    int height = texture.get_height ();
    uint8[] rgba = new uint8[width * height * 4];
    texture.download (rgba, width * 4);
    for (int offset = 0; offset < rgba.length; offset += 4) {
        uint8 high = uint8.max (rgba[offset], uint8.max (rgba[offset + 1], rgba[offset + 2]));
        uint8 low = uint8.min (rgba[offset], uint8.min (rgba[offset + 1], rgba[offset + 2]));
        if (rgba[offset + 3] > 20 && high - low > 60) {
            return true;
        }
    }
    return false;
}

private Kitsune.Library temporary_library () {
    try {
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-card-lib-XXXXXX"));
        var paths = Kitsune.StoragePaths.for_profile (root.get_path (), root.get_path (), "release-card-test");
        paths.data_dir.make_directory_with_parents (null);
        return new Kitsune.Library (paths);
    } catch (GLib.Error error) {
        GLib.error ("Could not create library fixture: %s", error.message);
    }
}

private Gtk.Widget[] badge_children (Kitsune.ReleaseCard card) {
    Gtk.Widget[] children = {};
    var pill = tag_badges_of (card).get_first_child ();
    if (pill == null) {
        return children;
    }
    for (var child = pill.get_first_child (); child != null; child = child.get_next_sibling ()) {
        children += child;
    }
    return children;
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

private void test_colored_poster_produces_css_hover_ambilight () {
    var cache = temporary_cache ();
    string url = "https://example.invalid/colored-poster.png";
    cache_colored_poster (cache, url);
    var release = release_with_title ("Colored poster");
    release.poster = url;
    var card = new Kitsune.ReleaseCard (release, new Kitsune.ImageLoader (cache));
    var poster = poster_of (card);
    var ambilight = ambilight_of (card);
    assert (spin_until (() => poster.paintable != null));
    assert (ambilight.paintable == poster.paintable);
    assert (texture_has_saturated_pixel ((Gdk.Texture) ambilight.paintable));

    int css_errors = 0;
    var provider = new Gtk.CssProvider ();
    provider.parsing_error.connect ((section, error) => { css_errors++; });
    provider.load_from_string (Kitsune.ValaApplication.STATIC_CSS);
    assert (css_errors == 0);
    string css = Kitsune.ValaApplication.STATIC_CSS.replace ("\n", " ").replace ("        ", " ");
    assert (css.contains (".card-hover-glow:hover { box-shadow: 0 6px 18px alpha(black, 0.18); }"));
    assert (css.contains (".card-ambilight { filter: blur(12px) saturate(1.6) brightness(1.1); transform: translateY(5px) scale(1.034); opacity: 0; transition: opacity 200ms ease; }"));
    assert (css.contains (".card-hover-cell:hover .card-ambilight { opacity: 0.85; }"));
    assert (card.has_css_class ("card-hover-cell"));
    assert (poster.get_parent ().has_css_class ("card-hover-glow"));
    assert (ambilight.has_css_class ("card-ambilight"));
    remove_tree (cache);
}

private void test_abandoned_card_cancels_both_images () {
    var cache = temporary_cache ();
    var release = release_with_title ("Transient");
    release.poster = "https://127.0.0.1:1/poster.png";
    release.poster_preview = "https://127.0.0.1:1/preview.png";
    cache_fixture_poster (cache, release.poster);
    cache_fixture_poster (cache, release.poster_preview);
    var loader = new Kitsune.ImageLoader (cache);
    Kitsune.ReleaseCard? card = new Kitsune.ReleaseCard (release, loader);
    var reference = WeakRef (card);
    assert (loader.active == 2);
    card = null;
    // The pending disk reads must not keep the widget alive.
    assert (reference.get () == null);
    assert (spin_until (() => loader.active == 0));
    assert (loader.memory_bytes == 0);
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

private void test_badges_overflow_and_live_library_updates () {
    var cache = temporary_cache ();
    var library = temporary_library ();
    var release = release_with_title ("Badges");
    release.id = 42;
    var card = new Kitsune.ReleaseCard (release, new Kitsune.ImageLoader (cache), null, library);

    assert (!tag_badges_of (card).visible);
    assert (library.set_membership ("favorites", 42, true));
    var badges = tag_badges_of (card);
    assert (badges.visible);
    var children = badge_children (card);
    assert (children.length == 1);
    assert (children[0].get_type () == typeof (Gtk.Label));
    assert (((Gtk.Label) children[0]).label == "⭐");

    var symbolic = library.create_tag ("Symbolic", "symbolic", "starred-symbolic");
    var color = library.create_tag ("Color", "color", "purple");
    var extra = library.create_tag ("Extra", "emoji", "🦊");
    assert (library.set_membership (symbolic.id, 42, true));
    assert (library.set_membership (color.id, 42, true));
    assert (library.set_membership (extra.id, 42, true));
    children = badge_children (card);
    assert (children.length == 4);
    assert (((Gtk.Label) children[0]).label == "⭐");
    assert (children[1].get_type () == typeof (Gtk.Image));
    assert (((Gtk.Image) children[1]).icon_name == "starred-symbolic");
    assert (children[2].get_type () == typeof (Gtk.Box));
    assert (children[3].get_type () == typeof (Gtk.Image));
    assert (((Gtk.Image) children[3]).icon_name == "net.armatik.Kitsune.plus-circle-symbolic");

    assert (library.apply_server_membership ("favorites", 42, false));
    children = badge_children (card);
    assert (children.length == 3);
    assert (children[0].get_type () == typeof (Gtk.Image));
    assert (((Gtk.Image) children[0]).icon_name == "starred-symbolic");

    assert (library.apply_server_membership ("watching", 42, true));
    assert (library.clear_synced_local ());
    children = badge_children (card);
    assert (children.length == 3);
    assert (children[0].get_type () == typeof (Gtk.Image));
    assert (((Gtk.Image) children[0]).icon_name == "starred-symbolic");
    assert (children[1].get_type () == typeof (Gtk.Box));
    assert (children[2].get_type () == typeof (Gtk.Label));
    assert (((Gtk.Label) children[2]).label == "🦊");
    remove_tree (cache);
}

private void test_osd_symbolic_color_ignores_light_theme () {
    var manager = Adw.StyleManager.get_default ();
    var previous_scheme = manager.color_scheme;
    manager.color_scheme = Adw.ColorScheme.FORCE_LIGHT;
    var planned = new Kitsune.Tag ("planned", "Planned", "symbolic", "starred-symbolic",
        true, 0, new int[0]);
    assert (Kitsune.TagStyle.resolved_color (planned) == "#1c71d8");
    assert (Kitsune.TagStyle.resolved_color (planned, true) == "#62a0ea");

    var extra = new Json.Object ();
    extra.set_string_member ("color", "#123456");
    var extra_node = new Json.Node (Json.NodeType.OBJECT);
    extra_node.set_object (extra);
    var custom = new Kitsune.Tag ("custom", "Custom", "symbolic", "starred-symbolic",
        false, 0, new int[0], extra_node);
    assert (Kitsune.TagStyle.resolved_color (custom, true) == "#123456");
    var fallback = new Kitsune.Tag ("fallback", "Fallback", "symbolic", "starred-symbolic",
        false, 0, new int[0]);
    assert (Kitsune.TagStyle.resolved_color (fallback, true) == null);
    manager.color_scheme = previous_scheme;
}

private void test_disposed_card_ignores_membership_callbacks () {
    var cache = temporary_cache ();
    var library = temporary_library ();
    var release = release_with_title ("Disposed");
    release.id = 77;
    var card = new Kitsune.ReleaseCard (release, new Kitsune.ImageLoader (cache), null, library);
    var badges = tag_badges_of (card);
    assert (library.set_membership ("favorites", 77, true));
    assert (badges.visible);
    card.dispose ();
    assert (library.apply_server_membership ("favorites", 77, false));
    assert (badges.visible);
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
    Test.add_func ("/release-card/colored-css-hover-ambilight", test_colored_poster_produces_css_hover_ambilight);
    Test.add_func ("/release-card/abandoned-images", test_abandoned_card_cancels_both_images);
    Test.add_func ("/release-card/preview-fallback", test_preview_is_used_and_poster_error_keeps_it);
    Test.add_func ("/release-card/poster-error", test_poster_error_shows_placeholder);
    Test.add_func ("/release-card/badges-overflow-live-updates", test_badges_overflow_and_live_library_updates);
    Test.add_func ("/release-card/osd-symbolic-light-theme", test_osd_symbolic_color_ignores_light_theme);
    Test.add_func ("/release-card/disposed-membership-callback", test_disposed_card_ignores_membership_callbacks);
    return Test.run ();
}
