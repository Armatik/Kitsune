// SPDX-License-Identifier: GPL-3.0-or-later

// Test-local template types. Blueprint compiles each view into a
// `<template class="Kitsune…">` element, and Gtk.Builder only instantiates a
// template when a GType with that exact name is registered. These minimal
// subclasses register the names so the embedded resources can be exercised
// natively; the no-op callbacks satisfy the signal handlers the templates
// declare (an unbound handler is a critical at instantiation time).
// ContentGrid is the real widget from kitsune_vala_lib; its stub was dropped
// when the widget landed. The remaining stubs go away as their tasks land.

[GtkTemplate (ui = "/net/armatik/Kitsune/window.ui")]
private class Kitsune.Window : Adw.ApplicationWindow {
    [GtkCallback] private void on_filter_clicked () {}
    [GtkCallback] private void on_refresh_clicked () {}
    [GtkCallback] private void on_mode_toggled () {}
    [GtkCallback] private void on_add_tag_clicked () {}
    [GtkCallback] private void on_delete_tag_clicked () {}
    [GtkCallback] private void on_search_clicked () {}
    [GtkCallback] private void on_sidebar_row_selected (Gtk.ListBoxRow? row) {}
    [GtkCallback] private void on_back_clicked () {}
    [GtkCallback] private void on_session_banner_login () {}
    [GtkCallback] private void on_retry () {}
    [GtkCallback] private void on_narrow_apply () {}
    [GtkCallback] private void on_narrow_unapply () {}
}

// ReleaseView is the real widget from kitsune_vala_lib; its stub was dropped
// when the view landed.

private int critical_count = 0;

private void count_critical (string? domain, GLib.LogLevelFlags level, string message) {
    if ((level & (GLib.LogLevelFlags.LEVEL_CRITICAL | GLib.LogLevelFlags.LEVEL_ERROR)) != 0) {
        critical_count++;
    }
    GLib.Log.default_handler (domain, level, message);
}

private void test_window_template () {
    critical_count = 0;
    var window = new Kitsune.Window ();
    assert (window != null);
    assert (critical_count == 0);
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
    Test.add_func ("/ui-resources/static-css", test_static_css_parses);
    return Test.run ();
}
