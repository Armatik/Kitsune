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
    assert (!result.can_write);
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

    var store = new Kitsune.PendingQueueStore (target);
    try {
        // A regular save must not silently acknowledge a quarantined queue.
        store.save (new Kitsune.PendingQueueSnapshot.empty ());
        assert_not_reached ();
    } catch (GLib.Error error) {
        assert (error is IOError.PERMISSION_DENIED);
    }
    assert (Kitsune.PendingQueueStore.load (target).sync_blocked);
    try {
        store.recover_empty ();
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

private void assert_watch_positions_io_error (GLib.File target) {
    var result = Kitsune.WatchPositionsStore.load (target);
    assert (result.status == Kitsune.StorageStatus.IO_ERROR);
    assert (result.snapshot == null);
    assert (!result.can_write);
    assert (result.sync_blocked);
    bool rejected = false;
    try {
        new Kitsune.WatchPositionsStore (target).save (new Kitsune.WatchPositionsSnapshot.empty ());
    } catch (GLib.Error error) {
        rejected = true;
    }
    assert (rejected);
}

private void assert_pending_queue_io_error (GLib.File target) {
    var result = Kitsune.PendingQueueStore.load (target);
    assert (result.status == Kitsune.StorageStatus.IO_ERROR);
    assert (result.snapshot == null);
    assert (!result.can_write);
    assert (result.sync_blocked);
    bool rejected = false;
    try {
        new Kitsune.PendingQueueStore (target).save (new Kitsune.PendingQueueSnapshot.empty ());
    } catch (GLib.Error error) {
        rejected = true;
    }
    assert (rejected);
}

private string inaccessible_store_directory (int mode) {
    var directory = StoreTest.make_directory ();
    var store_directory = GLib.Path.build_filename (directory, "profile");
    assert (GLib.DirUtils.create (store_directory, 0700) == 0);
    assert (GLib.FileUtils.chmod (store_directory, mode) == 0);
    return directory;
}

private void restore_and_remove_inaccessible_directory (string directory) {
    var store_directory = GLib.Path.build_filename (directory, "profile");
    assert (GLib.FileUtils.chmod (store_directory, 0700) == 0);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_watch_positions_query_failure_is_read_only () {
    var directory = inaccessible_store_directory (0);
    assert_watch_positions_io_error (StoreTest.data_file (
        GLib.Path.build_filename (directory, "profile"), "watch_positions.json"));
    restore_and_remove_inaccessible_directory (directory);
}

private void test_pending_queue_query_failure_is_read_only () {
    var directory = inaccessible_store_directory (0);
    assert_pending_queue_io_error (StoreTest.data_file (
        GLib.Path.build_filename (directory, "profile"), "pending_ops.json"));
    restore_and_remove_inaccessible_directory (directory);
}

private void test_watch_positions_quarantine_enumeration_failure_is_read_only () {
    var directory = inaccessible_store_directory (0111);
    var store_directory = GLib.Path.build_filename (directory, "profile");
    var target = StoreTest.data_file (store_directory, "watch_positions.json");
    assert_watch_positions_io_error (target);
    assert (!target.query_exists ());
    restore_and_remove_inaccessible_directory (directory);
}

private void test_pending_queue_quarantine_enumeration_failure_is_read_only () {
    var directory = inaccessible_store_directory (0111);
    var store_directory = GLib.Path.build_filename (directory, "profile");
    var target = StoreTest.data_file (store_directory, "pending_ops.json");
    assert_pending_queue_io_error (target);
    assert (!target.query_exists ());
    restore_and_remove_inaccessible_directory (directory);
}

private void make_symlink_loop (string directory, string name) {
    var first = StoreTest.data_file (directory, name);
    var second = StoreTest.data_file (directory, name + ".loop");
    try {
        first.make_symbolic_link (name + ".loop");
        second.make_symbolic_link (name);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
}

private void assert_stat_error_blocks_recovery (string directory, string name) {
    var target = StoreTest.data_file (directory, name);
    make_symlink_loop (directory, name);
    StoreTest.write_file (StoreTest.data_file (directory, name + ".corrupt-20260101T000000Z"), "{}");
    bool threw = false;
    try {
        if (name == "tags.json") {
            new Kitsune.TagsStore (target).recover_empty ();
        } else if (name == "watch_positions.json") {
            new Kitsune.WatchPositionsStore (target).recover_empty ();
        } else {
            new Kitsune.EpisodeIndexStore (target).recover_empty ();
        }
    } catch (GLib.Error error) {
        threw = true;
    }
    assert (threw);
    // The loop must survive untouched: recovery never wrote through it.
    try {
        var info = target.query_info (GLib.FileAttribute.STANDARD_TYPE,
            GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        assert (info.get_file_type () == GLib.FileType.SYMBOLIC_LINK);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
}

private void test_recovery_stat_errors_do_not_write () {
    var directory = StoreTest.make_directory ();
    assert_stat_error_blocks_recovery (directory, "tags.json");
    assert_stat_error_blocks_recovery (directory, "watch_positions.json");
    assert_stat_error_blocks_recovery (directory, "episode_index.json");
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_dangling_symlink_is_not_found_and_recovers () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "tags.json");
    try {
        target.make_symbolic_link ("missing-target.json");
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.write_file (StoreTest.data_file (directory, "tags.json.corrupt-20260101T000000Z"), "{}");
    try {
        new Kitsune.TagsStore (target).recover_empty ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    var result = Kitsune.TagsStore.load (target);
    assert (result.status == Kitsune.StorageStatus.READY);
    assert (result.snapshot.size == 6);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/storage-recovery/unknown-version", test_unknown_versions_are_read_only_and_do_not_touch_unrelated_files);
    Test.add_func ("/storage-recovery/corrupt-positions-restart", test_corrupt_positions_are_quarantined_and_blocked_after_restart);
    Test.add_func ("/storage-recovery/corrupt-queue-collision-recovery", test_corrupt_queue_quarantine_is_collision_safe_and_recovers_explicitly);
    Test.add_func ("/storage-recovery/io-error", test_store_io_error_is_read_only_without_quarantine);
    Test.add_func ("/storage-recovery/watch-query-failure", test_watch_positions_query_failure_is_read_only);
    Test.add_func ("/storage-recovery/queue-query-failure", test_pending_queue_query_failure_is_read_only);
    Test.add_func ("/storage-recovery/watch-quarantine-enumeration-failure", test_watch_positions_quarantine_enumeration_failure_is_read_only);
    Test.add_func ("/storage-recovery/queue-quarantine-enumeration-failure", test_pending_queue_quarantine_enumeration_failure_is_read_only);
    Test.add_func ("/storage-recovery/recovery-stat-error", test_recovery_stat_errors_do_not_write);
    Test.add_func ("/storage-recovery/dangling-symlink-recovery", test_dangling_symlink_is_not_found_and_recovers);
    return Test.run ();
}
