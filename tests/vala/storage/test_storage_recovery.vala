// SPDX-License-Identifier: GPL-3.0-or-later

private void assert_unknown_positions_policy (string directory) {
    var target = StoreTest.data_file (directory, "watch_positions.json");
    var original = StoreTest.read_file (target);
    var result = Kitsune.WatchPositionsStore.load (target);

    assert (result.status == Kitsune.StorageStatus.UNKNOWN_VERSION);
    assert (result.snapshot == null);
    assert (!result.can_write);
    assert (result.sync_blocked);
    assert (result.warning != null);
    bool rejected = false;
    try {
        new Kitsune.WatchPositionsStore (target).save (new Kitsune.WatchPositionsSnapshot.empty ());
    } catch (GLib.Error error) {
        rejected = true;
    }
    assert (rejected);
    assert (StoreTest.read_file (target) == original);
}

private void assert_unknown_queue_policy (string directory) {
    var target = StoreTest.data_file (directory, "pending_ops.json");
    var original = StoreTest.read_file (target);
    var result = Kitsune.PendingQueueStore.load (target);

    assert (result.status == Kitsune.StorageStatus.UNKNOWN_VERSION);
    assert (result.snapshot == null);
    assert (!result.can_write);
    assert (result.sync_blocked);
    assert (result.warning != null);
    bool rejected = false;
    try {
        new Kitsune.PendingQueueStore (target).save (new Kitsune.PendingQueueSnapshot.empty ());
    } catch (GLib.Error error) {
        rejected = true;
    }
    assert (rejected);
    assert (StoreTest.read_file (target) == original);
}

private void test_unknown_versions_are_read_only_and_do_not_touch_unrelated_files () {
    var directory = StoreTest.make_directory ();
    StoreTest.write_sentinels (directory);
    StoreTest.copy_fixture ("watch-positions-unknown-version.json", StoreTest.data_file (directory, "watch_positions.json"));
    StoreTest.copy_fixture ("pending-ops-unknown-version.json", StoreTest.data_file (directory, "pending_ops.json"));

    assert_unknown_positions_policy (directory);
    assert_unknown_queue_policy (directory);
    StoreTest.assert_sentinels (directory, "{\"sentinel\":true}\n", "device-sentinel\n", "[sentinel]\nvalue=unchanged\n");

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_corrupt_positions_are_quarantined_and_blocked_after_restart () {
    var directory = StoreTest.make_directory ();
    StoreTest.write_sentinels (directory);
    var target = StoreTest.data_file (directory, "watch_positions.json");
    StoreTest.copy_fixture ("watch-positions-malformed.json", target);
    var original = StoreTest.read_file (target);

    var result = Kitsune.WatchPositionsStore.load (target);
    assert (result.status == Kitsune.StorageStatus.CORRUPT);
    assert (result.snapshot != null);
    assert (result.snapshot.size == 0);
    assert (result.can_write);
    assert (result.sync_blocked);
    assert (!target.query_exists ());
    var quarantined = StoreTest.children_with_prefix (directory, "watch_positions.json.corrupt-");
    assert (quarantined.length == 1);
    assert (quarantined[0].has_suffix ("Z"));
    assert (StoreTest.read_file (StoreTest.data_file (directory, quarantined[0])) == original);

    var restarted = Kitsune.WatchPositionsStore.load (target);
    assert (restarted.status == Kitsune.StorageStatus.CORRUPT);
    assert (restarted.sync_blocked);
    assert (StoreTest.children_with_prefix (directory, "watch_positions.json.corrupt-").length == 1);
    StoreTest.assert_sentinels (directory, "{\"sentinel\":true}\n", "device-sentinel\n", "[sentinel]\nvalue=unchanged\n");

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_corrupt_queue_quarantine_is_collision_safe_and_recovers_explicitly () {
    var directory = StoreTest.make_directory ();
    StoreTest.write_sentinels (directory);
    var target = StoreTest.data_file (directory, "pending_ops.json");
    StoreTest.copy_fixture ("pending-ops-malformed.json", target);
    var original = StoreTest.read_file (target);

    var first = Kitsune.PendingQueueStore.load (target);
    assert (first.status == Kitsune.StorageStatus.CORRUPT);
    assert (first.snapshot.size == 0);
    StoreTest.write_file (target, original);
    var second = Kitsune.PendingQueueStore.load (target);
    assert (second.status == Kitsune.StorageStatus.CORRUPT);

    var quarantined = StoreTest.children_with_prefix (directory, "pending_ops.json.corrupt-");
    assert (quarantined.length == 2);
    foreach (var name in quarantined) {
        assert (StoreTest.read_file (StoreTest.data_file (directory, name)) == original);
    }

    try {
        new Kitsune.PendingQueueStore (target).save (new Kitsune.PendingQueueSnapshot.empty ());
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    assert (Kitsune.PendingQueueStore.load (target).status == Kitsune.StorageStatus.READY);
    assert (StoreTest.children_with_prefix (directory, "pending_ops.json.corrupt-").length == 2);
    StoreTest.assert_sentinels (directory, "{\"sentinel\":true}\n", "device-sentinel\n", "[sentinel]\nvalue=unchanged\n");

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_store_io_error_is_read_only_without_quarantine () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    try {
        target.make_directory ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }

    var result = Kitsune.WatchPositionsStore.load (target);
    assert (result.status == Kitsune.StorageStatus.IO_ERROR);
    assert (result.snapshot == null);
    assert (!result.can_write);
    assert (result.sync_blocked);
    assert (StoreTest.children_with_prefix (directory, "watch_positions.json.corrupt-").length == 0);

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/storage-recovery/unknown-version", test_unknown_versions_are_read_only_and_do_not_touch_unrelated_files);
    Test.add_func ("/storage-recovery/corrupt-positions-restart", test_corrupt_positions_are_quarantined_and_blocked_after_restart);
    Test.add_func ("/storage-recovery/corrupt-queue-collision-recovery", test_corrupt_queue_quarantine_is_collision_safe_and_recovers_explicitly);
    Test.add_func ("/storage-recovery/io-error", test_store_io_error_is_read_only_without_quarantine);
    return Test.run ();
}
