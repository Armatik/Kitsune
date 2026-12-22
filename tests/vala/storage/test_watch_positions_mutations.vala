// SPDX-License-Identifier: GPL-3.0-or-later

private class CountingOperations : Object, Kitsune.AtomicFileOperations {
    public int writes = 0;
    public bool fail = false;
    private Kitsune.PosixAtomicFileOperations inner = new Kitsune.PosixAtomicFileOperations ();

    public int create_temp (string directory, string basename, out string temp_path) throws GLib.Error {
        if (fail) {
            temp_path = "";
            throw new GLib.IOError.FAILED ("injected watch positions write failure");
        }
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
        assert (positions.apply_server_entry ("e-raw", 999.0, false, 0.0, index) == Kitsune.ServerTimecodeResult.SKIPPED);
        assert (positions.snapshot ().get_entry ("42_1.5").position == 123.456789);
        assert (positions.apply_server_entry ("missing", 1.0, false, 103.0, index) == Kitsune.ServerTimecodeResult.UNMAPPED);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private Kitsune.EpisodeIndexStore make_index (string directory, string[] ids,
                                              int[] release_ids, double[] ordinals) {
    var index = new Kitsune.EpisodeIndexStore (StoreTest.data_file (directory, "episode_index.json"));
    var snapshot = new Kitsune.EpisodeIndexSnapshot.empty ();
    for (int i = 0; i < ids.length; i++) {
        snapshot = snapshot.with_entry (ids[i], new Kitsune.EpisodeIndexEntry (release_ids[i], ordinals[i]));
    }
    try {
        index.save (snapshot);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    return index;
}

// Batch apply: one snapshot save, watermark = max updated_at among APPLIED
// entries only; skipped/unmapped never raise it; raw partials stay unrounded
// on disk and server timestamps are preserved.
private void test_apply_server_entries_batch_watermark () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    StoreTest.write_file (target,
        "{\"version\":2,\"entries\":{\"42_1.0\":{\"pos\":50.0,\"episode_id\":\"e1\",\"updated_at\":300.0}},\"last_push_at\":100.0}\n");
    var index = make_index (directory, {"e1", "e2", "e3"}, {42, 42, 7}, {1.0, 2.0, 3.0});
    var counting = new CountingOperations ();
    var service = make_service (directory, counting);
    Kitsune.ServerTimecodeEntry[] items = {
        new Kitsune.ServerTimecodeEntry ("e2", 123.456789, false, 100.0),
        new Kitsune.ServerTimecodeEntry ("e3", 0.0, true, 250.0),
        new Kitsune.ServerTimecodeEntry ("e1", 999.0, false, 200.0),
        new Kitsune.ServerTimecodeEntry ("missing", 10.0, false, 400.0)
    };
    var summary = service.apply_server_entries (items, index);
    assert (summary.applied == 2);
    assert (summary.skipped == 1);
    assert (summary.unmapped == 1);
    assert (summary.blocked == 0);
    // Exactly one positions snapshot save for the whole batch.
    assert (counting.writes == 1);
    var snapshot = service.snapshot ();
    assert (snapshot.last_push_at == 250.0);
    assert (snapshot.get_entry ("42_2.0").position == 123.456789);
    assert (snapshot.get_entry ("42_2.0").updated_at == 100.0);
    assert (snapshot.get_entry ("7_3.0").position == -1.0);
    assert (snapshot.get_entry ("7_3.0").updated_at == 250.0);
    // Newer-local entry untouched (local wins on tie and on newer).
    assert (snapshot.get_entry ("42_1.0").position == 50.0);
    assert (snapshot.get_entry ("42_1.0").updated_at == 300.0);
    // Raw-on-disk byte preservation: no Python-incompatible rounding.
    var text = StoreTest.read_file (target);
    assert (text.contains ("123.456789"));
    assert (!text.contains ("123.5"));
    assert (StoreTest.parse_file (target).get_object ().get_double_member ("last_push_at") == 250.0);

    // Re-applying the same batch: everything skipped, no write, no advance.
    int before = counting.writes;
    var again = service.apply_server_entries (items, index);
    assert (again.applied == 0 && again.skipped == 3 && again.unmapped == 1 && again.blocked == 0);
    assert (counting.writes == before);
    assert (service.snapshot ().last_push_at == 250.0);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_apply_server_entries_undated_progress_and_completion () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    StoreTest.write_file (target,
        "{\"version\":2,\"entries\":{" +
        "\"42_1.0\":{\"pos\":100.0,\"episode_id\":\"e-forward\",\"updated_at\":1000.0}," +
        "\"42_2.0\":{\"pos\":100.0,\"episode_id\":\"e-complete\",\"updated_at\":1000.0}}," +
        "\"last_push_at\":250.0}\n");
    var index = make_index (directory, {"e-forward", "e-complete"}, {42, 42}, {1.0, 2.0});
    var counting = new CountingOperations ();
    var service = make_service (directory, counting);
    Kitsune.ServerTimecodeEntry[] items = {
        new Kitsune.ServerTimecodeEntry ("e-forward", 150.25, false, 0.0),
        new Kitsune.ServerTimecodeEntry ("e-complete", 0.0, true, 0.0)
    };

    var summary = service.apply_server_entries (items, index);

    assert (summary.applied == 2 && summary.skipped == 0 && summary.blocked == 0);
    assert (counting.writes == 1);
    var snapshot = service.snapshot ();
    assert (snapshot.get_entry ("42_1.0").position == 150.25);
    assert (snapshot.get_entry ("42_1.0").updated_at == 0.0);
    assert (snapshot.get_entry ("42_2.0").position == -1.0);
    assert (snapshot.get_entry ("42_2.0").updated_at == 0.0);
    assert (snapshot.last_push_at == 250.0);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_apply_server_entries_undated_never_rolls_back () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    StoreTest.write_file (target,
        "{\"version\":2,\"entries\":{" +
        "\"42_1.0\":{\"pos\":-1.0,\"episode_id\":\"e-completed\",\"updated_at\":1000.0}," +
        "\"42_2.0\":{\"pos\":100.0,\"episode_id\":\"e-backward\",\"updated_at\":1000.0}," +
        "\"42_3.0\":{\"pos\":100.0,\"episode_id\":\"e-equal\",\"updated_at\":1000.0}}}\n");
    var index = make_index (directory,
        {"e-completed", "e-backward", "e-equal"}, {42, 42, 42}, {1.0, 2.0, 3.0});
    var counting = new CountingOperations ();
    var service = make_service (directory, counting);
    Kitsune.ServerTimecodeEntry[] items = {
        new Kitsune.ServerTimecodeEntry ("e-completed", 500.0, false, 0.0),
        new Kitsune.ServerTimecodeEntry ("e-backward", 50.0, false, 0.0),
        new Kitsune.ServerTimecodeEntry ("e-equal", 100.0, false, 0.0)
    };

    var summary = service.apply_server_entries (items, index);

    assert (summary.applied == 0 && summary.skipped == 3 && summary.blocked == 0);
    assert (counting.writes == 0);
    var snapshot = service.snapshot ();
    assert (snapshot.get_entry ("42_1.0").position == -1.0);
    assert (snapshot.get_entry ("42_1.0").updated_at == 1000.0);
    assert (snapshot.get_entry ("42_2.0").position == 100.0);
    assert (snapshot.get_entry ("42_2.0").updated_at == 1000.0);
    assert (snapshot.get_entry ("42_3.0").position == 100.0);
    assert (snapshot.get_entry ("42_3.0").updated_at == 1000.0);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// Isolated index fallback: an empty positions store resolves through the
// episode index; an episode known only from an existing positions entry
// resolves without the index; unknown episodes count as unmapped.
private void test_apply_server_entries_index_fallback () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    StoreTest.write_file (target,
        "{\"version\":2,\"entries\":{\"7_2.0\":{\"pos\":10.0,\"episode_id\":\"e-known\",\"updated_at\":50.0}}}\n");
    var index = make_index (directory, {"e1"}, {42}, {1.5});
    var counting = new CountingOperations ();
    var service = make_service (directory, counting);
    Kitsune.ServerTimecodeEntry[] items = {
        new Kitsune.ServerTimecodeEntry ("e1", 60.25, false, 100.0),
        new Kitsune.ServerTimecodeEntry ("e-known", 70.25, false, 100.0),
        new Kitsune.ServerTimecodeEntry ("ghost", 10.0, false, 100.0)
    };
    var summary = service.apply_server_entries (items, index);
    assert (summary.applied == 2 && summary.skipped == 0 && summary.unmapped == 1 && summary.blocked == 0);
    assert (counting.writes == 1);
    var snapshot = service.snapshot ();
    assert (snapshot.get_entry ("42_1.5").position == 60.25);
    assert (snapshot.get_entry ("42_1.5").episode_id == "e1");
    assert (snapshot.get_entry ("7_2.0").position == 70.25);
    assert (snapshot.last_push_at == 100.0);

    // Empty index + empty positions: everything unmapped, nothing written.
    var empty_dir = StoreTest.make_directory ();
    var empty_index = new Kitsune.EpisodeIndexStore (StoreTest.data_file (empty_dir, "episode_index.json"));
    var empty_service = make_service (empty_dir, counting);
    int before = counting.writes;
    var none = empty_service.apply_server_entries (
        {new Kitsune.ServerTimecodeEntry ("e1", 60.0, false, 100.0)}, empty_index);
    assert (none.applied == 0 && none.unmapped == 1 && none.blocked == 0);
    assert (counting.writes == before);
    assert (empty_service.snapshot ().last_push_at == 0.0);
    StoreTest.remove_tree (GLib.File.new_for_path (empty_dir));
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// BLOCKED failed save: the batch reports blocked, disk bytes, in-memory
// state and the watermark all stay unchanged. Unknown versions are
// read-only: no overwrite, no quarantine deletion.
private void test_apply_server_entries_blocked_failed_save () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    var original =
        "{\"version\":2,\"entries\":{\"42_1.0\":{\"pos\":50.0,\"episode_id\":\"e1\",\"updated_at\":100.0}},\"last_push_at\":100.0}\n";
    StoreTest.write_file (target, original);
    var index = make_index (directory, {"e1", "e2"}, {42, 42}, {1.0, 2.0});
    var counting = new CountingOperations ();
    var service = make_service (directory, counting);
    counting.fail = true;
    var summary = service.apply_server_entries (
        {new Kitsune.ServerTimecodeEntry ("e2", 60.0, false, 250.0)}, index);
    assert (summary.applied == 0 && summary.blocked == 1);
    assert (StoreTest.read_file (target) == original);
    assert (service.snapshot ().last_push_at == 100.0);
    assert (service.snapshot ().get_entry ("42_2.0") == null);
    counting.fail = false;

    // Unknown version: blocked, bytes preserved, zero writes.
    var unknown = "{\"version\":99,\"entries\":{}}\n";
    StoreTest.write_file (target, unknown);
    int before = counting.writes;
    var blocked = service.apply_server_entries (
        {new Kitsune.ServerTimecodeEntry ("e2", 60.0, false, 250.0)}, index);
    assert (blocked.applied == 0 && blocked.blocked == 1);
    assert (counting.writes == before);
    assert (StoreTest.read_file (target) == unknown);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// Explicit push-watermark API: monotonic advance in one snapshot write that
// preserves entries; lower/equal values are no-ops; injected write failures
// and unknown versions leave the old watermark and bytes untouched.
private void test_advance_push_watermark () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    StoreTest.write_file (target,
        "{\"version\":2,\"entries\":{\"42_1.0\":{\"pos\":50.0,\"episode_id\":\"e1\",\"updated_at\":100.0}},\"last_push_at\":100.0}\n");
    var counting = new CountingOperations ();
    var service = make_service (directory, counting);
    try {
        assert (service.advance_push_watermark (250.0));
        assert (counting.writes == 1);
        assert (service.snapshot ().last_push_at == 250.0);
        assert (service.snapshot ().get_entry ("42_1.0").position == 50.0);
        assert (StoreTest.parse_file (target).get_object ().get_double_member ("last_push_at") == 250.0);

        assert (!service.advance_push_watermark (200.0));
        assert (!service.advance_push_watermark (250.0));
        assert (counting.writes == 1);

        counting.fail = true;
        try {
            service.advance_push_watermark (300.0);
            assert_not_reached ();
        } catch (GLib.Error error) {
            assert (error is GLib.IOError.FAILED);
        }
        assert (service.snapshot ().last_push_at == 250.0);
        assert (StoreTest.parse_file (target).get_object ().get_double_member ("last_push_at") == 250.0);
        counting.fail = false;

        var unknown = "{\"version\":99,\"entries\":{}}\n";
        StoreTest.write_file (target, unknown);
        try {
            service.advance_push_watermark (400.0);
            assert_not_reached ();
        } catch (GLib.Error error) {
            assert (error is GLib.IOError.PERMISSION_DENIED);
        }
        assert (StoreTest.read_file (target) == unknown);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_iter_pushable () {
    var directory = StoreTest.make_directory ();
    var positions = new Kitsune.WatchPositions (
        StoreTest.data_file (directory, "watch_positions.json"));
    try {
        positions.save_position (42, 1.0, 240.25, "e-dirty");
        positions.save_position (42, 2.0, 100.0, null);
        positions.mark_completed (42, 3.0, "e-watched");
        var index = new Kitsune.EpisodeIndexStore (
            StoreTest.data_file (directory, "episode_index.json"));
        index.save (new Kitsune.EpisodeIndexSnapshot.empty ().with_entry (
            "e-pulled", new Kitsune.EpisodeIndexEntry (42, 4.0)));
        positions.apply_server_entry ("e-pulled", 50.0, false, 1.0, index);
        positions.advance_push_watermark (2.0);
        var pushable = positions.iter_pushable ();
        assert (pushable.length == 2);
        assert (pushable[0].release_id == 42);
        assert (pushable[0].ordinal == 1.0);
        assert (pushable[0].entry.episode_id == "e-dirty");
        assert (pushable[1].entry.episode_id == "e-watched");
        assert (pushable[1].entry.position == -1.0);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_iter_pushable_last_underscore_and_malformed () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "watch_positions.json");
    StoreTest.write_file (target,
        "{\"version\":2,\"entries\":{" +
        "\"42_1.5_extra\":{\"pos\":10,\"episode_id\":\"bad\",\"updated_at\":1}," +
        "\"bad_2.0\":{\"pos\":10,\"episode_id\":\"bad\",\"updated_at\":1}," +
        "\"7_2.5\":{\"pos\":10,\"episode_id\":\"good\",\"updated_at\":1}}}");
    var positions = new Kitsune.WatchPositions (target);
    GLib.Test.expect_message (null, GLib.LogLevelFlags.LEVEL_WARNING,
        "*Skipping malformed watch_positions key*");
    GLib.Test.expect_message (null, GLib.LogLevelFlags.LEVEL_WARNING,
        "*Skipping malformed watch_positions key*");
    var pushable = positions.iter_pushable ();
    assert (pushable.length == 1);
    assert (pushable[0].release_id == 7);
    assert (pushable[0].ordinal == 2.5);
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
    Test.add_func ("/watch-positions-mutations/apply-server-entries-batch", test_apply_server_entries_batch_watermark);
    Test.add_func ("/watch-positions-mutations/apply-server-entries-undated-progress", test_apply_server_entries_undated_progress_and_completion);
    Test.add_func ("/watch-positions-mutations/apply-server-entries-undated-no-rollback", test_apply_server_entries_undated_never_rolls_back);
    Test.add_func ("/watch-positions-mutations/apply-server-entries-index-fallback", test_apply_server_entries_index_fallback);
    Test.add_func ("/watch-positions-mutations/apply-server-entries-blocked", test_apply_server_entries_blocked_failed_save);
    Test.add_func ("/watch-positions-mutations/advance-push-watermark", test_advance_push_watermark);
    Test.add_func ("/watch-positions/iter-pushable", test_iter_pushable);
    Test.add_func ("/watch-positions/iter-pushable-malformed", test_iter_pushable_last_underscore_and_malformed);
    return Test.run ();
}
