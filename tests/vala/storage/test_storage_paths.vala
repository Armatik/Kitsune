// SPDX-License-Identifier: GPL-3.0-or-later

private Kitsune.StoragePaths make_paths (string data_home, string cache_home, string profile = "kitsune") {
    try {
        return Kitsune.StoragePaths.for_profile (data_home, cache_home, profile);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private void test_storage_paths_default_profile () {
    var paths = make_paths ("/srv/user-data", "/srv/user-cache");

    assert (paths.data_dir.get_path () == "/srv/user-data/kitsune");
    assert (paths.cache_dir.get_path () == "/srv/user-cache/kitsune");
}

private void test_storage_paths_custom_profile () {
    var paths = make_paths ("/data", "/cache", "kitsune-devel");

    assert (paths.data_dir.get_path () == "/data/kitsune-devel");
    assert (paths.cache_dir.get_path () == "/cache/kitsune-devel");
}

private void test_storage_paths_normalize_trailing_slashes () {
    var paths = make_paths ("/data/", "/cache/");

    assert (paths.data_dir.get_path () == "/data/kitsune");
    assert (paths.cache_dir.get_path () == "/cache/kitsune");
}

private void test_storage_paths_reject_unsafe_profiles () {
    string[] invalid_profiles = {"", ".", "..", "nested/profile", "nested\\profile", "/absolute"};
    foreach (var profile in invalid_profiles) {
        bool rejected = false;
        try {
            Kitsune.StoragePaths.for_profile ("/data", "/cache", profile);
        } catch (GLib.Error error) {
            rejected = true;
        }
        assert (rejected);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/storage-paths/default-profile", test_storage_paths_default_profile);
    Test.add_func ("/storage-paths/custom-profile", test_storage_paths_custom_profile);
    Test.add_func ("/storage-paths/trailing-slashes", test_storage_paths_normalize_trailing_slashes);
    Test.add_func ("/storage-paths/reject-unsafe-profiles", test_storage_paths_reject_unsafe_profiles);
    return Test.run ();
}
