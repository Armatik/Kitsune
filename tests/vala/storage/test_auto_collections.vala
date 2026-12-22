// SPDX-License-Identifier: GPL-3.0-or-later

private Kitsune.WatchPositionsSnapshot positions_with (string[] keys, double[] values) {
    var entries = new Kitsune.WatchPositionEntry[0];
    foreach (var value in values) {
        entries += new Kitsune.WatchPositionEntry (value, "e", 1700000000.0);
    }
    return new Kitsune.WatchPositionsSnapshot (keys, entries);
}

private Kitsune.Release? meta_from (string json) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (json);
        return new Kitsune.Release.from_json (parser.get_root ());
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private Kitsune.TagsSnapshot tags_with (string tag_id, int release_id) {
    return Kitsune.TagsStore.builtin_defaults_snapshot ().add_release (tag_id, release_id);
}

private void test_first_watch_triggers () {
    var empty = Kitsune.TagsStore.builtin_defaults_snapshot ();
    var positions = new Kitsune.WatchPositionsSnapshot.empty ();

    var actions = Kitsune.AutoCollections.evaluate_position_change (42, 120.0, null, empty, positions);
    assert (actions.length == 1);
    assert (actions[0].action_type == Kitsune.CollectionActionType.AUTO);
    assert (actions[0].from_tag == null);
    assert (actions[0].to_tag == "watching");
    assert (actions[0].reason == "first_watch");

    assert (Kitsune.AutoCollections.evaluate_position_change (
        99, 50.0, null, tags_with ("watching", 99), positions).length == 0);
    assert (Kitsune.AutoCollections.evaluate_position_change (
        7, 30.0, null, tags_with ("watched", 7), positions).length == 0);

    var planned = Kitsune.AutoCollections.evaluate_position_change (
        5, 10.0, null, tags_with ("planned", 5), positions);
    assert (planned.length == 1);
    assert (planned[0].action_type == Kitsune.CollectionActionType.SUGGEST);
    assert (planned[0].from_tag == "planned");
    assert (planned[0].to_tag == "watching");
    assert (planned[0].reason == "resumed_watching");

    var postponed = Kitsune.AutoCollections.evaluate_position_change (
        5, 10.0, null, tags_with ("postponed", 5), positions);
    assert (postponed[0].from_tag == "postponed");
    assert (postponed[0].to_tag == "watching");
}

private void test_completion_triggers () {
    var two_done = positions_with (new string[] {"55_1.0", "55_2.0"}, new double[] {-1.0, -1.0});
    var meta2 = meta_from ("{\"episodes_total\":2,\"is_ongoing\":false}");

    // BUG-007: finishing from postponed suggests watched, not watching.
    var bug007 = Kitsune.AutoCollections.evaluate_position_change (
        55, -1.0, meta2, tags_with ("postponed", 55), two_done);
    assert (bug007.length == 1);
    assert (bug007[0].action_type == Kitsune.CollectionActionType.SUGGEST);
    assert (bug007[0].to_tag == "watched");
    assert (bug007[0].reason == "all_episodes_watched");

    // Partial progress from postponed still suggests watching.
    var partial = positions_with (new string[] {"56_1.0"}, new double[] {-1.0});
    var resumed = Kitsune.AutoCollections.evaluate_position_change (
        56, -1.0, meta2, tags_with ("postponed", 56), partial);
    assert (resumed.length == 1);
    assert (resumed[0].to_tag == "watching");

    // Watching + all complete -> auto watched.
    var three_done = positions_with (
        new string[] {"100_1.0", "100_2.0", "100_3.0"}, new double[] {-1.0, -1.0, -1.0});
    var completed = Kitsune.AutoCollections.evaluate_position_change (
        100, -1.0, meta_from ("{\"episodes_total\":3,\"is_ongoing\":false}"),
        tags_with ("watching", 100), three_done);
    bool auto_watched = false;
    foreach (var action in completed) {
        if (action.action_type == Kitsune.CollectionActionType.AUTO && action.to_tag == "watched") {
            auto_watched = true;
        }
    }
    assert (auto_watched);

    // Partial progress: no watched move.
    var mixed = positions_with (new string[] {"101_1.0", "101_2.0"}, new double[] {-1.0, 500.0});
    var no_move = Kitsune.AutoCollections.evaluate_position_change (
        101, -1.0, meta_from ("{\"episodes_total\":3,\"is_ongoing\":false}"),
        tags_with ("watching", 101), mixed);
    foreach (var action in no_move) {
        assert (action.to_tag != "watched");
    }

    // Ongoing without total: never complete.
    var ongoing = Kitsune.AutoCollections.evaluate_position_change (
        102, -1.0,
        meta_from ("{\"episodes_total\":null,\"is_ongoing\":true,\"episodes\":[{\"id\":\"e1\"},{\"id\":\"e2\"}]}"),
        tags_with ("watching", 102),
        positions_with (new string[] {"102_1.0", "102_2.0"}, new double[] {-1.0, -1.0}));
    foreach (var action in ongoing) {
        assert (action.to_tag != "watched");
    }

    // Finished without total: episode list count decides.
    var finished = Kitsune.AutoCollections.evaluate_position_change (
        103, -1.0,
        meta_from ("{\"episodes_total\":null,\"is_ongoing\":false,\"episodes\":[{\"id\":\"e1\"},{\"id\":\"e2\"}]}"),
        tags_with ("watching", 103),
        positions_with (new string[] {"103_1.0", "103_2.0"}, new double[] {-1.0, -1.0}));
    bool watched = false;
    foreach (var action in finished) {
        if (action.to_tag == "watched") {
            watched = true;
        }
    }
    assert (watched);

    // One-shot complete from untagged chains into TWO auto actions.
    var chained = Kitsune.AutoCollections.evaluate_position_change (
        104, -1.0, meta_from ("{\"episodes_total\":1,\"is_ongoing\":false}"),
        Kitsune.TagsStore.builtin_defaults_snapshot (),
        positions_with (new string[] {"104_1.0"}, new double[] {-1.0}));
    assert (chained.length == 2);
    assert (chained[0].to_tag == "watching" && chained[0].reason == "first_watch");
    assert (chained[1].to_tag == "watched" && chained[1].reason == "all_episodes_watched");
    assert (chained[0].action_type == Kitsune.CollectionActionType.AUTO);
    assert (chained[1].action_type == Kitsune.CollectionActionType.AUTO);
}

private void test_idle_and_scan_all () {
    double now = 1700000000.0;
    double day = 86400.0;

    var idle30 = Kitsune.AutoCollections.evaluate_idle (200, "watching", now - 35 * day, now);
    assert (idle30 != null && idle30.to_tag == "postponed" && idle30.reason == "idle_30d");
    assert (idle30.action_type == Kitsune.CollectionActionType.AUTO);
    var idle180 = Kitsune.AutoCollections.evaluate_idle (201, "watching", now - 200 * day, now);
    assert (idle180 != null && idle180.to_tag == "abandoned" && idle180.reason == "idle_180d");
    var postponed180 = Kitsune.AutoCollections.evaluate_idle (202, "postponed", now - 200 * day, now);
    assert (postponed180 != null && postponed180.to_tag == "abandoned");
    assert (Kitsune.AutoCollections.evaluate_idle (203, "watching", now - 5 * day, now) == null);
    assert (Kitsune.AutoCollections.evaluate_idle (204, "postponed", now - 60 * day, now) == null);

    // scan_all walks watching+postponed only, one snapshot, skips no-activity.
    var tags = Kitsune.TagsStore.builtin_defaults_snapshot ()
        .add_release ("watching", 200)
        .add_release ("watching", 203)
        .add_release ("watching", 999)
        .add_release ("postponed", 202)
        .add_release ("planned", 201);
    string[] keys = {"200_1.0", "203_1.0", "202_1.0", "201_1.0"};
    var entries = new Kitsune.WatchPositionEntry[] {
        new Kitsune.WatchPositionEntry (100.0, "e", now - 35 * day),
        new Kitsune.WatchPositionEntry (100.0, "e", now - 5 * day),
        new Kitsune.WatchPositionEntry (100.0, "e", now - 200 * day),
        new Kitsune.WatchPositionEntry (100.0, "e", now - 200 * day)
    };
    var positions = new Kitsune.WatchPositionsSnapshot (keys, entries);
    var suggestions = Kitsune.AutoCollections.scan_all (tags, positions, now);
    assert (suggestions.length == 2);
    assert (suggestions[0].release_id == 200 && suggestions[0].to_tag == "postponed");
    assert (suggestions[1].release_id == 202 && suggestions[1].to_tag == "abandoned");
    assert (Kitsune.AutoCollections.last_activity (999, positions) == null);
}

private void test_large_idle_scan () {
    int count = 10000;
    int[] ids = new int[count];
    string[] keys = new string[count + 1];
    var entries = new Kitsune.WatchPositionEntry[count + 1];
    double now = 1700000000;
    for (int i = 0; i < count; i++) {
        ids[i] = i + 1;
        keys[i] = "%d_1.0".printf (ids[i]);
        entries[i] = new Kitsune.WatchPositionEntry (42, null, now - 190 * 86400);
    }
    // A newer episode takes precedence over all old episodes of its release.
    keys[count] = "1_2.0";
    entries[count] = new Kitsune.WatchPositionEntry (65, null, now - 1);
    var tags = Kitsune.TagsStore.builtin_defaults_snapshot ();
    tags = tags.with_tag (tags.find ("watching").with_releases (ids));
    var positions = new Kitsune.WatchPositionsSnapshot (keys, entries);
    int reads = 0;
    int64 start = get_monotonic_time ();
    var actions = Kitsune.AutoCollections.scan_all (tags, positions, now, (id) => {
        reads++;
        return id % 2 == 0 ? now : 0;
    });
    Test.message ("%d releases scanned in %.1f ms", count, (get_monotonic_time () - start) / 1000.0);
    assert (reads == count && actions.length == count / 2 - 1);
    foreach (var action in actions) {
        assert (action.release_id % 2 == 1 && action.release_id != 1 && action.to_tag == "abandoned");
    }
}

private void test_scan_store () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "auto_collections.json");
    var store = new Kitsune.AutoScanStore (target);
    assert (store.get_last_scan_time () == 0.0);
    assert (store.should_scan_now (1700000000.0));
    try {
        store.record_scan_time (1700000000.5);
        assert (store.get_last_scan_time () == 1700000000.5);
        assert (!store.should_scan_now (1700000000.5 + 86399.0));
        assert (store.should_scan_now (1700000000.5 + 86400.0));
        assert (StoreTest.read_file (target).contains ("1700000000.5"));

        // Rebuildable metadata: wrong shape and corrupt both read as 0.0,
        // never quarantine (Python BUG-014 tolerance is the contract here).
        StoreTest.write_file (target, "[]");
        assert (store.get_last_scan_time () == 0.0);
        StoreTest.write_file (target, "{broken json\n");
        assert (store.get_last_scan_time () == 0.0);
        assert (StoreTest.children_with_prefix (directory, "auto_collections.json.corrupt-").length == 0);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/auto-collections/first-watch", test_first_watch_triggers);
    Test.add_func ("/auto-collections/completion", test_completion_triggers);
    Test.add_func ("/auto-collections/idle-scan", test_idle_and_scan_all);
    Test.add_func ("/auto-collections/large-idle", test_large_idle_scan);
    Test.add_func ("/auto-collections/scan-store", test_scan_store);
    return Test.run ();
}
