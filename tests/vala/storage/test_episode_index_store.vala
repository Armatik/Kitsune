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

private const string RAW_RELEASE = """
{
  "id": 42,
  "episodes": [
    {"id": "episode-42-1", "ordinal": 1.0},
    {"id": "episode-42-2", "ordinal": 2.5},
    {"id": "", "ordinal": 3.0},
    {"id": "episode-no-ordinal"},
    {"ordinal": 4.0},
    "not-an-object",
    {"id": "episode-42-1", "ordinal": 9.0}
  ]
}
""";

private Json.Node parse_raw (string text) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (text);
        return parser.get_root ().copy ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private void test_index_missing_and_fixture () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "episode_index.json");
    var missing = Kitsune.EpisodeIndexStore.load (target);
    assert (missing.status == Kitsune.StorageStatus.MISSING);
    assert (missing.can_write && !missing.sync_blocked);
    assert (missing.snapshot.size == 0);

    StoreTest.copy_fixture ("episode-index-v1.json", target);
    var result = Kitsune.EpisodeIndexStore.load (target);
    assert (result.status == Kitsune.StorageStatus.READY);
    int release_id;
    double ordinal;
    var store = new Kitsune.EpisodeIndexStore (target);
    assert (store.lookup ("episode-42-1", out release_id, out ordinal));
    assert (release_id == 42 && ordinal == 1.0);
    assert (store.lookup ("episode-42-2", out release_id, out ordinal));
    assert (ordinal == 2.5);
    assert (!store.lookup ("missing", out release_id, out ordinal));
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_index_add_from_release_data () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "episode_index.json");
    var counting = new CountingOperations ();
    var store = new Kitsune.EpisodeIndexStore (target, new Kitsune.AtomicFileWriter (counting));
    try {
        assert (store.add_from_release_data (42, parse_raw (RAW_RELEASE)));
        assert (counting.writes == 1);
        int release_id;
        double ordinal;
        // Last write wins for the duplicated id; bad episodes skipped.
        assert (store.lookup ("episode-42-1", out release_id, out ordinal) && ordinal == 9.0);
        assert (store.lookup ("episode-42-2", out release_id, out ordinal) && ordinal == 2.5);
        assert (!store.lookup ("episode-no-ordinal", out release_id, out ordinal));
        assert (store.snapshot_size () == 2);

        // Ordinal must serialize as a JSON float: "1.0"/"9.0", never "1"/"9".
        var raw = StoreTest.read_file (target);
        var float_regex = new GLib.Regex ("\"ordinal\"\\s*:\\s*9\\.0");
        assert (float_regex.match (raw));
        var int_regex = new GLib.Regex ("\"ordinal\"\\s*:\\s*9(?![0-9.])");
        assert (!int_regex.match (raw));
        var root = StoreTest.parse_file (target).get_object ();
        assert (root.get_int_member ("version") == 1);

        // No valid episodes -> no write.
        int before = counting.writes;
        assert (!store.add_from_release_data (42, parse_raw ("{\"episodes\":[]}")));
        assert (!store.add_from_release_data (42, parse_raw ("{}")));
        assert (counting.writes == before);

        store.clear ();
        assert (!target.query_exists ());
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_index_unknown_version_and_corrupt () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "episode_index.json");
    StoreTest.copy_fixture ("episode-index-unknown-version.json", target);
    var unknown_bytes = StoreTest.read_file (target);
    var store = new Kitsune.EpisodeIndexStore (target);
    var result = Kitsune.EpisodeIndexStore.load (target);
    assert (result.status == Kitsune.StorageStatus.UNKNOWN_VERSION);
    assert (result.snapshot == null);
    assert (!result.can_write && result.sync_blocked);
    try {
        store.add_from_release_data (42, parse_raw (RAW_RELEASE));
        assert_not_reached ();
    } catch (GLib.Error error) {
        assert (error is GLib.IOError.PERMISSION_DENIED);
    }
    assert (StoreTest.read_file (target) == unknown_bytes);
    assert (StoreTest.children_with_prefix (directory, "episode_index.json.corrupt-").length == 0);

    StoreTest.write_file (target, "{broken json\n");
    var corrupt = Kitsune.EpisodeIndexStore.load (target);
    assert (corrupt.status == Kitsune.StorageStatus.CORRUPT && corrupt.sync_blocked);
    assert (StoreTest.children_with_prefix (directory, "episode_index.json.corrupt-").length == 1);
    var again = Kitsune.EpisodeIndexStore.load (target);
    assert (again.status == Kitsune.StorageStatus.CORRUPT && !again.can_write);
    assert (StoreTest.children_with_prefix (directory, "episode_index.json.corrupt-").length == 1);

    // Explicit recovery: fresh empty writable index, quarantine preserved.
    try {
        store.recover_empty ();
        var recovered = Kitsune.EpisodeIndexStore.load (target);
        assert (recovered.status == Kitsune.StorageStatus.READY);
        assert (recovered.can_write && !recovered.sync_blocked);
        assert (recovered.snapshot.size == 0);
        assert (StoreTest.children_with_prefix (directory, "episode_index.json.corrupt-").length == 1);
        assert (store.add_from_release_data (42, parse_raw (RAW_RELEASE)));
        int release_id;
        double ordinal;
        assert (store.lookup ("episode-42-2", out release_id, out ordinal) && ordinal == 2.5);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/episode-index/missing-fixture", test_index_missing_and_fixture);
    Test.add_func ("/episode-index/add-from-release", test_index_add_from_release_data);
    Test.add_func ("/episode-index/unknown-corrupt", test_index_unknown_version_and_corrupt);
    return Test.run ();
}