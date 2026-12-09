// SPDX-License-Identifier: GPL-3.0-or-later

private Kitsune.WatchPositionsLoadResult load_positions (string directory) {
    return Kitsune.WatchPositionsStore.load (StoreTest.data_file (directory, "watch_positions.json"));
}

private void test_watch_positions_missing () {
    var directory = StoreTest.make_directory ();
    var result = load_positions (directory);

    assert (result.status == Kitsune.StorageStatus.MISSING);
    assert (result.snapshot != null);
    if (result.snapshot.size != 0) {
        GLib.Test.fail_printf ("missing snapshot size: %d", result.snapshot.size);
    }
    assert (result.snapshot.last_push_at == 0.0);
    assert (result.can_write);
    assert (!result.sync_blocked);
    assert (result.warning == null);

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_watch_positions_v1_migrates_lazily () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    StoreTest.copy_fixture ("watch-positions-v1.json", target);
    try {
        target.set_attribute_uint64 (GLib.FileAttribute.TIME_MODIFIED, 1700000123, GLib.FileQueryInfoFlags.NONE);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    var original = StoreTest.read_file (target);

    var result = load_positions (directory);
    assert (result.status == Kitsune.StorageStatus.MIGRATED);
    assert (result.snapshot.size == 1);
    var entry = result.snapshot.get_entry ("42_1.0");
    assert (entry != null);
    assert (entry.position == 120.5);
    assert (entry.episode_id == null);
    assert (entry.updated_at == 1700000123.0);
    assert (StoreTest.read_file (target) == original);

    try {
        new Kitsune.WatchPositionsStore (target).save (result.snapshot);
        var reloaded = load_positions (directory);
        assert (reloaded.status == Kitsune.StorageStatus.READY);
        assert (reloaded.snapshot.get_entry ("42_1.0").updated_at == 1700000123.0);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_watch_positions_malformed_v1_quarantines_everything_and_rejects_save () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    var original = "{\"42_1.0\":120.5,\"unfinished-entry\":\"user-intent\"}\n";
    StoreTest.write_file (target, original);

    var result = load_positions (directory);
    assert (result.status == Kitsune.StorageStatus.CORRUPT);
    assert (!result.can_write);
    assert (result.sync_blocked);
    assert (result.snapshot != null);
    assert (result.snapshot.size == 0);

    var quarantined = StoreTest.children_with_prefix (directory, "watch_positions.json.corrupt-");
    assert (quarantined.length == 1);
    assert (StoreTest.read_file (StoreTest.data_file (directory, quarantined[0])) == original);
    assert (!target.query_exists ());

    try {
        new Kitsune.WatchPositionsStore (target).save (result.snapshot);
        assert_not_reached ();
    } catch (GLib.Error error) {
        assert (error is GLib.IOError.PERMISSION_DENIED);
    }
    assert (StoreTest.children_with_prefix (directory, "watch_positions.json.corrupt-").length == 1);

    var restarted = load_positions (directory);
    assert (restarted.status == Kitsune.StorageStatus.CORRUPT);
    assert (!restarted.can_write);
    assert (restarted.sync_blocked);

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_watch_positions_v2_roundtrip_preserves_watermark () {
    var directory = StoreTest.make_directory ();
    StoreTest.copy_fixture ("watch-positions-v2.json", StoreTest.data_file (directory, "watch_positions.json"));

    var result = load_positions (directory);
    assert (result.status == Kitsune.StorageStatus.READY);
    assert (result.snapshot.last_push_at == 1700000100.25);
    assert (result.snapshot.get_entry ("42_1.0").episode_id == "episode-42-1");

    try {
        new Kitsune.WatchPositionsStore (StoreTest.data_file (directory, "watch_positions.json")).save (result.snapshot);
        var root = StoreTest.parse_file (StoreTest.data_file (directory, "watch_positions.json"));
        assert (root.get_object ().get_int_member ("version") == 2);
        assert (root.get_object ().get_double_member ("last_push_at") == 1700000100.25);
        var entry = root.get_object ().get_object_member ("entries").get_object_member ("42_1.0");
        assert (entry.get_double_member ("pos") == 120.5);
        assert (entry.get_double_member ("updated_at") == 1700000000.5);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_watch_positions_snapshot_keys_are_deep_copied () {
    var entries = new Kitsune.WatchPositionEntry[] {
        new Kitsune.WatchPositionEntry (12.5, "episode", 123.0)
    };
    string[] keys = {"7_1.0"};
    var snapshot = new Kitsune.WatchPositionsSnapshot (keys, entries, 99.0);

    keys[0] = "changed";
    var returned_keys = snapshot.keys;
    returned_keys[0] = "also-changed";

    assert (snapshot.size == 1);
    assert (snapshot.get_entry ("7_1.0").position == 12.5);
    assert (snapshot.get_entry ("changed") == null);
    assert (snapshot.keys[0] == "7_1.0");
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/watch-positions/missing", test_watch_positions_missing);
    Test.add_func ("/watch-positions/v1-lazy-migration", test_watch_positions_v1_migrates_lazily);
    Test.add_func ("/watch-positions/v1-malformed-quarantine", test_watch_positions_malformed_v1_quarantines_everything_and_rejects_save);
    Test.add_func ("/watch-positions/v2-watermark", test_watch_positions_v2_roundtrip_preserves_watermark);
    Test.add_func ("/watch-positions/deep-copy", test_watch_positions_snapshot_keys_are_deep_copied);
    return Test.run ();
}
