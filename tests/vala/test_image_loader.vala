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
        assert (loader.memory_hits == 1 && loader.disk_hits == 0);
        assert (loader.memory_bytes == 4 && loader.active == 0);
        assert (fixture.hits_for ("/poster.png") == 1);

        var fresh_loader = new Kitsune.ImageLoader (root, test_session ());
        var disk_hit = run_load (fresh_loader, url);
        assert (disk_hit.texture != null);
        assert (disk_hit.texture.get_width () == 1);
        assert (fresh_loader.disk_hits == 1 && fresh_loader.memory_hits == 0);
        assert (fixture.hits_for ("/poster.png") == 1);

        fixture.server.disconnect ();
        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_clear_rejects_late_download () {
    try {
        var fixture = new ImageTestServer ();
        var root = File.new_for_path (DirUtils.make_tmp ("kitsune-image-clear-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        var url = fixture.base_url + "/poster.png";
        assert (run_load (loader, url).texture != null);
        assert (loader.memory_bytes > 0);
        Soup.ServerMessage? held = null;
        fixture.server.add_handler ("/hold.png", (server, message) => {
            held = message;
            message.pause ();
        });
        var result = new LoadOutcome ();
        var delayed = fixture.base_url + "/hold.png";
        loader.load.begin (delayed, (obj, res) => {
            result.texture = loader.load.end (res);
            result.completions++;
        });
        while (held == null) {
            MainContext.default ().iteration (true);
        }
        assert (loader.clear_cache ());
        assert (loader.memory_bytes == 0);
        held.set_status (200, null);
        held.set_response ("image/png", Soup.MemoryUse.COPY, png_bytes ());
        held.unpause ();
        while (result.completions == 0) {
            MainContext.default ().iteration (true);
        }
        assert (result.completions == 1 && result.texture != null);
        assert (loader.memory_bytes == 0 && loader.active == 0);
        assert (Kitsune.StorageUsage.file_count (root) == 0);
        assert (run_load (loader, url).texture != null);
        assert (fixture.hits_for ("/poster.png") == 2);
        assert (loader.memory_bytes > 0 && disk_path (root, url, ".png").query_exists ());
        fixture.server.disconnect ();
        remove_tree (root);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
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

private void test_signed_urls_are_transient () {
    try {
        var fixture = new ImageTestServer ();
        var root = File.new_for_path (DirUtils.make_tmp ("kitsune-image-private-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        var url = fixture.base_url + "/signed.png?token=private";
        assert (run_load (loader, url).texture != null);
        assert (!disk_path (root, url, ".png").query_exists ());
        assert (loader.memory_bytes == 0);
        assert (run_load (loader, url).texture != null);
        assert (fixture.hits_for ("/signed.png") == 2);
        fixture.server.disconnect ();
        remove_tree (root);
    } catch (Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_redirect_to_signed_image_is_transient () {
    try {
        var fixture = new ImageTestServer ();
        var root = File.new_for_path (DirUtils.make_tmp ("kitsune-image-redirect-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        var url = fixture.base_url + "/redirect.png";
        fixture.server.add_handler ("/redirect.png", (server, message) => {
            message.set_redirect (302, "/signed.png?token=private");
        });
        assert (run_load (loader, url).texture != null);
        assert (fixture.hits_for ("/signed.png") == 1);
        assert (!disk_path (root, url, ".png").query_exists ());
        assert (loader.memory_bytes == 0);
        assert (run_load (loader, url).texture != null);
        assert (fixture.hits_for ("/signed.png") == 2);

        // A temporary signature may also occur in the middle of a chain.
        fixture.server.add_handler ("/start", (server, message) => {
            message.set_redirect (302, "/middle?token=private");
        });
        fixture.server.add_handler ("/middle", (server, message) => {
            message.set_redirect (302, "/final.png");
        });
        var chain = fixture.base_url + "/start";
        assert (run_load (loader, chain).texture != null);
        assert (!disk_path (root, chain, ".jpg").query_exists ());
        assert (loader.memory_bytes == 0);

        fixture.server.add_handler ("/public", (server, message) => {
            message.set_redirect (302, "/final.png");
        });
        var public_url = fixture.base_url + "/public";
        assert (run_load (loader, public_url).texture != null);
        assert (disk_path (root, public_url, ".jpg").query_exists ());
        assert (loader.memory_bytes == 4);
        fixture.server.disconnect ();
        remove_tree (root);
    } catch (Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_webp_download_and_disk_decode () {
    try {
        var fixture = new ImageTestServer ();
        var root = File.new_for_path (DirUtils.make_tmp ("kitsune-image-webp-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        var url = fixture.base_url + "/actual.webp";
        // Lossless WebP, one opaque RGBA pixel (0x11, 0x55, 0x77, 0xff).
        var encoded = Base64.decode ("UklGRh4AAABXRUJQVlA4TBEAAAAvAAAAAAfQqkb0rv+BiOh/AAA=");
        int hits = 0;
        fixture.server.add_handler ("/actual.webp", (server, message) => {
            hits++;
            message.set_status (200, null);
            message.set_response ("image/webp", Soup.MemoryUse.COPY, encoded);
        });
        var texture = run_load (loader, url).texture;
        assert (texture != null && texture.get_width () == 1 && texture.get_height () == 1);
        var download = new Gdk.TextureDownloader (texture);
        download.set_format (Gdk.MemoryFormat.R8G8B8A8);
        var pixel = new uint8[4];
        download.download_into (pixel, 4);
        assert (pixel[0] == 0x11 && pixel[1] == 0x55 && pixel[2] == 0x77 && pixel[3] == 0xff);
        var file = disk_path (root, url, ".webp");
        assert (bytes_equal (file.load_bytes (), new Bytes (encoded)));
        var fresh = new Kitsune.ImageLoader (root, test_session ());
        assert (run_load (fresh, url).texture != null);
        assert (hits == 1 && fresh.disk_hits == 1 && fresh.memory_bytes == 4);
        fixture.server.disconnect ();
        remove_tree (root);
    } catch (Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_shared_download_cancels_only_one_subscriber () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-share-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        var url = fixture.base_url + "/shared.png";
        var first = new Cancellable ();
        var second = new LoadOutcome ();
        var third = new LoadOutcome ();
        bool cancelled = false;
        loader.load_with.begin (url, first, (source, result) => {
            assert (loader.load_with.end (result) == null);
            cancelled = true;
        });
        loader.load.begin (url, (source, result) => {
            second.texture = loader.load.end (result);
            second.completions++;
        });
        loader.load.begin (url, (source, result) => {
            third.texture = loader.load.end (result);
            third.completions++;
        });
        first.cancel ();
        while (second.completions == 0 || third.completions == 0 || !cancelled) {
            MainContext.default ().iteration (true);
        }
        assert (second.texture != null && third.texture == second.texture);
        assert (fixture.total_hits == 1);
        fixture.server.disconnect ();
        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_cancel_disk_read_before_dispatch () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-cancel-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        var url = fixture.base_url + "/poster.png";
        var file = disk_path (root, url, ".png");
        file.replace_contents (png_bytes (), null, false, FileCreateFlags.NONE, null);
        var cancel = new Cancellable ();
        var outcome = new LoadOutcome ();
        loader.load_with.begin (url, cancel, (source, result) => {
            outcome.texture = loader.load_with.end (result);
            outcome.completions++;
        });
        cancel.cancel ();
        while (outcome.completions == 0) {
            MainContext.default ().iteration (true);
        }
        assert (outcome.texture == null && outcome.completions == 1);
        assert (fixture.total_hits == 0);
        // A cancelled read must not have warmed the memory cache.
        file.delete ();
        assert (run_load (loader, url).texture != null);
        assert (fixture.total_hits == 1);
        fixture.server.disconnect ();
        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_bounded_download_and_queued_cancellation () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-limit-XXXXXX"));
        var session = (Soup.Session) Object.new (typeof (Soup.Session),
            "max-conns", 16, "max-conns-per-host", 16);
        session.tls_database = GLib.TlsFileDatabase.@new (anchors_path);
        var loader = new Kitsune.ImageLoader (root, session);
        var pending = new GenericArray<Soup.ServerMessage> ();
        fixture.server.add_handler ("/hold", (server, message) => {
            pending.add (message);
            message.pause ();
        });
        int done = 0;
        var cancel = new Cancellable ();
        for (int i = 0; i < 10; i++) {
            var url = fixture.base_url + "/hold/" + i.to_string ();
            loader.load_with.begin (url, cancel, (source, result) => {
                assert (loader.load_with.end (result) == null);
                done++;
            });
        }
        var timer = new Timer ();
        while (pending.length < 4 && timer.elapsed () < 3) {
            while (MainContext.default ().iteration (false)) {}
            Thread.usleep (1000);
        }
        timer.start ();
        while (timer.elapsed () < 0.1) {
            while (MainContext.default ().iteration (false)) {}
            Thread.usleep (1000);
        }
        assert (pending.length == 4);

        // A warm poster must be usable while all four downloads are held.
        var warm = fixture.base_url + "/warm.png";
        disk_path (root, warm, ".png").replace_contents (png_bytes (), null, false,
            FileCreateFlags.NONE, null);
        var hit = new LoadOutcome ();
        timer.start ();
        loader.load.begin (warm, (source, result) => {
            hit.texture = loader.load.end (result);
            hit.completions++;
        });
        while (hit.completions == 0 && timer.elapsed () < 1) {
            while (MainContext.default ().iteration (false)) {}
            Thread.usleep (1000);
        }
        Test.message ("Disk hit behind stalled transfers: %.1f ms", timer.elapsed () * 1000);
        assert (hit.completions == 1 && hit.texture != null);
        assert (loader.disk_hits == 1 && loader.active == 4);
        cancel.cancel ();
        timer.start ();
        while (done != 10 && timer.elapsed () < 3) {
            while (MainContext.default ().iteration (false)) {}
            Thread.usleep (1000);
        }
        assert (done == 10 && pending.length == 4);
        for (uint i = 0; i < pending.length; i++) {
            pending.get (i).set_status (404, null);
            pending.get (i).unpause ();
        }
        assert (run_load (loader, fixture.base_url + "/resume.png").texture != null);
        assert (loader.active == 0);
        fixture.server.disconnect ();
        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_display_scale () {
    try {
        var fixture = new ImageTestServer ();
        var root = File.new_for_path (DirUtils.make_tmp ("kitsune-image-scale-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session (), 350);
        string url = fixture.base_url + "/cover.png";
        var file = disk_path (root, url, ".png");
        var poster = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 500, 700);
        poster.fill (0x123456ff);
        uint8[] data;
        poster.save_to_buffer (out data, "png");
        file.replace_contents (data, null, false, FileCreateFlags.NONE, null);
        var scaled = run_load (loader, url).texture;
        assert (scaled.width == 250 && scaled.height == 350);
        var native = new Kitsune.ImageLoader (root, test_session ());
        assert (run_load (native, url).texture.height == 700);
        assert (fixture.total_hits == 0);
        assert (run_load (loader, fixture.base_url + "/small.png").texture.width == 1);
        fixture.server.disconnect ();
        remove_tree (root);
    } catch (Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_byte_budget_evicts_large_posters () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-bytes-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        var poster = new Gdk.Pixbuf (Gdk.Colorspace.RGB, true, 8, 2048, 2048);
        poster.fill (0x123456ff);
        uint8[] data;
        poster.save_to_buffer (out data, "png");
        // Five 16 MiB RGBA textures cross the 64 MiB limit before 300 entries.
        for (int i = 0; i < 5; i++) {
            string url = fixture.base_url + "/large%d.png".printf (i);
            var file = disk_path (root, url, ".png");
            file.replace_contents (data, null, false, FileCreateFlags.NONE, null);
            assert (run_load (loader, url).texture.get_width () == 2048);
            file.delete ();
        }
        assert (loader.memory_bytes == 64 * 1024 * 1024);
        assert (run_load (loader, fixture.base_url + "/large4.png").texture.get_width () == 2048);
        assert (run_load (loader, fixture.base_url + "/large0.png").texture.get_width () == 1);
        assert (fixture.total_hits == 1);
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

    Test.add_func ("/image-loader/signed-transient", test_signed_urls_are_transient);
    Test.add_func ("/image-loader/signed-redirect", test_redirect_to_signed_image_is_transient);
    Test.add_func ("/image-loader/webp", test_webp_download_and_disk_decode);
    Test.add_func ("/image-loader/shared-download", test_shared_download_cancels_only_one_subscriber);
    Test.add_func ("/image-loader/cancel-disk-read", test_cancel_disk_read_before_dispatch);
    Test.add_func ("/image-loader/bounded-cancellation", test_bounded_download_and_queued_cancellation);
    Test.add_func ("/image-loader/display-scale", test_display_scale);
    Test.add_func ("/image-loader/byte-budget", test_byte_budget_evicts_large_posters);
    Test.add_func ("/image-loader/rejects-non-https", test_rejects_non_https);
    Test.add_func ("/image-loader/miss-memory-hit-disk-hit", test_miss_memory_hit_and_disk_hit);
    Test.add_func ("/image-loader/clear-late-download", test_clear_rejects_late_download);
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
