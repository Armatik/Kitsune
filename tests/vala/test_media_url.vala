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

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/media-url/contract-cases", test_media_url_contract_cases);
    Test.add_func ("/media-url/image-fallback-hls", test_media_url_image_fallback_and_hls_order);
    Test.add_func ("/media-url/malformed", test_media_url_rejects_malformed_bases_and_values);
    return Test.run ();
}
