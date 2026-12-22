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

private void test_queue_matching_in_flight_cancels_pending_inverse () {
    var directory = queue_tmpdir ();
    var queue = queue_new (queue_target (directory), new FixedQueueClock (1000.0));
    try {
        var first = queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
        queue.mark_in_flight (first);
        queue.enqueue_many ({
            new Kitsune.PendingOperationInput ("remove_favorite", 42, queue_empty_payload ()),
            new Kitsune.PendingOperationInput ("remove_favorite", 42, queue_empty_payload ()),
            new Kitsune.PendingOperationInput ("add_favorite", 42, queue_empty_payload ())
        }, 7);
        assert (queue.size == 1 && queue.peek_ready (1000.0).length == 0);
        queue.mark_success (first);
        assert (queue.size == 0);
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_batch_preserves_other_users_and_legacy_collections () {
    var directory = queue_tmpdir ();
    var queue = queue_new (queue_target (directory), new FixedQueueClock (1000.0));
    try {
        var foreign = queue.enqueue ("add_collection", 42, 8, queue_payload ("collection_type", "WATCHING"));
        var unknown = queue.enqueue ("future_operation", 42, 7, queue_empty_payload ());
        Kitsune.PendingOperationInput[] removals = {};
        foreach (var status in Kitsune.CollectionRegistry.all ()) {
            removals += new Kitsune.PendingOperationInput ("remove_collection", 42,
                queue_payload ("collection_type", status.api_type));
        }
        queue.enqueue_many (removals, 7);
        var ready = queue.peek_ready (1000.0);
        assert (ready.length == 7 && ready[0].id == foreign && ready[1].id == unknown);
        for (int i = 0; i < removals.length; i++) {
            assert (ready[2 + i].operation == "remove_collection");
            assert (ready[2 + i].payload.equal (removals[i].payload));
        }
        var original = queue_payload ("collection_type", "WATCHED");
        queue.enqueue ("add_collection", 42, 7, original);
        assert (!original.get_object ().has_member ("from_collection"));
        ready = queue.peek_ready (1000.0);
        assert (ready.length == 3 && ready[0].id == foreign && ready[1].id == unknown);
        assert (ready[2].payload.get_object ().get_string_member ("from_collection") == "WATCHING");
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_batch_rollback_after_replacement () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    var writer = new CountingQueueWriter ();
    var queue = queue_new (target, new FixedQueueClock (1000.0), writer);
    try {
        var original = queue.enqueue ("save_timecode", 42, 7, queue_timecode ("A", 60));
        var active = queue.enqueue ("save_timecode", 42, 7, queue_timecode ("B", 70));
        queue.mark_in_flight (active);
        var contents = queue_read (target);
        writer.fail = true;
        try {
            queue.enqueue_many ({
                new Kitsune.PendingOperationInput ("save_timecode", 42, queue_timecode ("A", 80)),
                new Kitsune.PendingOperationInput ("save_timecode", 42, queue_timecode ("B", 90))
            }, 7);
            assert_not_reached ();
        } catch (IOError e) {
            assert (e is IOError.FAILED);
        }
        var ready = queue.peek_ready (1000.0);
        assert (queue.size == 2 && ready.length == 1 && ready[0].id == original);
        assert (ready[0].payload.get_object ().get_double_member ("time") == 60);
        assert (queue_read (target) == contents);
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_rechecks_disk_before_overwrite () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    try {
        queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
        string previous = queue_read (target);
        // Keep the length unchanged. A cached verdict based on size would
        // overwrite an unsupported version or an unreadable operation list.
        string future = previous.replace ("\"version\"", "\"variant\"");
        assert (previous != future && previous.length == future.length);
        queue_write (target, future);
        try {
            queue.enqueue ("add_favorite", 43, 7, queue_empty_payload ());
            assert_not_reached ();
        } catch (IOError error) {
            assert (error is IOError.PERMISSION_DENIED);
        }
        assert (queue.size == 1 && queue_read (target) == future);
        queue_write (target, previous);
        queue = queue_new (target, new FixedQueueClock (1000.0));
        queue.enqueue ("add_favorite", 44, 7, queue_empty_payload ());
        queue_write (target, "not json");
        try {
            queue.clear ();
            assert_not_reached ();
        } catch (IOError error) {
            assert (error is IOError.PERMISSION_DENIED);
        }
        assert (queue.size == 2 && queue.sync_blocked && !target.query_exists ());
        queue.recover_empty ();
        assert (queue.size == 0 && !queue.sync_blocked);
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_invalid_batch_is_atomic () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    try {
        var id = queue.enqueue ("add_favorite", 42, 7, queue_empty_payload ());
        string before = queue_read (target);
        foreach (var invalid in new Json.Node[] {
            queue_payload ("episode_id", "missing-fields"), queue_timecode ("ep", -1.0),
            queue_timecode (" ", 15), queue_timecode ("ep", double.NAN)
        }) {
            try {
                queue.enqueue_many ({
                    new Kitsune.PendingOperationInput ("remove_favorite", 42, queue_empty_payload ()),
                    new Kitsune.PendingOperationInput ("save_timecode", 42, invalid)
                }, 7);
                assert_not_reached ();
            } catch (IOError.INVALID_ARGUMENT error) {}
            assert (queue.size == 1 && queue.peek_ready (1000.0)[0].id == id);
            assert (queue_read (target) == before);
        }
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_many_changes () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    var writer = new CountingQueueWriter ();
    var queue = queue_new (target, new FixedQueueClock (1000.0), writer);
    try {
        const int count = 10000;
        Kitsune.PendingOperationInput[] add = {};
        Kitsune.PendingOperationInput[] replace = {};
        for (int i = 0; i < count; i++) {
            int id = i / 10 + 1;
            var episode = "ep-%d".printf (i);
            add += new Kitsune.PendingOperationInput ("save_timecode", id, queue_timecode (episode, 30));
            replace += new Kitsune.PendingOperationInput ("save_timecode", id, queue_timecode (episode, 60));
        }
        int64 start = get_monotonic_time ();
        var ids = queue.enqueue_many (add, 7);
        int64 first = get_monotonic_time ();
        assert (queue.size == count && writer.writes == 1);
        var replacements = queue.enqueue_many (replace, 7);
        int64 second = get_monotonic_time ();
        assert (queue.size == count && writer.writes == 2);
        var persisted = Kitsune.PendingQueueStore.load (target).snapshot.get_operations ();
        int64 third = get_monotonic_time ();
        assert (persisted.length == count);
        for (int i = 0; i < count; i++) {
            assert (ids[i] == persisted[i].id && replacements[i] == null);
            var value = persisted[i].payload.get_object ();
            assert (value.get_string_member ("episode_id") == "ep-%d".printf (i));
            assert (value.get_double_member ("time") == 60);
        }
        Test.message ("%d timecodes, enqueue %.1f ms, replace %.1f ms, reload %.1f ms", count,
            (first - start) / 1000.0, (second - first) / 1000.0, (third - second) / 1000.0);

        queue.clear ();
        add = {};
        replace = {};
        for (int i = 0; i < count / 2; i++) {
            add += new Kitsune.PendingOperationInput ("add_favorite", i + 1, queue_empty_payload ());
            add += new Kitsune.PendingOperationInput ("add_collection", i + 1,
                queue_payload ("collection_type", "PLANNED"));
            replace += new Kitsune.PendingOperationInput ("remove_favorite", i + 1, queue_empty_payload ());
            replace += new Kitsune.PendingOperationInput ("add_collection", i + 1,
                queue_payload ("collection_type", "WATCHING"));
        }
        start = get_monotonic_time ();
        queue.enqueue_many (add, 7);
        first = get_monotonic_time ();
        assert (queue.size == count && writer.writes == 4);
        queue.enqueue_many (replace, 7);
        second = get_monotonic_time ();
        assert (queue.size == count / 2 && writer.writes == 5);
        var ready = queue.peek_ready (1000.0);
        for (int i = 0; i < count / 2; i++) {
            assert (ready[i].release_id == i + 1 && ready[i].operation == "add_collection");
            var value = ready[i].payload.get_object ();
            assert (value.get_string_member ("collection_type") == "WATCHING");
            assert (!value.has_member ("from_collection"));
        }
        Test.message ("%d memberships, enqueue %.1f ms, replace %.1f ms", count,
            (first - start) / 1000.0, (second - first) / 1000.0);
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private Json.Node queue_move (string from, string to) {
    var payload = queue_payload ("collection_type", to);
    payload.get_object ().set_string_member ("from_collection", from);
    return payload;
}

private void test_queue_preserves_move_origin () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    try {
        queue.enqueue ("add_collection", 42, 7, queue_move ("PLANNED", "WATCHING"));
        queue.enqueue_many ({
            new Kitsune.PendingOperationInput ("remove_collection", 42, queue_payload ("collection_type", "WATCHING")),
            new Kitsune.PendingOperationInput ("add_collection", 42, queue_payload ("collection_type", "WATCHED"))
        }, 7);
        queue.enqueue ("remove_collection", 42, 7, queue_payload ("collection_type", "WATCHED"));
        var persisted = Kitsune.PendingQueueStore.load (target).snapshot.get_operations ();
        assert (persisted.length == 1 && persisted[0].operation == "remove_collection");
        var data = persisted[0].payload.get_object ();
        assert (data.get_string_member ("from_collection") == "PLANNED");
        assert (!data.has_member ("attempted_collections"));
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_active_move_origin () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    var writer = new CountingQueueWriter ();
    var queue = queue_new (target, new FixedQueueClock (1000.0), writer);
    try {
        var active = queue.enqueue ("add_collection", 42, 7, queue_move ("PLANNED", "WATCHING"));
        queue.mark_in_flight (active);
        var successor = queue.enqueue ("remove_collection", 42, 7, queue_payload ("collection_type", "WATCHING"));
        var persisted = Kitsune.PendingQueueStore.load (target).snapshot.get_operations ();
        assert (persisted.length == 2 && persisted[1].id == successor);
        var before = persisted[1].payload.get_object ();
        assert (before.has_member ("from_collection") && before.get_string_member ("from_collection") == "PLANNED");
        assert (before.get_array_member ("attempted_collections").get_string_element (0) == "WATCHING");

        writer.fail = true;
        try {
            queue.mark_success (active);
            assert_not_reached ();
        } catch (IOError error) {
            assert (error is IOError.FAILED);
        }
        writer.fail = false;
        assert (queue.size == 2 && queue.peek_ready (1000.0).length == 1);
        assert (queue.peek_ready (1000.0)[0].payload.equal (persisted[1].payload));

        // A confirmed move is the new source. Reverting to PLANNED on
        // another device after this point must not authorize its deletion.
        queue.mark_success (active);
        persisted = Kitsune.PendingQueueStore.load (target).snapshot.get_operations ();
        assert (persisted.length == 1 && persisted[0].id == successor);
        var after = persisted[0].payload.get_object ();
        assert (!after.has_member ("attempted_collections"));
        assert (after.get_string_member ("from_collection") == "WATCHING");
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_uncertain_move_history () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    try {
        var first = queue.enqueue ("add_collection", 42, 7, queue_move ("PLANNED", "WATCHING"));
        queue.mark_failure (first, "unspecified", true);
        var second = queue.enqueue ("add_collection", 42, 7, queue_move ("WATCHING", "POSTPONED"));
        queue.mark_in_flight (second);
        queue.enqueue ("add_collection", 42, 7, queue_move ("POSTPONED", "ABANDONED"));
        queue.mark_failure (second, "unspecified", true);
        queue.enqueue ("add_collection", 42, 7, queue_move ("ABANDONED", "WATCHED"));
        queue.enqueue ("remove_collection", 42, 7, queue_payload ("collection_type", "WATCHED"));
        var persisted = Kitsune.PendingQueueStore.load (target).snapshot.get_operations ();
        assert (persisted.length == 1 && persisted[0].operation == "remove_collection");
        var data = persisted[0].payload.get_object ();
        assert (data.get_string_member ("from_collection") == "PLANNED");
        var attempted = data.get_array_member ("attempted_collections");
        assert (attempted.get_length () == 2 && attempted.get_string_element (0) == "WATCHING");
        assert (attempted.get_string_element (1) == "POSTPONED");
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_rejected_move_history () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    try {
        foreach (bool earlier_attempt in new bool[] {false, true}) {
            var active = queue.enqueue ("add_collection", 42, 7, queue_move ("PLANNED", "WATCHING"));
            if (earlier_attempt) {
                queue.mark_failure (active, "same error", true);
            }
            queue.mark_in_flight (active);
            queue.enqueue ("add_collection", 42, 7, queue_move ("WATCHING", "WATCHED"));
            queue.mark_failure (active, "same error", false);
            queue.enqueue ("remove_collection", 42, 7, queue_payload ("collection_type", "WATCHED"));
            var persisted = Kitsune.PendingQueueStore.load (target).snapshot.get_operations ();
            assert (persisted.length == 1 && persisted[0].operation == "remove_collection");
            var data = persisted[0].payload.get_object ();
            assert (data.get_string_member ("from_collection") == "PLANNED");
            assert (data.has_member ("attempted_collections") == earlier_attempt);
            queue.clear ();
        }
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_normalize_move_history () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    try {
        var payload = Json.from_string ("""{"collection_type":"WATCHING","from_collection":"planned",
            "attempted_collections":["POSTPONED","postponed",null,42,{},"FUTURE","watching"]}""");
        var first = queue.enqueue ("add_collection", 42, 7, payload);
        queue.mark_failure (first, "transport", true);
        queue.mark_failure (first, "transport", true);
        queue.enqueue ("remove_collection", 42, 7, queue_payload ("collection_type", "WATCHING"));
        var persisted = Kitsune.PendingQueueStore.load (target).snapshot.get_operations ();
        var data = persisted[0].payload.get_object ();
        assert (data.get_string_member ("from_collection") == "PLANNED");
        var attempted = data.get_array_member ("attempted_collections");
        assert (attempted.get_length () == 2);
        assert (attempted.get_string_element (0) == "POSTPONED");
        assert (attempted.get_string_element (1) == "WATCHING");
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

private void test_queue_timecode_edit_revision () {
    var directory = queue_tmpdir ();
    var target = queue_target (directory);
    var queue = queue_new (target, new FixedQueueClock (1000.0));
    try {
        // Standalone callers using the original v1 payload keep its exact shape.
        var id = queue.enqueue ("save_timecode", 42, 7, queue_timecode ("ep", 10));
        queue.enqueue ("save_timecode", 42, 7, queue_timecode ("ep", 20));
        var payload = queue.peek_ready (1000.0)[0].payload;
        assert (payload.equal (queue_timecode ("ep", 20)));
        payload.get_object ().set_int_member ("edit_revision", 0);
        queue.enqueue ("save_timecode", 42, 7, payload);
        var latest = queue.peek_ready (1000.0)[0];
        assert (latest.id == id && latest.payload.get_object ().get_int_member ("edit_revision") == 1);

        queue.clear ();
        payload.get_object ().set_int_member ("edit_revision", int.MAX);
        id = queue.enqueue ("save_timecode", 42, 7, payload);
        queue.enqueue ("save_timecode", 42, 7, queue_timecode ("ep", 30));
        latest = queue.peek_ready (1000.0)[0];
        assert (latest.id != id && latest.payload.get_object ().get_int_member ("edit_revision") == 0);

        foreach (var value in new string[] {"null", "0.5", "0.0", "true", "-1", "2147483648", "\"0\""}) {
            var invalid = Json.from_string ("""{"episode_id":"ep","time":10,"is_watched":false,"edit_revision":%s}"""
                .printf (value));
            try {
                queue.enqueue ("save_timecode", 42, 7, invalid);
                assert_not_reached ();
            } catch (IOError.INVALID_ARGUMENT error) {}
            assert (queue.size == 1);
        }
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
    queue_remove_tree (GLib.File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/pending-queue/timecode-edit-revision", test_queue_timecode_edit_revision);
    Test.add_func ("/pending-queue/normalize-move-history", test_queue_normalize_move_history);
    Test.add_func ("/pending-queue/rejected-move-history", test_queue_rejected_move_history);
    Test.add_func ("/pending-queue/preserves-move-origin", test_queue_preserves_move_origin);
    Test.add_func ("/pending-queue/active-move-origin", test_queue_active_move_origin);
    Test.add_func ("/pending-queue/uncertain-move-history", test_queue_uncertain_move_history);
    Test.add_func ("/pending-queue/coalescing", test_queue_coalescing_rules);
    Test.add_func ("/pending-queue/in-flight-fifo", test_queue_in_flight_coalescing_and_fifo);
    Test.add_func ("/pending-queue/retry-quarantine", test_queue_retry_schedule_and_permanent_quarantine);
    Test.add_func ("/pending-queue/unknown-clear", test_queue_unknown_kind_and_clear_during_flight);
    Test.add_func ("/pending-queue/bulk-rollback", test_queue_bulk_writes_and_save_rollback);
    Test.add_func ("/pending-queue/enqueue-rollback", test_queue_enqueue_save_error_rolls_back);
    Test.add_func ("/pending-queue/restart", test_queue_restart_clears_in_flight);
    Test.add_func ("/pending-queue/invalid-batch", test_queue_invalid_batch_is_atomic);
    Test.add_func ("/pending-queue/unknown-version", test_queue_unknown_version_is_read_only);
    Test.add_func ("/pending-queue/recovery", test_queue_corruption_requires_explicit_recovery);
    Test.add_func ("/pending-queue/extra-fields", test_queue_unknown_fields_survive_queue_save);
    Test.add_func ("/pending-queue/blocked-mutations", test_queue_blocked_mutations_preserve_state);
    Test.add_func ("/pending-queue/many-changes", test_queue_many_changes);
    Test.add_func ("/pending-queue/in-flight-revert", test_queue_matching_in_flight_cancels_pending_inverse);
    Test.add_func ("/pending-queue/legacy-collections", test_queue_batch_preserves_other_users_and_legacy_collections);
    Test.add_func ("/pending-queue/replace-rollback", test_queue_batch_rollback_after_replacement);
    Test.add_func ("/pending-queue/recheck-disk", test_queue_rechecks_disk_before_overwrite);
    return Test.run ();
}
