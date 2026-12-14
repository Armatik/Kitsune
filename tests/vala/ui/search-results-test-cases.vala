// SPDX-License-Identifier: GPL-3.0-or-later

namespace SearchResultsTests {
    private const string SEARCH_RELEASE_42 = """
    {"id":42,"name":{"main":"Fixture","english":"English Fixture","alternative":"Альтернатива"},
     "description":"Описание Синие Драмы","poster":{"preview":"/plain.jpg","optimized":{"preview":"/optimized.jpg"}},
     "type":{"value":"TV"},"year":2024,"age_rating":{"value":"R18_PLUS","is_adult":false},
     "episodes_total":2,"is_ongoing":true,"genres":[{"id":7,"name":"Драма"}],
     "episodes":[{"id":"episode-2","ordinal":2.0,"duration":null,"sort_order":20},
                 {"id":"episode-1","ordinal":1.5,"duration":1430,"sort_order":10}]}
    """;

    private const string SEARCH_RELEASE_7 = """
    {"id":7,"name":{"main":"Blue Tagged"},
     "description":"Про голубое","type":{"value":"TV"},"year":2023,
     "age_rating":{"value":"PG","is_adult":false},
     "episodes_total":1,"is_ongoing":false,"genres":[{"id":3,"name":"Фэнтези"}],
     "episodes":[{"id":"episode-1","ordinal":1.0,"duration":1200,"sort_order":10}]}
    """;

    private const string SEARCH_RELEASE_2 = """
    {"id":2,"name":{"main":"Watched Show"},
     "description":"Просмотрено","type":{"value":"MOVIE"},"year":2021,
     "age_rating":{"value":"PG","is_adult":false},
     "episodes_total":1,"is_ongoing":false,
     "episodes":[{"id":"episode-1","ordinal":1.0,"duration":900,"sort_order":10}]}
    """;

    private Json.Node parse_json (string text) {
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (text);
            return parser.get_root ().copy ();
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("%s", error.message);
            assert_not_reached ();
        }
    }

    private Kitsune.SearchIndex make_index (string directory) {
        var target = GLib.File.new_for_path (Path.build_filename (directory, "index.json"));
        return new Kitsune.SearchIndex (target, new Kitsune.AtomicFileWriter (), () => 1000000);
    }

    private Kitsune.Tag[] make_tags () {
        return {
            new Kitsune.Tag ("blue", "Синие", "emoji", "🔵", false, 0, { 7, 42 }),
            new Kitsune.Tag ("scary", "Страшные сны", "emoji", "😱", false, 2, { 7 }),
            new Kitsune.Tag ("watched", "Просмотрено", "emoji", "🏁", false, 1, { 2, 42 }),
        };
    }

    private Kitsune.Release make_api_release (int id, string main, int[] genre_ids) {
        var release = new Kitsune.Release ();
        release.id = id;
        release.name = new Kitsune.ReleaseName ();
        release.name.main = main;
        release.type = "TV";
        release.year = 2024;
        foreach (var genre_id in genre_ids) {
            var genre = new Kitsune.Genre ();
            genre.id = genre_id;
            genre.name = "Genre %d".printf (genre_id);
            var genres = release.genres;
            genres += genre;
            release.genres = genres;
        }
        return release;
    }

    private string meta_ids (Kitsune.ReleaseMeta[] metas) {
        var parts = new string[0];
        foreach (var meta in metas) {
            parts += meta.id.to_string ();
        }
        return string.joinv (",", parts);
    }

    private void test_null_index_and_snapshot () {
        var results = Kitsune.SearchResults.local (null, null, "что угодно");
        assert (results.anime.length == 0);
        assert (results.genres.length == 0);
        assert (results.franchises.length == 0);
        assert (results.tags.length == 0);

        var snapshot = new Kitsune.TagsSnapshot (make_tags ());
        var null_tags = Kitsune.SearchResults.local (null, snapshot, "синие");
        assert (null_tags.anime.length == 0);
        assert (null_tags.tags.length == 1);
        assert (null_tags.tags[0].id == "blue");
    }

    private void test_local_categories_and_tag_enrichment () {
        var directory = GLib.Environment.get_tmp_dir () + "/kitsune-search-results-%d".printf ((int) GLib.get_monotonic_time ());
        GLib.DirUtils.create_with_parents (directory, 0755);
        var index = make_index (directory);
        try {
            index.index_release (42, parse_json (SEARCH_RELEASE_42));
            index.index_release (7, parse_json (SEARCH_RELEASE_7));
            index.index_release (2, parse_json (SEARCH_RELEASE_2));
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("%s", error.message);
        }
        var snapshot = new Kitsune.TagsSnapshot (make_tags ());

        // Single-word tag enrichment: releases of matching tags are appended.
        var single = Kitsune.SearchResults.local (index, snapshot, "Синие");
        assert (meta_ids (single.anime) == "42,7");

        // Multi-word intersection: 42 belongs to both, 7 and 2 only to one.
        var multi = Kitsune.SearchResults.local (index, snapshot, "синие просмотрено");
        assert (meta_ids (multi.anime) == "42");

        // One-character words are ignored (Unicode char count, not UTF-8 bytes):
        // single Cyrillic "с" is 2 UTF-8 bytes but 1 character.
        var one_char = Kitsune.SearchResults.local (index, snapshot, "с синие");
        assert (meta_ids (one_char.anime) == "7,42");
        // "с" игнорируется (1 символ), остаётся только тег "Синие" → 7 и 42.
        // Если бы "с" учитывался, он бы тоже матчил "Страшные сны" и не менял бы состав.

        // Upstream skips eligible words with no matching tag release set.
        var unmatched = Kitsune.SearchResults.local (index, snapshot, "синие nonexistenttag");
        assert (meta_ids (unmatched.anime) == "7,42");

        // Null snapshot keeps release/genre/franchise categories and drops tag rows.
        var no_tags = Kitsune.SearchResults.local (index, null, "синие");
        assert (no_tags.tags.length == 0);
        assert (meta_ids (no_tags.anime) == "42");
    }

    private void test_merge_api_order_dedup_and_cached_genres () {
        var directory = GLib.Environment.get_tmp_dir () + "/kitsune-search-results-merge-%d".printf ((int) GLib.get_monotonic_time ());
        GLib.DirUtils.create_with_parents (directory, 0755);
        var index = make_index (directory);
        try {
            index.index_release (42, parse_json (SEARCH_RELEASE_42));
            index.index_release (7, parse_json (SEARCH_RELEASE_7));
            index.index_release (2, parse_json (SEARCH_RELEASE_2));
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("%s", error.message);
        }
        var snapshot = new Kitsune.TagsSnapshot (make_tags ());
        var results = Kitsune.SearchResults.local (index, snapshot, "синие");
        assert (meta_ids (results.anime) == "42,7");

        var api = new Kitsune.Release[] {
            make_api_release (42, "Fixture", {}),
            make_api_release (2, "Watched Show", { 5 }),
            make_api_release (42, "Fixture Again", { 6 }),
        };
        Kitsune.SearchResults.merge_api (results, api, index);
        // API order first, duplicate 42 dropped, then local/tag-only 7; cached genre ids preserved for 42.
        assert (meta_ids (results.anime) == "42,2,7");
        assert (results.anime[0].genre_ids.length == 1 && results.anime[0].genre_ids[0] == 7);
        assert (results.anime[1].genre_ids.length == 1 && results.anime[1].genre_ids[0] == 5);

        // Tab/newline separated words tokenize like spaces.
        var tabbed = Kitsune.SearchResults.local (index, snapshot, "синие\t просмотрено\n");
        assert (meta_ids (tabbed.anime) == "42");

        // index==null: cached genres taken from existing target.anime metas first.
        var no_index = Kitsune.SearchResults.local (null, snapshot, "синие");
        assert (no_index.anime.length == 0);
        var seeded = new Kitsune.ReleaseMeta[0];
        var seed = new Kitsune.ReleaseMeta ();
        seed.id = 42;
        seed.genre_ids = { 8 };
        seeded += seed;
        no_index.anime = seeded;
        var null_api = new Kitsune.Release[] { make_api_release (42, "Fixture", {}) };
        Kitsune.SearchResults.merge_api (no_index, null_api, null);
        assert (no_index.anime.length == 1);
        assert (no_index.anime[0].genre_ids.length == 1 && no_index.anime[0].genre_ids[0] == 8);
    }

    private void test_ordered_categories () {
        var defaults = Kitsune.SearchResults.ordered_categories (new GLib.Settings (Kitsune.ApplicationProfile.ID));
        assert (string.joinv (",", defaults) == "anime,genres,franchises,tags");

        var schema = GLib.SettingsSchemaSource.get_default ().lookup (Kitsune.ApplicationProfile.ID, true);
        assert (schema != null);
        var settings = new GLib.Settings (schema.get_id ());
        settings.set_string ("search-category-order", "[\"tags\",\"mystery\",\"anime\",\"tags\"]");
        assert (string.joinv (",", Kitsune.SearchResults.ordered_categories (settings)) == "tags,anime");
        settings.set_string ("search-category-order", "[]");
        assert (Kitsune.SearchResults.ordered_categories (settings).length == 0);
        settings.set_string ("search-category-order", "не json");
        assert (string.joinv (",", Kitsune.SearchResults.ordered_categories (settings)) == "anime,genres,franchises,tags");
        settings.set_string ("search-category-order", "{\"category\":\"tags\"}");
        assert (string.joinv (",", Kitsune.SearchResults.ordered_categories (settings)) == "anime,genres,franchises,tags");
    }

    public static void register_tests () {
        GLib.Test.add_func ("/search-results/null-index-and-snapshot", test_null_index_and_snapshot);
        GLib.Test.add_func ("/search-results/local-categories-and-tag-enrichment", test_local_categories_and_tag_enrichment);
        GLib.Test.add_func ("/search-results/merge-api-order-dedup-cached-genres", test_merge_api_order_dedup_and_cached_genres);
        GLib.Test.add_func ("/search-results/ordered-categories", test_ordered_categories);
    }
}
