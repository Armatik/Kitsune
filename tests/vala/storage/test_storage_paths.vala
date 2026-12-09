// SPDX-License-Identifier: GPL-3.0-or-later

private void test_storage_paths_default_profile () {
    var paths = Kitsune.StoragePaths.for_profile ("/srv/user-data", "/srv/user-cache");

    assert (paths.data_dir.get_path () == "/srv/user-data/kitsune");
    assert (paths.cache_dir.get_path () == "/srv/user-cache/kitsune");
}

private void test_storage_paths_custom_profile () {
    var paths = Kitsune.StoragePaths.for_profile ("/data", "/cache", "kitsune-devel");

    assert (paths.data_dir.get_path () == "/data/kitsune-devel");
    assert (paths.cache_dir.get_path () == "/cache/kitsune-devel");
}

private void test_storage_paths_normalize_trailing_slashes () {
    var paths = Kitsune.StoragePaths.for_profile ("/data/", "/cache/");

    assert (paths.data_dir.get_path () == "/data/kitsune");
    assert (paths.cache_dir.get_path () == "/cache/kitsune");
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/storage-paths/default-profile", test_storage_paths_default_profile);
    Test.add_func ("/storage-paths/custom-profile", test_storage_paths_custom_profile);
    Test.add_func ("/storage-paths/trailing-slashes", test_storage_paths_normalize_trailing_slashes);
    return Test.run ();
}
