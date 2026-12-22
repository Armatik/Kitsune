// SPDX-License-Identifier: GPL-3.0-or-later

private const string SEARCH_RELEASE = """
{"id":42,"name":{"main":"Fixture","english":"English Fixture","alternative":"Альтернатива"},
 "description":"Описание Драмы","poster":{"preview":"/plain.jpg","optimized":{"preview":"/optimized.jpg"}},
 "type":{"value":"TV"},"year":2024,"age_rating":{"value":"R18_PLUS","is_adult":false},
 "episodes_total":2,"is_ongoing":true,"genres":[{"id":7,"name":"Драма"}],
 "episodes":[{"id":"episode-2","ordinal":2.0,"duration":null,"sort_order":20},
             {"id":"episode-1","ordinal":1.5,"duration":1430,"sort_order":10}]}
""";

private Json.Node search_json (string text) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (text);
        return parser.get_root ().copy ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private string search_json_text (Json.Object object) {
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (object);
    var generator = new Json.Generator ();
    generator.set_root (node);
    return generator.to_data (null);
}

private Kitsune.Genre search_genre (int id, string name) {
    var genre = new Kitsune.Genre ();
    genre.id = id;
    genre.name = name;
    genre.image = "https://anilibria.top/genre.jpg";
    genre.total_releases = 3;
    return genre;
}

private Kitsune.Franchise search_franchise (string id, string name, string english) {
    var franchise = new Kitsune.Franchise ();
    franchise.id = id;
    franchise.name = name;
    franchise.name_english = english;
    franchise.first_year = 2006;
    franchise.total_releases = 4;
    return franchise;
}

private Kitsune.Library search_library (string directory, Kitsune.AtomicFileWriter? writer = null) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-devel");
        return new Kitsune.Library (paths, null, null, null, writer);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private void test_search_index_reload_and_invalid_files () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "index.json");
    int64 now = 1000000;
    var writer = new Kitsune.AtomicFileWriter ();
    var index = new Kitsune.SearchIndex (target, writer, () => now);
    try {
        index.update_genres ({ search_genre (1, "ДраМА") });
        index.index_release (42, search_json (SEARCH_RELEASE));
        var reloaded = new Kitsune.SearchIndex (target, writer, () => now);
        assert (reloaded.get_count () == 1);
        assert (reloaded.get_release_meta (42).name.main == "Fixture");
        assert (reloaded.get_genres ().length == 1);
        assert (reloaded.get_genres ()[0].image == "https://anilibria.top/genre.jpg");
        assert (reloaded.get_franchises () == null);

        foreach (var contents in new string[] {"{broken json\n", "{\"version\":99,\"releases\":{}}"}) {
            var invalid = StoreTest.data_file (directory, contents.has_prefix ("{broken") ? "bad.json" : "future.json");
            StoreTest.write_file (invalid, contents);
            var empty = new Kitsune.SearchIndex (invalid, writer, () => now);
            assert (empty.get_count () == 0);
            assert (empty.get_genres () == null);
            assert (empty.search_releases ("Fixture").length == 0);
            assert (StoreTest.children_with_prefix (directory, invalid.get_basename () + ".corrupt-").length == 0);
        }
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private const string PYTHON_SHAPE_INDEX = """
{"version":1,"releases":{},
 "genres":{"fetched_at":1000000,"items":[{"id":1,"name":"Драма","image":"https://anilibria.top/genre.jpg","total_releases":3},
                                          {"id":2,"name":"Комедия","image":null,"total_releases":0}]},
 "franchises":{"fetched_at":1000000,"items":[{"id":"f","name":"Судьба","name_english":"Fate","image":"https://anilibria.top/f.jpg","first_year":2006,"last_year":null,"total_releases":4}]}}
""";

private void test_search_index_python_shape_flat_image () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "index.json");
    int64 now = 1000000;
    var writer = new Kitsune.AtomicFileWriter ();
    StoreTest.write_file (target, PYTHON_SHAPE_INDEX);
    var index = new Kitsune.SearchIndex (target, writer, () => now);
    try {
        var genres = index.get_genres ();
        assert (genres != null && genres.length == 2);
        assert (genres[0].image == "https://anilibria.top/genre.jpg");
        assert (genres[1].image == null);
        var franchises = index.get_franchises ();
        assert (franchises != null && franchises.length == 1);
        assert (franchises[0].image == "https://anilibria.top/f.jpg");

        var genre = search_genre (3, "Экшен");
        genre.image = "https://anilibria.top/action.jpg";
        var plain_genre = search_genre (4, "Спорт");
        plain_genre.image = null;
        index.update_genres ({ genre, plain_genre });
        var franchise = search_franchise ("g", "Гарри Поттер", "Harry Potter");
        franchise.image = null;
        index.update_franchises ({ franchise });

        var persisted = StoreTest.parse_file (target).get_object ();
        var genre_items = persisted.get_object_member ("genres").get_array_member ("items");
        assert (genre_items.get_element (0).get_object ().get_string_member ("image") == "https://anilibria.top/action.jpg");
        assert (genre_items.get_element (1).get_object ().has_member ("image"));
        assert (genre_items.get_element (1).get_object ().get_member ("image").get_node_type () == Json.NodeType.NULL);
        var franchise_items = persisted.get_object_member ("franchises").get_array_member ("items");
        assert (franchise_items.get_element (0).get_object ().has_member ("image"));
        assert (franchise_items.get_element (0).get_object ().get_member ("image").get_node_type () == Json.NodeType.NULL);

        var reloaded = new Kitsune.SearchIndex (target, writer, () => now + 1);
        assert (reloaded.get_genres ()[0].image == "https://anilibria.top/action.jpg");
        assert (reloaded.get_genres ()[1].image == null);
        assert (reloaded.get_franchises ()[0].image == null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private const string LEGACY_SHAPE_INDEX = """
{"version":1,"releases":{},
 "genres":{"fetched_at":1000000,"items":[{"id":1,"name":"Драма","image":{"preview":"https://anilibria.top/legacy.jpg"},"total_releases":3},
                                          {"id":2,"name":"Комедия","image":{"preview":null},"total_releases":0}]},
 "franchises":{"fetched_at":1000000,"items":[{"id":"f","name":"Судьба","name_english":"Fate","image":{"preview":"https://anilibria.top/legacy-f.jpg"},"first_year":2006,"last_year":null,"total_releases":4}]}}
""";

private void test_search_index_legacy_object_image () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "index.json");
    int64 now = 1000000;
    var writer = new Kitsune.AtomicFileWriter ();
    StoreTest.write_file (target, LEGACY_SHAPE_INDEX);
    var index = new Kitsune.SearchIndex (target, writer, () => now);
    try {
        var genres = index.get_genres ();
        assert (genres != null && genres.length == 2);
        assert (genres[0].image == "https://anilibria.top/legacy.jpg");
        var franchises = index.get_franchises ();
        assert (franchises != null && franchises.length == 1);
        assert (franchises[0].image == "https://anilibria.top/legacy-f.jpg");
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_search_index_ttl_and_casefold () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "index.json");
    int64 now = 1000000;
    var index = new Kitsune.SearchIndex (target, new Kitsune.AtomicFileWriter (), () => now);
    try {
        index.update_genres ({ search_genre (1, "ДраМА") });
        index.update_franchises ({ search_franchise ("f", "Судьба", "Fate") });
        assert (index.search_genres ("  ДРАМА ").length == 1);
        assert (index.search_franchises ("fAtE").length == 1);
        assert (index.search_franchises ("суд").length == 1);
        assert (index.search_genres (" ").length == 0);

        now--;
        assert (index.get_genres () == null && index.get_franchises () == null);
        assert (index.get_genres (false).length == 1 && index.get_franchises (false).length == 1);
        now++;
        now += 604800;
        assert (index.get_genres () != null);
        now += 1;
        assert (index.get_genres () == null);
        assert (index.get_franchises () == null);
        assert (index.search_genres ("драма").length == 1);
        assert (index.search_franchises ("fate").length == 1);

        now = 1000000 + 86400;
        index.update_franchises ({ search_franchise ("f", "Судьба", "Fate") });
        now += 86400;
        assert (index.get_franchises () != null);
        now += 1;
        assert (index.get_franchises () == null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_search_index_release_metadata_search_and_colors () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "index.json");
    int64 now = 1000000;
    var writer = new Kitsune.AtomicFileWriter ();
    var index = new Kitsune.SearchIndex (target, writer, () => now);
    try {
        index.index_release (42, search_json (SEARCH_RELEASE));
        var meta = index.get_release_meta (42);
        assert (meta != null && meta.id == 42);
        assert (meta.name.main == "Fixture" && meta.name.english == "English Fixture");
        assert (meta.description == "Описание Драмы");
        assert (meta.poster_preview == "https://anilibria.top/optimized.jpg");
        assert (meta.type == "TV" && meta.year == 2024 && meta.is_ongoing && meta.is_adult);
        assert (meta.episodes_total == 2 && meta.cached_at == now);
        assert (meta.genre_ids.length == 1 && meta.genre_ids[0] == 7);
        assert (meta.colors == null);
        var episodes = index.get_episodes (42);
        assert (episodes.length == 2 && episodes[0].ordinal == 1.5);
        assert (episodes[0].duration == 1430 && episodes[0].sort_order == 10);
        assert (episodes[1].duration == null && episodes[1].sort_order == 20);
        assert (index.get_episodes (999) == null);

        foreach (var query in new string[] {"fixture", "ENGLISH", "альтерн", "ОПИСАНИЕ"}) {
            var results = index.search_releases (query);
            assert (results.length == 1 && results[0].id == 42);
        }
        assert (index.search_releases ("missing").length == 0);
        assert (index.search_releases ("  ").length == 0);

        var persisted = StoreTest.parse_file (target).get_object ();
        var entry = persisted.get_object_member ("releases").get_object_member ("42");
        var colors = new Json.Array ();
        var color = new Json.Array ();
        color.add_int_element (1);
        color.add_int_element (2);
        color.add_int_element (3);
        colors.add_array_element (color);
        entry.set_array_member ("colors", colors);
        StoreTest.write_file (target, search_json_text (persisted));
        now += 10;
        index = new Kitsune.SearchIndex (target, writer, () => now);
        assert (index.get_release_meta (42).colors.length == 1);
        assert (index.get_release_meta (42).colors[0].channels[1] == 2);
        index.index_release (42, search_json (SEARCH_RELEASE.replace ("/optimized.jpg", "/new.jpg")));
        assert (index.get_release_meta (42).colors.length == 1);
        assert (index.get_release_meta (42).poster_preview == "https://anilibria.top/new.jpg");

        index.index_release (43, search_json (SEARCH_RELEASE.replace ("\"id\":42", "\"id\":43")
            .replace ("\"/plain.jpg\"", "\"http://unsafe/plain.jpg\"")
            .replace ("\"/optimized.jpg\"", "\"//unsafe/optimized.jpg\"")));
        assert (index.get_release_meta (43).poster_preview == null);
        index.index_release (44, search_json (SEARCH_RELEASE.replace ("\"id\":42", "\"id\":44")
            .replace ("\"/optimized.jpg\"", "\"https://cdn.example/safe.jpg\"")));
        assert (index.get_release_meta (44).poster_preview == "https://cdn.example/safe.jpg");
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_search_index_remove_count_size_and_clear_scopes () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "index.json");
    var index = new Kitsune.SearchIndex (target, new Kitsune.AtomicFileWriter (), () => 1000);
    try {
        index.update_genres ({ search_genre (1, "Драма") });
        index.update_franchises ({ search_franchise ("f", "Fate", "Fate") });
        index.index_release (42, search_json (SEARCH_RELEASE));
        index.index_release (43, search_json (SEARCH_RELEASE.replace ("\"id\":42", "\"id\":43")));
        assert (index.get_count () == 2 && index.get_size () > 0);
        index.remove_release (43);
        assert (index.get_count () == 1 && index.get_release_meta (43) == null);
        index.clear_releases ();
        assert (index.get_count () == 0 && index.get_size () > 0);
        assert (index.get_genres ().length == 1 && index.get_franchises ().length == 1);
        index.clear_all ();
        assert (index.get_count () == 0);
        assert (index.get_genres () == null && index.get_franchises () == null);
        assert (index.search_genres ("Драма").length == 0);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private class SearchIndexOperations : Object, Kitsune.AtomicFileOperations {
    public bool fail_search = false;
    public bool fail_episodes = false;
    private Kitsune.PosixAtomicFileOperations inner = new Kitsune.PosixAtomicFileOperations ();

    public int create_temp (string directory, string basename, out string temp_path) throws GLib.Error {
        if ((fail_search && basename == "index.json") ||
            (fail_episodes && basename == "episode_index.json")) {
            temp_path = "";
            throw new GLib.IOError.FAILED ("injected %s failure".printf (basename));
        }
        return inner.create_temp (directory, basename, out temp_path);
    }
    public ssize_t write (int fd, uint8[] data) throws GLib.Error { return inner.write (fd, data); }
    public void fsync_file (int fd) throws GLib.Error { inner.fsync_file (fd); }
    public void close (int fd) throws GLib.Error { inner.close (fd); }
    public void rename (string source, string destination) throws GLib.Error { inner.rename (source, destination); }
    public void fsync_directory (string directory) throws GLib.Error { inner.fsync_directory (directory); }
    public void unlink (string path) { inner.unlink (path); }
}

private void test_library_raw_save_both_indexes_and_clear () {
    var directory = StoreTest.make_directory ();
    var library = search_library (directory);
    try {
        library.search_index.update_genres ({ search_genre (1, "Драма") });
        library.search_index.update_franchises ({ search_franchise ("f", "Fate", "Fate") });
        library.release_cache.save (42, search_json (SEARCH_RELEASE));
        assert (library.search_index.get_release_meta (42).name.main == "Fixture");
        assert (library.search_index.get_episodes (42)[0].ordinal == 1.5);
        int indexed_release = 0;
        double indexed_ordinal = 0.0;
        assert (library.episode_index.lookup ("episode-1", out indexed_release, out indexed_ordinal));
        assert (indexed_release == 42 && indexed_ordinal == 1.5);
        var raw = library.release_cache.get (42).get_object ();
        assert (raw.get_object_member ("poster").has_member ("optimized"));

        library.release_cache.clear_all ();
        assert (library.release_cache.get (42) == null);
        assert (library.search_index.get_release_meta (42) == null);
        assert (library.search_index.get_genres ().length == 1);
        assert (library.search_index.get_franchises ().length == 1);
        assert (library.episode_index.lookup ("episode-1", out indexed_release, out indexed_ordinal));
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_library_derived_failures_preserve_raw_and_warn () {
    foreach (var fail_search in new bool[] {true, false}) {
        var directory = StoreTest.make_directory ();
        var operations = new SearchIndexOperations ();
        operations.fail_search = fail_search;
        operations.fail_episodes = !fail_search;
        var library = search_library (directory, new Kitsune.AtomicFileWriter (operations));
        string[] warnings = {};
        library.storage_warning.connect ((warning) => { warnings += warning; });
        try {
            library.release_cache.save (42, search_json (SEARCH_RELEASE));
            var raw = library.release_cache.get (42);
            assert (raw != null && raw.get_object ().get_int_member ("id") == 42);
            assert (warnings.length == 1 && warnings[0].contains ("injected"));
            int release_id;
            double ordinal;
            bool episode_found = library.episode_index.lookup ("episode-1", out release_id, out ordinal);
            assert (episode_found == fail_search);
            if (!fail_search) {
                assert (library.search_index.get_release_meta (42) != null);
            }
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("%s", error.message);
        }
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    }
}

private void test_index_stores_only_public_poster_urls () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "index.json");
    var writer = new Kitsune.AtomicFileWriter ();
    var index = new Kitsune.SearchIndex (target, writer);
    try {
        index.index_release (42, search_json ("""{"id":42,"name":{"main":"Static"},
            "poster":{"src":"/origin.jpg","optimized":{"preview":"https://cdn.example/preview.jpg"}}}"""));
        index.index_release (43, search_json ("""{"id":43,"name":{"main":"Signed"},
            "poster":{"src":"/private.png?token=transient","preview":"https://user@cdn.example/thumb.png"}}"""));
        index.index_release (44, search_json ("""{"id":44,"name":{"main":"Fragment"},
            "poster":{"preview":"/preview.png#transient"}}"""));
        var persisted = StoreTest.parse_file (target).get_object ();
        var entries = persisted.get_object_member ("releases");
        var public_release = entries.get_object_member ("42");
        assert (public_release.get_string_member ("poster") == "https://anilibria.top/origin.jpg");
        assert (public_release.get_string_member ("poster_preview") == "https://cdn.example/preview.jpg");
        var signed = entries.get_object_member ("43");
        assert (signed.get_null_member ("poster") && signed.get_null_member ("poster_preview"));
        assert (entries.get_object_member ("44").get_null_member ("poster_preview"));
        // Reading a previous version-1 index must apply the same policy.
        signed.set_string_member ("poster_preview", "https://cdn.example/preview.png?token=transient");
        StoreTest.write_file (target, search_json_text (persisted));
        var reloaded = new Kitsune.SearchIndex (target, writer);
        assert (reloaded.get_release_meta (43).poster_preview == null);
        assert (reloaded.get_release_meta (42).poster_preview == "https://cdn.example/preview.jpg");
        var genre = search_genre (1, "Drama");
        genre.image = "https://cdn.example/poster.jpg?expires=temporary";
        var franchise = search_franchise ("a", "Story", "Story");
        franchise.image = "https://viewer@cdn.example/thumb.jpg";
        reloaded.update_genres ({genre});
        reloaded.update_franchises ({franchise});
        assert (reloaded.get_genres ()[0].image == null);
        assert (reloaded.get_franchises ()[0].image == null);
        string contents = StoreTest.read_file (target);
        assert (!contents.contains ("temporary") && !contents.contains ("viewer@"));
        assert (genre.image != null && franchise.image != null);
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_index_preserves_newer_data () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "index.json");
    var operations = new SearchIndexOperations ();
    var writer = new Kitsune.AtomicFileWriter (operations);
    var index = new Kitsune.SearchIndex (target, writer);
    try {
        index.index_release (42, search_json (SEARCH_RELEASE));
        string original = StoreTest.read_file (target);
        operations.fail_search = true;
        try {
            index.update_colors (42, new GenericArray<Kitsune.IndexedColor> ());
            assert_not_reached ();
        } catch (IOError.FAILED error) {
            assert (index.get_release_meta (42).colors == null);
        }
        try {
            index.remove_release (42);
            assert_not_reached ();
        } catch (IOError.FAILED error) {
            assert (index.get_count () == 1);
        }
        assert (StoreTest.read_file (target) == original);
        operations.fail_search = false;
        string future = """{"version":2,"releases":{},"future":true}""";
        StoreTest.write_file (target, future);
        try {
            index.update_genres ({search_genre (1, "New")});
            assert_not_reached ();
        } catch (IOError.WRONG_ETAG error) {}
        var newer = new Kitsune.SearchIndex (target, writer);
        try {
            newer.clear_all ();
            assert_not_reached ();
        } catch (IOError.NOT_SUPPORTED error) {}
        assert (StoreTest.read_file (target) == future);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/search-index/reload-invalid", test_search_index_reload_and_invalid_files);
    Test.add_func ("/search-index/ttl-casefold", test_search_index_ttl_and_casefold);
    Test.add_func ("/search-index/python-shape-flat-image", test_search_index_python_shape_flat_image);
    Test.add_func ("/search-index/legacy-object-image", test_search_index_legacy_object_image);
    Test.add_func ("/search-index/release-search-colors", test_search_index_release_metadata_search_and_colors);
    Test.add_func ("/search-index/clear-scopes", test_search_index_remove_count_size_and_clear_scopes);
    Test.add_func ("/search-index/library-integration", test_library_raw_save_both_indexes_and_clear);
    Test.add_func ("/search-index/derived-failures", test_library_derived_failures_preserve_raw_and_warn);
    Test.add_func ("/search-index/public-posters", test_index_stores_only_public_poster_urls);
    Test.add_func ("/search-index/protect-newer-data", test_index_preserves_newer_data);
    return Test.run ();
}
