// SPDX-License-Identifier: GPL-3.0-or-later

private const string EPISODE_ID = "7c9e2e84-74e4-4c50-b77c-eb1d50f63195";
private const string ZERO_EPISODE_ID = "8b1d3d64-377e-4b6d-a376-e967a41e5037";

private Json.Node parse_watching_json (string source) throws GLib.Error {
    var parser = new Json.Parser ();
    parser.load_from_data (source, -1);
    return parser.get_root ().copy ();
}

private Kitsune.WatchingCounts counts_from_json (string source) throws GLib.Error {
    return new Kitsune.WatchingCounts.from_json (parse_watching_json (source));
}

private void test_watching_counts_decodes_nonnegative_values () {
    try {
        var counts = counts_from_json ("""{
            "page": 2,
            "watching": 7,
            "episodes": {
                "7c9e2e84-74e4-4c50-b77c-eb1d50f63195": 3,
                "8b1d3d64-377e-4b6d-a376-e967a41e5037": 0
            }
        }""");
        assert (counts.page == 2);
        assert (counts.watching == 7);
        assert (counts.episodes.size () == 1);
        assert (counts.episodes.contains (EPISODE_ID));
        assert (counts.episodes[EPISODE_ID] == 3);
        assert (!counts.episodes.contains (ZERO_EPISODE_ID));
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void assert_watching_counts_rejected (string source) {
    try {
        counts_from_json (source);
        assert_not_reached ();
    } catch (GLib.Error error) {
        assert (error is Kitsune.CoreError);
        assert (((Kitsune.CoreError) error).code == Kitsune.CoreError.DECODE);
    }
}

private void test_watching_counts_rejects_malformed_payloads () {
    string[] invalid = {
        "[]",
        "null",
        "{}",
        """{"page":"2","watching":7,"episodes":{}}""",
        """{"page":2,"watching":7,"episodes":[]}""",
        """{"page":2.5,"watching":7,"episodes":{}}""",
        """{"page":2,"watching":7}"""
    };
    foreach (var source in invalid) {
        assert_watching_counts_rejected (source);
    }
}

private void test_watching_counts_rejects_negative_values () {
    assert_watching_counts_rejected ("""{"page":-1,"watching":7,"episodes":{}}""");
    assert_watching_counts_rejected ("""{"page":2,"watching":-1,"episodes":{}}""");
    assert_watching_counts_rejected ("""{
        "page":2,"watching":7,
        "episodes":{"7c9e2e84-74e4-4c50-b77c-eb1d50f63195":-1}
    }""");
}

private void test_watching_counts_rejects_non_uuid_episode_keys () {
    assert_watching_counts_rejected ("""{
        "page":2,"watching":7,"episodes":{"episode-1":3}
    }""");
}

void main (string[] args) {
    GLib.Test.init (ref args);
    GLib.Test.add_func ("/watching-counts/nonnegative", test_watching_counts_decodes_nonnegative_values);
    GLib.Test.add_func ("/watching-counts/malformed", test_watching_counts_rejects_malformed_payloads);
    GLib.Test.add_func ("/watching-counts/negative", test_watching_counts_rejects_negative_values);
    GLib.Test.add_func ("/watching-counts/episode-uuid", test_watching_counts_rejects_non_uuid_episode_keys);
    GLib.Test.run ();
}
