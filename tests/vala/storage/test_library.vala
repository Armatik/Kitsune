// SPDX-License-Identifier: GPL-3.0-or-later

// GMemorySettingsBackend is not bound in the glib-2.0 vapi; bind the public
// GIO constructor directly for the settings-gate test. The harness must pass
// -X -DG_SETTINGS_ENABLE_BACKEND for the gsettingsbackend.h declaration.
[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

private class RecordingWriter : Object, Kitsune.LibraryWriter {
    public string[] calls = {};
    public string[] timecode_values = {};
    public void favorite_added (int release_id) { calls += "fav+:%d".printf (release_id); }
    public void favorite_removed (int release_id) { calls += "fav-:%d".printf (release_id); }
    public void collection_added (int release_id, string api_type) { calls += "col+:%d:%s".printf (release_id, api_type); }
    public void collection_removed (int release_id, string api_type) { calls += "col-:%d:%s".printf (release_id, api_type); }
    public void collection_moved (int release_id, string from_api_type, string to_api_type) { calls += "move:%d:%s>%s".printf (release_id, from_api_type, to_api_type); }
    public void timecode_saved (int release_id, string episode_id, double position, bool is_watched) {
        calls += "tc:%d:%s".printf (release_id, episode_id);
        timecode_values += "%s:%s".printf (position.to_string (), is_watched.to_string ());
    }
}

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

private const string QUEUE_SENTINEL =
    "{\"version\":1,\"ops\":[{\"id\":\"op-1\",\"op\":\"future_operation\",\"release_id\":43,\"user_id\":7,\"payload\":{\"future_field\":\"preserve me\"},\"created_at\":1700000001.5,\"attempt_count\":0,\"next_retry_at\":0.0,\"last_error\":null}]}\n";

private Kitsune.Library make_library (string directory, RecordingWriter writer,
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

        // Collection mutual exclusion: planned -> watching evicts planned.
        assert (library.set_membership ("planned", 42, true));
        assert (library.set_membership ("watching", 42, true));
        var tags = library.tags_snapshot ();
        assert (tags != null);
        assert (tags.release_ids_for_tag ("planned").length == 0);
        assert (tags.release_ids_for_tag ("watching").length == 1);
        assert (writer.calls[writer.calls.length - 2] == "col-:42:PLANNED");
        assert (writer.calls[writer.calls.length - 1] == "col+:42:WATCHING");

        assert (library.move_collection (42, "watching", "watched"));
        assert (writer.calls[writer.calls.length - 1] == "move:42:WATCHING>WATCHED");

        // Queue ownership: Phase 3 never writes pending_ops.json.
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

        // mark-all: one positions write, auto move watching -> watched.
        int before = counting.writes;
        assert (library.mark_all_watched (two_episodes ()));
        assert (counting.writes == before + 2); // one positions batch + one tags move
        tags = library.tags_snapshot ();
        assert (tags.release_ids_for_tag ("watched").length == 1);
        assert (tags.release_ids_for_tag ("watching").length == 0);
        assert (library.positions.get_completed_count () == 2);

        // unmark-all removes positions, no auto action.
        assert (library.unmark_all (two_episodes ()));
        assert (library.positions.get_completed_count () == 0);
        assert (writer.timecode_values.length == 5);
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
    var settings = new GLib.Settings.with_backend ("net.armatik.Kitsune",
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

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/library/favorite-membership", test_library_favorite_and_membership);
    Test.add_func ("/library/positions-auto", test_library_positions_and_auto);
    Test.add_func ("/library/settings-gates", test_library_settings_gates);
    Test.add_func ("/library/idle-scan", test_library_idle_scan);
    Test.add_func ("/library/blocked-recovery", test_library_blocked_and_recovery);
    Test.add_func ("/library/create-delete-tag", test_library_create_and_delete_tag);
    Test.add_func ("/library/create-delete-blocked", test_library_create_blocked_when_corrupt);
    return Test.run ();
}
