// SPDX-License-Identifier: GPL-3.0-or-later

private class FixedQueueClock : Kitsune.PositionClock {
    public double time { get; set; }

    public FixedQueueClock (double time) {
        this.time = time;
    }

    public override double now () {
        return time;
    }
}

private class CountingQueueWriter : Object, Kitsune.AtomicFileOperations {
    private Kitsune.PosixAtomicFileOperations real = new Kitsune.PosixAtomicFileOperations ();
    public int writes = 0;
    public bool fail = false;

    public int create_temp (string directory, string basename, out string temp_path) throws GLib.Error {
        writes++;
        if (fail) {
            temp_path = "";
            throw new GLib.IOError.FAILED ("injected queue write failure");
        }
        return real.create_temp (directory, basename, out temp_path);
    }

    public ssize_t write (int fd, uint8[] data) throws GLib.Error { return real.write (fd, data); }
    public void fsync_file (int fd) throws GLib.Error { real.fsync_file (fd); }
    public void close (int fd) throws GLib.Error { real.close (fd); }
    public void rename (string source, string destination) throws GLib.Error { real.rename (source, destination); }
    public void fsync_directory (string directory) throws GLib.Error { real.fsync_directory (directory); }
    public void unlink (string path) { real.unlink (path); }
}

private string queue_tmpdir () {
    try {
        return GLib.DirUtils.make_tmp ("kitsune-queue-XXXXXX");
    } catch (GLib.FileError error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private void queue_remove_tree (GLib.File file) {
    try {
        if (!file.query_exists ()) {
            return;
        }
        var enumerator = file.enumerate_children (
            GLib.FileAttribute.STANDARD_NAME + "," + GLib.FileAttribute.STANDARD_TYPE,
            GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        GLib.FileInfo info;
        while ((info = enumerator.next_file ()) != null) {
            var child = file.get_child (info.get_name ());
            if (info.get_file_type () == GLib.FileType.DIRECTORY) {
                queue_remove_tree (child);
            } else {
                child.delete ();
            }
        }
        file.delete ();
    } catch (GLib.Error error) {
        GLib.warning ("Test cleanup failed: %s", error.message);
    }
}

private GLib.File queue_target (string directory) {
    return GLib.File.new_for_path (directory).get_child ("pending_ops.json");
}

private Json.Node queue_payload (string key, string value) {
    var object = new Json.Object ();
    object.set_string_member (key, value);
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (object);
    return node;
}

private Json.Node queue_empty_payload () {
    return queue_payload ("unused", "value");
}

private Json.Node queue_timecode (string episode_id, double time) {
    var object = new Json.Object ();
    object.set_string_member ("episode_id", episode_id);
    object.set_double_member ("time", time);
    object.set_boolean_member ("is_watched", false);
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (object);
    return node;
}

private string queue_read (GLib.File file) {
    try {
        uint8[] data;
        string etag;
        file.load_contents (null, out data, out etag);
        return ((string) data).substring (0, data.length);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private void queue_write (GLib.File file, string data) {
    try {
        file.replace_contents (data.data, null, false, GLib.FileCreateFlags.NONE, null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
}

private Json.Node queue_json (GLib.File file) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (queue_read (file));
        return parser.get_root ().copy ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private Kitsune.PendingQueue queue_new (GLib.File target, FixedQueueClock clock,
                                        CountingQueueWriter? operations = null) {
    return new Kitsune.PendingQueue (
        target, clock, new Kitsune.AtomicFileWriter (operations ?? new CountingQueueWriter ()));
}

private void test_queue_coalescing_rules () {
    var directory = queue_tmpdir ();
    var queue = queue_new (queue_target (directory), new FixedQueueClock (1000.0));
    try {
        queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
        queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
        assert (queue.size == 1);
        assert (queue.enqueue ("remove_favorite", 42, 7, queue_empty_payload ()) == null);
        assert (queue.size == 0);

        queue.enqueue ("add_collection", 42, 7, queue_payload ("collection_type", "watching"));
        queue.enqueue ("remove_collection", 42, 7, queue_payload ("collection_type", "planned"));
        assert (queue.size == 2);
        queue.enqueue ("remove_collection", 42, 7, queue_payload ("collection_type", "watching"));
        assert (queue.size == 1);

        queue.enqueue ("save_timecode", 42, 7, queue_timecode ("ep", 12.5));
        queue.mark_failure (queue.peek_ready (1000.0)[1].id, "retry");
        queue.enqueue ("save_timecode", 42, 7, queue_timecode ("ep", 13.75));
        assert (queue.size == 2);
        var timecodes = queue.peek_ready (1000.0);
        assert (timecodes.length == 2);
        var updated = timecodes[1];
        assert (updated.payload.get_object ().get_double_member ("time") == 13.75);
        assert (updated.attempt_count == 0);
        assert (updated.next_retry_at == 0.0);
        assert (updated.last_error == null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_in_flight_coalescing_and_fifo () {
    var directory = queue_tmpdir ();
    var queue = queue_new (queue_target (directory), new FixedQueueClock (1000.0));
    try {
        var first = queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
        queue.mark_in_flight (first);
        assert (queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ()) == null);
        assert (queue.size == 1);
        assert (queue.peek_ready (1000.0).length == 0);
        var opposite = queue.enqueue ("remove_favorite", 42, 7, queue_empty_payload ());
        assert (opposite != null);
        assert (queue.size == 2);
        var ready = queue.peek_ready (1000.0);
        assert (ready.length == 1 && ready[0].id == opposite);

        var delayed = queue.enqueue ("add_favorite", 43, 7, queue_empty_payload ());
        queue.mark_in_flight (opposite);
        queue.mark_failure (opposite, "wait");
        ready = queue.peek_ready (1009.0);
        assert (ready.length == 1 && ready[0].id == delayed);
        ready = queue.peek_ready (1010.0);
        assert (ready.length == 2 && ready[0].id == opposite && ready[1].id == delayed);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_retry_schedule_and_permanent_quarantine () {
    var directory = queue_tmpdir ();
    var clock = new FixedQueueClock (1000.0);
    var queue = queue_new (queue_target (directory), clock);
    try {
        var id = queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
        double[] expected = {10.0, 30.0, 60.0, 120.0, 300.0, 600.0, 600.0};
        for (int index = 0; index < expected.length; index++) {
            queue.mark_failure (id, string.nfill (250, 'x'));
            var op = queue.peek_ready (double.MAX)[0];
            assert (op.attempt_count == index + 1);
            assert (op.next_retry_at == clock.now () + expected[index]);
            assert (op.last_error.length == 200);
            assert (queue.has_errors && queue.last_error.length == 200);
            if (index + 1 < expected.length) {
                clock.time = op.next_retry_at;
            }
        }
        queue.reset_all_retries ();
        var reset = queue.peek_ready (clock.now ())[0];
        assert (reset.attempt_count == 7 && reset.last_error.length == 200);

        queue.quarantine (id, "permanent");
        var blocked = Kitsune.PendingQueueStore.load (queue_target (directory)).snapshot.get_operations ()[0];
        assert (blocked.next_retry_at == double.MAX);
        assert (queue.peek_ready (double.MAX).length == 0);
        queue.reset_all_retries ();
        assert (queue.peek_ready (clock.now ()).length == 1);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_unknown_kind_and_clear_during_flight () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    queue_write (target, "{\"version\":1,\"ops\":[{\"id\":\"future\",\"op\":\"future_operation\",\"release_id\":9,\"user_id\":7,\"payload\":{},\"created_at\":1.0,\"attempt_count\":0,\"next_retry_at\":0.0,\"last_error\":null}]}");
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    try {
        assert (queue.size == 1);
        assert (!queue.has_dispatchable ({"add_favorite", "save_timecode"}));
        assert (queue.has_dispatchable ({"future_operation"}));
        assert (queue.release_ids ().length == 1 && queue.release_ids ()[0] == 9);
        queue.mark_in_flight ("future");
        assert (queue.clear_for_user (7) == 1);
        queue.mark_success ("future");
        queue.mark_failure ("future", "late");
        assert (queue.size == 0);
        assert (Kitsune.PendingQueueStore.load (target).snapshot.size == 0);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_bulk_writes_and_save_rollback () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    var counting = new CountingQueueWriter ();
    var queue = queue_new (target, new FixedQueueClock (1000.0), counting);
    try {
        Kitsune.PendingOperationInput[] inputs = {
            new Kitsune.PendingOperationInput ("add_favorite", 1, queue_empty_payload ()),
            new Kitsune.PendingOperationInput ("save_timecode", 2, queue_timecode ("a", 1.0)),
            new Kitsune.PendingOperationInput ("save_timecode", 2, queue_timecode ("a", 2.0))
        };
        var ids = queue.enqueue_many (inputs, 7);
        assert (ids.length == 3 && ids[0] != null && ids[1] != null && ids[2] == null);
        assert (queue.size == 2 && counting.writes == 1);
        queue.mark_in_flight (ids[0]);
        queue.mark_in_flight (ids[1]);
        queue.mark_success_many ({ids[0], ids[1]});
        assert (queue.size == 0 && counting.writes == 2);
        assert (queue.peek_ready (1000.0).length == 0);

        var first = queue.enqueue ("add_favorite", 3, 7, queue_empty_payload ());
        var second = queue.enqueue ("add_favorite", 4, 7, queue_empty_payload ());
        queue.mark_in_flight (first);
        queue.mark_in_flight (second);
        int before = counting.writes;
        counting.fail = true;
        bool failed = false;
        try {
            queue.mark_success_many ({first, second});
        } catch (GLib.Error error) {
            failed = true;
        }
        assert (failed && counting.writes == before + 1);
        assert (queue.size == 2);
        assert (queue.peek_ready (1000.0).length == 0);
        counting.fail = false;
        queue.mark_failure_many ({first, second}, "offline");
        assert (counting.writes == before + 2);
        assert (queue.peek_ready (1000.0).length == 0);
        assert (queue.peek_ready (1010.0).length == 2);

        before = counting.writes;
        counting.fail = true;
        failed = false;
        try {
            queue.mark_failure_many ({first, second}, "bad", true);
        } catch (GLib.Error error) {
            failed = true;
        }
        assert (failed && counting.writes == before + 1);
        var persisted = Kitsune.PendingQueueStore.load (target).snapshot.get_operations ();
        assert (persisted.length == 2);
        assert (persisted[0].attempt_count == 1 && persisted[0].last_error == "offline");
        assert (persisted[1].attempt_count == 1 && persisted[1].last_error == "offline");
        counting.fail = false;
        queue.reset_all_retries ();
        assert (queue.peek_ready (1000.0).length == 2);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_enqueue_save_error_rolls_back () {
    var directory = queue_tmpdir ();
    var counting = new CountingQueueWriter ();
    var queue = queue_new (queue_target (directory), new FixedQueueClock (1000.0), counting);
    counting.fail = true;
    try {
        queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
        GLib.Test.fail_printf ("expected save error");
    } catch (GLib.Error error) {
        assert (error.message == "injected queue write failure");
    }
    assert (queue.size == 0);
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_restart_clears_in_flight () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    try {
        var id = queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
        queue.mark_in_flight (id);
        assert (queue.peek_ready (1000.0).length == 0);
        var restored = queue_new (target, new FixedQueueClock (1000.0));
        assert (restored.peek_ready (1000.0).length == 1);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_unknown_version_is_read_only () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    string original = "{\"version\":999,\"ops\":[],\"future\":true}\n";
    queue_write (target, original);
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    assert (queue.sync_blocked);
    try {
        queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
        GLib.Test.fail_printf ("expected read-only error");
    } catch (GLib.Error error) {
    }
    assert (queue_read (target) == original);
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_corruption_requires_explicit_recovery () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    queue_write (target, "not json\n");
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    assert (queue.sync_blocked && !target.query_exists ());
    try {
        queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
        GLib.Test.fail_printf ("expected blocked error");
    } catch (GLib.Error error) {
    }
    var store = new Kitsune.PendingQueueStore (target);
    try {
        store.recover_empty ();
        assert (Kitsune.PendingQueueStore.load (target).status == Kitsune.StorageStatus.READY);
        var recovered = queue_new (target, new FixedQueueClock (1000.0));
        assert (!recovered.sync_blocked);
        recovered.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
        assert (recovered.size == 1);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_unknown_fields_survive_queue_save () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    queue_write (target, "{\"version\":1,\"ops\":[{\"id\":\"future\",\"op\":\"future_operation\",\"release_id\":9,\"user_id\":7,\"payload\":{},\"created_at\":1.0,\"attempt_count\":0,\"next_retry_at\":0.0,\"last_error\":null,\"future_field\":{\"nested\":true}}]}");
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    try {
        queue.reset_all_retries ();
        var operation = queue_json (target).get_object ().get_array_member ("ops").get_object_element (0);
        assert (operation.get_object_member ("future_field").get_boolean_member ("nested"));
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_blocked_mutations_preserve_state () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    string original = "{\"version\":999,\"ops\":[],\"future\":true}\n";
    queue_write (target, original);
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    assert (queue.sync_blocked);

    bool failed = false;
    try {
        queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
    } catch (GLib.Error error) {
        failed = true;
    }
    assert (failed);
    assert (queue.size == 0);
    assert (queue.peek_ready (double.MAX).length == 0);
    assert (queue.release_ids ().length == 0);
    assert (!queue.has_dispatchable ({"add_favorite", "save_timecode"}));
    assert (!queue.has_errors);

    failed = false;
    try {
        Kitsune.PendingOperationInput[] inputs = {
            new Kitsune.PendingOperationInput ("add_favorite", 43, queue_empty_payload ()),
            new Kitsune.PendingOperationInput ("save_timecode", 44, queue_timecode ("ep", 1.0))
        };
        queue.enqueue_many (inputs, 7);
    } catch (GLib.Error error) {
        failed = true;
    }
    assert (failed);
    assert (queue.size == 0);
    assert (queue.peek_ready (double.MAX).length == 0);
    assert (queue.release_ids ().length == 0);
    assert (!queue.has_dispatchable ({"add_favorite", "save_timecode"}));

    failed = false;
    try {
        queue.clear_for_user (7);
    } catch (GLib.Error error) {
        failed = true;
    }
    assert (failed);
    assert (queue.size == 0);
    assert (queue.release_ids ().length == 0);

    failed = false;
    try {
        queue.clear ();
    } catch (GLib.Error error) {
        failed = true;
    }
    assert (failed);
    assert (queue.size == 0);
    assert (queue.peek_ready (double.MAX).length == 0);
    assert (!queue.has_dispatchable ({"add_favorite", "save_timecode"}));

    assert (queue_read (target) == original);
    queue_remove_tree (GLib.File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/pending-queue/coalescing", test_queue_coalescing_rules);
    Test.add_func ("/pending-queue/in-flight-fifo", test_queue_in_flight_coalescing_and_fifo);
    Test.add_func ("/pending-queue/retry-quarantine", test_queue_retry_schedule_and_permanent_quarantine);
    Test.add_func ("/pending-queue/unknown-clear", test_queue_unknown_kind_and_clear_during_flight);
    Test.add_func ("/pending-queue/bulk-rollback", test_queue_bulk_writes_and_save_rollback);
    Test.add_func ("/pending-queue/enqueue-rollback", test_queue_enqueue_save_error_rolls_back);
    Test.add_func ("/pending-queue/restart", test_queue_restart_clears_in_flight);
    Test.add_func ("/pending-queue/unknown-version", test_queue_unknown_version_is_read_only);
    Test.add_func ("/pending-queue/recovery", test_queue_corruption_requires_explicit_recovery);
    Test.add_func ("/pending-queue/extra-fields", test_queue_unknown_fields_survive_queue_save);
    Test.add_func ("/pending-queue/blocked-mutations", test_queue_blocked_mutations_preserve_state);
    return Test.run ();
}
