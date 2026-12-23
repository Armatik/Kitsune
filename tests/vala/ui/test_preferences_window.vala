// SPDX-License-Identifier: GPL-3.0-or-later

// P1-A focused coverage for the storage-usage helpers and the shared
// destructive confirmation dialog. Temp dirs and memory settings only;
// no persistent store behavior is exercised or changed.

[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

[CCode (cheader_filename = "sys/stat.h")]
private extern int chmod (string path, uint mode);

private GLib.Settings make_settings () {
    return new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
        new_memory_settings_backend ());
}

private string temp_directory (string prefix) {
    try {
        return GLib.DirUtils.make_tmp ("%s-XXXXXX".printf (prefix));
    } catch (GLib.FileError error) {
        assert_not_reached ();
    }
}

private void write_file (GLib.File file, string contents) {
    try {
        file.replace_contents (contents.data, null, false,
            GLib.FileCreateFlags.REPLACE_DESTINATION, null, null);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_format_bytes () {
    GLib.Environment.set_variable ("LC_ALL", "C", true);
    GLib.Environment.set_variable ("LANG", "C", true);
    assert (Kitsune.StorageUsage.format_bytes (0) == "0 B");
    assert (Kitsune.StorageUsage.format_bytes (512) == "512 B");
    assert (Kitsune.StorageUsage.format_bytes (1023) == "1023 B");
    assert (Kitsune.StorageUsage.format_bytes (1024) == "1.0 KB");
    assert (Kitsune.StorageUsage.format_bytes (1536) == "1.5 KB");
    assert (Kitsune.StorageUsage.format_bytes (1024 * 1024) == "1.0 MB");
    assert (Kitsune.StorageUsage.format_bytes (1536 * 1024) == "1.5 MB");
    assert (Kitsune.StorageUsage.format_bytes (1024L * 1024 * 1024) == "1.0 GB");
    assert (Kitsune.StorageUsage.format_usage (3, 2048) == "3 — 2.0 KB");
}

private void test_usage_empty () {
    string root = temp_directory ("kitsune-p1a-empty");
    var cache_root = GLib.File.new_for_path (root);
    assert (Kitsune.StorageUsage.poster_usage (cache_root) == "0 — 0 B");
    assert (Kitsune.StorageUsage.preview_usage (cache_root) == "0 — 0 B");
    assert (Kitsune.StorageUsage.file_count (cache_root) == 0);
    assert (Kitsune.StorageUsage.directory_size (cache_root) == 0);
    assert (Kitsune.StorageUsage.file_size (cache_root.get_child ("missing")) == 0);
}

private void test_usage_populated () {
    string root = temp_directory ("kitsune-p1a-populated");
    var cache_root = GLib.File.new_for_path (root);
    var posters = cache_root.get_child ("posters");
    try {
        posters.make_directory_with_parents (null);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
    write_file (posters.get_child ("a.jpg"), "12345");
    write_file (posters.get_child ("b.png"), "678");
    assert (Kitsune.StorageUsage.file_count (posters) == 2);
    // Both files are regular and directly inside the scope directory.
    assert (Kitsune.StorageUsage.directory_size (posters) > 0);
    assert (Kitsune.StorageUsage.poster_usage (cache_root).has_prefix ("2 — "));

    // Regular file as "directory": enumeration fails deterministically, so
    // clear_directory must report false and leave the bytes untouched.
    var not_a_dir = cache_root.get_child ("not-a-dir");
    write_file (not_a_dir, "keep-me");
    assert (!Kitsune.StorageUsage.clear_directory (not_a_dir));
    assert (not_a_dir.query_exists ());
    assert (Kitsune.StorageUsage.file_size (not_a_dir) == 7);
    // Non-directory: count/size must not report a false success.
    assert (Kitsune.StorageUsage.file_count (not_a_dir) == 0);
    assert (Kitsune.StorageUsage.directory_size (not_a_dir) == 0);

    // clear_directory removes only regular files directly inside the scope.
    assert (Kitsune.StorageUsage.clear_directory (posters));
    assert (Kitsune.StorageUsage.file_count (posters) == 0);
    assert (Kitsune.StorageUsage.directory_size (posters) == 0);
    assert (posters.query_exists ());

    // Missing directory: no-op success.
    assert (Kitsune.StorageUsage.clear_directory (cache_root.get_child ("never-existed")));
}

private void test_scope_names () {
    assert (Kitsune.StorageUsage.scope_name (Kitsune.StorageUsage.CacheScope.POSTERS) == "posters");
    assert (Kitsune.StorageUsage.scope_name (Kitsune.StorageUsage.CacheScope.PREVIEWS) == "previews");
    assert (Kitsune.StorageUsage.scope_name (Kitsune.StorageUsage.CacheScope.RELEASES) == "releases");
    assert (Kitsune.StorageUsage.scope_name (Kitsune.StorageUsage.CacheScope.SEARCH_INDEX) == "search-index");
}

private void test_confirm_callback_once () {
    int calls = 0;
    var dialog = Kitsune.ConfirmationDialog.build ("Clear?", "Body", () => { calls++; });
    dialog.response ("confirm");
    assert (calls == 1);
    dialog.response ("confirm");
    assert (calls == 1);
    dialog.response ("cancel");
    assert (calls == 1);
}

private void test_cancel_no_callback () {
    int calls = 0;
    var dialog = Kitsune.ConfirmationDialog.build ("Clear?", "Body", () => { calls++; });
    dialog.response ("cancel");
    assert (calls == 0);
    dialog.response ("other");
    assert (calls == 0);
}


// --- P1-B queue-aware clear operations -------------------------------------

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

// Recording writer with an accept gate; when a real PendingQueue is attached
// it also enqueues durable intent, so queue-first ordering is observable
// through the queue itself.
private class ClearRecordingWriter : Object, Kitsune.LibraryWriter {
    public string[] calls = {};
    public bool accept = true;
    public Kitsune.PendingQueue? queue = null;
    public int bulk_timecode_calls = 0;
    public int bulk_membership_calls = 0;
    public string[] last_membership_kinds = {};
    // Optional hook fired after the queue is successfully persisted and
    // before the writer returns, used to make the subsequent local
    // positions write fail.
    public Func<void>? after_timecodes_saved = null;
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
        return enqueue_one ("save_timecode", release_id, timecode_payload (episode_id, position, is_watched));
    }

    private static Json.Node timecode_payload (string episode_id, double position, bool watched) {
        var node = empty_object ();
        node.get_object ().set_string_member ("episode_id", episode_id);
        node.get_object ().set_double_member ("time", position);
        node.get_object ().set_boolean_member ("is_watched", watched);
        return node;
    }
    public bool timecodes_saved (Kitsune.TimecodeMutation[] items) {
        bulk_timecode_calls++;
        calls += "tc-bulk:%d".printf (items.length);
        if (!accept) {
            return false;
        }
        if (queue == null) {
            return true;
        }
        Kitsune.PendingOperationInput[] inputs = {};
        foreach (var item in items) {
            var node = timecode_payload (item.episode_id, item.position, item.is_watched);
            inputs += new Kitsune.PendingOperationInput ("save_timecode", item.release_id, node);
        }
        try {
            queue.enqueue_many (inputs, 7);
        } catch (GLib.Error error) {
            return false;
        }
        if (after_timecodes_saved != null) {
            after_timecodes_saved (null);
        }
        return true;
    }
    public bool memberships_changed (Kitsune.MembershipMutation[] items) {
        bulk_membership_calls++;
        string joined = "";
        last_membership_kinds = {};
        foreach (var item in items) {
            last_membership_kinds += item.operation;
            joined += "%s,%s".printf (item.operation, item.collection_type ?? "");
        }
        calls += "members:%s".printf (joined);
        if (!accept) {
            return false;
        }
        if (queue == null) {
            return true;
        }
        Kitsune.PendingOperationInput[] inputs = {};
        foreach (var item in items) {
            inputs += new Kitsune.PendingOperationInput (item.operation, item.release_id,
                item.collection_type != null ? collection_payload (item.collection_type)
                    : empty_object ());
        }
        try {
            queue.enqueue_many (inputs, 7);
        } catch (GLib.Error error) {
            return false;
        }
        return true;
    }
}

// Atomic-file operations wrapper that can fail one named basename and read
// one named basename, used for the writer/local failure and readonly cases.
private class ClearCountingOperations : Object, Kitsune.AtomicFileOperations {
    public bool fail_tags = false;
    public bool fail_positions = false;
    public bool read_fail_tags = false;
    public bool read_fail_positions = false;
    private Kitsune.PosixAtomicFileOperations inner = new Kitsune.PosixAtomicFileOperations ();
    public int create_temp (string directory, string basename, out string temp_path) throws GLib.Error {
        if ((fail_tags && basename == "tags.json") ||
            (fail_positions && basename == "watch_positions.json")) {
            temp_path = "";
            throw new GLib.IOError.FAILED ("injected %s write failure".printf (basename));
        }
        return inner.create_temp (directory, basename, out temp_path);
    }
    public void rename (string source, string destination) throws GLib.Error {
        if (fail_positions && GLib.Path.get_basename (destination) == "watch_positions.json") {
            throw new GLib.IOError.FAILED ("injected watch_positions.json rename failure");
        }
        if (fail_positions && GLib.Path.get_basename (destination) == "pending_ops.json") {
            throw new GLib.IOError.FAILED ("injected pending_ops.json rename failure");
        }
        inner.rename (source, destination);
    }
    public ssize_t write (int fd, uint8[] data) throws GLib.Error { return inner.write (fd, data); }
    public void fsync_file (int fd) throws GLib.Error { inner.fsync_file (fd); }
    public void close (int fd) throws GLib.Error { inner.close (fd); }
    public void fsync_directory (string directory) throws GLib.Error { inner.fsync_directory (directory); }
    public void unlink (string path) { inner.unlink (path); }
}



private Kitsune.Library make_clear_library (string directory, Kitsune.LibraryWriter writer,
                                            Kitsune.AtomicFileOperations ops) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-clear");
        paths.data_dir.make_directory_with_parents ();
        return new Kitsune.Library (paths, writer, null, null,
            new Kitsune.AtomicFileWriter (ops));
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

// Read-only variant: the store path is a directory, so query_info succeeds
// but load_contents fails with an I/O error; every load reports IO_ERROR and
// can_write is false without quarantining anything.
private Kitsune.Library make_clear_library_gate (string directory, Kitsune.LibraryWriter writer,
                                                 string gate_basename) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-clear");
        try {
            paths.data_dir.make_directory_with_parents ();
        } catch (GLib.Error error) {
            // Directory already exists from the seeded run.
        }
        var gate_path = paths.data_dir.get_child (gate_basename);
        if (!gate_path.query_exists ()) {
            gate_path.make_directory_with_parents ();
        }
        return new Kitsune.Library (paths, writer, null, null,
            new Kitsune.AtomicFileWriter ());
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private Kitsune.PendingQueue make_clear_queue (Kitsune.Library library) {
    return new Kitsune.PendingQueue (library.paths.data_dir.get_child ("pending_ops.json"),
        null, library.file_writer);
}

private void assert_queued_positions (Kitsune.PendingQueue queue, bool cleared) {
    var seen = new GenericSet<string> (str_hash, str_equal);
    int memberships = 0;
    foreach (var operation in queue.peek_ready (0.0)) {
        if (operation.operation == "save_timecode") {
            var data = operation.payload.get_object ();
            var id = data.get_string_member ("episode_id");
            assert (id in new string[] {"e1", "e2", "e7"});
            assert (seen.add (id));
            double expected = id == "e1" ? 60 : id == "e2" ? 90 : 30;
            assert (data.get_double_member ("time") == (cleared ? 0 : expected));
            assert (!data.get_boolean_member ("is_watched"));
        } else {
            assert (operation.operation == "add_collection");
            memberships++;
        }
    }
    assert (seen.length == 3 && memberships == 2 && queue.size == 5);
}

private int quarantine_count (GLib.File directory, string basename) {
    string prefix = basename + ".corrupt-";
    int count = 0;
    try {
        var enumerator = directory.enumerate_children (
            GLib.FileAttribute.STANDARD_NAME, GLib.FileQueryInfoFlags.NONE, null);
        GLib.FileInfo info;
        while ((info = enumerator.next_file ()) != null) {
            if (info.get_name ().has_prefix (prefix)) {
                count++;
            }
        }
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
    return count;
}

private string read_file_or_sentinel (GLib.File file) {
    try {
        uint8[] contents;
        file.load_contents (null, out contents, null);
        return ((string) contents).substring (0, contents.length);
    } catch (GLib.Error error) {
        return "<missing>";
    }
}

private void remove_tree (string path) {
    try {
        var directory = GLib.File.new_for_path (path);
        var enumerator = directory.enumerate_children (
            GLib.FileAttribute.STANDARD_NAME + "," + GLib.FileAttribute.STANDARD_TYPE,
            GLib.FileQueryInfoFlags.NONE, null);
        GLib.FileInfo info;
        while ((info = enumerator.next_file ()) != null) {
            var child = directory.get_child (info.get_name ());
            if (info.get_file_type () == GLib.FileType.DIRECTORY) {
                remove_tree (child.get_path ());
            } else {
                child.delete ();
            }
        }
        directory.delete ();
    } catch (GLib.Error error) {
    }
}

private bool last_has (string[] values, string needle) {
    foreach (var value in values) {
        if (value == needle) {
            return true;
        }
    }
    return false;
}

private void seed_positions (Kitsune.Library library) {
    assert (library.save_position (42, 1.0, 60.0, "e1"));
    assert (library.save_position (42, 2.0, 90.0, "e2"));
    assert (library.save_position (7, 1.0, 30.0, "e7"));
    // Entry without an episode ID: never part of the clear mutations.
    assert (library.positions.save_position (7, 3.0, 45.0, null));
}

private void seed_tags (Kitsune.Library library) {
    assert (library.toggle_favorite (42));
    assert (library.toggle_favorite (7));
    assert (library.set_membership ("watching", 42, true));
    assert (library.set_membership ("watched", 7, true));
    assert (library.create_tag ("Custom", "emoji", "\u2764") != null);
}

private void test_clear_positions_success () {
    string directory = temp_directory ("kitsune-p1b-pos");
    var writer = new ClearRecordingWriter ();
    var ops = new ClearCountingOperations ();
    var library = make_clear_library (directory, writer, ops);
    var queue = make_clear_queue (library);
    writer.queue = queue;
    seed_positions (library);
    int position_signals = 0;
    int signal_id = -1;
    library.positions_changed.connect ((release_id) => { position_signals++; signal_id = release_id; });
    int warnings = 0;
    library.storage_warning.connect ((w) => { warnings++; });

    assert (library.clear_all_positions ());
    assert (writer.bulk_timecode_calls == 1);
    int bulk_index = -1;
    for (int i = 0; i < writer.calls.length; i++) {
        if (writer.calls[i].has_prefix ("tc-bulk:")) { bulk_index = i; break; }
    }
    assert (bulk_index >= 0);
    assert (writer.calls[bulk_index] == "tc-bulk:3");
    // The three resets replace their own playback updates. Both automatic
    // collection edits survive, and the unidentified episode stays local.
    assert_queued_positions (queue, true);
    assert (library.positions.get_episode_id (42, 1.0) == null);
    assert (library.positions.get_position (42, 1.0) == 0.0);
    assert (position_signals == 1 && signal_id == 0);
    assert (warnings == 0);
    // The local clear includes the episode without an ID.
    assert (library.positions.get_position (42, 2.0) == 0.0);
    assert (library.positions.get_position (7, 1.0) == 0.0);
    assert (library.positions.get_position (7, 3.0) == 0.0);
    remove_tree (directory);
}

private void test_clear_positions_cancelled_no_byte_change () {
    string directory = temp_directory ("kitsune-p1b-pos-cancel");
    var writer = new ClearRecordingWriter ();
    var ops = new ClearCountingOperations ();
    var library = make_clear_library (directory, writer, ops);
    var queue = make_clear_queue (library);
    writer.queue = queue;
    seed_positions (library);
    writer.accept = false;
    var positions_file = library.paths.data_dir.get_child ("watch_positions.json");
    string before = read_file_or_sentinel (positions_file);
    string queue_before = read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json"));
    int position_signals = 0;
    library.positions_changed.connect ((release_id) => { position_signals++; });

    assert (!library.clear_all_positions ());
    assert (writer.bulk_timecode_calls == 1);
    // Seeded operations stay; the rejected clear adds nothing.
    assert_queued_positions (queue, false);
    assert (position_signals == 0);
    // Cancelled: store and queue stay byte-identical.
    assert (read_file_or_sentinel (positions_file) == before);
    assert (read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json")) == queue_before);
    remove_tree (directory);
}

private void test_clear_positions_blocked_states () {
    // Unknown version: blocked, zero writer calls, byte-identical store+queue.
    string directory = temp_directory ("kitsune-p1b-pos-unknown");
    var writer = new ClearRecordingWriter ();
    var ops = new ClearCountingOperations ();
    var library = make_clear_library (directory, writer, ops);
    var queue = make_clear_queue (library);
    writer.queue = queue;
    seed_positions (library);
    var positions_file = library.paths.data_dir.get_child ("watch_positions.json");
    write_file (positions_file, "{\"version\": 999, \"entries\": {}}");
    string before = read_file_or_sentinel (positions_file);
    string queue_before = read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json"));
    int warnings = 0;
    library.storage_warning.connect ((w) => { warnings++; });
    int position_signals = 0;
    library.positions_changed.connect ((release_id) => { position_signals++; });

    assert (!library.clear_all_positions ());
    assert (writer.bulk_timecode_calls == 0);
    assert (warnings >= 1);
    assert (position_signals == 0);
    assert (read_file_or_sentinel (positions_file) == before);
    assert (read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json")) == queue_before);
    remove_tree (directory);

    // Corrupt: blocked with quarantine; the corrupt live file is removed
    // and its bytes preserved in the quarantine file, queue byte-identical.
    directory = temp_directory ("kitsune-p1b-pos-corrupt");
    writer = new ClearRecordingWriter ();
    ops = new ClearCountingOperations ();
    library = make_clear_library (directory, writer, ops);
    queue = make_clear_queue (library);
    writer.queue = queue;
    seed_positions (library);
    positions_file = library.paths.data_dir.get_child ("watch_positions.json");
    write_file (positions_file, "{ not json");
    queue_before = read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json"));
    warnings = 0;
    library.storage_warning.connect ((w) => { warnings++; });
    position_signals = 0;
    library.positions_changed.connect ((release_id) => { position_signals++; });
    assert (!library.clear_all_positions ());
    assert (writer.bulk_timecode_calls == 0);
    assert (warnings >= 1);
    assert (position_signals == 0);
    assert (!positions_file.query_exists ());
    assert (quarantine_count (library.paths.data_dir, "watch_positions.json") == 1);
    assert (read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json")) == queue_before);
    remove_tree (directory);

    // Read-only: non-directory store path makes the load fail with an IO
    // error; nothing is quarantined, the queue stays byte-identical,
    // zero writer calls.
    directory = temp_directory ("kitsune-p1b-pos-readonly");
    writer = new ClearRecordingWriter ();
    ops = new ClearCountingOperations ();
    library = make_clear_library (directory, writer, ops);
    queue = make_clear_queue (library);
    writer.queue = queue;
    seed_positions (library);
    positions_file = library.paths.data_dir.get_child ("watch_positions.json");
    positions_file.delete ();
    write_file (positions_file, "not-a-directory");
    string store_before = read_file_or_sentinel (positions_file);
    queue_before = read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json"));
    warnings = 0;
    library.storage_warning.connect ((w) => { warnings++; });
    position_signals = 0;
    library.positions_changed.connect ((release_id) => { position_signals++; });
    assert (!library.clear_all_positions ());
    assert (writer.bulk_timecode_calls == 0);
    assert (warnings >= 1);
    assert (position_signals == 0);
    assert (!positions_file.query_exists ());
    assert (read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json")) == queue_before);
    remove_tree (directory);

    // Read-only: the store path is a directory, so the load fails with an
    // I/O error. Seed under the normal writer first, then swap in the
    // directory and rebuild.
    directory = temp_directory ("kitsune-p1b-pos-gate");
    writer = new ClearRecordingWriter ();
    library = make_clear_library (directory, writer, ops);
    queue = make_clear_queue (library);
    writer.queue = queue;
    seed_positions (library);
    positions_file = library.paths.data_dir.get_child ("watch_positions.json");
    positions_file.delete ();
    positions_file.make_directory_with_parents ();
    library = make_clear_library_gate (directory, writer, "watch_positions.json");
    queue = make_clear_queue (library);
    queue_before = read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json"));
    warnings = 0;
    library.storage_warning.connect ((w) => { warnings++; });
    position_signals = 0;
    library.positions_changed.connect ((release_id) => { position_signals++; });
    assert (!library.clear_all_positions ());
    assert (writer.bulk_timecode_calls == 0);
    assert (warnings >= 1);
    assert (position_signals == 0);
    assert (positions_file.query_exists ());
    assert (read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json")) == queue_before);
    remove_tree (directory);
}

// Malformed keys (release id 0) never produce queue operations, even when
// they carry an episode ID; valid entries still clear.
private void test_clear_positions_malformed_keys () {
    string directory = temp_directory ("kitsune-p1b-pos-malformed");
    var writer = new ClearRecordingWriter ();
    var ops = new ClearCountingOperations ();
    var library = make_clear_library (directory, writer, ops);
    var queue = make_clear_queue (library);
    writer.queue = queue;
    seed_positions (library);
    var positions_file = library.paths.data_dir.get_child ("watch_positions.json");
    var contents = read_file_or_sentinel (positions_file);
    // Inject a malformed key with a nonempty episode ID directly into the
    // store file so the clear path must skip it. The store schema uses the
    // "pos" member for the position value.
    var parser = new Json.Parser ();
    parser.load_from_data (contents, -1);
    var root = parser.get_root ();
    var root_object = root.get_object ();
    var entries_object = new Json.Object ();
    root_object.get_object_member ("entries").foreach_member ((obj, key, node) => {
        entries_object.set_object_member (key, node.get_object ());
    });
    var malformed = new Json.Object ();
    malformed.set_double_member ("pos", 12.0);
    malformed.set_string_member ("episode_id", "orphan");
    malformed.set_double_member ("updated_at", 1.0);
    entries_object.set_object_member ("0_9.0", malformed);
    root_object.set_object_member ("entries", entries_object);
    write_file (positions_file, Json.to_string (root, false));
    assert (library.positions.load ().snapshot.get_entry ("0_9.0") != null);

    assert (library.clear_all_positions ());
    assert (writer.bulk_timecode_calls == 1);
    int bulk_index = -1;
    for (int i = 0; i < writer.calls.length; i++) {
        if (writer.calls[i].has_prefix ("tc-bulk:")) { bulk_index = i; break; }
    }
    assert (bulk_index >= 0);
    // Only the three valid episode-bearing entries are enqueued.
    assert (writer.calls[bulk_index] == "tc-bulk:3");
    assert_queued_positions (queue, true);
    // The local clear deletes the whole store file.
    assert (!positions_file.query_exists ());
    remove_tree (directory);

    // Snapshot nonempty but no valid mutation (every entry malformed):
    // the writer is skipped entirely.
    directory = temp_directory ("kitsune-p1b-pos-malformed-only");
    writer = new ClearRecordingWriter ();
    ops = new ClearCountingOperations ();
    library = make_clear_library (directory, writer, ops);
    queue = make_clear_queue (library);
    writer.queue = queue;
    seed_positions (library);
    positions_file = library.paths.data_dir.get_child ("watch_positions.json");
    contents = read_file_or_sentinel (positions_file);
    parser = new Json.Parser ();
    parser.load_from_data (contents, -1);
    root = parser.get_root ();
    root_object = root.get_object ();
    entries_object = new Json.Object ();
    root_object.get_object_member ("entries").foreach_member ((obj, key, node) => {
        entries_object.set_object_member (key, node.get_object ());
    });
    malformed = new Json.Object ();
    malformed.set_double_member ("pos", 12.0);
    malformed.set_string_member ("episode_id", "orphan");
    malformed.set_double_member ("updated_at", 1.0);
    entries_object.set_object_member ("0_9.0", malformed);
    // Drop the valid entries too, leaving only the malformed key.
    entries_object.remove_member ("42_1.0");
    entries_object.remove_member ("42_2.0");
    entries_object.remove_member ("7_1.0");
    entries_object.remove_member ("7_3.0");
    root_object.set_object_member ("entries", entries_object);
    write_file (positions_file, Json.to_string (root, false));
    assert (library.positions.load ().snapshot.keys.length == 1);

    // Writer skipped entirely (zero valid mutations), but the local clear
    // still runs after the fresh writable preflight: the store file is
    // removed and exactly one positions_changed(0) fires.
    int seed_calls = writer.calls.length;
    int position_signals = 0;
    int signal_id = -1;
    library.positions_changed.connect ((release_id) => {
        position_signals++; signal_id = release_id;
    });
    assert (library.clear_all_positions ());
    assert (writer.bulk_timecode_calls == 0);
    assert (writer.calls.length == seed_calls);
    assert_queued_positions (queue, false);
    assert (!positions_file.query_exists ());
    assert (position_signals == 1 && signal_id == 0);
    remove_tree (directory);
}

// Snapshot nonempty but every entry lacks an episode ID: the writer is
// skipped, yet the local clear runs and emits positions_changed(0).
private void test_clear_positions_episodeless_only () {
    string directory = temp_directory ("kitsune-p1b-pos-episodeless");
    var writer = new ClearRecordingWriter ();
    var ops = new ClearCountingOperations ();
    var library = make_clear_library (directory, writer, ops);
    var queue = make_clear_queue (library);
    writer.queue = queue;
    assert (library.positions.save_position (7, 3.0, 45.0, null));
    var positions_file = library.paths.data_dir.get_child ("watch_positions.json");
    assert (library.positions.load ().snapshot.keys.length == 1);
    int seed_calls = writer.calls.length;
    int position_signals = 0;
    int signal_id = -1;
    library.positions_changed.connect ((release_id) => {
        position_signals++; signal_id = release_id;
    });
    int warnings = 0;
    library.storage_warning.connect ((w) => { warnings++; });

    assert (library.clear_all_positions ());
    assert (writer.bulk_timecode_calls == 0);
    assert (writer.calls.length == seed_calls);
    assert (queue.size == 0);
    assert (!positions_file.query_exists ());
    assert (library.positions.snapshot ().size == 0);
    assert (position_signals == 1 && signal_id == 0);
    assert (warnings == 0);
    remove_tree (directory);
}

private void test_clear_positions_local_failure () {
    string directory = temp_directory ("kitsune-p1b-pos-localfail");
    var writer = new ClearRecordingWriter ();
    var ops = new ClearCountingOperations ();
    var library = make_clear_library (directory, writer, ops);
    var queue = make_clear_queue (library);
    writer.queue = queue;
    seed_positions (library);
    // Real local failure: the writer persists the queue first (the hook
    // fires after the queue is successfully persisted and before the
    // writer returns), then the
    // positions parent directory is made read-only so the subsequent
    // positions.clear_all() fails for real. Permissions are restored for
    // cleanup; pending_ops and the preflight are untouched.
    var data_dir = library.paths.data_dir.get_path ();
    writer.after_timecodes_saved = () => {
        chmod (data_dir, 0x0444);
    };
    int position_signals = 0;
    library.positions_changed.connect ((release_id) => { position_signals++; });
    int warnings = 0;
    library.storage_warning.connect ((w) => { warnings++; });

    assert (!library.clear_all_positions ());
    assert (writer.bulk_timecode_calls == 1);
    // The queue landed before the local failure.
    assert_queued_positions (queue, true);
    assert (position_signals == 0);
    assert (warnings >= 1);
    assert (library.positions.get_position (42, 1.0) > 0.0);
    chmod (data_dir, 0x0755);
    assert (library.paths.data_dir.get_child ("watch_positions.json").query_exists ());
    remove_tree (directory);
}

private void test_clear_positions_empty_noop () {
    string directory = temp_directory ("kitsune-p1b-pos-empty");
    var writer = new ClearRecordingWriter ();
    var ops = new ClearCountingOperations ();
    var library = make_clear_library (directory, writer, ops);
    make_clear_queue (library);
    int position_signals = 0;
    library.positions_changed.connect ((release_id) => { position_signals++; });

    assert (library.clear_all_positions ());
    assert (writer.calls.length == 0);
    assert (position_signals == 0);
    remove_tree (directory);
}

private void test_clear_tags_success () {
    string directory = temp_directory ("kitsune-p1b-tags");
    var writer = new ClearRecordingWriter ();
    var ops = new ClearCountingOperations ();
    var library = make_clear_library (directory, writer, ops);
    var queue = make_clear_queue (library);
    writer.queue = queue;
    seed_tags (library);
    int tags_signals = 0;
    int signal_id = -1;
    library.tags_changed.connect ((release_id) => { tags_signals++; signal_id = release_id; });
    int warnings = 0;
    library.storage_warning.connect ((w) => { warnings++; });

    assert (library.clear_all_tags ());
    assert (writer.bulk_membership_calls == 1);
    // Real queue state after coalescing: the four seed membership operations
    // (fav+42, fav+7, add_collection42/watching, add_collection7/watched)
    // and the clear's four remove operations coalesce per release/kind, so
    // the queue ends empty.
    assert (queue.size == 0);
    // Every favorite and built-in collection membership removed.
    assert (last_has (writer.last_membership_kinds, "remove_favorite"));
    assert (last_has (writer.last_membership_kinds, "remove_collection"));
    var tags = library.tags_snapshot ();
    assert (tags != null);
    assert (tags.size == 6);
    assert (tags.release_ids_for_tag ("favorites").length == 0);
    assert (tags.release_ids_for_tag ("watching").length == 0);
    assert (tags.release_ids_for_tag ("watched").length == 0);
    // Custom tags deleted, builtins restored.
    foreach (var tag in tags.get_tags ()) {
        assert (tag.builtin);
    }
    assert (tags_signals == 1 && signal_id == 0);
    assert (warnings == 0);
    remove_tree (directory);
}

private void test_clear_tags_cancelled_no_byte_change () {
    string directory = temp_directory ("kitsune-p1b-tags-cancel");
    var writer = new ClearRecordingWriter ();
    var ops = new ClearCountingOperations ();
    var library = make_clear_library (directory, writer, ops);
    var queue = make_clear_queue (library);
    writer.queue = queue;
    seed_tags (library);
    writer.accept = false;
    var tags_file = library.paths.data_dir.get_child ("tags.json");
    string before = read_file_or_sentinel (tags_file);
    string queue_before = read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json"));
    int tags_signals = 0;
    library.tags_changed.connect ((release_id) => { tags_signals++; });

    assert (!library.clear_all_tags ());
    assert (writer.bulk_membership_calls == 1);
    // Seeded operations stay; the rejected clear adds nothing. The four
    // seed membership operations are distinct per release/kind.
    assert (queue.size == 4);
    assert (tags_signals == 0);
    assert (read_file_or_sentinel (tags_file) == before);
    assert (read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json")) == queue_before);
    remove_tree (directory);
}

private void test_clear_tags_blocked_states () {
    // Corrupt tags file: blocked with quarantine; the corrupt live file is
    // removed and its bytes preserved in the quarantine file,
    // queue byte-identical, zero writer calls.
    string directory = temp_directory ("kitsune-p1b-tags-corrupt");
    var writer = new ClearRecordingWriter ();
    var ops = new ClearCountingOperations ();
    var library = make_clear_library (directory, writer, ops);
    var queue = make_clear_queue (library);
    writer.queue = queue;
    seed_tags (library);
    var tags_file = library.paths.data_dir.get_child ("tags.json");
    write_file (tags_file, "{ broken");
    string queue_before = read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json"));
    int warnings = 0;
    library.storage_warning.connect ((w) => { warnings++; });
    int tags_signals = 0;
    library.tags_changed.connect ((release_id) => { tags_signals++; });

    assert (!library.clear_all_tags ());
    assert (writer.bulk_membership_calls == 0);
    assert (warnings >= 1);
    assert (tags_signals == 0);
    assert (!tags_file.query_exists ());
    assert (quarantine_count (library.paths.data_dir, "tags.json") == 1);
    assert (read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json")) == queue_before);
    remove_tree (directory);

    // Read-only: non-directory store path makes the load fail with an IO
    // error; the corrupt live file is quarantined, the queue stays
    // byte-identical, zero writer calls.
    directory = temp_directory ("kitsune-p1b-tags-readonly");
    writer = new ClearRecordingWriter ();
    ops = new ClearCountingOperations ();
    library = make_clear_library (directory, writer, ops);
    queue = make_clear_queue (library);
    writer.queue = queue;
    seed_tags (library);
    tags_file = library.paths.data_dir.get_child ("tags.json");
    tags_file.delete ();
    write_file (tags_file, "not-a-directory");
    string store_before = read_file_or_sentinel (tags_file);
    queue_before = read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json"));
    warnings = 0;
    library.storage_warning.connect ((w) => { warnings++; });
    tags_signals = 0;
    library.tags_changed.connect ((release_id) => { tags_signals++; });
    assert (!library.clear_all_tags ());
    assert (writer.bulk_membership_calls == 0);
    assert (warnings >= 1);
    assert (tags_signals == 0);
    assert (!tags_file.query_exists ());
    assert (quarantine_count (library.paths.data_dir, "tags.json") == 1);
    assert (read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json")) == queue_before);
    remove_tree (directory);

    // Read-only: the store path is a directory, so the load fails with an
    // I/O error. Seed under the normal writer first, then swap in the
    // directory and rebuild.
    directory = temp_directory ("kitsune-p1b-tags-gate");
    writer = new ClearRecordingWriter ();
    library = make_clear_library (directory, writer, ops);
    queue = make_clear_queue (library);
    writer.queue = queue;
    seed_tags (library);
    tags_file = library.paths.data_dir.get_child ("tags.json");
    tags_file.delete ();
    tags_file.make_directory_with_parents ();
    library = make_clear_library_gate (directory, writer, "tags.json");
    queue = make_clear_queue (library);
    queue_before = read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json"));
    warnings = 0;
    library.storage_warning.connect ((w) => { warnings++; });
    tags_signals = 0;
    library.tags_changed.connect ((release_id) => { tags_signals++; });
    assert (!library.clear_all_tags ());
    assert (writer.bulk_membership_calls == 0);
    assert (warnings >= 1);
    assert (tags_signals == 0);
    assert (tags_file.query_exists ());
    assert (read_file_or_sentinel (
        library.paths.data_dir.get_child ("pending_ops.json")) == queue_before);
    remove_tree (directory);
}

private void test_clear_tags_local_failure () {
    string directory = temp_directory ("kitsune-p1b-tags-localfail");
    var writer = new ClearRecordingWriter ();
    var ops = new ClearCountingOperations ();
    var library = make_clear_library (directory, writer, ops);
    var queue = make_clear_queue (library);
    writer.queue = queue;
    seed_tags (library);
    ops.fail_tags = true;
    int tags_signals = 0;
    library.tags_changed.connect ((release_id) => { tags_signals++; });
    int warnings = 0;
    library.storage_warning.connect ((w) => { warnings++; });

    assert (!library.clear_all_tags ());
    assert (writer.bulk_membership_calls == 1);
    // The four seed membership operations coalesce with the clear's removes
    // into an empty queue; the rejected local write adds nothing.
    assert (queue.size == 0);
    assert (tags_signals == 0);
    assert (warnings >= 1);
    remove_tree (directory);
}

private void test_clear_tags_empty_noop () {
    string directory = temp_directory ("kitsune-p1b-tags-empty");
    var writer = new ClearRecordingWriter ();
    var ops = new ClearCountingOperations ();
    var library = make_clear_library (directory, writer, ops);
    make_clear_queue (library);
    int tags_signals = 0;
    library.tags_changed.connect ((release_id) => { tags_signals++; });

    // Empty synced state still reaches the writer with an empty batch and
    // resets the store to builtin defaults.
    assert (library.clear_all_tags ());
    assert (writer.bulk_membership_calls == 1);
    assert (writer.calls.length == 1);
    assert (writer.last_membership_kinds.length == 0);
    assert (tags_signals == 1);
    remove_tree (directory);
}

// --- P2-A preference order controller ---------------------------------------

private GLib.Settings category_settings (string raw) {
    var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
        new_memory_settings_backend ());
    settings.set_string ("search-category-order", raw);
    return settings;
}

private void test_order_raw_codec () {
    assert (string.joinv (",", Kitsune.NavbarRegistry.parse_order ("[not json")) ==
        "catalog,genres,franchises,tags,home");
    assert (string.joinv (",", Kitsune.NavbarRegistry.parse_order ("{}")) ==
        "catalog,genres,franchises,tags,home");
    assert (string.joinv (",", Kitsune.NavbarRegistry.parse_order (
        "[\"tags\",\"tags\",\"unknown\",7,\"catalog\"]")) == "tags,catalog");
    assert (string.joinv (",", Kitsune.NavbarRegistry.parse_order ("[]")) == "catalog");
    assert (string.joinv (",", Kitsune.NavbarRegistry.parse_order (
        "[\"unknown\",false]")) == "catalog");

    assert (string.joinv (",", Kitsune.SearchResults.parse_category_order ("[not json")) ==
        "anime,genres,franchises,tags");
    assert (string.joinv (",", Kitsune.SearchResults.parse_category_order ("{}")) ==
        "anime,genres,franchises,tags");
    assert (string.joinv (",", Kitsune.SearchResults.parse_category_order (
        "[\"tags\",\"tags\",\"unknown\",7,\"anime\"]")) == "tags,anime");
    assert (Kitsune.SearchResults.parse_category_order ("[]").length == 0);
    assert (Kitsune.SearchResults.parse_category_order (
        "[\"unknown\",false]").length == 0);

    var settings = category_settings ("[\"franchises\",\"anime\"]");
    assert (string.joinv (",", Kitsune.SearchResults.ordered_categories (settings)) ==
        "franchises,anime");
    assert (string.joinv (",", Kitsune.SearchResults.ordered_categories (null)) ==
        "anime,genres,franchises,tags");
}

private void test_order_controller_nonempty_fallback () {
    var navbar = new Kitsune.PreferenceOrderRows (
        Kitsune.PreferenceOrderKind.NAVBAR, "[]");
    assert (string.joinv (",", navbar.visible_ids) == "catalog");
    assert (string.joinv (",", navbar.ordered_ids) == "catalog,genres,franchises,tags,home");

    var search = new Kitsune.PreferenceOrderRows (
        Kitsune.PreferenceOrderKind.SEARCH_CATEGORIES, "[]");
    assert (string.joinv (",", search.ordered_ids) == "anime,genres,franchises,tags");
    assert (string.joinv (",", search.visible_ids) == "anime");
}

private void test_order_nondefault_raw () {
    var search = new Kitsune.PreferenceOrderRows (
        Kitsune.PreferenceOrderKind.SEARCH_CATEGORIES, "[\"tags\",\"anime\"]");
    assert (string.joinv (",", search.ordered_ids) == "tags,anime,genres,franchises");
    assert (string.joinv (",", search.visible_ids) == "tags,anime");
    assert (search.serialize () == "[\"tags\",\"anime\"]");
}

private void test_order_hidden_insertion () {
    var rows = new Kitsune.PreferenceOrderRows (
        Kitsune.PreferenceOrderKind.NAVBAR, "[\"franchises\"]");
    assert (string.joinv (",", rows.visible_ids) == "franchises");
    assert (string.joinv (",", rows.ordered_ids) == "franchises,catalog,genres,tags,home");
    assert (rows.move ("franchises", 1));
    assert (string.joinv (",", rows.ordered_ids) == "catalog,franchises,genres,tags,home");
    assert (string.joinv (",", rows.visible_ids) == "franchises");
    assert (rows.set_visible ("catalog", true));
    assert (string.joinv (",", rows.visible_ids) == "catalog,franchises");
    // Re-showing an already visible id is a no-op.
    assert (!rows.set_visible ("catalog", true));
}

private void test_order_move_and_drop () {
    var rows = new Kitsune.PreferenceOrderRows (
        Kitsune.PreferenceOrderKind.NAVBAR, "[]");
    // The only visible tab is Catalog. Hidden tabs can still be reordered.
    assert (rows.move ("tags", -3));
    assert (string.joinv (",", rows.ordered_ids) == "tags,catalog,genres,franchises,home");
    assert (string.joinv (",", rows.visible_ids) == "catalog");
    // Out-of-range and no-op moves fail.
    assert (!rows.move ("tags", 5));
    assert (!rows.move ("tags", 0));
    assert (!rows.move ("nope", 1));

    var drop_rows = new Kitsune.PreferenceOrderRows (
        Kitsune.PreferenceOrderKind.NAVBAR, "[]");
    assert (!drop_rows.drop ("tags", "catalog", false));
    assert (string.joinv (",", drop_rows.ordered_ids) == "catalog,genres,franchises,tags,home");
    assert (string.joinv (",", drop_rows.visible_ids) == "catalog");
    assert (!drop_rows.drop ("tags", "catalog", true));
    assert (!drop_rows.drop ("nope", "catalog", true));

    var successful = new Kitsune.PreferenceOrderRows (
        Kitsune.PreferenceOrderKind.NAVBAR, "");
    assert (successful.drop ("tags", "catalog", false));
    assert (string.joinv (",", successful.ordered_ids) == "tags,catalog,genres,franchises,home");
    assert (successful.drop ("catalog", "franchises", true));
    assert (string.joinv (",", successful.ordered_ids) == "tags,genres,franchises,catalog,home");
}

private void test_order_last_visible_protection () {
    var rows = new Kitsune.PreferenceOrderRows (
        Kitsune.PreferenceOrderKind.NAVBAR, "[\"catalog\"]");
    assert (!rows.set_visible ("catalog", false));
    assert (string.joinv (",", rows.visible_ids) == "catalog");
    assert (!rows.set_visible ("nope", false));
    assert (!rows.set_visible ("tags", false));
    assert (string.joinv (",", rows.visible_ids) == "catalog");
}

private void test_order_serialize () {
    var navbar = new Kitsune.PreferenceOrderRows (
        Kitsune.PreferenceOrderKind.NAVBAR, "[\"tags\",\"catalog\"]");
    assert (navbar.serialize () == "[\"tags\",\"catalog\"]");
    assert (Kitsune.SearchResults.serialize_category_order (
        { "tags", "unknown", "anime", "tags" }) == "[\"tags\",\"anime\",\"tags\"]");

    var search = new Kitsune.PreferenceOrderRows (
        Kitsune.PreferenceOrderKind.SEARCH_CATEGORIES, "");
    assert (string.joinv (",", search.ordered_ids) == "anime,genres,franchises,tags");
    assert (string.joinv (",", search.visible_ids) == "anime,genres,franchises,tags");
    assert (search.set_visible ("anime", false));
    assert (string.joinv (",", search.visible_ids) == "genres,franchises,tags");
    assert (search.serialize () == "[\"genres\",\"franchises\",\"tags\"]");
    assert (search.move ("genres", 1));
    assert (string.joinv (",", search.ordered_ids) == "anime,franchises,genres,tags");
    assert (string.joinv (",", search.visible_ids) == "franchises,genres,tags");
    assert (search.serialize () == "[\"franchises\",\"genres\",\"tags\"]");
    assert (!search.drop ("anime", "genres", true));
}

private void test_order_search_last_visible_fallback () {
    var rows = new Kitsune.PreferenceOrderRows (
        Kitsune.PreferenceOrderKind.SEARCH_CATEGORIES, "[\"tags\"]");
    assert (rows.set_visible ("tags", false));
    assert (string.joinv (",", rows.visible_ids) == "anime");
    assert (rows.serialize () == "[\"anime\"]");
    assert (!rows.set_visible ("anime", false));

    var navbar = new Kitsune.PreferenceOrderRows (
        Kitsune.PreferenceOrderKind.NAVBAR, "[\"tags\"]");
    assert (navbar.set_visible ("tags", false));
    assert (string.joinv (",", navbar.visible_ids) == "catalog");
    assert (navbar.serialize () == "[\"catalog\"]");
}

// --- P2-B native preferences dialog ----------------------------------------

private T pref_widget<T> (Kitsune.PreferencesWindow dialog, string title) {
    string id;
    switch (title) {
        case "": id = "style_toggle"; break;
        case "Mobile Mode": id = "mobile_enabled_row"; break;
        case "Glass Effect": id = "glass_effect_row"; break;
        case "Color Points": id = "color_points_row"; break;
        case "Fade Duration": id = "fade_duration_row"; break;
        case "Blur Unwatched": id = "blur_unwatched_row"; break;
        case "Close Button": id = "close_button_row"; break;
        case "Rotate Button": id = "rotate_button_row"; break;
        case "Preferred Quality": id = "quality_row"; break;
        case "Default Volume": id = "volume_row"; break;
        case "From watch activity": id = "auto_watch_events_row"; break;
        case "Idle timer": id = "auto_idle_scan_row"; break;
        case "Tags View": id = "tags_mode_row"; break;
        case "Sync mobile with desktop": id = "navbar_sync_row"; break;
        case "Expanded menu style": id = "navbar_sheet_style_row"; break;
        case "Show 18+ confirmation": id = "adult_warning_row"; break;
        case "Accent Colors Settings": id = "accent_group"; break;
        case "Native Playback": id = "native_playback_group"; break;
        case "Native Tags": id = "native_tags_group"; break;
        case "Native Search": id = "native_search_group"; break;
        case "Posters": id = "cache_size_row"; break;
        case "Episode Previews": id = "preview_size_row"; break;
        case "Releases": id = "release_size_row"; break;
        case "Search Index": id = "search_size_row"; break;
        case "Watch Progress": id = "watch_size_row"; break;
        case "Tags and Favorites": id = "tags_size_row"; break;
        default: assert_not_reached ();
    }
    var widget = dialog.get_template_child (typeof (Kitsune.PreferencesWindow), id);
    assert (widget != null);
    return (T) widget;
}

private Gtk.Widget? pref_find_type_in (Gtk.Widget root, GLib.Type type) {
    if (root.get_type ().is_a (type)) {
        return root;
    }
    for (var child = root.get_first_child (); child != null;
         child = child.get_next_sibling ()) {
        var found = pref_find_type_in (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button pref_clear_button (Kitsune.PreferencesWindow dialog, string title) {
    var row = pref_widget<Adw.ActionRow> (dialog, title);
    var button = pref_find_type_in (row, typeof (Gtk.Button)) as Gtk.Button;
    assert (button != null);
    return button;
}

private Adw.AlertDialog? pref_alert_in (Gtk.Widget root) {
    var dialog = root as Adw.AlertDialog;
    if (dialog != null && dialog.visible) {
        return dialog;
    }
    for (var child = root.get_first_child (); child != null;
         child = child.get_next_sibling ()) {
        var found = pref_alert_in (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Adw.AlertDialog? pref_alert (Gtk.Window host) {
    var found = pref_alert_in (host);
    if (found != null) {
        return found;
    }
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        found = pref_alert_in (toplevel);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private bool pref_spin_until_alert (Gtk.Window host) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (pref_alert (host) == null) {
        if (timer.elapsed () > 2.0) {
            return false;
        }
        GLib.MainContext.default ().iteration (false);
    }
    return true;
}

private class PreferencesFixture : Object {
    public string directory;
    public GLib.Settings settings;
    public Kitsune.Library library;
    public Kitsune.PreferencesWindow dialog;
    public Gtk.Window host;
    public string[] toasts = {};

    public PreferencesFixture (bool seed = false, Kitsune.LibraryWriter? writer = null) {
        directory = temp_directory ("kitsune-p2b-preferences");
        settings = make_settings ();
        try {
            var paths = Kitsune.StoragePaths.for_profile (
                GLib.Path.build_filename (directory, "data"),
                GLib.Path.build_filename (directory, "cache"), "profile");
            paths.data_dir.make_directory_with_parents ();
            paths.cache_dir.make_directory_with_parents ();
            library = new Kitsune.Library (paths, writer);
            if (seed) {
                seed_preferences_storage (library);
            }
            var posters = new Kitsune.ImageLoader (paths.cache_dir.get_child ("posters"));
            var previews = new Kitsune.ImageLoader (paths.cache_dir.get_child ("previews"));
            dialog = new Kitsune.PreferencesWindow (settings, library, posters, previews);
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("%s", error.message);
            assert_not_reached ();
        }
        dialog.toast_requested.connect ((toast) => { toasts += toast.title; });
        host = new Gtk.Window ();
        host.present ();
        dialog.present (host);
    }

    public void cleanup () {
        dialog.close ();
        host.close ();
        remove_tree (directory);
    }
}

private void seed_preferences_storage (Kitsune.Library library) {
    try {
        var posters = library.paths.cache_dir.get_child ("posters");
        var previews = library.paths.cache_dir.get_child ("previews");
        posters.make_directory_with_parents ();
        previews.make_directory_with_parents ();
        // Use the same on-disk key shape as ImageLoader.disk_name().
        write_file (posters.get_child ("0123456789abcdef.jpg"), "poster");
        write_file (previews.get_child ("abcdef0123456789.jpg"), "preview");
        var raw = new Json.Node (Json.NodeType.OBJECT);
        var object = new Json.Object ();
        object.set_int_member ("id", 42);
        object.set_string_member ("name", "Fixture");
        raw.set_object (object);
        library.release_cache.save (42, raw);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    assert (library.save_position (42, 1.0, 30.0, "episode"));
    assert (library.toggle_favorite (42));
}

private void test_native_settings_roundtrips () {
    var settings = make_settings ();
    settings.set_string ("release-page-style", "accent");
    settings.set_boolean ("accent-mobile-enabled", true);
    settings.set_boolean ("accent-glass-effect", true);
    settings.set_int ("accent-color-points", 6);
    settings.set_int ("accent-fade-duration", 3000);
    settings.set_boolean ("blur-unwatched-episodes", false);
    settings.set_boolean ("player-show-close-button", false);
    settings.set_boolean ("player-show-rotate-button", true);
    settings.set_string ("preferred-quality", "720");
    settings.set_double ("volume", 0.35);
    settings.set_boolean ("auto-collections-watch-events", false);
    settings.set_boolean ("auto-collections-idle-scan", false);
    settings.set_string ("tags-view-mode", "list");
    settings.set_boolean ("navbar-sync", true);
    settings.set_string ("navbar-sheet-style", "list");
    settings.set_boolean ("adult-warning-disabled", true);

    string directory = temp_directory ("kitsune-p2b-bindings");
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "profile");
        var library = new Kitsune.Library (paths);
        var posters = new Kitsune.ImageLoader (paths.cache_dir.get_child ("posters"));
        var previews = new Kitsune.ImageLoader (paths.cache_dir.get_child ("previews"));
        var dialog = new Kitsune.PreferencesWindow (settings, library, posters, previews);
        assert (pref_widget<Adw.ToggleGroup> (dialog, "").active_name == "accent");
        assert (pref_widget<Adw.SwitchRow> (dialog, "Mobile Mode").active);
        assert (pref_widget<Adw.SwitchRow> (dialog, "Glass Effect").active);
        assert (pref_widget<Adw.SpinRow> (dialog, "Color Points").value == 6.0);
        assert (pref_widget<Adw.SpinRow> (dialog, "Fade Duration").value == 3000.0);
        assert (!pref_widget<Adw.SwitchRow> (dialog, "Blur Unwatched").active);
        assert (!pref_widget<Adw.SwitchRow> (dialog, "Close Button").active);
        assert (pref_widget<Adw.SwitchRow> (dialog, "Rotate Button").active);
        assert (pref_widget<Adw.ComboRow> (dialog, "Preferred Quality").selected == 1);
        assert (pref_widget<Adw.SpinRow> (dialog, "Default Volume").value == 0.35);
        assert (!pref_widget<Adw.SwitchRow> (dialog, "From watch activity").active);
        assert (!pref_widget<Adw.SwitchRow> (dialog, "Idle timer").active);
        assert (pref_widget<Adw.ComboRow> (dialog, "Tags View").selected == 1);
        assert (pref_widget<Adw.SwitchRow> (dialog, "Sync mobile with desktop").active);
        assert (pref_widget<Adw.ComboRow> (dialog, "Expanded menu style").selected == 1);
        assert (!pref_widget<Adw.SwitchRow> (dialog, "Show 18+ confirmation").active);
        assert (pref_widget<Adw.PreferencesGroup> (dialog, "Accent Colors Settings").visible);
        assert (pref_widget<Adw.PreferencesGroup> (dialog, "Native Playback").visible);
        assert (pref_widget<Adw.ComboRow> (dialog, "Preferred Quality").visible);
        assert (pref_widget<Adw.SpinRow> (dialog, "Default Volume").visible);
        assert (pref_widget<Adw.PreferencesGroup> (dialog, "Native Tags").visible);
        assert (pref_widget<Adw.ComboRow> (dialog, "Tags View").visible);
        assert (pref_widget<Adw.PreferencesGroup> (dialog, "Native Search").visible);
        assert (pref_widget<Adw.ActionRow> (dialog, "Search Index").visible);
        var style_label = dialog.get_template_child (typeof (Kitsune.PreferencesWindow),
            "style_description") as Gtk.Label;
        assert (style_label.label.contains ("Gradient"));

        pref_widget<Adw.ToggleGroup> (dialog, "").active_name = "classic";
        pref_widget<Adw.SwitchRow> (dialog, "Mobile Mode").active = false;
        pref_widget<Adw.SwitchRow> (dialog, "Glass Effect").active = false;
        pref_widget<Adw.SpinRow> (dialog, "Color Points").value = 2;
        pref_widget<Adw.SpinRow> (dialog, "Fade Duration").value = 100;
        pref_widget<Adw.SwitchRow> (dialog, "Blur Unwatched").active = true;
        pref_widget<Adw.SwitchRow> (dialog, "Close Button").active = true;
        pref_widget<Adw.SwitchRow> (dialog, "Rotate Button").active = false;
        pref_widget<Adw.ComboRow> (dialog, "Preferred Quality").selected = 2;
        pref_widget<Adw.SpinRow> (dialog, "Default Volume").value = 0.8;
        pref_widget<Adw.SwitchRow> (dialog, "From watch activity").active = true;
        pref_widget<Adw.SwitchRow> (dialog, "Idle timer").active = true;
        pref_widget<Adw.ComboRow> (dialog, "Tags View").selected = 0;
        pref_widget<Adw.SwitchRow> (dialog, "Sync mobile with desktop").active = false;
        pref_widget<Adw.ComboRow> (dialog, "Expanded menu style").selected = 0;
        pref_widget<Adw.SwitchRow> (dialog, "Show 18+ confirmation").active = true;

        assert (settings.get_string ("release-page-style") == "classic");
        assert (!settings.get_boolean ("accent-mobile-enabled"));
        assert (!settings.get_boolean ("accent-glass-effect"));
        assert (settings.get_int ("accent-color-points") == 2);
        assert (settings.get_int ("accent-fade-duration") == 100);
        assert (settings.get_boolean ("blur-unwatched-episodes"));
        assert (settings.get_boolean ("player-show-close-button"));
        assert (!settings.get_boolean ("player-show-rotate-button"));
        assert (settings.get_string ("preferred-quality") == "480");
        assert (settings.get_double ("volume") == 0.8);
        assert (settings.get_boolean ("auto-collections-watch-events"));
        assert (settings.get_boolean ("auto-collections-idle-scan"));
        assert (settings.get_string ("tags-view-mode") == "cards");
        assert (!settings.get_boolean ("navbar-sync"));
        assert (settings.get_string ("navbar-sheet-style") == "grid");
        assert (!settings.get_boolean ("adult-warning-disabled"));
        assert (!pref_widget<Adw.PreferencesGroup> (dialog, "Accent Colors Settings").visible);
        assert (style_label.label.contains ("Standard"));

        settings.set_string ("preferred-quality", "1080");
        settings.set_string ("tags-view-mode", "list");
        settings.set_string ("navbar-sheet-style", "list");
        settings.set_string ("release-page-style", "accent");
        settings.set_boolean ("adult-warning-disabled", true);
        assert (pref_widget<Adw.ComboRow> (dialog, "Preferred Quality").selected == 0);
        assert (pref_widget<Adw.ComboRow> (dialog, "Tags View").selected == 1);
        assert (pref_widget<Adw.ComboRow> (dialog, "Expanded menu style").selected == 1);
        assert (pref_widget<Adw.ToggleGroup> (dialog, "").active_name == "accent");
        assert (!pref_widget<Adw.SwitchRow> (dialog, "Show 18+ confirmation").active);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    remove_tree (directory);
}

private void test_native_only_template_defaults () {
    var data = GLib.resources_lookup_data ("/net/armatik/Kitsune/preferences_window.ui",
        GLib.ResourceLookupFlags.NONE).get_data ();
    string xml = ((string) data).substring (0, data.length);
    string[] ids = {
        "native_playback_group", "quality_row", "volume_row",
        "native_tags_group", "tags_mode_row", "native_search_group", "search_size_row"
    };
    foreach (var id in ids) {
        string marker = "id=\"" + id + "\"";
        int start = xml.index_of (marker);
        assert (start >= 0);
        int end = xml.index_of ("</object>", start);
        assert (end > start);
        assert (xml.substring (start, end - start).contains (
            "<property name=\"visible\">false</property>"));
    }
}

private void test_native_storage_counts_and_cache_clears () {
    var fixture = new PreferencesFixture (true);
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Posters").subtitle.has_prefix ("1 — "));
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Episode Previews").subtitle.has_prefix ("1 — "));
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Releases").subtitle.has_prefix ("1 — "));
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Search Index").subtitle.has_prefix ("1 — "));
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Watch Progress").subtitle.has_prefix ("1 — "));
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Tags and Favorites").subtitle.has_prefix ("6 — "));

    pref_clear_button (fixture.dialog, "Posters").clicked ();
    pref_clear_button (fixture.dialog, "Episode Previews").clicked ();
    pref_clear_button (fixture.dialog, "Releases").clicked ();
    pref_clear_button (fixture.dialog, "Search Index").clicked ();
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Posters").subtitle == "0 — 0 B");
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Episode Previews").subtitle == "0 — 0 B");
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Releases").subtitle == "0 — 0 B");
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Search Index").subtitle.has_prefix ("0 — "));
    assert (fixture.library.release_cache.get_count () == 0);
    assert (fixture.library.search_index.get_count () == 0);
    assert (fixture.toasts.length == 4);
    foreach (var toast in fixture.toasts) {
        assert (!toast.down ().contains ("failed"));
    }
    assert (pref_alert (fixture.host) == null);
    fixture.cleanup ();
}

private void test_native_public_pages_usage_and_clear () {
    var f = new PreferencesFixture (true);
    try {
        var root = f.library.paths.cache_dir.get_child ("public-v1");
        foreach (string kind in new string[] {"catalog", "search"}) {
            var directory = root.get_child (kind);
            directory.make_directory_with_parents ();
            write_file (directory.get_child (string.nfill (64, 'a') + ".json"), "data");
            write_file (directory.get_child (string.nfill (64, 'x') + ".json"), "unrelated");
            directory.get_child (string.nfill (64, 'b') + ".json").make_symbolic_link (
                directory.get_child (string.nfill (64, 'x') + ".json").get_path ());
            directory.get_child ("nested").make_directory ();
            write_file (directory.resolve_relative_path ("nested/42.json"), "unrelated");
        }
        // A successful clear refreshes the other rows as well.
        var unknown = f.library.paths.cache_dir.resolve_relative_path ("posters/unrelated.jpg");
        write_file (unknown, "keep");
        pref_clear_button (f.dialog, "Posters").clicked ();
        assert (unknown.query_exists ());
        assert (pref_widget<Adw.ActionRow> (f.dialog, "Posters").subtitle == "0 — 0 B");
        var row = pref_widget<Adw.ActionRow> (f.dialog, "Releases");
        assert (row.subtitle == Kitsune.StorageUsage.format_usage (1, f.library.release_cache.get_size () + 8));
        pref_clear_button (f.dialog, "Releases").clicked ();
        assert (row.subtitle == "0 — 0 B");
        assert (f.library.release_cache.get_count () == 0);
        foreach (string kind in new string[] {"catalog", "search"}) {
            var directory = root.get_child (kind);
            assert (!directory.get_child (string.nfill (64, 'a') + ".json").query_exists ());
            assert (directory.get_child (string.nfill (64, 'x') + ".json").query_exists ());
            assert (directory.get_child (string.nfill (64, 'b') + ".json").query_exists ());
            assert (directory.resolve_relative_path ("nested/42.json").query_exists ());
        }
        assert (f.library.positions.get_position (42, 1) == 30);
        assert (f.library.is_favorited (42));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
    f.cleanup ();
}

private void test_native_clear_refuses_linked_scopes () {
    var f = new PreferencesFixture ();
    try {
        var cache = f.library.paths.cache_dir;
        var outside = f.library.paths.data_dir;
        var outside_pages = outside.get_child ("catalog");
        outside_pages.make_directory ();
        var page = outside_pages.get_child (string.nfill (64, 'a') + ".json");
        write_file (page, "keep");
        var root = cache.get_child ("public-v1");
        root.make_symbolic_link (outside.get_path ());
        var linked = cache.get_child ("posters");
        linked.make_symbolic_link (outside_pages.get_path ());
        pref_clear_button (f.dialog, "Releases").clicked ();
        pref_clear_button (f.dialog, "Posters").clicked ();
        assert (page.query_exists ());
        assert (f.toasts.length == 2 && f.toasts[0].down ().contains ("failed") &&
            f.toasts[1].down ().contains ("failed"));
        root.delete ();
        linked.delete ();
        root.make_directory ();
        var search = root.get_child ("search");
        search.make_symbolic_link (outside_pages.get_path ());
        pref_clear_button (f.dialog, "Releases").clicked ();
        assert (page.query_exists ());
        assert (f.toasts.length == 3 && f.toasts[2].down ().contains ("failed"));
        search.delete ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
    f.cleanup ();
}

private void test_native_positions_confirmation_cancel_failure_success () {
    var writer = new ClearRecordingWriter ();
    var fixture = new PreferencesFixture (true, writer);
    var positions = fixture.library.paths.data_dir.get_child ("watch_positions.json");
    string before = read_file_or_sentinel (positions);

    pref_clear_button (fixture.dialog, "Watch Progress").clicked ();
    assert (pref_spin_until_alert (fixture.host));
    GLib.Signal.emit_by_name (pref_alert (fixture.host), "response", "cancel");
    assert (read_file_or_sentinel (positions) == before);
    assert (fixture.toasts.length == 0);

    writer.accept = false;
    pref_clear_button (fixture.dialog, "Watch Progress").clicked ();
    assert (pref_spin_until_alert (fixture.host));
    GLib.Signal.emit_by_name (pref_alert (fixture.host), "response", "confirm");
    assert (read_file_or_sentinel (positions) == before);
    assert (fixture.toasts.length == 1);
    assert (fixture.toasts[0].down ().contains ("failed"));

    writer.accept = true;
    pref_clear_button (fixture.dialog, "Watch Progress").clicked ();
    assert (pref_spin_until_alert (fixture.host));
    GLib.Signal.emit_by_name (pref_alert (fixture.host), "response", "confirm");
    assert (fixture.library.positions.snapshot ().size == 0);
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Watch Progress").subtitle == "0 — 0 B");
    assert (fixture.toasts.length == 2);
    assert (!fixture.toasts[1].down ().contains ("failed"));
    fixture.cleanup ();
}

private void test_native_tags_confirmation () {
    var fixture = new PreferencesFixture (true);
    assert (fixture.library.is_favorited (42));
    pref_clear_button (fixture.dialog, "Tags and Favorites").clicked ();
    assert (pref_spin_until_alert (fixture.host));
    GLib.Signal.emit_by_name (pref_alert (fixture.host), "response", "cancel");
    assert (fixture.library.is_favorited (42));
    assert (fixture.toasts.length == 0);

    pref_clear_button (fixture.dialog, "Tags and Favorites").clicked ();
    assert (pref_spin_until_alert (fixture.host));
    GLib.Signal.emit_by_name (pref_alert (fixture.host), "response", "confirm");
    assert (!fixture.library.is_favorited (42));
    assert (fixture.toasts.length == 1);
    assert (!fixture.toasts[0].down ().contains ("failed"));
    fixture.cleanup ();
}

private void test_native_clear_failure_does_not_refresh_or_report_success () {
    var fixture = new PreferencesFixture (true);
    var posters = fixture.library.paths.cache_dir.get_child ("posters");
    string before = pref_widget<Adw.ActionRow> (fixture.dialog, "Posters").subtitle;
    assert (before.has_prefix ("1 — "));
    try {
        posters.get_child ("0123456789abcdef.jpg").delete ();
        posters.delete ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    write_file (posters, "not-a-directory");
    pref_clear_button (fixture.dialog, "Posters").clicked ();
    assert (posters.query_exists ());
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Posters").subtitle == before);
    assert (fixture.toasts.length == 1);
    assert (fixture.toasts[0].down ().contains ("failed"));
    fixture.cleanup ();
}

private void test_native_release_and_search_failures_preserve_counts () {
    var releases_fixture = new PreferencesFixture (true);
    string releases_before = pref_widget<Adw.ActionRow> (
        releases_fixture.dialog, "Releases").subtitle;
    var index = releases_fixture.library.paths.cache_dir.get_child ("index.json");
    try {
        index.delete ();
        index.make_directory_with_parents ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    pref_clear_button (releases_fixture.dialog, "Releases").clicked ();
    assert (pref_widget<Adw.ActionRow> (releases_fixture.dialog, "Releases").subtitle == releases_before);
    assert (releases_fixture.toasts.length == 1);
    assert (releases_fixture.toasts[0].down ().contains ("failed"));
    releases_fixture.cleanup ();

    var search_fixture = new PreferencesFixture (true);
    string search_before = pref_widget<Adw.ActionRow> (
        search_fixture.dialog, "Search Index").subtitle;
    index = search_fixture.library.paths.cache_dir.get_child ("index.json");
    try {
        index.delete ();
        index.make_directory_with_parents ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    pref_clear_button (search_fixture.dialog, "Search Index").clicked ();
    assert (pref_widget<Adw.ActionRow> (search_fixture.dialog, "Search Index").subtitle == search_before);
    assert (search_fixture.toasts.length == 1);
    assert (search_fixture.toasts[0].down ().contains ("failed"));
    search_fixture.cleanup ();
}

private void test_native_tags_failure_preserves_changed_counts () {
    var writer = new ClearRecordingWriter ();
    var fixture = new PreferencesFixture (true, writer);
    string before = pref_widget<Adw.ActionRow> (fixture.dialog, "Tags and Favorites").subtitle;
    assert (fixture.library.create_tag ("Another", "emoji", "*") != null);
    assert (fixture.library.tags_snapshot ().size == 7);
    writer.accept = false;
    pref_clear_button (fixture.dialog, "Tags and Favorites").clicked ();
    assert (pref_spin_until_alert (fixture.host));
    GLib.Signal.emit_by_name (pref_alert (fixture.host), "response", "confirm");
    assert (fixture.library.tags_snapshot ().size == 7);
    assert (pref_widget<Adw.ActionRow> (fixture.dialog, "Tags and Favorites").subtitle == before);
    assert (fixture.toasts.length == 1);
    assert (fixture.toasts[0].down ().contains ("failed"));
    fixture.cleanup ();
}

private Gtk.ListBox pref_order_list (Kitsune.PreferencesWindow dialog, string id) {
    return dialog.get_template_child (typeof (Kitsune.PreferencesWindow), id) as Gtk.ListBox;
}

private string[] pref_order_titles (Gtk.ListBox list) {
    string[] titles = {};
    for (int index = 0; ; index++) {
        var row = list.get_row_at_index (index) as Adw.ActionRow;
        if (row == null) {
            break;
        }
        titles += row.title;
    }
    return titles;
}

private Gtk.Switch pref_order_switch (Gtk.ListBox list, int index) {
    var row = list.get_row_at_index (index);
    var toggle = pref_find_type_in (row, typeof (Gtk.Switch)) as Gtk.Switch;
    assert (toggle != null);
    return toggle;
}

private Gtk.Button pref_order_button (Gtk.ListBox list, int index, string tooltip) {
    var row = list.get_row_at_index (index);
    var button = pref_find_type_in (row, typeof (Gtk.Button)) as Gtk.Button;
    while (button != null && button.tooltip_text != tooltip) {
        button = button.get_next_sibling () as Gtk.Button;
    }
    if (button == null) {
        Gtk.Widget[] stack = { row };
        for (int pos = 0; pos < stack.length && button == null; pos++) {
            for (var child = stack[pos].get_first_child (); child != null;
                 child = child.get_next_sibling ()) {
                var candidate = child as Gtk.Button;
                if (candidate != null && candidate.tooltip_text == tooltip) {
                    button = candidate;
                    break;
                }
                stack += child;
            }
        }
    }
    assert (button != null);
    return button;
}

private Gtk.DropTarget pref_drop_target (Gtk.ListBox list, int index) {
    var controllers = list.get_row_at_index (index).observe_controllers ();
    for (uint pos = 0; pos < controllers.get_n_items (); pos++) {
        var target = controllers.get_item (pos) as Gtk.DropTarget;
        if (target != null) {
            return target;
        }
    }
    assert_not_reached ();
}

private void emit_pref_drop (Gtk.ListBox list, int index, string source, bool after) {
    var target = pref_drop_target (list, index);
    bool accepted = false;
    GLib.Value value = GLib.Value (typeof (string));
    value.set_string (source);
    double y = after ? double.max (1.0, list.get_row_at_index (index).get_height ()) : 0.0;
    GLib.Signal.emit_by_name (target, "drop", value, 0.0, y, out accepted);
    assert (accepted);
}

private void test_native_order_rows_visibility_and_external_changes () {
    var fixture = new PreferencesFixture ();
    var desktop = pref_order_list (fixture.dialog, "navbar_desktop_list");
    var mobile = pref_order_list (fixture.dialog, "navbar_mobile_list");
    var search = pref_order_list (fixture.dialog, "search_categories_list");
    assert (string.joinv (",", pref_order_titles (desktop)) ==
        "Home,Catalog,Genres,Franchises,Favorites and Tags");
    assert (pref_order_titles (mobile).length == 5);
    assert (string.joinv (",", pref_order_titles (search)) ==
        "Anime,Genres,Franchises,Tags");
    for (int index = 0; index < 4; index++) {
        assert (pref_order_switch (desktop, index).active);
        assert (pref_order_switch (mobile, index).active);
        assert (pref_order_switch (search, index).active);
    }

    assert (pref_order_switch (desktop, 4).active && pref_order_switch (mobile, 4).active);
    pref_order_switch (desktop, 2).active = false;
    assert (fixture.settings.get_string ("navbar-desktop") ==
        "[\"home\",\"catalog\",\"franchises\",\"tags\"]");
    pref_order_switch (search, 0).active = false;
    assert (fixture.settings.get_string ("search-category-order") ==
        "[\"genres\",\"franchises\",\"tags\"]");

    fixture.settings.set_string ("navbar-desktop", "[\"tags\"]");
    assert (string.joinv (",", pref_order_titles (desktop)) ==
        "Favorites and Tags,Catalog,Genres,Franchises,Home");
    assert (pref_order_switch (desktop, 0).active);
    assert (!pref_order_switch (desktop, 1).active);
    fixture.settings.set_string ("search-category-order", "[\"tags\",\"anime\"]");
    assert (pref_order_switch (search, 0).active);
    assert (pref_order_switch (search, 1).active);
    assert (!pref_order_switch (search, 2).active);
    assert (!pref_order_switch (search, 3).active);
    fixture.cleanup ();
}

private void test_native_order_move_drop_and_invalid_hidden () {
    var fixture = new PreferencesFixture ();
    var desktop = pref_order_list (fixture.dialog, "navbar_desktop_list");
    var mobile = pref_order_list (fixture.dialog, "navbar_mobile_list");
    // An explicitly saved pre-Home order must keep working, with Home hidden.
    fixture.settings.set_string ("navbar-desktop", "[\"catalog\",\"genres\",\"franchises\",\"tags\"]");
    fixture.settings.set_string ("navbar-mobile", "[\"catalog\",\"genres\",\"franchises\",\"tags\"]");
    assert (!pref_order_switch (desktop, 4).active);
    pref_order_button (desktop, 0, "Move Down").clicked ();
    emit_pref_drop (mobile, 1, "catalog", true);
    assert (fixture.settings.get_string ("navbar-desktop") ==
        "[\"genres\",\"catalog\",\"franchises\",\"tags\"]");
    assert (fixture.settings.get_string ("navbar-desktop") ==
        fixture.settings.get_string ("navbar-mobile"));
    pref_order_button (desktop, 1, "Move Up").clicked ();
    assert (fixture.settings.get_string ("navbar-desktop") ==
        "[\"catalog\",\"genres\",\"franchises\",\"tags\"]");

    fixture.settings.set_string ("navbar-mobile", "[\"catalog\",\"genres\",\"franchises\",\"tags\"]");
    var keyboard_button = pref_order_button (desktop, 1, "Move Up");
    assert (keyboard_button.can_focus && keyboard_button.focusable);
    assert (keyboard_button.get_accessible_role () == Gtk.AccessibleRole.BUTTON);
    keyboard_button.grab_focus ();
    assert (keyboard_button.is_focus ());
    keyboard_button.clicked ();
    emit_pref_drop (mobile, 0, "genres", false);
    assert (fixture.settings.get_string ("navbar-desktop") ==
        "[\"genres\",\"catalog\",\"franchises\",\"tags\"]");
    assert (fixture.settings.get_string ("navbar-desktop") ==
        fixture.settings.get_string ("navbar-mobile"));

    var stale = pref_drop_target (desktop, 0);
    fixture.settings.set_string ("navbar-desktop",
        "[\"tags\",\"catalog\",\"genres\",\"franchises\"]");
    string before_stale = fixture.settings.get_string ("navbar-desktop");
    bool stale_accepted = true;
    GLib.Value stale_value = GLib.Value (typeof (string));
    stale_value.set_string ("franchises");
    GLib.Signal.emit_by_name (stale, "drop", stale_value, 0.0, 1.0, out stale_accepted);
    assert (!stale_accepted);
    assert (fixture.settings.get_string ("navbar-desktop") == before_stale);

    fixture.settings.set_string ("navbar-desktop", "[\"catalog\"]");
    bool accepted = true;
    GLib.Value hidden_value = GLib.Value (typeof (string));
    hidden_value.set_string ("genres");
    GLib.Signal.emit_by_name (pref_drop_target (desktop, 0), "drop",
        hidden_value, 0.0, 0.0, out accepted);
    assert (!accepted);
    GLib.Value same_value = GLib.Value (typeof (string));
    same_value.set_string ("catalog");
    GLib.Signal.emit_by_name (pref_drop_target (desktop, 0), "drop",
        same_value, 0.0, 0.0, out accepted);
    assert (!accepted);
    assert (fixture.settings.get_string ("navbar-desktop") == "[\"catalog\"]");
    pref_order_switch (desktop, 0).active = false;
    assert (pref_order_switch (desktop, 0).active);
    fixture.cleanup ();
}

private void test_native_search_last_visible_and_mobile_sensitivity () {
    var fixture = new PreferencesFixture ();
    fixture.settings.set_string ("search-category-order", "[\"tags\"]");
    var search = pref_order_list (fixture.dialog, "search_categories_list");
    pref_order_switch (search, 0).active = false;
    assert (fixture.settings.get_string ("search-category-order") == "[\"anime\"]");
    assert (pref_order_switch (search, 0).active);
    pref_order_switch (search, 0).active = false;
    assert (fixture.settings.get_string ("search-category-order") == "[\"anime\"]");

    var sync = pref_widget<Adw.SwitchRow> (fixture.dialog, "Sync mobile with desktop");
    var group = fixture.dialog.get_template_child (typeof (Kitsune.PreferencesWindow),
        "navbar_mobile_group") as Adw.PreferencesGroup;
    fixture.settings.set_boolean ("navbar-sync", false);
    assert (!sync.active && group.sensitive);
    fixture.settings.set_boolean ("navbar-sync", true);
    assert (sync.active && !group.sensitive);
    fixture.cleanup ();
}

private void pref_drain () {
    var timer = new GLib.Timer ();
    timer.start ();
    while (timer.elapsed () < 0.1) {
        while (GLib.MainContext.default ().pending ()) {
            GLib.MainContext.default ().iteration (false);
        }
        GLib.Thread.usleep (1000);
    }
}

private void test_native_preferences_lifetime_and_disconnect () {
    string directory = temp_directory ("kitsune-p2b-lifetime");
    var settings = make_settings ();
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "profile");
        var library = new Kitsune.Library (paths);
        Kitsune.PreferencesWindow? dialog = new Kitsune.PreferencesWindow (
            settings, library,
            new Kitsune.ImageLoader (paths.cache_dir.get_child ("posters")),
            new Kitsune.ImageLoader (paths.cache_dir.get_child ("previews")));
        Gtk.Window? host = new Gtk.Window ();
        host.present ();
        dialog.present (host);
        Adw.ComboRow? old_quality = pref_widget<Adw.ComboRow> (dialog, "Preferred Quality");
        assert (old_quality.selected == 0);
        var reference = GLib.WeakRef (dialog);
        dialog.close ();
        host.destroy ();
        dialog.dispose ();
        dialog = null;
        host = null;
        pref_drain ();
        assert (reference.get () == null);

        dialog = new Kitsune.PreferencesWindow (settings, library,
            new Kitsune.ImageLoader (paths.cache_dir.get_child ("posters")),
            new Kitsune.ImageLoader (paths.cache_dir.get_child ("previews")));
        host = new Gtk.Window ();
        host.present ();
        dialog.present (host);
        var current_quality = pref_widget<Adw.ComboRow> (dialog, "Preferred Quality");
        reference = GLib.WeakRef (dialog);
        settings.set_string ("preferred-quality", "480");
        assert (current_quality.selected == 2);
        assert (old_quality.selected == 0);
        dialog.close ();
        host.destroy ();
        dialog.dispose ();
        dialog = null;
        host = null;
        current_quality = null;
        old_quality = null;
        pref_drain ();
        assert (reference.get () == null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    remove_tree (directory);
}

public int main (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();
    make_settings ();

    Test.add_func ("/preferences/byte-formatting", test_format_bytes);
    Test.add_func ("/preferences/usage-empty", test_usage_empty);
    Test.add_func ("/preferences/usage-populated", test_usage_populated);
    Test.add_func ("/preferences/scope-names", test_scope_names);
    Test.add_func ("/preferences/confirm-callback-once", test_confirm_callback_once);
    Test.add_func ("/preferences/cancel-no-callback", test_cancel_no_callback);
    Test.add_func ("/preferences/clear-positions-success", test_clear_positions_success);
    Test.add_func ("/preferences/clear-positions-cancelled", test_clear_positions_cancelled_no_byte_change);
    Test.add_func ("/preferences/clear-positions-blocked", test_clear_positions_blocked_states);
    Test.add_func ("/preferences/clear-positions-malformed-keys", test_clear_positions_malformed_keys);
    Test.add_func ("/preferences/clear-positions-episodeless-only", test_clear_positions_episodeless_only);
    Test.add_func ("/preferences/clear-positions-local-failure", test_clear_positions_local_failure);
    Test.add_func ("/preferences/clear-positions-empty", test_clear_positions_empty_noop);
    Test.add_func ("/preferences/clear-tags-success", test_clear_tags_success);
    Test.add_func ("/preferences/clear-tags-cancelled", test_clear_tags_cancelled_no_byte_change);
    Test.add_func ("/preferences/clear-tags-blocked", test_clear_tags_blocked_states);
    Test.add_func ("/preferences/clear-tags-local-failure", test_clear_tags_local_failure);
    Test.add_func ("/preferences/clear-tags-empty", test_clear_tags_empty_noop);
    Test.add_func ("/preferences/order-raw-codec", test_order_raw_codec);
    Test.add_func ("/preferences/order-controller-nonempty-fallback",
        test_order_controller_nonempty_fallback);
    Test.add_func ("/preferences/order-nondefault-raw", test_order_nondefault_raw);
    Test.add_func ("/preferences/order-hidden-insertion", test_order_hidden_insertion);
    Test.add_func ("/preferences/order-move-drop", test_order_move_and_drop);
    Test.add_func ("/preferences/order-last-visible-protection", test_order_last_visible_protection);
    Test.add_func ("/preferences/order-serialize", test_order_serialize);
    Test.add_func ("/preferences/order-search-last-visible-fallback",
        test_order_search_last_visible_fallback);
    Test.add_func ("/preferences/native-settings-roundtrips", test_native_settings_roundtrips);
    Test.add_func ("/preferences/native-only-template-defaults", test_native_only_template_defaults);
    Test.add_func ("/preferences/native-public-pages", test_native_public_pages_usage_and_clear);
    Test.add_func ("/preferences/native-linked-cache-scopes", test_native_clear_refuses_linked_scopes);
    Test.add_func ("/preferences/native-storage-counts-cache-clears",
        test_native_storage_counts_and_cache_clears);
    Test.add_func ("/preferences/native-positions-confirmation",
        test_native_positions_confirmation_cancel_failure_success);
    Test.add_func ("/preferences/native-tags-confirmation", test_native_tags_confirmation);
    Test.add_func ("/preferences/native-clear-failure",
        test_native_clear_failure_does_not_refresh_or_report_success);
    Test.add_func ("/preferences/native-release-search-failures",
        test_native_release_and_search_failures_preserve_counts);
    Test.add_func ("/preferences/native-tags-failure-counts",
        test_native_tags_failure_preserves_changed_counts);
    Test.add_func ("/preferences/native-order-visibility-external",
        test_native_order_rows_visibility_and_external_changes);
    Test.add_func ("/preferences/native-order-move-drop-invalid",
        test_native_order_move_drop_and_invalid_hidden);
    Test.add_func ("/preferences/native-search-fallback-mobile-sensitivity",
        test_native_search_last_visible_and_mobile_sensitivity);
    Test.add_func ("/preferences/native-lifetime-disconnect",
        test_native_preferences_lifetime_and_disconnect);

    return Test.run ();
}
