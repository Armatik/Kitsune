// SPDX-License-Identifier: GPL-3.0-or-later

private Kitsune.Release rated_release (int id, string title) {
    var release = new Kitsune.Release ();
    release.id = id;
    release.name.main = title;
    release.year = 2024;
    release.type = "TV";
    release.poster = "https://example.test/%d.jpg".printf (id);
    return release;
}

private void test_rating_history_persists_filters_and_removes () {
    var directory = StoreTest.make_directory ();
    var file = StoreTest.data_file (directory, "ratings.json");
    var store = new Kitsune.RatingHistoryStore (file);
    store.record (rated_release (42, "Current"), 8);
    store.record (rated_release (7, "Same"), 8);
    store.record (rated_release (9, "Other"), 9);

    var matches = store.matching (8, 42);
    assert (matches.length == 1);
    assert (matches[0].release.id == 7);
    assert (matches[0].score == 8);

    var reloaded = new Kitsune.RatingHistoryStore (file);
    matches = reloaded.matching (8, 0);
    assert (matches.length == 2);
    assert (matches[0].release.name.main == "Same");
    assert (matches[0].release.poster == "https://example.test/7.jpg");
    var root = StoreTest.parse_file (file).get_object ();
    assert (root.get_int_member ("version") == 1);

    reloaded.record (rated_release (7, "Same"), null);
    assert (reloaded.matching (8, 42).length == 0);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_rating_history_omits_signed_posters () {
    var directory = StoreTest.make_directory ();
    var file = StoreTest.data_file (directory, "ratings.json");
    var store = new Kitsune.RatingHistoryStore (file);
    var release = rated_release (42, "Test");
    release.poster = "https://example.test/42.jpg?temporary=private-data";
    release.poster_preview = "https://example.test/preview#private-data";
    store.record (release, 8);
    assert (!StoreTest.read_file (file).contains ("private-data"));
    assert (new Kitsune.RatingHistoryStore (file).matching (8, 0).length == 1);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_read_keeps_comparison_order () {
    var directory = StoreTest.make_directory ();
    try {
        var file = StoreTest.data_file (directory, "ratings.json");
        var history = new Kitsune.RatingHistoryStore (file);
        history.record (rated_release (12, "Older"), 8);
        history.record (rated_release (13, "Newer"), 8);
        var revision = history.revision_for (12);
        int changes = 0;
        history.changed.connect (() => { changes++; });
        assert (history.apply_remote (rated_release (12, "Older"), 8, revision));
        assert (changes == 0 && history.revision_for (12) != revision);
        assert (!history.apply_remote (rated_release (12, "Older"), 6, revision));
        var matches = new Kitsune.RatingHistoryStore (file).matching (8, 0);
        assert (matches.length == 2 && matches[0].release.id == 13 && matches[1].release.id == 12);
        assert (history.apply_remote (rated_release (12, "Older"), 6, history.revision_for (12)));
        assert (changes == 1 && history.matching (8, 0).length == 1);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    } finally {
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    }
}

private void test_rating_history_clear_all () {
    var directory = StoreTest.make_directory ();
    var store = new Kitsune.RatingHistoryStore (StoreTest.data_file (directory, "ratings.json"));
    store.record (rated_release (7, "Same"), 8);
    store.clear_all ();
    assert (store.matching (8, 0).length == 0);
    assert (new Kitsune.RatingHistoryStore (StoreTest.data_file (directory, "ratings.json")).matching (8, 0).length == 0);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_library_wipe_clears_rating_history () {
    var directory = StoreTest.make_directory ();
    var paths = Kitsune.StoragePaths.for_profile (directory, directory);
    var library = new Kitsune.Library (paths);
    library.rating_history.record (rated_release (7, "Same"), 8);
    assert (library.clear_synced_local ());
    assert (library.rating_history.matching (8, 0).length == 0);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_rating_history_uid_revision_and_states () {
    try {
        var directory = StoreTest.make_directory ();
        var file = StoreTest.data_file (directory, "ratings.json");
        var history = new Kitsune.RatingHistoryStore (file);
        history.bind_account (7);
        var release = rated_release (42, "Known");
        assert (history.state_for (42) == Kitsune.RatingState.UNKNOWN);
        history.record (release, null);
        history = new Kitsune.RatingHistoryStore (file);
        history.bind_account (7);
        assert (history.state_for (42) == Kitsune.RatingState.NONE);
        assert (history.state_for (13) == Kitsune.RatingState.UNKNOWN);
        uint64 before = history.revision_for (42);
        uint64 writing = history.begin_write (release, 9);
        assert (history.state_for (42) == Kitsune.RatingState.PENDING);
        assert (!history.apply_remote (release, 6, writing));
        assert (history.finish_write (release, writing, true, 9));
        assert (!history.apply_remote (release, 6, before));
        assert (history.state_for (42) == Kitsune.RatingState.RATED && history.score_for (42) == 9);

        uint64 deleting = history.begin_write (release, null);
        assert (history.finish_write (release, deleting, false, null));
        assert (history.score_for (42) == 9);
        history.begin_write (release, 10);
        // An interrupted POST may or may not have reached the server.
        history = new Kitsune.RatingHistoryStore (file);
        history.bind_account (7);
        assert (history.state_for (42) == Kitsune.RatingState.PENDING);
        assert (history.apply_remote (release, 8, history.revision_for (42)));
        assert (history.state_for (42) == Kitsune.RatingState.CONFLICT);
        history = new Kitsune.RatingHistoryStore (file);
        history.bind_account (7);
        assert (history.state_for (42) == Kitsune.RatingState.CONFLICT);
        assert (history.apply_remote (release, 10, history.revision_for (42)));
        assert (history.state_for (42) == Kitsune.RatingState.RATED);

        uint64 unknown = history.revision_for (13);
        history.bind_account (8);
        assert (history.state_for (42) == Kitsune.RatingState.UNKNOWN);
        assert (!history.apply_remote (rated_release (13, "Old account"), 9, unknown));
        assert (history.matching (10, 0).length == 0);
        history.record (release, 5);
        writing = history.begin_write (release, 7);
        history.clear_all ();
        assert (!history.finish_write (release, writing, true, 7));
        assert (new Kitsune.RatingHistoryStore (file).state_for (42) == Kitsune.RatingState.UNKNOWN);
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_rating_history_legacy_and_future_versions () {
    try {
        var directory = StoreTest.make_directory ();
        var file = StoreTest.data_file (directory, "ratings.json");
        StoreTest.write_file (file, """{"version":1,"entries":[
            {"score":8,"updated_at":2147483800,"release":{"id":1,"name":{"main":"Legacy"}}}
        ]}""");
        var history = new Kitsune.RatingHistoryStore (file);
        history.bind_account (7);
        assert (history.matching (8, 0)[0].updated_at == 2147483800L);
        history.record (rated_release (2, ""), 8);
        assert (history.matching (8, 0).length == 1);
        assert (history.matching (8, 0)[0].release.name.main == "Legacy");
        var future = """{"version":2,"entries":[]}""";
        StoreTest.write_file (file, future);
        // A delayed GET can arrive after a newer client has replaced the
        // file, even when this store already has a decoded copy in memory.
        try {
            history.record (rated_release (42, "Delayed"), 5);
            assert_not_reached ();
        } catch (IOError.WRONG_ETAG error) {}
        assert (history.state_for (42) == Kitsune.RatingState.UNKNOWN);
        assert (StoreTest.read_file (file) == future);
        history = new Kitsune.RatingHistoryStore (file);
        try {
            history.record (rated_release (42, "New"), 5);
            assert_not_reached ();
        } catch (IOError.NOT_SUPPORTED error) {}
        try {
            history.clear_all ();
            assert_not_reached ();
        } catch (IOError.NOT_SUPPORTED error) {}
        assert (StoreTest.read_file (file) == future);
        StoreTest.write_file (file, "{malformed");
        history = new Kitsune.RatingHistoryStore (file);
        assert (history.matching (8, 0).length == 0);
        assert (StoreTest.children_with_prefix (directory, "ratings.json.corrupt-").length == 1);
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/rating-history/omits-signed-posters", test_rating_history_omits_signed_posters);
    Test.add_func ("/rating-history/read-order", test_read_keeps_comparison_order);
    Test.add_func ("/rating-history/persist-filter-remove", test_rating_history_persists_filters_and_removes);
    Test.add_func ("/rating-history/clear", test_rating_history_clear_all);
    Test.add_func ("/rating-history/library-wipe", test_library_wipe_clears_rating_history);
    Test.add_func ("/rating-history/uid-revision-states", test_rating_history_uid_revision_and_states);
    Test.add_func ("/rating-history/version-and-quarantine", test_rating_history_legacy_and_future_versions);
    return Test.run ();
}
