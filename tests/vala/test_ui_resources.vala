// SPDX-License-Identifier: GPL-3.0-or-later

// All template types are real widgets from kitsune_vala_lib.

private int critical_count = 0;

private void count_critical (string? domain, GLib.LogLevelFlags level, string message) {
    if ((level & (GLib.LogLevelFlags.LEVEL_CRITICAL | GLib.LogLevelFlags.LEVEL_ERROR)) != 0) {
        critical_count++;
    }
    GLib.Log.default_handler (domain, level, message);
}

private void test_window_template () {
    critical_count = 0;
    var cache_root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-window-resources-XXXXXX"));
    var transport = new Kitsune.ApiTransport ("http://127.0.0.1:1");
    var client = new Kitsune.ApiClient (transport);
    var window = new Kitsune.Window (client, new Kitsune.ImageLoader (cache_root));
    assert (window != null);
    assert (critical_count == 0);
    window.destroy ();
    try {
        cache_root.delete (null);
    } catch (GLib.Error error) {
        GLib.error ("Could not remove Window test cache: %s", error.message);
    }
}

private void test_release_view_template () {
    critical_count = 0;
    try {
        var cache_root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-view-resources-XXXXXX"));
        var release = new Kitsune.Release ();
        var transport = new Kitsune.ApiTransport ("http://127.0.0.1:1");
        var client = new Kitsune.ApiClient (transport);
        var view = new Kitsune.ReleaseView (release, client, new Kitsune.ImageLoader (cache_root));
        assert (view != null);
        cache_root.delete (null);
    } catch (GLib.Error error) {
        GLib.error ("Could not create ReleaseView test fixture: %s", error.message);
    }
    assert (critical_count == 0);
}

private void test_content_grid_template () {
    critical_count = 0;
    var grid = new Kitsune.ContentGrid ();
    assert (grid != null);
    assert (critical_count == 0);
}

private void test_release_card_template () {
    critical_count = 0;
    try {
        var cache_root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-ui-resources-XXXXXX"));
        var release = new Kitsune.Release ();
        var card = new Kitsune.ReleaseCard (release, new Kitsune.ImageLoader (cache_root));
        assert (card != null);
        cache_root.delete (null);
    } catch (GLib.Error error) {
        GLib.error ("Could not create image cache: %s", error.message);
    }
    assert (critical_count == 0);
}

private void assert_bundled_icon (string name) {
    // An installed copy can hide a broken GResource path. A missing icon
    // also returns a Gtk.SymbolicPaintable, so verify its source.
    var display_theme = Gtk.IconTheme.get_for_display (Gdk.Display.get_default ());
    var theme = new Gtk.IconTheme ();
    theme.set_search_path ({});
    theme.set_resource_path (display_theme.get_resource_path ());
    assert (theme.has_icon (name));
    var icon = theme.lookup_icon (name, null, 16, 1, Gtk.TextDirection.NONE, 0);
    var file = icon.get_file ();
    assert (file != null && file.has_uri_scheme ("resource"));
    assert (file.get_basename () == name + ".svg");
}

private void test_static_css_parses () {
    var provider = new Gtk.CssProvider ();
    int errors = 0;
    provider.parsing_error.connect ((section, error) => { errors++; });
    provider.load_from_string (Kitsune.ValaApplication.STATIC_CSS);
    assert (errors == 0);
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    GLib.Log.set_default_handler (count_critical);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/ui-resources/window", test_window_template);
    Test.add_func ("/ui-resources/release-view", test_release_view_template);
    Test.add_func ("/ui-resources/content-grid", test_content_grid_template);
    Test.add_func ("/ui-resources/release-card", test_release_card_template);
    Test.add_func ("/ui-resources/rating-star", () => {
        assert_bundled_icon ("net.armatik.Kitsune.starred-symbolic");
        assert_bundled_icon ("net.armatik.Kitsune.non-starred-symbolic");
    });
    Test.add_func ("/ui-resources/comment-hearts", () => {
        assert_bundled_icon ("net.armatik.Kitsune.heart-outline-symbolic");
        assert_bundled_icon ("net.armatik.Kitsune.heart-symbolic");
    });
    Test.add_func ("/ui-resources/static-css", test_static_css_parses);
    return Test.run ();
}
