// SPDX-License-Identifier: GPL-3.0-or-later

private Json.Node parse_json (string source) throws Error {
    var parser = new Json.Parser ();
    parser.load_from_data (source, -1);
    return parser.get_root ().copy ();
}

private Json.Node load_fixture (string directory, string filename) throws Error {
    var fixtures = Environment.get_variable ("KITSUNE_CONTRACT_FIXTURES");
    assert (fixtures != null);
    var parser = new Json.Parser ();
    parser.load_from_file (Path.build_filename (fixtures, directory, filename));
    return parser.get_root ().copy ();
}

private void assert_release_decode_error (Json.Node root) {
    try {
        new Kitsune.Release.from_json (root);
        assert_not_reached ();
    } catch (Kitsune.CoreError error) {
        assert (error.code == Kitsune.CoreError.DECODE);
    }
}

private void test_release_fixture_defaults () {
    try {
        var release = new Kitsune.Release.from_json (load_fixture ("models", "release-defensive.json"));
        assert (release.id == 42);
        assert (release.name.main == "Defensive release");
        assert (release.name.english == null);
        assert (release.year == 0);
        assert (!release.is_ongoing);
        assert (release.alias == "defensive-release");
        assert (release.description == null);
        assert (release.poster == null);
        assert (release.poster_preview == null);
        assert (release.type == "TV");
        assert (release.season == null);
        assert (release.age_rating == "R16_PLUS");
        assert (!release.is_adult);
        assert (release.episodes_total == null);
        assert (release.publish_day == "");
        assert (release.genres.length == 0);
        assert (release.episodes.length == 0);
        assert (release.members.length == 0);
        assert (release.torrents.length == 0);

        var normalized = release.to_json ().get_object ();
        assert (normalized.get_int_member ("id") == 42);
        assert (normalized.get_string_member ("type") == "TV");
        assert (normalized.get_boolean_member ("is_ongoing") == false);
        assert (normalized.get_array_member ("episodes").get_length () == 0);
        assert (normalized.get_null_member ("description"));
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_release_nested_models_and_sorting () {
    var source = """
    {
      "id": 42,
      "name": {"main": "Main", "english": "English", "alternative": "Alt"},
      "alias": "release",
      "poster": {"src": "/poster.jpg", "preview": "/preview.jpg", "optimized": {}},
      "age_rating": {"value": "R16_PLUS", "is_adult": true},
      "publish_day": {"description": "Monday"},
      "genres": [null, 7, {"id": 3, "name": "Drama", "total_releases": 8,
        "image": {"preview": "/genre.jpg", "optimized": null}}],
      "episodes": [
        {"id": "second", "ordinal": 2, "sort_order": 20, "hls_720": "720.m3u8"},
        {"id": "first", "name": "One", "ordinal": 1.5, "sort_order": 10,
         "hls_1080": "1080.m3u8", "duration": 1400,
         "opening": {"start": 1.25, "stop": 5.5},
         "ending": {"start": 1300, "stop": 1400},
         "preview": {"src": "/episode.jpg"}},
        false
      ],
      "members": [{"id": "member", "nickname": "Nick",
        "role": {"description": "Director", "value": "director"},
        "user": {"avatar": {"preview": "/avatar.jpg"}}}],
      "torrents": [{"id": 9, "hash": "abc", "size": 123, "label": "1080p",
        "codec": {"label": "H264", "value": "h264"},
        "quality": {"value": "1080"}, "magnet": "magnet:?xt=abc",
        "seeders": 4, "leechers": 2, "completed_times": 10,
        "description": "1-12", "is_hardsub": true,
        "created_at": "created", "updated_at": "updated"}]
    }
    """;
    try {
        var release = new Kitsune.Release.from_json (parse_json (source));
        assert (release.name.english == "English");
        assert (release.poster == "https://anilibria.top/poster.jpg");
        assert (release.poster_preview == "https://anilibria.top/preview.jpg");
        assert (release.is_adult);
        assert (release.publish_day == "Monday");
        assert (release.genres.length == 1);
        assert (release.genres[0].image == "https://anilibria.top/genre.jpg");
        assert (release.episodes.length == 2);
        assert (release.episodes[0].id == "first");
        assert (release.episodes[1].id == "second");
        assert (release.episodes[0].ordinal == 1.5);
        assert (release.episodes[0].opening.start == 1.25);
        assert (release.episodes[0].ending.stop == 1400);
        assert (release.episodes[0].preview == "https://anilibria.top/episode.jpg");
        assert (release.episodes[0].hls_url () == "1080.m3u8");
        assert (release.episodes[1].hls_url () == "720.m3u8");
        assert (release.members.length == 1);
        assert (release.members[0].role == "Director");
        assert (release.members[0].avatar == "https://anilibria.top/avatar.jpg");
        assert (release.torrents.length == 1);
        assert (release.torrents[0].codec == "H264");
        assert (release.torrents[0].episode_range == "1-12");

        var normalized = release.to_json ().get_object ();
        assert (normalized.get_object_member ("name").get_string_member ("main") == "Main");
        assert (normalized.get_array_member ("episodes").get_object_element (0).get_string_member ("id") == "first");
        assert (normalized.get_array_member ("genres").get_object_element (0).get_int_member ("id") == 3);
        assert (normalized.get_array_member ("torrents").get_object_element (0).get_string_member ("description") == "1-12");

        var round_trip = new Kitsune.Release.from_json (release.to_json ());
        assert (round_trip.publish_day == "Monday");
        assert (round_trip.is_adult);
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_release_adult_status_uses_only_nested_age_rating () {
    try {
        var release = new Kitsune.Release.from_json (parse_json (
            "{\"is_adult\":true,\"age_rating\":{\"value\":\"R16_PLUS\",\"is_adult\":false}}"
        ));
        assert (!release.is_adult);

        var normalized = release.to_json ().get_object ();
        assert (!normalized.has_member ("is_adult"));
        var age_rating = normalized.get_object_member ("age_rating");
        assert (age_rating.get_string_member ("value") == "R16_PLUS");
        assert (!age_rating.get_boolean_member ("is_adult"));
        var round_trip = new Kitsune.Release.from_json (release.to_json ());
        assert (!round_trip.is_adult);
        assert (round_trip.age_rating == "R16_PLUS");

        release = new Kitsune.Release.from_json (parse_json (
            "{\"is_adult\":false,\"age_rating\":{\"value\":\"R16_PLUS\",\"is_adult\":true}}"
        ));
        assert (release.is_adult);
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_release_wrong_types_use_defaults_and_skip_bad_entries () {
    var source = """
    {
      "id": "bad", "name": "bad", "alias": false, "description": 42,
      "year": "bad", "is_ongoing": "bad", "episodes_total": "bad",
      "type": {"value": 7}, "season": {"value": 7},
      "age_rating": {"value": "R18_PLUS", "is_adult": "bad"},
      "genres": [null, "bad", {"id": "bad", "name": 4, "image": 9}],
      "episodes": [null, [], {"id": 8, "duration": "bad", "opening": {"start": "bad", "stop": 2}}],
      "members": [null, {"role": "bad", "user": []}],
      "torrents": [null, {"codec": null, "quality": [], "is_hardsub": "bad"}]
    }
    """;
    try {
        var release = new Kitsune.Release.from_json (parse_json (source));
        assert (release.id == 0);
        assert (release.name.main == "");
        assert (release.alias == "");
        assert (release.description == null);
        assert (release.year == 0);
        assert (!release.is_ongoing);
        assert (release.episodes_total == null);
        assert (release.type == "");
        assert (release.season == null);
        assert (release.age_rating == "R18_PLUS");
        assert (release.is_adult);
        assert (release.genres.length == 1);
        assert (release.genres[0].id == 0);
        assert (release.genres[0].name == "");
        assert (release.episodes.length == 1);
        assert (release.episodes[0].id == "");
        assert (release.episodes[0].duration == null);
        assert (release.episodes[0].opening == null);
        assert (release.members.length == 1);
        assert (release.members[0].role == "");
        assert (release.members[0].avatar == null);
        assert (release.torrents.length == 1);
        assert (release.torrents[0].codec == "");
        assert (!release.torrents[0].is_hardsub);
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_catalog_pagination_aliases_and_bad_releases () {
    try {
        var catalog = new Kitsune.CatalogResponse.from_json (load_fixture ("models", "catalog-pagination.json"));
        assert (catalog.releases.length == 1);
        assert (catalog.releases[0].id == 42);
        assert (catalog.meta.current_page == 2);
        assert (catalog.meta.last_page == 5);
        assert (catalog.meta.total == 9);
        var normalized = catalog.to_json ().get_object ();
        assert (normalized.get_object_member ("meta").get_object_member ("pagination").get_int_member ("total_pages") == 5);

        catalog = new Kitsune.CatalogResponse.from_json (parse_json (
            "{\"data\":[null,4,{\"id\":1}],\"meta\":{\"current_page\":3,\"last_page\":7,\"total\":8}}"
        ));
        assert (catalog.releases.length == 1);
        assert (catalog.meta.current_page == 3);
        assert (catalog.meta.last_page == 7);
        assert (catalog.meta.total == 8);
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_franchise_and_user_fixtures () {
    try {
        var franchise = new Kitsune.Franchise.from_json (load_fixture ("models", "franchise-defensive.json"));
        assert (franchise.id == "franchise-1");
        assert (franchise.name == "Contract franchise");
        assert (franchise.name_english == null);
        assert (franchise.image == "https://anilibria.top/media/franchise-preview.jpg");
        assert (franchise.first_year == 2020);
        assert (franchise.last_year == null);
        assert (franchise.total_releases == 1);
        assert (franchise.total_episodes == 12);
        assert (franchise.total_duration == "4 hours");
        assert (franchise.releases.length == 1);
        assert (franchise.releases[0].id == 42);
        assert (franchise.to_json ().get_object ().get_array_member ("franchise_releases").get_length () == 1);

        var user = new Kitsune.User.from_json (load_fixture ("models", "user-avatar.json"));
        assert (user.id == 7);
        assert (user.login == "contract-user");
        assert (user.avatar == "https://anilibria.top/media/avatar.jpg");
        assert (!user.is_banned);
        assert (user.to_json ().get_object ().get_string_member ("avatar") == user.avatar);

        franchise = new Kitsune.Franchise.from_json (parse_json (
            "{\"franchise_releases\":[null,{}, {\"release\":\"bad\"}, {\"release\":{\"id\":5}}]}"
        ));
        assert (franchise.releases.length == 1);
        assert (franchise.releases[0].id == 5);
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_collection_models_round_trip_and_defaults () {
    try {
        var root = load_fixture ("models", "collection-defensive.json").get_object ();
        var entry = new Kitsune.CollectionEntry.from_json (root.get_member ("entry"));
        var timecode = new Kitsune.Timecode.from_json (root.get_member ("timecode"));
        assert (entry.release_id == 42);
        assert (entry.type_of_collection == "WATCHING");
        assert (timecode.episode_id == "episode-42-1");
        assert (timecode.time == 120.5);
        assert (!timecode.is_watched);
        assert (entry.to_json ().get_object ().get_int_member ("release_id") == 42);
        assert (timecode.to_json ().get_object ().get_double_member ("time") == 120.5);

        entry = new Kitsune.CollectionEntry.from_json (parse_json ("{\"release_id\":\"bad\",\"type_of_collection\":4}"));
        timecode = new Kitsune.Timecode.from_json (parse_json ("{\"episode_id\":4,\"time\":\"bad\",\"is_watched\":0}"));
        assert (entry.release_id == 0);
        assert (entry.type_of_collection == "");
        assert (timecode.episode_id == "");
        assert (timecode.time == 0);
        assert (!timecode.is_watched);
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_release_rating_null_and_distribution () {
    try {
        var release = new Kitsune.Release.from_json (parse_json (
            "{\"id\":1,\"name\":{\"main\":\"No votes\"}," +
            "\"rating\":{\"average\":null,\"votes\":0," +
            "\"distribution\":{\"1\":0,\"2\":0,\"3\":0,\"4\":0,\"5\":0," +
            "\"6\":0,\"7\":0,\"8\":0,\"9\":0,\"10\":0}}," +
            "\"comments_count\":0,\"is_comments_closed\":true}"
        ));
        assert (release.rating != null);
        assert (release.rating.average == null);
        assert (release.rating.votes == 0);
        assert (release.rating.distribution.length == 10);
        assert (release.comments_count == 0);
        assert (release.is_comments_closed);
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_release_rating_round_trip () {
    try {
        var release = new Kitsune.Release.from_json (parse_json (
            "{\"id\":1,\"rating\":{\"average\":8.5,\"votes\":6," +
            "\"distribution\":{\"1\":0,\"2\":0,\"3\":0,\"4\":0,\"5\":0," +
            "\"6\":0,\"7\":0,\"8\":0,\"9\":1,\"10\":5}}," +
            "\"comments_count\":12,\"is_comments_closed\":false}"
        ));
        assert (release.rating.average == 8.5);
        assert (release.rating.votes == 6);
        assert (release.rating.distribution[9] == 5);

        var normalized = release.to_json ().get_object ();
        assert (normalized.get_object_member ("rating").get_double_member ("average") == 8.5);
        assert (normalized.get_int_member ("comments_count") == 12);
        assert (!normalized.get_boolean_member ("is_comments_closed"));

        var round_trip = new Kitsune.Release.from_json (release.to_json ());
        assert (round_trip.rating.average == 8.5);
        assert (round_trip.rating.votes == 6);
        assert (round_trip.rating.distribution[9] == 5);
        assert (round_trip.comments_count == 12);
        assert (!round_trip.is_comments_closed);
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_release_rating_strict_decoding () {
    try {
        try {
            new Kitsune.Release.from_json (parse_json (
                "{\"rating\":{\"votes\":-1,\"distribution\":{}}}"
            ));
            assert_not_reached ();
        } catch (Kitsune.CoreError error) {
            assert (error.code == Kitsune.CoreError.DECODE);
        }
        try {
            new Kitsune.Release.from_json (parse_json (
                "{\"rating\":{\"votes\":1,\"distribution\":{\"1\":-1}}}"
            ));
            assert_not_reached ();
        } catch (Kitsune.CoreError error) {
            assert (error.code == Kitsune.CoreError.DECODE);
        }
    } catch (Error error) {
        assert_not_reached ();
    }
}

private void test_rating_int64_overflow_is_rejected_before_narrowing () {
    string[] invalid = {
        "{\"votes\":2147483648,\"distribution\":{}}",
        "{\"votes\":4294967296,\"distribution\":{}}",
        "{\"votes\":4294967297,\"distribution\":{}}",
        "{\"votes\":1,\"distribution\":{\"1\":2147483648}}",
        "{\"votes\":1,\"distribution\":{\"1\":4294967296}}",
        "{\"votes\":1,\"distribution\":{\"1\":4294967297}}"
    };
    foreach (var source in invalid) {
        try {
            new Kitsune.ReleaseRating.from_json (parse_json (source));
            GLib.Test.fail_printf ("accepted overflowing aggregate rating: %s", source);
        } catch (Kitsune.CoreError error) {
            assert (error.code == Kitsune.CoreError.DECODE);
        } catch (GLib.Error error) {
            assert_not_reached ();
        }
    }

    foreach (int64 release_id in new int64[] { 0, -1, 2147483648, 4294967296, 4294967297 }) {
        try {
            new Kitsune.OwnRating.from_json (parse_json (
                "{\"release_id\":%s,\"score\":7}".printf (release_id.to_string ())
            ));
            GLib.Test.fail_printf ("accepted invalid release ID: %s", release_id.to_string ());
        } catch (Kitsune.CoreError error) {
            assert (error.code == Kitsune.CoreError.DECODE);
        } catch (GLib.Error error) {
            assert_not_reached ();
        }
    }

    foreach (int64 invalid_score in new int64[] { 2147483648, 4294967296, 4294967297 }) {
        try {
            new Kitsune.OwnRating.from_json (parse_json (
                "{\"release_id\":42,\"score\":%s}".printf (invalid_score.to_string ())
            ));
            GLib.Test.fail_printf ("accepted overflowing score: %s", invalid_score.to_string ());
        } catch (Kitsune.CoreError error) {
            assert (error.code == Kitsune.CoreError.DECODE);
        } catch (GLib.Error error) {
            assert_not_reached ();
        }
    }
}

private void test_non_object_roots_are_rejected () {
    try {
        var root = parse_json ("[]");
        assert_release_decode_error (root);
        try { new Kitsune.ReleaseName.from_json (root); assert_not_reached (); } catch (Kitsune.CoreError error) { assert (error.code == Kitsune.CoreError.DECODE); }
        try { new Kitsune.SkipTimecode.from_json (root); assert_not_reached (); } catch (Kitsune.CoreError error) { assert (error.code == Kitsune.CoreError.DECODE); }
        try { new Kitsune.Genre.from_json (root); assert_not_reached (); } catch (Kitsune.CoreError error) { assert (error.code == Kitsune.CoreError.DECODE); }
        try { new Kitsune.Member.from_json (root); assert_not_reached (); } catch (Kitsune.CoreError error) { assert (error.code == Kitsune.CoreError.DECODE); }
        try { new Kitsune.Torrent.from_json (root); assert_not_reached (); } catch (Kitsune.CoreError error) { assert (error.code == Kitsune.CoreError.DECODE); }
        try { new Kitsune.Episode.from_json (root); assert_not_reached (); } catch (Kitsune.CoreError error) { assert (error.code == Kitsune.CoreError.DECODE); }
        try { new Kitsune.PaginationMeta.from_json (root); assert_not_reached (); } catch (Kitsune.CoreError error) { assert (error.code == Kitsune.CoreError.DECODE); }
        try { new Kitsune.CatalogResponse.from_json (root); assert_not_reached (); } catch (Kitsune.CoreError error) { assert (error.code == Kitsune.CoreError.DECODE); }
        try { new Kitsune.Franchise.from_json (root); assert_not_reached (); } catch (Kitsune.CoreError error) { assert (error.code == Kitsune.CoreError.DECODE); }
        try { new Kitsune.User.from_json (root); assert_not_reached (); } catch (Kitsune.CoreError error) { assert (error.code == Kitsune.CoreError.DECODE); }
        try { new Kitsune.CollectionEntry.from_json (root); assert_not_reached (); } catch (Kitsune.CoreError error) { assert (error.code == Kitsune.CoreError.DECODE); }
        try { new Kitsune.Timecode.from_json (root); assert_not_reached (); } catch (Kitsune.CoreError error) { assert (error.code == Kitsune.CoreError.DECODE); }
    } catch (Error error) {
        assert_not_reached ();
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/core-models/release-fixture-defaults", test_release_fixture_defaults);
    Test.add_func ("/core-models/release-nested-models-and-sorting", test_release_nested_models_and_sorting);
    Test.add_func ("/core-models/release-adult-age-rating", test_release_adult_status_uses_only_nested_age_rating);
    Test.add_func ("/core-models/release-wrong-types", test_release_wrong_types_use_defaults_and_skip_bad_entries);
    Test.add_func ("/core-models/catalog-pagination", test_catalog_pagination_aliases_and_bad_releases);
    Test.add_func ("/core-models/franchise-user", test_franchise_and_user_fixtures);
    Test.add_func ("/core-models/collection-models", test_collection_models_round_trip_and_defaults);
    Test.add_func ("/core/release-rating-null", test_release_rating_null_and_distribution);
    Test.add_func ("/core/release-rating-round-trip", test_release_rating_round_trip);
    Test.add_func ("/core/release-rating-strict-decoding", test_release_rating_strict_decoding);
    Test.add_func ("/core/rating-int64-overflow", test_rating_int64_overflow_is_rejected_before_narrowing);
    Test.add_func ("/core-models/non-object-roots", test_non_object_roots_are_rejected);
    return Test.run ();
}
