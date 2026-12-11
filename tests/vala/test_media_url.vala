// SPDX-License-Identifier: GPL-3.0-or-later

private void test_media_url_contract_cases () {
    try {
        var fixtures = Environment.get_variable ("KITSUNE_CONTRACT_FIXTURES");
        assert (fixtures != null);
        var parser = new Json.Parser ();
        parser.load_from_file (Path.build_filename (fixtures, "media", "urls.json"));
        var root = parser.get_root ().get_object ();
        var site_base = root.get_string_member ("site_base");
        var cases = root.get_array_member ("cases");
        for (uint index = 0; index < cases.get_length (); index++) {
            var test_case = cases.get_object_element (index);
            string? input = null;
            if (test_case.get_member ("input").get_value_type () == typeof (string)) {
                input = test_case.get_string_member ("input");
            }
            string? expected = null;
            if (!test_case.get_null_member ("expected")) {
                expected = test_case.get_string_member ("expected");
            }
            var actual = Kitsune.MediaUrl.resolve (input, site_base);
            if (expected == null) {
                assert (actual == null);
            } else {
                assert (actual == expected);
            }
        }
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_media_url_image_fallback_and_hls_order () {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data ("{\"id\":1,\"image\":{\"preview\":\"http://bad/image.jpg\",\"optimized\":{\"preview\":\"/good.jpg\"}}}", -1);
        var genre = new Kitsune.Genre.from_json (parser.get_root ());
        assert (genre.image == "https://anilibria.top/good.jpg");

        parser.load_from_data ("{\"hls_480\":\"480.m3u8\"}", -1);
        var episode = new Kitsune.Episode.from_json (parser.get_root ());
        assert (episode.hls_url ("1080") == "480.m3u8");
        episode.hls_720 = "720.m3u8";
        assert (episode.hls_url ("1080") == "720.m3u8");
        episode.hls_1080 = "1080.m3u8";
        assert (episode.hls_url ("1080") == "1080.m3u8");
        assert (episode.hls_url ("720") == "720.m3u8");
        assert (episode.hls_url ("480") == "480.m3u8");
        assert (episode.hls_url ("2160") == "1080.m3u8");
        episode.hls_1080 = "";
        episode.hls_720 = null;
        episode.hls_480 = null;
        assert (episode.hls_url () == null);
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_media_url_rejects_malformed_bases_and_values () {
    assert (Kitsune.MediaUrl.resolve ("/poster.jpg", "https://anilibria.top/") == "https://anilibria.top/poster.jpg");
    assert (Kitsune.MediaUrl.resolve ("/poster.jpg", "http://anilibria.top") == null);
    assert (Kitsune.MediaUrl.resolve ("/poster.jpg", "not-a-url") == null);
    assert (Kitsune.MediaUrl.resolve ("https:///poster.jpg") == null);
    assert (Kitsune.MediaUrl.resolve ("https://") == null);
    assert (Kitsune.MediaUrl.resolve ("/poster.jpg\n") == null);
    assert (Kitsune.MediaUrl.resolve (" /poster.jpg") == null);
    assert (Kitsune.MediaUrl.resolve ("javascript:alert(1)") == null);
}

private void test_media_url_override_unset_keeps_https_only () {
    Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
    assert (Kitsune.MediaUrl.resolve ("/poster.png", "http://127.0.0.1:8000") == null);
    assert (Kitsune.MediaUrl.resolve ("/poster.png", "http://[::1]:8000") == null);
    assert (Kitsune.MediaUrl.resolve ("/poster.png") == "https://anilibria.top/poster.png");
    assert (Kitsune.MediaUrl.resolve ("https://anilibria.top/poster.png") == "https://anilibria.top/poster.png");
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1:8000/poster.png") == null);
}

private void test_media_url_override_https_base () {
    Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", "https://cdn.example", true);
    assert (Kitsune.MediaUrl.resolve ("/poster.png") == "https://cdn.example/poster.png");
    Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", "https://cdn.example/", true);
    assert (Kitsune.MediaUrl.resolve ("/poster.png") == "https://cdn.example/poster.png");
    Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
}

private void test_media_url_override_loopback_http_relative () {
    Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", "http://127.0.0.1:8000", true);
    assert (Kitsune.MediaUrl.resolve ("/poster.png") == "http://127.0.0.1:8000/poster.png");
    Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", "http://127.0.0.1", true);
    assert (Kitsune.MediaUrl.resolve ("/poster.png") == "http://127.0.0.1/poster.png");
    Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", "http://[::1]:8000/", true);
    assert (Kitsune.MediaUrl.resolve ("/poster.png") == "http://[::1]:8000/poster.png");
    Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
}

private void test_media_url_override_rejects_non_loopback_http () {
    string[] bases = {
        "http://example.com",
        "http://localhost:8000",
        "http://192.168.1.1:8000",
        "http://127.0.0.2:8000",
        "http://anilibria.top"
    };
    foreach (var override_base in bases) {
        Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", override_base, true);
        assert (Kitsune.MediaUrl.resolve ("/poster.png") == null);
    }
    Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
}

private void test_media_url_override_absolute_exact_origin_only () {
    Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", "http://127.0.0.1:8000", true);
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1:8000/poster.png") == "http://127.0.0.1:8000/poster.png");
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1:8001/poster.png") == null);
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1/poster.png") == null);
    assert (Kitsune.MediaUrl.resolve ("http://[::1]:8000/poster.png") == null);
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.2:8000/poster.png") == null);
    assert (Kitsune.MediaUrl.resolve ("http://localhost:8000/poster.png") == null);
    assert (Kitsune.MediaUrl.resolve ("http://example.com:8000/poster.png") == null);
    assert (Kitsune.MediaUrl.resolve ("http://user:pass@127.0.0.1:8000/poster.png") == null);
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1:8000/poster.png?q=1") == null);
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1:8000/poster.png#frag") == null);
    assert (Kitsune.MediaUrl.resolve ("https://anilibria.top/poster.png") == "https://anilibria.top/poster.png");
    assert (Kitsune.MediaUrl.resolve ("//127.0.0.1:8000/poster.png") == null);
    Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", "https://cdn.example", true);
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1:8000/poster.png") == null);
    Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1:8000/poster.png") == null);
}

private void test_media_url_override_idempotent_resolution () {
    string[] bases = {
        "http://127.0.0.1:8000",
        "http://127.0.0.1",
        "http://[::1]:8000/",
        "https://cdn.example"
    };
    foreach (var override_base in bases) {
        Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", override_base, true);
        var resolved = Kitsune.MediaUrl.resolve ("/poster.png");
        assert (resolved != null);
        assert (Kitsune.MediaUrl.resolve (resolved) == resolved);
    }
    Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", "http://127.0.0.1", true);
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1:80/poster.png") == "http://127.0.0.1:80/poster.png");
    Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
}

private void test_media_url_override_absolute_base_path_boundary () {
    Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", "http://127.0.0.1:8000/media/", true);
    var resolved = Kitsune.MediaUrl.resolve ("/poster.png");
    assert (resolved == "http://127.0.0.1:8000/media/poster.png");
    assert (Kitsune.MediaUrl.resolve (resolved) == resolved);
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1:8000/media") == "http://127.0.0.1:8000/media");
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1:8000/other/poster.png") == null);
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1:8000/mediaevil/poster.png") == null);
    assert (Kitsune.MediaUrl.resolve ("http://127.0.0.1:8000/poster.png") == null);
    Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
}

private void test_media_url_override_rejects_malformed () {
    string[] bases = {
        "",
        "not-a-url",
        "http://127.0.0.1:8000/?q=1",
        "http://127.0.0.1:8000/#frag",
        "http://user:pass@127.0.0.1:8000",
        "https://user@cdn.example",
        "http://127.0.0.1:8000/\n",
        "ftp://127.0.0.1:8000"
    };
    foreach (var override_base in bases) {
        Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", override_base, true);
        assert (Kitsune.MediaUrl.resolve ("/poster.png") == null);
    }
    Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/media-url/contract-cases", test_media_url_contract_cases);
    Test.add_func ("/media-url/image-fallback-hls", test_media_url_image_fallback_and_hls_order);
    Test.add_func ("/media-url/malformed", test_media_url_rejects_malformed_bases_and_values);
    Test.add_func ("/media-url/override-unset-https-only", test_media_url_override_unset_keeps_https_only);
    Test.add_func ("/media-url/override-https-base", test_media_url_override_https_base);
    Test.add_func ("/media-url/override-loopback-http", test_media_url_override_loopback_http_relative);
    Test.add_func ("/media-url/override-non-loopback-http", test_media_url_override_rejects_non_loopback_http);
    Test.add_func ("/media-url/override-absolute-exact-origin", test_media_url_override_absolute_exact_origin_only);
    Test.add_func ("/media-url/override-idempotent", test_media_url_override_idempotent_resolution);
    Test.add_func ("/media-url/override-absolute-base-path", test_media_url_override_absolute_base_path_boundary);
    Test.add_func ("/media-url/override-malformed", test_media_url_override_rejects_malformed);
    Test.add_func ("/media-url/loopback-stream", () => {
        GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", "http://127.0.0.1:8099", true);
        assert (Kitsune.MediaUrl.is_loopback_stream ("http://127.0.0.1:8099/hls/master.m3u8"));
        assert (!Kitsune.MediaUrl.is_loopback_stream ("http://127.0.0.1:9999/x"));
        assert (!Kitsune.MediaUrl.is_loopback_stream ("http://evil.test/x"));
        assert (!Kitsune.MediaUrl.is_loopback_stream ("https://127.0.0.1:8099/x"));
        assert (!Kitsune.MediaUrl.is_loopback_stream ("http://127.0.0.1:8099/x?y=1"));
        GLib.Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
        assert (!Kitsune.MediaUrl.is_loopback_stream ("http://127.0.0.1:8099/x"));
        GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", "https://cdn.example", true);
        assert (!Kitsune.MediaUrl.is_loopback_stream ("http://127.0.0.1:8099/x"));
        GLib.Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
    });
    return Test.run ();
}
