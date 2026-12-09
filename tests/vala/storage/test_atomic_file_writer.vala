// SPDX-License-Identifier: GPL-3.0-or-later

private class RecordingOperations : GLib.Object, Kitsune.AtomicFileOperations {
    private Kitsune.AtomicFileOperations real = new Kitsune.PosixAtomicFileOperations ();

    public string fail_at = "";
    public size_t max_write = size_t.MAX;
    public string events = "";
    public string written = "";
    public string? temp_path = null;
    public int close_count = 0;

    public int create_temp (string directory, string basename, out string temp_path) throws GLib.Error {
        events += "mkstemp;";
        var result = real.create_temp (directory, basename, out temp_path);
        this.temp_path = temp_path;
        return result;
    }

    public ssize_t write (int fd, uint8[] data) throws GLib.Error {
        events += "write;";
        if (fail_at == "write") {
            throw new GLib.IOError.FAILED ("injected write failure");
        }
        var count = size_t.min (max_write, data.length);
        var result = real.write (fd, data[0:count]);
        if (result > 0) {
            var bytes = data[0:result];
            written += ((string) bytes).substring (0, bytes.length);
        }
        return result;
    }

    public void fsync_file (int fd) throws GLib.Error {
        events += "file-fsync;";
        if (fail_at == "file-fsync") {
            throw new GLib.IOError.FAILED ("injected file fsync failure");
        }
        real.fsync_file (fd);
    }

    public void close (int fd) throws GLib.Error {
        events += "close;";
        close_count++;
        if (fail_at == "close" && close_count == 1) {
            throw new GLib.IOError.FAILED ("injected close failure");
        }
        real.close (fd);
    }

    public void rename (string source, string destination) throws GLib.Error {
        events += "rename;";
        if (fail_at == "rename") {
            throw new GLib.IOError.FAILED ("injected rename failure");
        }
        real.rename (source, destination);
    }

    public void fsync_directory (string directory) throws GLib.Error {
        events += "directory-fsync;";
        if (fail_at == "directory-fsync") {
            throw new GLib.IOError.FAILED ("injected directory fsync failure");
        }
        real.fsync_directory (directory);
    }

    public void unlink (string path) {
        events += "unlink;";
        real.unlink (path);
    }
}

private string make_test_dir () {
    var directory = GLib.DirUtils.make_tmp ("kitsune-atomic-writer-XXXXXX");
    assert (directory != null);
    return directory;
}

private GLib.Bytes bytes_for (string value) {
    return new GLib.Bytes (value.data);
}

private string read_file (GLib.File file) throws GLib.Error {
    uint8[] contents;
    string etag;
    assert (file.load_contents (null, out contents, out etag));
    return (string) contents;
}

private void assert_no_temporary_files (string directory, string target_name) throws GLib.Error {
    var dir = GLib.Dir.open (directory);
    string[] entries = {};
    string? name;
    while ((name = dir.read_name ()) != null) {
        entries += name;
    }
    assert (entries.length == 1);
    assert (entries[0] == target_name);
}

private void test_atomic_writer_overwrites_utf8_and_creates_parents () {
    var directory = make_test_dir ();
    var target = GLib.File.new_for_path (directory).get_child ("nested").get_child ("store.json");
    var parent = target.get_parent ();
    assert (parent.make_directory_with_parents ());
    try {
        target.replace_contents ("старая версия".data, null, false, GLib.FileCreateFlags.NONE, null);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }

    try {
        new Kitsune.AtomicFileWriter ().write_bytes (target, bytes_for ("новая версия 🦊"));
        assert (read_file (target) == "новая версия 🦊");
        assert_no_temporary_files (parent.get_path (), "store.json");
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }

    GLib.FileUtils.remove (target.get_path ());
    GLib.DirUtils.remove (parent.get_path ());
    GLib.DirUtils.remove (directory);
}

private void test_atomic_writer_creates_missing_parents () {
    var directory = make_test_dir ();
    var target = GLib.File.new_for_path (directory).get_child ("one").get_child ("two").get_child ("data.bin");

    try {
        new Kitsune.AtomicFileWriter ().write_bytes (target, bytes_for ("payload"));
        assert (read_file (target) == "payload");
    } catch (GLib.Error error) {
        assert_not_reached ();
    }

    GLib.FileUtils.remove (target.get_path ());
    GLib.DirUtils.remove (target.get_parent ().get_path ());
    GLib.DirUtils.remove (target.get_parent ().get_parent ().get_path ());
    GLib.DirUtils.remove (directory);
}

private void test_atomic_writer_retries_partial_writes_in_durable_order () {
    var directory = make_test_dir ();
    var target = GLib.File.new_for_path (directory).get_child ("positions.json");
    var operations = new RecordingOperations ();
    operations.max_write = 2;

    try {
        new Kitsune.AtomicFileWriter (operations).write_bytes (target, bytes_for ("abcdef"));
        assert (read_file (target) == "abcdef");
    } catch (GLib.Error error) {
        assert_not_reached ();
    }

    assert (operations.events == "mkstemp;write;write;write;file-fsync;close;rename;directory-fsync;");
    assert (operations.written == "abcdef");
    assert (operations.temp_path.has_prefix (directory + "/"));
    assert (operations.temp_path != target.get_path ());

    GLib.FileUtils.remove (target.get_path ());
    GLib.DirUtils.remove (directory);
}

private void assert_failure_preserves_old_file_and_cleans_temp (string failure) {
    var directory = make_test_dir ();
    var target = GLib.File.new_for_path (directory).get_child ("queue.json");
    var operations = new RecordingOperations ();
    operations.fail_at = failure;
    try {
        target.replace_contents ("old-data".data, null, false, GLib.FileCreateFlags.NONE, null);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }

    bool failed = false;
    try {
        new Kitsune.AtomicFileWriter (operations).write_bytes (target, bytes_for ("new-data"));
    } catch (GLib.Error error) {
        failed = true;
    }
    assert (failed);

    try {
        assert (read_file (target) == "old-data");
        assert_no_temporary_files (directory, "queue.json");
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
    assert (operations.events.has_suffix ("unlink;"));

    GLib.FileUtils.remove (target.get_path ());
    GLib.DirUtils.remove (directory);
}

private void test_atomic_writer_write_failure_preserves_old_file () {
    assert_failure_preserves_old_file_and_cleans_temp ("write");
}

private void test_atomic_writer_fsync_failure_preserves_old_file () {
    assert_failure_preserves_old_file_and_cleans_temp ("file-fsync");
}

private void test_atomic_writer_close_failure_preserves_old_file () {
    assert_failure_preserves_old_file_and_cleans_temp ("close");
}

private void test_atomic_writer_rename_failure_preserves_old_file () {
    assert_failure_preserves_old_file_and_cleans_temp ("rename");
}

private void test_atomic_writer_directory_fsync_failure_cleans_temp () {
    var directory = make_test_dir ();
    var target = GLib.File.new_for_path (directory).get_child ("queue.json");
    var operations = new RecordingOperations ();
    operations.fail_at = "directory-fsync";

    bool failed = false;
    try {
        new Kitsune.AtomicFileWriter (operations).write_bytes (target, bytes_for ("new-data"));
    } catch (GLib.Error error) {
        failed = true;
    }
    assert (failed);
    try {
        assert (read_file (target) == "new-data");
        assert_no_temporary_files (directory, "queue.json");
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
    assert (operations.events == "mkstemp;write;file-fsync;close;rename;directory-fsync;unlink;");

    GLib.FileUtils.remove (target.get_path ());
    GLib.DirUtils.remove (directory);
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/atomic-file-writer/utf8-overwrite", test_atomic_writer_overwrites_utf8_and_creates_parents);
    Test.add_func ("/atomic-file-writer/parent-creation", test_atomic_writer_creates_missing_parents);
    Test.add_func ("/atomic-file-writer/full-write-and-order", test_atomic_writer_retries_partial_writes_in_durable_order);
    Test.add_func ("/atomic-file-writer/write-failure", test_atomic_writer_write_failure_preserves_old_file);
    Test.add_func ("/atomic-file-writer/fsync-failure", test_atomic_writer_fsync_failure_preserves_old_file);
    Test.add_func ("/atomic-file-writer/close-failure", test_atomic_writer_close_failure_preserves_old_file);
    Test.add_func ("/atomic-file-writer/rename-failure", test_atomic_writer_rename_failure_preserves_old_file);
    Test.add_func ("/atomic-file-writer/directory-fsync-failure", test_atomic_writer_directory_fsync_failure_cleans_temp);
    return Test.run ();
}
