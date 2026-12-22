// SPDX-License-Identifier: GPL-3.0-or-later

// GMemorySettingsBackend is not bound in the glib-2.0 vapi; bind the public
// GIO constructor directly for the settings-gate test. The harness must pass
// -X -DG_SETTINGS_ENABLE_BACKEND for the gsettingsbackend.h declaration.
[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

private Json.Node empty_object () {
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (new Json.Object ());
    return node;
}

private Json.Node collection_payload (string api_type) {
    var object = new Json.Object ();
    object.set_string_member ("collection_type", api_type);
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (object);
    return node;
}

private Json.Node timecode_payload (string episode_id, double position, bool is_watched) {
    var object = new Json.Object ();
    object.set_string_member ("episode_id", episode_id);
    object.set_double_member ("time", position);
    object.set_boolean_member ("is_watched", is_watched);
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (object);
    return node;
}

// Recording writer with an accept gate. When a real PendingQueue is attached
// it also enqueues durable intent (UID 7), so queue-first ordering and atomic
// bulk batches are observable through the queue itself.
private class RecordingWriter : Object, Kitsune.LibraryWriter {
    public string[] calls = {};
    public string[] timecode_values = {};
    public bool accept = true;
    public Kitsune.PendingQueue? queue = null;
    public int bulk_timecode_calls = 0;
    public int bulk_membership_calls = 0;

    private bool enqueue_one (string kind, int release_id, Json.Node payload) {
        if (!accept) {
            return false;
        }
        if (queue == null) {
            return true;
        }
        try {
            queue.enqueue (kind, release_id, 7, payload);
        } catch (GLib.Error error) {
            return false;
        }
        return true;
    }

    public bool favorite_added (int release_id) {
        calls += "fav+:%d".printf (release_id);
        return enqueue_one ("add_favorite", release_id, empty_object ());
    }
    public bool favorite_removed (int release_id) {
        calls += "fav-:%d".printf (release_id);
        return enqueue_one ("remove_favorite", release_id, empty_object ());
    }
    public bool collection_added (int release_id, string api_type) {
        calls += "col+:%d:%s".printf (release_id, api_type);
        return enqueue_one ("add_collection", release_id, collection_payload (api_type));
    }
    public bool collection_removed (int release_id, string api_type) {
        calls += "col-:%d:%s".printf (release_id, api_type);
        return enqueue_one ("remove_collection", release_id, collection_payload (api_type));
    }
    public bool collection_moved (int release_id, string from_api_type, string to_api_type) {
        calls += "move:%d:%s>%s".printf (release_id, from_api_type, to_api_type);
        return enqueue_one ("add_collection", release_id, collection_payload (to_api_type));
    }
    public bool timecode_saved (int release_id, string episode_id, double position, bool is_watched) {
        calls += "tc:%d:%s".printf (release_id, episode_id);
        timecode_values += "%s:%s".printf (position.to_string (), is_watched.to_string ());
        return enqueue_one ("save_timecode", release_id, timecode_payload (episode_id, position, is_watched));
    }
    public bool timecodes_saved (Kitsune.TimecodeMutation[] items) {
        calls += "tcs:%d".printf (items.length);
        bulk_timecode_calls++;
        foreach (var item in items) {
            timecode_values += "%s:%s".printf (item.position.to_string (), item.is_watched.to_string ());
        }
        if (!accept) {
            return false;
        }
        if (queue == null) {
            return true;
        }
        Kitsune.PendingOperationInput[] inputs = {};
        foreach (var item in items) {
            inputs += new Kitsune.PendingOperationInput ("save_timecode", item.release_id,
                timecode_payload (item.episode_id, item.position, item.is_watched));
        }
        try {
            queue.enqueue_many (inputs, 7);
        } catch (GLib.Error error) {
            return false;
        }
        return true;
    }
    public bool memberships_changed (Kitsune.MembershipMutation[] items) {
        string[] parts = {};
        foreach (var item in items) {
            parts += item.collection_type != null
                ? "%s:%s".printf (item.operation, item.collection_type)
                : item.operation;
        }
        calls += "members:" + string.joinv (",", parts);
        bulk_membership_calls++;
        if (!accept) {
            return false;
        }
        if (queue == null) {
            return true;
        }
        Kitsune.PendingOperationInput[] inputs = {};
        foreach (var item in items) {
            inputs += new Kitsune.PendingOperationInput (item.operation, item.release_id,
                item.collection_type != null ? collection_payload (item.collection_type) : empty_object ());
        }
        try {
            queue.enqueue_many (inputs, 7);
        } catch (GLib.Error error) {
            return false;
        }
        return true;
    }
}

private class CountingOperations : Object, Kitsune.AtomicFileOperations {
    public int writes = 0;
    public bool fail_queue = false;
    public bool fail_tags = false;
    private Kitsune.PosixAtomicFileOperations inner = new Kitsune.PosixAtomicFileOperations ();
    public int create_temp (string directory, string basename, out string temp_path) throws GLib.Error {
        if ((fail_queue && basename == "pending_ops.json") ||
            (fail_tags && basename == "tags.json")) {
            temp_path = "";
            throw new GLib.IOError.FAILED ("injected %s write failure".printf (basename));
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

private const string QUEUE_SENTINEL =
    "{\"version\":1,\"ops\":[{\"id\":\"op-1\",\"op\":\"future_operation\",\"release_id\":43,\"user_id\":7,\"payload\":{\"future_field\":\"preserve me\"},\"created_at\":1700000001.5,\"attempt_count\":0,\"next_retry_at\":0.0,\"last_error\":null}]}\n";

private Kitsune.Library make_library (string directory, Kitsune.LibraryWriter writer,
                                      CountingOperations counting, GLib.Settings? settings = null) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-test");
        // GIO replace_contents does not create parent directories; the tests
        // seed sentinel/corrupt files before the first store write.
        paths.data_dir.make_directory_with_parents ();
        return new Kitsune.Library (paths, writer, settings,
            new FixedClock (1700000200.75), new Kitsune.AtomicFileWriter (counting));
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private Kitsune.PendingQueue make_queue (Kitsune.Library library, CountingOperations counting) {
    return new Kitsune.PendingQueue (library.paths.data_dir.get_child ("pending_ops.json"),
        new FixedClock (1700000200.75), new Kitsune.AtomicFileWriter (counting));
}

private Kitsune.PendingOperation[] timecode_ops (Kitsune.PendingQueue queue) {
    Kitsune.PendingOperation[] result = {};
    foreach (var operation in queue.peek_ready (0.0)) {
        if (operation.operation == "save_timecode") {
            result += operation;
        }
    }
    return result;
}

private Kitsune.Release two_episodes () {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data ("{\"id\":42,\"episodes_total\":2,\"is_ongoing\":false," +
            "\"episodes\":[{\"id\":\"e1\",\"ordinal\":1.0},{\"id\":\"e2\",\"ordinal\":2.0}]}");
        return new Kitsune.Release.from_json (parser.get_root ());
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private void test_library_favorite_and_membership () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    int tags_signals = 0;
    library.tags_changed.connect ((release_id) => { tags_signals++; });
    try {
        var data_dir = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-test").data_dir;
        StoreTest.write_file (data_dir.get_child ("pending_ops.json"), QUEUE_SENTINEL);

        assert (library.toggle_favorite (42));
        assert (library.is_favorited (42));
        assert (!library.toggle_favorite (42));
        assert (!library.is_favorited (42));
        assert (writer.calls.length == 2);
        assert (writer.calls[0] == "fav+:42" && writer.calls[1] == "fav-:42");
        assert (tags_signals == 2);

        // Collection mutual exclusion: planned -> watching evicts planned
        // through one ordered bulk membership call.
        assert (library.set_membership ("planned", 42, true));
        assert (library.set_membership ("watching", 42, true));
        var tags = library.tags_snapshot ();
        assert (tags != null);
        assert (tags.release_ids_for_tag ("planned").length == 0);
        assert (tags.release_ids_for_tag ("watching").length == 1);
        assert (writer.calls[writer.calls.length - 1] ==
            "members:remove_collection:PLANNED,add_collection:WATCHING");
        assert (writer.bulk_membership_calls == 1);

        assert (library.move_collection (42, "watching", "watched"));
        assert (writer.calls[writer.calls.length - 1] == "move:42:WATCHING>WATCHED");

        // Library itself never writes pending_ops.json; only the writer does.
        assert (StoreTest.read_file (data_dir.get_child ("pending_ops.json")) == QUEUE_SENTINEL);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_library_positions_and_auto () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    int position_signals = 0;
    int suggestions = 0;
    library.positions_changed.connect ((release_id) => { position_signals++; });
    library.collection_suggested.connect ((action) => { suggestions++; });
    try {
        // First watch auto-adds to watching through the seam.
        assert (library.save_position (42, 1.0, 120.0, "e1", two_episodes ()));
        var tags = library.tags_snapshot ();
        assert (tags != null);
        assert (tags.release_ids_for_tag ("watching").length == 1);
        assert (writer.calls[0] == "tc:42:e1");
        assert (writer.calls[1] == "col+:42:WATCHING");
        assert (position_signals == 1);

        // mark-all: one bulk timecode call, one positions write, auto move.
        int before = counting.writes;
        assert (library.mark_all_watched (two_episodes ()));
        assert (counting.writes == before + 2); // one positions batch + one tags move
        assert (writer.bulk_timecode_calls == 1);
        tags = library.tags_snapshot ();
        assert (tags.release_ids_for_tag ("watched").length == 1);
        assert (tags.release_ids_for_tag ("watching").length == 0);
        assert (library.positions.get_completed_count () == 2);

        // unmark-all: one bulk call with exactly (0,false) per episode.
        assert (library.unmark_all (two_episodes ()));
        assert (writer.bulk_timecode_calls == 2);
        assert (library.positions.get_completed_count () == 0);
        assert (writer.timecode_values.length == 5);
        assert (writer.timecode_values[1] == "-1:true");
        assert (writer.timecode_values[2] == "-1:true");
        assert (writer.timecode_values[3] == "0:false");
        assert (writer.timecode_values[4] == "0:false");

        // Suggest path: planned + partial progress emits, does not apply.
        assert (library.set_membership ("planned", 7, true));
        assert (library.save_position (7, 1.0, 100.0, "p1"));
        assert (suggestions == 1);
        tags = library.tags_snapshot ();
        assert (tags.release_ids_for_tag ("planned").length == 1);
        assert (tags.release_ids_for_tag ("watching").length == 0);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_library_settings_gates () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
        new_memory_settings_backend ());
    settings.set_boolean ("auto-collections-watch-events", false);
    var library = make_library (directory, writer, counting, settings);
    assert (library.save_position (42, 1.0, 120.0, "e1", two_episodes ()));
    var tags = library.tags_snapshot ();
    assert (tags != null);
    assert (tags.release_ids_for_tag ("watching").length == 0);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_library_idle_scan () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    try {
        double now = 1700000200.75;
        assert (library.set_membership ("watching", 200, true));
        // Seed stale activity directly through the positions service.
        library.positions.save_position (200, 1.0, 100.0, "e200");
        var snapshot = library.positions.snapshot ();
        assert (snapshot != null);
        var entry = new Kitsune.WatchPositionEntry (100.0, "e200", now - 35 * 86400.0);
        var stale = new Kitsune.WatchPositionsSnapshot (
            new string[] {"200_1.0"}, new Kitsune.WatchPositionEntry[] {entry});
        new Kitsune.WatchPositionsStore (
            library.paths.data_dir.get_child ("watch_positions.json")).save (stale);
        // Refresh the service cache so the scan sees the externally written stamp.
        library.positions.load ();

        var actions = library.run_idle_scan (now);
        assert (actions.length == 1);
        assert (actions[0].to_tag == "postponed");
        var tags = library.tags_snapshot ();
        assert (tags.release_ids_for_tag ("postponed").length == 1);
        assert (library.scan_store.get_last_scan_time () == now);
        // Debounced: a second scan within 24h does nothing.
        assert (library.run_idle_scan (now + 100.0).length == 0);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_library_blocked_and_recovery () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    int warnings = 0;
    library.storage_warning.connect ((warning) => { warnings++; });
    try {
        var data_dir = library.paths.data_dir;
        StoreTest.write_file (data_dir.get_child ("tags.json"), "{broken json\n");
        library.refresh_status ();
        assert (library.writes_blocked);
        assert (warnings >= 1);
        assert (!library.toggle_favorite (42));
        // Positions stay writable; the queue is never touched.
        assert (library.save_position (42, 1.0, 120.0, "e1"));
        assert (StoreTest.children_with_prefix (data_dir.get_path (), "tags.json.corrupt-").length == 1);

        library.recover_tags ();
        library.refresh_status ();
        assert (!library.writes_blocked);
        assert (library.toggle_favorite (42));
        assert (StoreTest.children_with_prefix (data_dir.get_path (), "tags.json.corrupt-").length == 1);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_library_create_and_delete_tag () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);

    var created = library.create_tag ("My tag", "emoji", "🦊");
    assert (created != null);
    assert (created.name == "My tag");
    assert (!created.builtin);
    assert (created.get_releases ().length == 0);
    var snapshot = library.tags_snapshot ();
    assert (snapshot != null && snapshot.find (created.id) != null);

    // Deletion emits tags_changed per former member.
    assert (library.set_membership (created.id, 42, true));
    int notifications = 0;
    int notified_id = 0;
    library.tags_changed.connect ((release_id) => { notifications++; notified_id = release_id; });
    assert (library.delete_tag (created.id));
    assert (notifications == 1 && notified_id == 42);
    assert (library.tags_snapshot ().find (created.id) == null);

    // Builtins and unknown ids are refused without touching storage.
    assert (!library.delete_tag ("favorites"));
    assert (!library.delete_tag ("does-not-exist"));
    assert (library.tags_snapshot ().find ("favorites") != null);

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_library_create_blocked_when_corrupt () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    var data_dir = library.paths.data_dir;
    StoreTest.write_file (data_dir.get_child ("tags.json"), "{broken json\n");
    library.refresh_status ();
    assert (library.writes_blocked);
    string? warning = null;
    library.storage_warning.connect ((message) => { warning = message; });
    assert (library.create_tag ("Nope", "emoji", "⭐") == null);
    assert (warning != null);
    assert (!library.delete_tag ("favorites"));
    // Quarantine preserved, no live file written.
    assert (!data_dir.get_child ("tags.json").query_exists ());
    assert (StoreTest.children_with_prefix (data_dir.get_path (), "tags.json.corrupt-").length == 1);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// Queue-first: a rejecting writer blocks the local mutation; an accepting
// writer leaves durable intent in the real queue before tags are persisted.
private void test_library_queue_first_gate () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    writer.queue = make_queue (library, counting);

    writer.accept = false;
    assert (!library.toggle_favorite (42));
    assert (!library.is_favorited (42));
    assert (!library.save_position (42, 1.0, 120.0, "e1"));
    assert (library.positions.get_position (42, 1.0) == 0.0);
    assert (!library.mark_completed (42, 1.0, "e1"));
    assert (writer.queue.size == 0);

    writer.accept = true;
    assert (library.toggle_favorite (42));
    assert (writer.queue.peek_ready (0.0)[0].operation == "add_favorite");
    assert (library.is_favorited (42));
    assert (library.save_position (42, 1.0, 120.0, "e1"));
    // favorite ADD + timecode + auto first-watch collection ADD.
    assert (writer.queue.size == 3);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// mark-all/unmark-all each call timecodes_saved exactly once and persist the
// whole batch through one enqueue_many snapshot save.
private void test_library_bulk_timecodes () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    writer.queue = make_queue (library, counting);
    var queue = writer.queue;

    int before = counting.writes;
    assert (library.mark_all_watched (two_episodes ()));
    assert (writer.bulk_timecode_calls == 1);
    var ops = timecode_ops (queue);
    assert (ops.length == 2);
    foreach (var operation in ops) {
        assert (operation.payload.get_object ().get_double_member ("time") == -1.0);
        assert (operation.payload.get_object ().get_boolean_member ("is_watched"));
    }
    // Positions batch + bulk enqueue_many + auto first-watch watching ADD
    // (tags + queue) + auto watching->watched move (tags + queue).
    assert (counting.writes == before + 6);

    before = counting.writes;
    assert (library.unmark_all (two_episodes ()));
    assert (writer.bulk_timecode_calls == 2);
    ops = timecode_ops (queue);
    assert (ops.length == 2);
    foreach (var operation in ops) {
        assert (operation.payload.get_object ().get_double_member ("time") == 0.0);
        assert (!operation.payload.get_object ().get_boolean_member ("is_watched"));
    }
    // One positions removal + one coalescing enqueue_many.
    assert (counting.writes == before + 2);

    // A rejecting bulk writer blocks the positions write entirely.
    writer.accept = false;
    before = counting.writes;
    assert (!library.mark_all_watched (two_episodes ()));
    assert (!library.unmark_all (two_episodes ()));
    assert (counting.writes == before);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_library_stale_collection_move () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    writer.queue = make_queue (library, counting);
    var custom = library.create_tag ("Mine", "emoji", "x");
    assert (custom != null);
    assert (library.set_membership (custom.id, 42, true));
    assert (library.set_membership ("favorites", 42, true));
    assert (library.set_membership ("planned", 42, true));
    assert (library.move_collection (42, "planned", "watched"));

    int calls = writer.calls.length;
    int writes = counting.writes;
    int signals = 0;
    library.tags_changed.connect (() => { signals++; });
    // A delayed action still expects the original PLANNED status.
    assert (!library.move_collection (42, "planned", "watching"));
    assert (!library.move_collection (42, "watched", "watched"));
    assert (!library.move_collection (42, "watched", "deleted-tag"));
    assert (writer.calls.length == calls);
    assert (counting.writes == writes);
    assert (signals == 0);
    var tags = library.tags_snapshot ();
    assert (tags.find ("watched").contains_release (42));
    assert (!tags.find ("watching").contains_release (42));
    assert (!tags.find ("planned").contains_release (42));
    assert (tags.find (custom.id).contains_release (42));
    assert (tags.is_favorited (42));
    var ops = writer.queue.peek_ready (0.0);
    assert (ops[ops.length - 1].payload.get_object ().get_string_member ("collection_type") == "WATCHED");
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// Mixed membership moves use one writer call and one atomic enqueue_many.
private void test_library_mixed_moves () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    writer.queue = make_queue (library, counting);
    var queue = writer.queue;

    var custom = library.create_tag ("Mine", "emoji", "x");
    assert (custom != null);
    var custom2 = library.create_tag ("Other", "emoji", "y");
    assert (custom2 != null);

    // collection -> collection: only the destination ADD.
    assert (library.set_membership ("watching", 42, true));
    int calls_before = writer.calls.length;
    assert (library.move_collection (42, "watching", "watched"));
    assert (writer.calls.length == calls_before + 1);
    assert (writer.calls[writer.calls.length - 1] == "move:42:WATCHING>WATCHED");
    var ops = queue.peek_ready (0.0);
    assert (ops[ops.length - 1].operation == "add_collection");
    assert (ops[ops.length - 1].payload.get_object ().get_string_member ("collection_type") == "WATCHED");

    // synced collection -> custom: only the old collection REMOVE. The
    // queued WATCHED ADD coalesces away with it, leaving no op for 43 —
    // a destination ADD would have survived.
    assert (library.set_membership ("watched", 43, true));
    calls_before = writer.calls.length;
    assert (library.move_collection (43, "watched", custom.id));
    assert (writer.calls.length == calls_before + 1);
    assert (writer.calls[writer.calls.length - 1] == "col-:43:WATCHED");
    foreach (var operation in queue.peek_ready (0.0)) {
        assert (operation.release_id != 43);
    }

    // custom -> synced: only the destination ADD.
    assert (library.set_membership (custom.id, 44, true));
    calls_before = writer.calls.length;
    assert (library.move_collection (44, custom.id, "postponed"));
    assert (writer.calls.length == calls_before + 1);
    assert (writer.calls[writer.calls.length - 1] == "col+:44:POSTPONED");
    ops = queue.peek_ready (0.0);
    assert (ops[ops.length - 1].operation == "add_collection");
    assert (ops[ops.length - 1].release_id == 44);

    // custom -> custom: zero writer calls, zero queue operations.
    calls_before = writer.calls.length;
    int size_before = queue.size;
    assert (library.move_collection (44, custom.id, custom2.id));
    assert (writer.calls.length == calls_before);
    assert (queue.size == size_before);

    // collection -> favorites: one ordered bulk call, one enqueue_many.
    // The REMOVE coalesces with the queued PLANNED ADD; the favorite ADD
    // survives, proving both parts went through the same atomic batch.
    assert (library.set_membership ("planned", 45, true));
    calls_before = writer.calls.length;
    int queue_writes_before = counting.writes;
    assert (library.move_collection (45, "planned", "favorites"));
    assert (writer.calls.length == calls_before + 1);
    assert (writer.calls[writer.calls.length - 1] ==
        "members:remove_collection:PLANNED,add_favorite");
    assert (writer.bulk_membership_calls == 1);
    ops = queue.peek_ready (0.0);
    assert (ops[ops.length - 1].operation == "add_favorite");
    assert (ops[ops.length - 1].release_id == 45);
    foreach (var operation in ops) {
        assert (!(operation.release_id == 45 && operation.operation == "remove_collection"));
    }
    // One tags save + one queue enqueue_many for the whole move.
    assert (counting.writes == queue_writes_before + 2);
    assert (library.is_favorited (45));

    // favorites -> collection: the same bulk API in the reverse order.
    calls_before = writer.calls.length;
    assert (library.move_collection (45, "favorites", "watching"));
    assert (writer.calls.length == calls_before + 1);
    assert (writer.calls[writer.calls.length - 1] ==
        "members:remove_favorite,add_collection:WATCHING");
    assert (!library.is_favorited (45));
    ops = queue.peek_ready (0.0);
    assert (ops[ops.length - 1].operation == "add_collection");
    assert (ops[ops.length - 1].release_id == 45);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// An injected enqueue_many failure for EVERY mixed move that needs multiple
// synced operations leaves no partial intent and no local mutation;
// pre-existing operations stay untouched. Covers collection->favorites,
// favorites->collection (reverse-order bulk) and set_membership eviction.
private void test_library_mixed_move_atomic_failure () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    writer.queue = make_queue (library, counting);
    var queue = writer.queue;

    try {
        queue.enqueue ("add_favorite", 99, 7, empty_object ());
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }

    // collection -> favorites: remove_collection + add_favorite.
    assert (library.set_membership ("watching", 44, true));
    int size_before = queue.size;
    int bulk_before = writer.bulk_membership_calls;
    counting.fail_queue = true;
    assert (!library.move_collection (44, "watching", "favorites"));
    counting.fail_queue = false;
    assert (writer.bulk_membership_calls == bulk_before + 1);
    assert (writer.calls[writer.calls.length - 1] ==
        "members:remove_collection:WATCHING,add_favorite");
    assert (queue.size == size_before);
    var tags = library.tags_snapshot ();
    assert (tags.release_ids_for_tag ("watching").length == 1);
    assert (!tags.is_favorited (44));

    // favorites -> collection: remove_favorite + add_collection (reverse order).
    assert (library.set_membership ("favorites", 46, true));
    size_before = queue.size;
    bulk_before = writer.bulk_membership_calls;
    counting.fail_queue = true;
    assert (!library.move_collection (46, "favorites", "watching"));
    counting.fail_queue = false;
    assert (writer.bulk_membership_calls == bulk_before + 1);
    assert (writer.calls[writer.calls.length - 1] ==
        "members:remove_favorite,add_collection:WATCHING");
    assert (queue.size == size_before);
    tags = library.tags_snapshot ();
    assert (tags.is_favorited (46));
    assert (tags.release_ids_for_tag ("watching").length == 1); // only 44, not 46
    foreach (var release_id in tags.release_ids_for_tag ("watching")) {
        assert (release_id != 46);
    }

    // set_membership eviction bulk: planned member evicted + watching added.
    assert (library.set_membership ("planned", 47, true));
    size_before = queue.size;
    bulk_before = writer.bulk_membership_calls;
    counting.fail_queue = true;
    assert (!library.set_membership ("watching", 47, true));
    counting.fail_queue = false;
    assert (writer.bulk_membership_calls == bulk_before + 1);
    assert (writer.calls[writer.calls.length - 1] ==
        "members:remove_collection:PLANNED,add_collection:WATCHING");
    assert (queue.size == size_before);
    tags = library.tags_snapshot ();
    assert (tags.release_ids_for_tag ("planned").length == 1);
    foreach (var release_id in tags.release_ids_for_tag ("watching")) {
        assert (release_id != 47);
    }

    // The pre-existing operation survived every failed batch unchanged, and
    // no partial REMOVE/ADD from any failed move leaked into the queue.
    var ops = queue.peek_ready (0.0);
    bool found = false;
    foreach (var operation in ops) {
        if (operation.operation == "add_favorite" && operation.release_id == 99) {
            found = true;
        }
        // Every move failed, so no REMOVE part leaked anywhere.
        assert (operation.operation != "remove_favorite");
        assert (operation.operation != "remove_collection");
        // The only WATCHING ADD is release 44's seed; the failed favorites->
        // watching (46) and eviction (47) must not have leaked a destination ADD.
        if (operation.operation == "add_collection" &&
            operation.payload.get_object ().get_string_member ("collection_type") == "WATCHING") {
            assert (operation.release_id == 44);
        }
    }
    assert (found);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// A tags storage failure after an accepted atomic enqueue keeps the complete
// durable intent (both parts), never rolls back only one half.
private void test_library_storage_failure_keeps_intent () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    writer.queue = make_queue (library, counting);
    var queue = writer.queue;

    // Seed the source membership directly so no pending ADD coalesces with
    // the move's REMOVE: both parts of the intent must survive.
    try {
        var seeded = library.tags_snapshot ().add_release ("watching", 45);
        library.tags_store.save (seeded);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    counting.fail_tags = true;
    assert (!library.move_collection (45, "watching", "favorites"));
    counting.fail_tags = false;
    var ops = queue.peek_ready (0.0);
    assert (ops.length == 2); // move REMOVE + favorite ADD, one atomic batch
    assert (ops[0].operation == "remove_collection");
    assert (ops[1].operation == "add_favorite");
    var tags = library.tags_snapshot ();
    assert (tags.release_ids_for_tag ("watching").length == 1);
    assert (!tags.is_favorited (45));
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// Custom tag create/delete/membership never reaches the writer or the queue.
private void test_library_custom_never_syncs () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    writer.queue = make_queue (library, counting);

    var custom = library.create_tag ("Mine", "emoji", "x");
    assert (custom != null);
    assert (library.set_membership (custom.id, 42, true));
    assert (library.set_membership (custom.id, 42, false));
    assert (library.delete_tag (custom.id));
    assert (writer.calls.length == 0);
    assert (writer.queue.size == 0);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// Position methods resolve the episode ID before writing and honor the
// writer gate before any persistence.
private void test_library_position_writer_first () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);

    assert (library.save_position (42, 1.0, 120.0, "e1"));
    // No explicit episode_id: resolved from the stored entry before writing.
    assert (library.save_position (42, 1.0, 200.0));
    assert (writer.calls[writer.calls.length - 1] == "tc:42:e1");
    assert (library.mark_completed (42, 1.0));
    assert (writer.calls[writer.calls.length - 1] == "tc:42:e1");
    assert (writer.timecode_values[writer.timecode_values.length - 1] == "-1:true");

    writer.accept = false;
    int before = counting.writes;
    assert (!library.save_position (42, 1.0, 300.0));
    assert (!library.mark_completed (42, 1.0));
    assert (counting.writes == before);
    assert (library.positions.get_position (42, 1.0) == -1.0);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// A server-applied raw partial (time=0, is_watched=false) stores a real
// entry at position 0.0. Existence is key presence, not position value
// (Python: key in entries), so a later local save <=5 must remove it.
private void test_library_zero_position_server_partial () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    try {
        var index = new Kitsune.EpisodeIndexSnapshot.empty ()
            .with_entry ("e1", new Kitsune.EpisodeIndexEntry (42, 1.0));
        library.episode_index.save (index);
        var summary = library.apply_server_timecodes (new Kitsune.ServerTimecodeEntry[] {
            new Kitsune.ServerTimecodeEntry ("e1", 0.0, false, 1700000100.0)
        });
        assert (summary.applied == 1);
        assert (library.positions.get_position (42, 1.0) == 0.0);
        assert (library.positions.get_updated_at (42, 1.0) != null);

        // Local save <=5 removes the stored zero entry; the durable intent
        // still goes through the writer first with the resolved episode ID.
        int calls_before = writer.calls.length;
        assert (library.save_position (42, 1.0, 3.0));
        assert (library.positions.get_updated_at (42, 1.0) == null);
        assert (library.positions.get_position (42, 1.0) == 0.0);
        assert (writer.calls[calls_before] == "tc:42:e1");
        assert (writer.timecode_values[writer.timecode_values.length - 1] == "3:false");

        // A truly absent entry still refuses a <=5 save without any write.
        int writes_before = counting.writes;
        assert (!library.save_position (42, 2.0, 3.0, "e2"));
        assert (counting.writes == writes_before);
        assert (library.positions.get_updated_at (42, 2.0) == null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_library_server_timecodes_large_library () {
    var directory = StoreTest.make_directory ();
    var writer = new RecordingWriter ();
    var counting = new CountingOperations ();
    var library = make_library (directory, writer, counting);
    const int count = 20000;
    var keys = new string[count];
    var entries = new Kitsune.WatchPositionEntry[count];
    var items = new Kitsune.ServerTimecodeEntry[count];
    for (int i = 0; i < count; i++) {
        int release_id = i + 1;
        string episode_id = "episode-%d".printf (release_id);
        keys[i] = "%d_1.0".printf (release_id);
        entries[i] = new Kitsune.WatchPositionEntry (100.0, episode_id, 1700000100.0);
        items[i] = new Kitsune.ServerTimecodeEntry (episode_id, 200.0, false, 1700000100.0);
    }
    try {
        var snapshot = new Kitsune.WatchPositionsSnapshot (keys, entries);
        new Kitsune.WatchPositionsStore (
            library.paths.data_dir.get_child ("watch_positions.json")).save (snapshot);
        library.positions.load ();
        var notified = new bool[count + 1];
        int position_signals = 0;
        library.positions_changed.connect ((release_id) => {
            assert (release_id > 0 && release_id < notified.length);
            assert (!notified[release_id]);
            notified[release_id] = true;
            position_signals++;
        });
        var summary = library.apply_server_timecodes (items);
        assert (summary.applied == 0);
        assert (summary.skipped == count);
        assert (position_signals == 0);
        for (int release_id = 1; release_id <= count; release_id++) {
            assert (!notified[release_id]);
            items[release_id - 1] = new Kitsune.ServerTimecodeEntry (
                entries[release_id - 1].episode_id, 200.0, false, 1700000200.0);
        }
        int writes = counting.writes;
        summary = library.apply_server_timecodes (items);
        assert (summary.applied == count && summary.blocked == 0);
        assert (counting.writes == writes + 1);
        assert (position_signals == count);
        assert (library.positions.get_position (count, 1.0) == 200.0);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/library/favorite-membership", test_library_favorite_and_membership);
    Test.add_func ("/library/positions-auto", test_library_positions_and_auto);
    Test.add_func ("/library/settings-gates", test_library_settings_gates);
    Test.add_func ("/library/idle-scan", test_library_idle_scan);
    Test.add_func ("/library/blocked-recovery", test_library_blocked_and_recovery);
    Test.add_func ("/library/create-delete-tag", test_library_create_and_delete_tag);
    Test.add_func ("/library/create-delete-blocked", test_library_create_blocked_when_corrupt);
    Test.add_func ("/library/queue-first-gate", test_library_queue_first_gate);
    Test.add_func ("/library/bulk-timecodes", test_library_bulk_timecodes);
    Test.add_func ("/library/stale-collection-move", test_library_stale_collection_move);
    Test.add_func ("/library/mixed-moves", test_library_mixed_moves);
    Test.add_func ("/library/mixed-move-atomic-failure", test_library_mixed_move_atomic_failure);
    Test.add_func ("/library/storage-failure-keeps-intent", test_library_storage_failure_keeps_intent);
    Test.add_func ("/library/custom-never-syncs", test_library_custom_never_syncs);
    Test.add_func ("/library/position-writer-first", test_library_position_writer_first);
    Test.add_func ("/library/zero-position-server-partial", test_library_zero_position_server_partial);
    Test.add_func ("/library/server-timecodes-large-library", test_library_server_timecodes_large_library);
    return Test.run ();
}
