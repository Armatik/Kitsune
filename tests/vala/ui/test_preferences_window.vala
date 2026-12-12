// SPDX-License-Identifier: GPL-3.0-or-later

// P1-A focused coverage for the storage-usage helpers and the shared
// destructive confirmation dialog. Temp dirs and memory settings only;
// no persistent store behavior is exercised or changed.

[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

private GLib.Settings make_settings () {
    return new GLib.Settings.with_backend ("net.armatik.Kitsune",
        new_memory_settings_backend ());
}

private string temp_directory (string prefix) {
    try {
        return GLib.DirUtils.make_tmp ("%s-XXXXXX".printf (prefix));
    } catch (GLib.FileError error) {
        assert_not_reached ();
    }
}

private void write_file (GLib.File file, string contents) {
    try {
        file.replace_contents (contents.data, null, false,
            GLib.FileCreateFlags.REPLACE_DESTINATION, null, null);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_format_bytes () {
    GLib.Environment.set_variable ("LC_ALL", "C", true);
    GLib.Environment.set_variable ("LANG", "C", true);
    assert (Kitsune.StorageUsage.format_bytes (0) == "0 B");
    assert (Kitsune.StorageUsage.format_bytes (512) == "512 B");
    assert (Kitsune.StorageUsage.format_bytes (1023) == "1023 B");
    assert (Kitsune.StorageUsage.format_bytes (1024) == "1.0 KB");
    assert (Kitsune.StorageUsage.format_bytes (1536) == "1.5 KB");
    assert (Kitsune.StorageUsage.format_bytes (1024 * 1024) == "1.0 MB");
    assert (Kitsune.StorageUsage.format_bytes (1536 * 1024) == "1.5 MB");
    assert (Kitsune.StorageUsage.format_bytes (1024L * 1024 * 1024) == "1.0 GB");
    assert (Kitsune.StorageUsage.format_usage (3, 2048) == "3 — 2.0 KB");
}

private void test_usage_empty () {
    string root = temp_directory ("kitsune-p1a-empty");
    var cache_root = GLib.File.new_for_path (root);
    assert (Kitsune.StorageUsage.poster_usage (cache_root) == "0 — 0 B");
    assert (Kitsune.StorageUsage.preview_usage (cache_root) == "0 — 0 B");
    assert (Kitsune.StorageUsage.file_count (cache_root) == 0);
    assert (Kitsune.StorageUsage.directory_size (cache_root) == 0);
    assert (Kitsune.StorageUsage.file_size (cache_root.get_child ("missing")) == 0);
}

private void test_usage_populated () {
    string root = temp_directory ("kitsune-p1a-populated");
    var cache_root = GLib.File.new_for_path (root);
    var posters = cache_root.get_child ("posters");
    try {
        posters.make_directory_with_parents (null);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
    write_file (posters.get_child ("a.jpg"), "12345");
    write_file (posters.get_child ("b.png"), "678");
    assert (Kitsune.StorageUsage.file_count (posters) == 2);
    // Both files are regular and directly inside the scope directory.
    assert (Kitsune.StorageUsage.directory_size (posters) > 0);
    assert (Kitsune.StorageUsage.poster_usage (cache_root).has_prefix ("2 — "));

    // Regular file as "directory": enumeration fails deterministically, so
    // clear_directory must report false and leave the bytes untouched.
    var not_a_dir = cache_root.get_child ("not-a-dir");
    write_file (not_a_dir, "keep-me");
    assert (!Kitsune.StorageUsage.clear_directory (not_a_dir));
    assert (not_a_dir.query_exists ());
    assert (Kitsune.StorageUsage.file_size (not_a_dir) == 7);
    // Non-directory: count/size must not report a false success.
    assert (Kitsune.StorageUsage.file_count (not_a_dir) == 0);
    assert (Kitsune.StorageUsage.directory_size (not_a_dir) == 0);

    // clear_directory removes only regular files directly inside the scope.
    assert (Kitsune.StorageUsage.clear_directory (posters));
    assert (Kitsune.StorageUsage.file_count (posters) == 0);
    assert (Kitsune.StorageUsage.directory_size (posters) == 0);
    assert (posters.query_exists ());

    // Missing directory: no-op success.
    assert (Kitsune.StorageUsage.clear_directory (cache_root.get_child ("never-existed")));
}

private void test_scope_names () {
    assert (Kitsune.StorageUsage.scope_name (Kitsune.StorageUsage.CacheScope.POSTERS) == "posters");
    assert (Kitsune.StorageUsage.scope_name (Kitsune.StorageUsage.CacheScope.PREVIEWS) == "previews");
    assert (Kitsune.StorageUsage.scope_name (Kitsune.StorageUsage.CacheScope.RELEASES) == "releases");
    assert (Kitsune.StorageUsage.scope_name (Kitsune.StorageUsage.CacheScope.SEARCH_INDEX) == "search-index");
}

private void test_confirm_callback_once () {
    int calls = 0;
    var dialog = Kitsune.ConfirmationDialog.build ("Clear?", "Body", () => { calls++; });
    dialog.response ("confirm");
    assert (calls == 1);
    dialog.response ("confirm");
    assert (calls == 1);
    dialog.response ("cancel");
    assert (calls == 1);
}

private void test_cancel_no_callback () {
    int calls = 0;
    var dialog = Kitsune.ConfirmationDialog.build ("Clear?", "Body", () => { calls++; });
    dialog.response ("cancel");
    assert (calls == 0);
    dialog.response ("other");
    assert (calls == 0);
}

public int main (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    Adw.init ();
    make_settings ();

    Test.add_func ("/preferences/byte-formatting", test_format_bytes);
    Test.add_func ("/preferences/usage-empty", test_usage_empty);
    Test.add_func ("/preferences/usage-populated", test_usage_populated);
    Test.add_func ("/preferences/scope-names", test_scope_names);
    Test.add_func ("/preferences/confirm-callback-once", test_confirm_callback_once);
    Test.add_func ("/preferences/cancel-no-callback", test_cancel_no_callback);

    return Test.run ();
}
