// SPDX-License-Identifier: GPL-3.0-or-later

private class LoadOutcome : Object {
    internal Gdk.Texture? texture;
    internal int completions = 0;
}

private LoadOutcome run_load (Kitsune.ImageLoader loader, string url) {
    var outcome = new LoadOutcome ();
    loader.load.begin (url, (source, result) => {
        outcome.texture = loader.load.end (result);
        outcome.completions++;
    });
    var context = GLib.MainContext.default ();
    while (outcome.completions == 0) {
        context.iteration (true);
    }
    return outcome;
}

private void test_rejects_non_https () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());

        var uri = GLib.Uri.parse (fixture.base_url, GLib.UriFlags.NONE);
        string http_url = "http://127.0.0.1:%u/poster.png".printf (uri.get_port ());
        assert (run_load (loader, http_url).texture == null);
        assert (run_load (loader, "//127.0.0.1/poster.png").texture == null);
        assert (run_load (loader, "ftp://127.0.0.1/poster.png").texture == null);
        assert (run_load (loader, "").texture == null);
        assert (run_load (loader, "not a url").texture == null);
        assert (fixture.total_hits == 0);

        fixture.server.disconnect ();
        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_miss_memory_hit_and_disk_hit () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        string url = fixture.base_url + "/poster.png";

        var miss = run_load (loader, url);
        assert (miss.texture != null);
        assert (miss.texture.get_width () == 1);
        assert (miss.texture.get_height () == 1);
        assert (fixture.hits_for ("/poster.png") == 1);

        var file = disk_path (root, url, ".png");
        assert (file.query_exists (null));
        var stored = file.load_bytes (null, null);
        assert (bytes_equal (stored, new GLib.Bytes (png_bytes ())));

        var memory_hit = run_load (loader, url);
        assert (memory_hit.texture == miss.texture);
        assert (fixture.hits_for ("/poster.png") == 1);

        var fresh_loader = new Kitsune.ImageLoader (root, test_session ());
        var disk_hit = run_load (fresh_loader, url);
        assert (disk_hit.texture != null);
        assert (disk_hit.texture.get_width () == 1);
        assert (fixture.hits_for ("/poster.png") == 1);

        fixture.server.disconnect ();
        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_corrupt_disk_file_removed_and_refetched () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        string url = fixture.base_url + "/poster.png";

        var file = disk_path (root, url, ".png");
        file.replace_contents ("corrupted".data, null, false, GLib.FileCreateFlags.NONE, null, null);
        assert (file.query_exists (null));

        var outcome = run_load (loader, url);
        assert (outcome.texture != null);
        assert (fixture.hits_for ("/poster.png") == 1);
        var stored = file.load_bytes (null, null);
        assert (bytes_equal (stored, new GLib.Bytes (png_bytes ())));

        fixture.server.disconnect ();
        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_oversize_rejected_and_not_cached () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        string url = fixture.base_url + "/oversize";

        assert (run_load (loader, url).texture == null);
        assert (!disk_path (root, url, ".jpg").query_exists (null));
        assert (run_load (loader, url).texture == null);
        assert (fixture.hits_for ("/oversize") == 2);

        fixture.server.disconnect ();
        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_extension_whitelist_and_fallback () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());

        string[] paths = { "/pic.gif", "/noext", "/photo.JPEG", "/a.webp", "/b.avif", "/c.jpg" };
        string[] exts = { ".jpg", ".jpg", ".jpeg", ".webp", ".avif", ".jpg" };
        for (var index = 0; index < paths.length; index++) {
            string url = fixture.base_url + paths[index];
            var outcome = run_load (loader, url);
            assert (outcome.texture != null);
            assert (disk_path (root, url, exts[index]).query_exists (null));
        }

        fixture.server.disconnect ();
        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_decode_failure_not_cached () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        string url = fixture.base_url + "/garbage.png";

        assert (run_load (loader, url).texture == null);
        assert (!disk_path (root, url, ".png").query_exists (null));
        assert (run_load (loader, url).texture == null);
        assert (fixture.hits_for ("/garbage.png") == 2);

        fixture.server.disconnect ();
        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_http_error_returns_null () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        string url = fixture.base_url + "/missing.png";

        assert (run_load (loader, url).texture == null);
        assert (!disk_path (root, url, ".png").query_exists (null));

        fixture.server.disconnect ();
        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_connection_failure_returns_null () {
    try {
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());

        assert (run_load (loader, "https://127.0.0.1:1/poster.png").texture == null);

        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_memory_lru_eviction_at_300 () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());

        string first_url = fixture.base_url + "/p0.png";
        string last_url = fixture.base_url + "/p300.png";
        for (var index = 0; index <= 300; index++) {
            string url = fixture.base_url + "/p%u.png".printf (index);
            assert (run_load (loader, url).texture != null);
        }
        assert (fixture.total_hits == 301);

        disk_path (root, first_url, ".png").delete (null);
        disk_path (root, last_url, ".png").delete (null);

        assert (run_load (loader, first_url).texture != null);
        assert (fixture.hits_for ("/p0.png") == 2);
        assert (run_load (loader, last_url).texture != null);
        assert (fixture.hits_for ("/p300.png") == 1);

        fixture.server.disconnect ();
        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);

    try {
        prepare_image_test_tls ();
    } catch (GLib.Error error) {
        GLib.error ("Could not prepare TLS anchors: %s", error.message);
    }

    Test.add_func ("/image-loader/rejects-non-https", test_rejects_non_https);
    Test.add_func ("/image-loader/miss-memory-hit-disk-hit", test_miss_memory_hit_and_disk_hit);
    Test.add_func ("/image-loader/corrupt-disk-removed", test_corrupt_disk_file_removed_and_refetched);
    Test.add_func ("/image-loader/oversize-rejected", test_oversize_rejected_and_not_cached);
    Test.add_func ("/image-loader/extension-whitelist", test_extension_whitelist_and_fallback);
    Test.add_func ("/image-loader/decode-failure-not-cached", test_decode_failure_not_cached);
    Test.add_func ("/image-loader/http-error", test_http_error_returns_null);
    Test.add_func ("/image-loader/connection-failure", test_connection_failure_returns_null);
    Test.add_func ("/image-loader/memory-lru-eviction", test_memory_lru_eviction_at_300);

    int result = Test.run ();
    cleanup_image_test_tls ();
    return result;
}
