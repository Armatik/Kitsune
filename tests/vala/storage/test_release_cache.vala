// SPDX-License-Identifier: GPL-3.0-or-later

private const string RAW_RELEASE = """
{"id":42,"alias":"raw-alias","future_field":{"keep":true},
 "episodes":[{"id":"e1","ordinal":1.0},{"id":"e2","ordinal":2.5}]}
""";

private Json.Node parse_raw (string text) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (text);
        return parser.get_root ().copy ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private void test_cache_raw_roundtrip () {
    var directory = StoreTest.make_directory ();
    var releases = GLib.File.new_for_path (directory).get_child ("releases");
    var index = new Kitsune.EpisodeIndexStore (StoreTest.data_file (directory, "episode_index.json"));
    var cache = new Kitsune.ReleaseCache (releases, index);
    try {
        assert (cache.get (42) == null);
        cache.save (42, parse_raw (RAW_RELEASE));
        var cached = cache.get (42);
        assert (cached != null);
        var object = cached.get_object ();
        assert (object.get_string_member ("alias") == "raw-alias");
        assert (object.get_object_member ("future_field").get_boolean_member ("keep"));
        assert (object.get_array_member ("episodes").get_length () == 2);
        // Raw bytes keep unknown fields (normalized Release.to_json would not).
        assert (StoreTest.read_file (releases.get_child ("42.json")).contains ("future_field"));

        int release_id;
        double ordinal;
        assert (index.lookup ("e1", out release_id, out ordinal));
        assert (release_id == 42 && ordinal == 1.0);

        cache.save (42, parse_raw ("{\"id\":42,\"alias\":\"overwritten\"}"));
        assert (cache.get (42).get_object ().get_string_member ("alias") == "overwritten");
        assert (cache.get_count () == 1);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_cache_corrupt_is_a_miss () {
    var directory = StoreTest.make_directory ();
    var releases = GLib.File.new_for_path (directory).get_child ("releases");
    var index = new Kitsune.EpisodeIndexStore (StoreTest.data_file (directory, "episode_index.json"));
    var cache = new Kitsune.ReleaseCache (releases, index);
    try {
        cache.save (42, parse_raw (RAW_RELEASE));
        StoreTest.write_file (releases.get_child ("42.json"), "{broken json\n");
        assert (cache.get (42) == null);
        assert (cache.get (999) == null);
        // No quarantine, no sync block: the cache holds no user intent.
        assert (StoreTest.children_with_prefix (releases.get_path (), "42.json.corrupt-").length == 0);
        assert (cache.get_count () == 1);
        cache.save (42, parse_raw (RAW_RELEASE));
        assert (cache.get (42) != null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_cache_count_size_clear () {
    var directory = StoreTest.make_directory ();
    var releases = GLib.File.new_for_path (directory).get_child ("releases");
    var index_target = StoreTest.data_file (directory, "episode_index.json");
    var index = new Kitsune.EpisodeIndexStore (index_target);
    var cache = new Kitsune.ReleaseCache (releases, index);
    try {
        cache.save (42, parse_raw (RAW_RELEASE));
        cache.save (43, parse_raw ("{\"id\":43}"));
        StoreTest.write_file (releases.get_child ("notes.txt"), "not a release");
        assert (cache.get_count () == 2);
        assert (cache.get_size () > 0);
        var index_bytes = StoreTest.read_file (index_target);

        cache.clear_all ();
        assert (cache.get_count () == 0);
        assert (cache.get (42) == null);
        assert (releases.get_child ("notes.txt").query_exists ());
        // clear_all never clears the episode index (Python parity).
        assert (StoreTest.read_file (index_target) == index_bytes);
        int release_id;
        double ordinal;
        assert (index.lookup ("e1", out release_id, out ordinal));
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_clear_preserves_non_cache_files () {
    var root = File.new_for_path (StoreTest.make_directory ());
    var releases = root.get_child ("releases");
    var cache = new Kitsune.ReleaseCache (releases,
        new Kitsune.EpisodeIndexStore (root.get_child ("episode_index.json")));
    try {
        cache.save (42, parse_raw (RAW_RELEASE));
        int64 actual = cache.get_size ();
        string[] others = { "notes.json", "042.json", "-1.json", "0.json", "3.tmp.json", "1.json.bak" };
        foreach (var name in others) {
            StoreTest.write_file (releases.get_child (name), "keep");
        }
        var outside = root.get_child ("outside");
        outside.make_directory ();
        StoreTest.write_file (outside.get_child ("45.json"), "keep");
        releases.get_child ("43.json").make_symbolic_link (outside.get_child ("45.json").get_path ());
        assert (cache.get_count () == 1 && cache.get_size () == actual);
        cache.clear_all ();
        assert (cache.get_count () == 0 && cache.get_size () == 0);
        foreach (var name in others) {
            assert (StoreTest.read_file (releases.get_child (name)) == "keep");
        }
        assert (releases.get_child ("43.json").query_exists ());
        releases.move (root.get_child ("original"), FileCopyFlags.NONE);
        releases.make_symbolic_link (outside.get_path ());
        assert (cache.get_count () == 0 && cache.get_size () == 0);
        bool failed = false;
        try {
            cache.clear_all ();
        } catch (IOError error) {
            failed = true;
        }
        assert (failed);
        assert (StoreTest.read_file (outside.get_child ("45.json")) == "keep");
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (root);
}

private void test_cache_save_with_blocked_index () {
    var directory = StoreTest.make_directory ();
    var releases = GLib.File.new_for_path (directory).get_child ("releases");
    var index_target = StoreTest.data_file (directory, "episode_index.json");
    StoreTest.write_file (index_target, "{\"version\":99,\"index\":{}}\n");
    var index_bytes = StoreTest.read_file (index_target);
    var index = new Kitsune.EpisodeIndexStore (index_target);
    var cache = new Kitsune.ReleaseCache (releases, index);
    try {
        cache.save (42, parse_raw (RAW_RELEASE));
        assert (cache.get (42) != null);
        assert (StoreTest.read_file (index_target) == index_bytes);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/release-cache/raw-roundtrip", test_cache_raw_roundtrip);
    Test.add_func ("/release-cache/corrupt-miss", test_cache_corrupt_is_a_miss);
    Test.add_func ("/release-cache/clear-preserves-non-cache", test_clear_preserves_non_cache_files);
    Test.add_func ("/release-cache/count-size-clear", test_cache_count_size_clear);
    Test.add_func ("/release-cache/blocked-index", test_cache_save_with_blocked_index);
    return Test.run ();
}