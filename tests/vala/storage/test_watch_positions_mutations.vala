// SPDX-License-Identifier: GPL-3.0-or-later

private class CountingOperations : Object, Kitsune.AtomicFileOperations {
    public int writes = 0;
    private Kitsune.PosixAtomicFileOperations inner = new Kitsune.PosixAtomicFileOperations ();

    public int create_temp (string directory, string basename, out string temp_path) throws GLib.Error {
        writes++;
        return inner.create_temp (directory, basename, out temp_path);
    }
    public ssize_t write (int fd, uint8[] data) throws GLib.Error { return inner.write (fd, data); }
    public void fsync_file (int fd) throws GLib.Error { inner.fsync_file (fd); }
    public void close (int fd) throws GLib.Error { inner.close (fd); }
    public void rename (string source, string destination) throws GLib.Error { inner.rename (source, destination); }
    public void fsync_directory (string directory) throws GLib.Error { inner.fsync_directory (directory); }
    public void unlink (string path) { inner.unlink (path); }
}

private class FixedClock : Kitsune.PositionClock {
    public double value;
    public FixedClock (double value) { this.value = value; }
    public override double now () { return value; }
}

private Kitsune.WatchPositions make_service (string directory, CountingOperations counting,
                                             double now = 1700000200.75) {
    return new Kitsune.WatchPositions (
        StoreTest.data_file (directory, "watch_positions.json"),
        new Kitsune.AtomicFileWriter (counting), new FixedClock (now));
}

private void test_save_position_rules () {
    var directory = StoreTest.make_directory ();
    var counting = new CountingOperations ();
    var service = make_service (directory, counting);
    try {
        assert (service.save_position (42, 1.0, 240.25, "episode-42-1"));
        var target = StoreTest.data_file (directory, "watch_positions.json");
        var entry = StoreTest.parse_file (target).get_object ()
            .get_object_member ("entries").get_object_member ("42_1.0");
        assert (entry.get_double_member ("pos") == 240.2);
        assert (entry.get_string_member ("episode_id") == "episode-42-1");
        assert (entry.get_double_member ("updated_at") == 1700000200.75);
        assert (counting.writes == 1);

        // episode_id null keeps the existing one; updated_at bumps.
        assert (service.save_position (42, 1.0, 300.05));
        assert (service.get_episode_id (42, 1.0) == "episode-42-1");
        assert (service.get_position (42, 1.0) == 300.1);

        // pos <= 5 deletes an existing entry.
        assert (service.save_position (42, 1.0, 5.0));
        assert (service.get_position (42, 1.0) == 0.0);
        assert (!target.query_exists () || service.snapshot ().size == 0);

        // pos <= 5 with no entry: no write at all.
        int before = counting.writes;
        assert (!service.save_position (42, 9.0, 3.0));
        assert (counting.writes == before);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_mark_completed_and_batches () {
    var directory = StoreTest.make_directory ();
    var counting = new CountingOperations ();
    var service = make_service (directory, counting);
    try {
        service.mark_completed (42, 1.0, "episode-42-1");
        assert (service.get_position (42, 1.0) == -1.0);
        service.mark_completed (42, 1.0);
        assert (service.get_episode_id (42, 1.0) == "episode-42-1");

        var marks = new Kitsune.EpisodeMark[0];
        for (int index = 1; index <= 200; index++) {
            marks += new Kitsune.EpisodeMark ((double) index, "episode-42-%d".printf (index));
        }
        int before = counting.writes;
        service.mark_completed_many (42, marks);
        assert (counting.writes == before + 1);
        assert (service.get_completed_count () == 200);
        assert (service.get_updated_at (42, 1.0) == service.get_updated_at (42, 200.0));
        assert (service.get_updated_at (42, 1.0) == 1700000200.75);

        var ordinals = new double[0];
        for (int index = 1; index <= 200; index++) {
            ordinals += (double) index;
        }
        before = counting.writes;
        assert (service.remove_positions (42, ordinals));
        assert (counting.writes == before + 1);
        assert (service.snapshot ().size == 0);
        before = counting.writes;
        assert (!service.remove_positions (42, ordinals));
        assert (counting.writes == before);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_watermark_preserved_through_mutations () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    StoreTest.write_file (target,
        "{\"version\":2,\"entries\":{\"42_1.0\":{\"pos\":120.5,\"episode_id\":\"episode-42-1\",\"updated_at\":1700000000.5}},\"last_push_at\":1700000100.25}\n");
    var counting = new CountingOperations ();
    var service = make_service (directory, counting);
    try {
        service.save_position (42, 2.0, 240.25, "episode-42-2");
        service.mark_completed (42, 3.0);
        var root = StoreTest.parse_file (target).get_object ();
        assert (root.get_double_member ("last_push_at") == 1700000100.25);
        assert (service.load ().snapshot.last_push_at == 1700000100.25);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_queries () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    StoreTest.write_file (target,
        "{\"version\":2,\"entries\":{" +
        "\"42_1.0\":{\"pos\":-1,\"episode_id\":\"e1\",\"updated_at\":100.5}," +
        "\"42_2.5\":{\"pos\":500,\"episode_id\":\"e2\",\"updated_at\":300.25}," +
        "\"42_bad\":{\"pos\":10,\"episode_id\":null,\"updated_at\":1}," +
        "\"42_1.0x\":{\"pos\":10,\"episode_id\":null,\"updated_at\":1}," +
        "\"7_1.0\":{\"pos\":20,\"episode_id\":null,\"updated_at\":50}}}");
    var service = new Kitsune.WatchPositions (target);
    var all = service.get_all_for_release (42);
    assert (all.length == 2);
    assert (service.get_completed_count () == 1);
    assert (service.get_last_activity (42) == 300.25);
    assert (service.get_last_activity (999) == null);
    assert (Kitsune.WatchPositions.is_completed (-1.0));
    assert (Kitsune.WatchPositions.is_completed (90.0, 100.0));
    assert (!Kitsune.WatchPositions.is_completed (89.9, 100.0));
    assert (!Kitsune.WatchPositions.is_completed (0.0, 100.0));
    assert (!Kitsune.WatchPositions.is_completed (100.0, 0.0));
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_blocked_mutations_and_explicit_recovery () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    var unknown = "{\"version\":99,\"entries\":{}}\n";
    StoreTest.write_file (target, unknown);
    var counting = new CountingOperations ();
    var service = make_service (directory, counting);
    try {
        service.save_position (42, 1.0, 100.0);
        assert_not_reached ();
    } catch (GLib.Error error) {
        assert (error is GLib.IOError.PERMISSION_DENIED);
    }
    assert (StoreTest.read_file (target) == unknown);
    assert (counting.writes == 0);

    // Corrupt: quarantine once, stay blocked, then explicit recovery.
    StoreTest.write_file (target, "{broken json\n");
    var state = service.load ();
    assert (state.status == Kitsune.StorageStatus.CORRUPT);
    assert (!state.can_write && state.sync_blocked);
    var quarantined = StoreTest.children_with_prefix (directory, "watch_positions.json.corrupt-");
    assert (quarantined.length == 1);
    try {
        service.mark_completed (42, 1.0);
        assert_not_reached ();
    } catch (GLib.Error error) {
        assert (error is GLib.IOError.PERMISSION_DENIED);
    }
    try {
        service.recover_fresh ();
        var recovered = service.load ();
        assert (recovered.status == Kitsune.StorageStatus.READY);
        assert (recovered.can_write && !recovered.sync_blocked);
        assert (recovered.snapshot.size == 0);
        assert (StoreTest.children_with_prefix (directory, "watch_positions.json.corrupt-").length == 1);
        service.save_position (42, 1.0, 100.0);
        assert (service.get_position (42, 1.0) == 100.0);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_clear_all_deletes_file () {
    var directory = StoreTest.make_directory ();
    var counting = new CountingOperations ();
    var service = make_service (directory, counting);
    try {
        service.save_position (42, 1.0, 100.0);
        service.clear_all ();
        assert (!StoreTest.data_file (directory, "watch_positions.json").query_exists ());
        assert (service.snapshot ().size == 0);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_apply_server_entry_preserves_raw_position () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    StoreTest.write_file (target,
        "{\"version\":2,\"entries\":{\"42_1.5\":{\"pos\":10.0,\"episode_id\":\"e-raw\",\"updated_at\":100.0}}}\n");
    var index = new Kitsune.EpisodeIndexStore (StoreTest.data_file (directory, "episode_index.json"));
    try {
        index.save (new Kitsune.EpisodeIndexSnapshot.empty ().with_entry (
            "e-raw", new Kitsune.EpisodeIndexEntry (42, 1.5)));
        var positions = new Kitsune.WatchPositions (target);
        assert (positions.apply_server_entry ("e-raw", 0.0, true, 101.0, index) == Kitsune.ServerTimecodeResult.APPLIED);
        assert (positions.snapshot ().get_entry ("42_1.5").position == -1.0);
        assert (positions.apply_server_entry ("e-raw", 123.456789, false, 102.0, index) == Kitsune.ServerTimecodeResult.APPLIED);
        assert (positions.snapshot ().get_entry ("42_1.5").position == 123.456789);
        assert (positions.apply_server_entry ("e-raw", 999.0, false, 102.0, index) == Kitsune.ServerTimecodeResult.SKIPPED);
        assert (positions.apply_server_entry ("missing", 1.0, false, 103.0, index) == Kitsune.ServerTimecodeResult.UNMAPPED);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/watch-positions-mutations/save-rules", test_save_position_rules);
    Test.add_func ("/watch-positions-mutations/batches", test_mark_completed_and_batches);
    Test.add_func ("/watch-positions-mutations/watermark", test_watermark_preserved_through_mutations);
    Test.add_func ("/watch-positions-mutations/queries", test_queries);
    Test.add_func ("/watch-positions-mutations/blocked-recovery", test_blocked_mutations_and_explicit_recovery);
    Test.add_func ("/watch-positions-mutations/clear-all", test_clear_all_deletes_file);
    Test.add_func ("/watch-positions-mutations/apply-server-entry", test_apply_server_entry_preserves_raw_position);
    return Test.run ();
}
