// SPDX-License-Identifier: GPL-3.0-or-later

private const int64 LIMIT = 10 * 1024 * 1024;

private enum DownloadFault { NONE, DESTINATION, WRITE, CLOSE, MOVE }

private class DownloadFaultState : Object {
    public DownloadFault fault = DownloadFault.NONE;
    public GLib.File? move_destination;
    public int writes;
}

private class FaultOutputStream : GLib.FileOutputStream {
    private GLib.FileOutputStream stream;
    private DownloadFaultState state;
    private bool fail_close = true;

    public FaultOutputStream (GLib.FileOutputStream stream, DownloadFaultState state) {
        this.stream = stream;
        this.state = state;
    }

    public override ssize_t write (uint8[] buffer, GLib.Cancellable? cancellable = null) throws GLib.IOError {
        state.writes++;
        if (state.fault == DownloadFault.WRITE && state.writes == 3) {
            throw new GLib.IOError.FAILED ("Injected write failure");
        }
        return stream.write (buffer, cancellable);
    }

    public override bool close (GLib.Cancellable? cancellable = null) throws GLib.IOError {
        fail_close = false;
        return stream.close (cancellable);
    }

    public override async bool close_async (int io_priority = GLib.Priority.DEFAULT,
                                            GLib.Cancellable? cancellable = null) throws GLib.IOError {
        bool result = yield stream.close_async (io_priority, cancellable);
        if (state.fault == DownloadFault.CLOSE && fail_close) {
            fail_close = false;
            throw new GLib.IOError.FAILED ("Injected close failure");
        }
        return result;
    }
}

private class FaultFile : Object, GLib.File {
    private GLib.File file;
    private DownloadFaultState state;
    private FaultFile? wrapped_parent;

    public FaultFile (GLib.File file, DownloadFaultState state, FaultFile? wrapped_parent = null) {
        this.file = file;
        this.state = state;
        this.wrapped_parent = wrapped_parent;
    }

    public GLib.FileOutputStream append_to (GLib.FileCreateFlags flags, GLib.Cancellable? cancellable = null) throws GLib.Error { return file.append_to (flags, cancellable); }
    public bool copy (GLib.File destination, GLib.FileCopyFlags flags, GLib.Cancellable? cancellable = null, GLib.FileProgressCallback? progress_callback = null) throws GLib.Error { return file.copy (((FaultFile) destination).file, flags, cancellable, progress_callback); }
    public GLib.FileOutputStream create (GLib.FileCreateFlags flags, GLib.Cancellable? cancellable = null) throws GLib.Error { return file.create (flags, cancellable); }
    public GLib.FileIOStream create_readwrite (GLib.FileCreateFlags flags, GLib.Cancellable? cancellable = null) throws GLib.Error { return file.create_readwrite (flags, cancellable); }
    public bool @delete (GLib.Cancellable? cancellable = null) throws GLib.Error { return file.delete (cancellable); }
    public GLib.File dup () { return new FaultFile (file.dup (), state, wrapped_parent); }
    public async bool eject_mountable (GLib.MountUnmountFlags flags, GLib.Cancellable? cancellable = null) throws GLib.Error { return yield file.eject_mountable (flags, cancellable); }
    public async bool eject_mountable_with_operation (GLib.MountUnmountFlags flags, GLib.MountOperation? mount_operation, GLib.Cancellable? cancellable = null) throws GLib.Error { return yield file.eject_mountable_with_operation (flags, mount_operation, cancellable); }
    public GLib.FileEnumerator enumerate_children (string attributes, GLib.FileQueryInfoFlags flags, GLib.Cancellable? cancellable = null) throws GLib.Error { return file.enumerate_children (attributes, flags, cancellable); }
    public bool equal (GLib.File file2) { return file.equal (((FaultFile) file2).file); }
    public GLib.Mount find_enclosing_mount (GLib.Cancellable? cancellable = null) throws GLib.Error { return file.find_enclosing_mount (cancellable); }
    public string? get_basename () { return file.get_basename (); }
    public GLib.File get_child (string name) { return new FaultFile (file.get_child (name), state, this); }
    public GLib.File get_child_for_display_name (string display_name) throws GLib.Error { return new FaultFile (file.get_child_for_display_name (display_name), state, this); }
    public GLib.File? get_parent () { return wrapped_parent; }
    public string get_parse_name () { return file.get_parse_name (); }
    public string? get_path () { return file.get_path (); }
    public string? get_relative_path (GLib.File descendant) { return file.get_relative_path (((FaultFile) descendant).file); }
    public string get_uri () { return file.get_uri (); }
    public string? get_uri_scheme () { return file.get_uri_scheme (); }
    public bool has_prefix (GLib.File file) { return this.file.has_prefix (((FaultFile) file).file); }
    public bool has_uri_scheme (string uri_scheme) { return file.has_uri_scheme (uri_scheme); }
    public uint hash () { return file.hash (); }
    public bool is_native () { return file.is_native (); }
    public bool make_directory (GLib.Cancellable? cancellable = null) throws GLib.Error { return file.make_directory (cancellable); }
    public bool make_symbolic_link (string symlink_value, GLib.Cancellable? cancellable = null) throws GLib.Error { return file.make_symbolic_link (symlink_value, cancellable); }
    public GLib.FileMonitor monitor_directory (GLib.FileMonitorFlags flags, GLib.Cancellable? cancellable = null) throws GLib.IOError { return file.monitor_directory (flags, cancellable); }
    public GLib.FileMonitor monitor_file (GLib.FileMonitorFlags flags, GLib.Cancellable? cancellable = null) throws GLib.IOError { return file.monitor_file (flags, cancellable); }
    public async bool mount_enclosing_volume (GLib.MountMountFlags flags, GLib.MountOperation? mount_operation, GLib.Cancellable? cancellable = null) throws GLib.Error { return yield file.mount_enclosing_volume (flags, mount_operation, cancellable); }
    public async GLib.File mount_mountable (GLib.MountMountFlags flags, GLib.MountOperation? mount_operation, GLib.Cancellable? cancellable = null) throws GLib.Error { return yield file.mount_mountable (flags, mount_operation, cancellable); }
    public bool move (GLib.File destination, GLib.FileCopyFlags flags, GLib.Cancellable? cancellable = null, GLib.FileProgressCallback? progress_callback = null) throws GLib.Error {
        state.move_destination = destination;
        if (state.fault == DownloadFault.MOVE) throw new GLib.IOError.FAILED ("Injected move failure");
        return file.move (((FaultFile) destination).file, flags, cancellable, progress_callback);
    }
    public GLib.FileIOStream open_readwrite (GLib.Cancellable? cancellable = null) throws GLib.Error { return file.open_readwrite (cancellable); }
    public async bool poll_mountable (GLib.Cancellable? cancellable = null) throws GLib.Error { return yield file.poll_mountable (cancellable); }
    public GLib.FileInfo query_filesystem_info (string attributes, GLib.Cancellable? cancellable = null) throws GLib.Error { return file.query_filesystem_info (attributes, cancellable); }
    public GLib.FileInfo query_info (string attributes, GLib.FileQueryInfoFlags flags, GLib.Cancellable? cancellable = null) throws GLib.Error { return file.query_info (attributes, flags, cancellable); }
    public GLib.FileAttributeInfoList query_settable_attributes (GLib.Cancellable? cancellable = null) throws GLib.Error { return file.query_settable_attributes (cancellable); }
    public GLib.FileAttributeInfoList query_writable_namespaces (GLib.Cancellable? cancellable = null) throws GLib.Error { return file.query_writable_namespaces (cancellable); }
    public GLib.FileInputStream read (GLib.Cancellable? cancellable = null) throws GLib.Error { return file.read (cancellable); }
    public GLib.FileOutputStream replace (string? etag, bool make_backup, GLib.FileCreateFlags flags, GLib.Cancellable? cancellable = null) throws GLib.Error { return file.replace (etag, make_backup, flags, cancellable); }
    public async GLib.FileOutputStream replace_async (string? etag, bool make_backup, GLib.FileCreateFlags flags, int io_priority = GLib.Priority.DEFAULT, GLib.Cancellable? cancellable = null) throws GLib.Error {
        if (state.fault == DownloadFault.DESTINATION) throw new GLib.IOError.FAILED ("Injected destination failure");
        return new FaultOutputStream (yield file.replace_async (etag, make_backup, flags, io_priority, cancellable), state);
    }
    public GLib.FileIOStream replace_readwrite (string? etag, bool make_backup, GLib.FileCreateFlags flags, GLib.Cancellable? cancellable = null) throws GLib.Error { return file.replace_readwrite (etag, make_backup, flags, cancellable); }
    public GLib.File resolve_relative_path (string relative_path) { return new FaultFile (file.resolve_relative_path (relative_path), state, wrapped_parent); }
    public bool set_attribute (string attribute, GLib.FileAttributeType type, void* value_p, GLib.FileQueryInfoFlags flags, GLib.Cancellable? cancellable = null) throws GLib.Error { return file.set_attribute (attribute, type, value_p, flags, cancellable); }
    public bool set_attributes_from_info (GLib.FileInfo info, GLib.FileQueryInfoFlags flags, GLib.Cancellable? cancellable = null) throws GLib.Error { return file.set_attributes_from_info (info, flags, cancellable); }
    public GLib.File set_display_name (string display_name, GLib.Cancellable? cancellable = null) throws GLib.Error { return new FaultFile (file.set_display_name (display_name, cancellable), state, wrapped_parent); }
    public async bool start_mountable (GLib.DriveStartFlags flags, GLib.MountOperation? mount_operation, GLib.Cancellable? cancellable = null) throws GLib.Error { return yield file.start_mountable (flags, mount_operation, cancellable); }
    public async bool stop_mountable (GLib.MountUnmountFlags flags, GLib.MountOperation? mount_operation, GLib.Cancellable? cancellable = null) throws GLib.Error { return yield file.stop_mountable (flags, mount_operation, cancellable); }
    public bool trash (GLib.Cancellable? cancellable = null) throws GLib.Error { return file.trash (cancellable); }
    public async bool unmount_mountable (GLib.MountUnmountFlags flags, GLib.Cancellable? cancellable = null) throws GLib.Error { return yield file.unmount_mountable (flags, cancellable); }
    public async bool unmount_mountable_with_operation (GLib.MountUnmountFlags flags, GLib.MountOperation? mount_operation, GLib.Cancellable? cancellable = null) throws GLib.Error { return yield file.unmount_mountable_with_operation (flags, mount_operation, cancellable); }
}

private void install_download_routes (ApiTestServer fixture) {
    fixture.server.add_handler ("/exact-limit-chunked", (server, message, path, query) => {
        message.set_status (200, null);
        message.get_response_headers ().set_content_type ("application/octet-stream", null);
        message.get_response_headers ().set_encoding (Soup.Encoding.CHUNKED);
        var chunk = new uint8[64 * 1024];
        GLib.Memory.set (chunk, 'z', chunk.length);
        for (var index = 0; index < 160; index++) message.get_response_body ().append_bytes (new GLib.Bytes (chunk));
        message.get_response_body ().complete ();
    });
    fixture.server.add_handler ("/exact-limit-missing-length", (server, message, path, query) => {
        message.set_status (200, null);
        message.get_response_headers ().set_content_type ("application/octet-stream", null);
        message.get_response_headers ().remove ("content-length");
        var chunk = new uint8[64 * 1024];
        GLib.Memory.set (chunk, 'z', chunk.length);
        for (var index = 0; index < 160; index++) message.get_response_body ().append_bytes (new GLib.Bytes (chunk));
        message.get_response_body ().complete ();
    });
    fixture.server.add_handler ("/cancel-after-reads", (server, message, path, query) => {
        message.set_status (200, null);
        message.get_response_headers ().set_content_type ("application/octet-stream", null);
        message.get_response_headers ().set_encoding (Soup.Encoding.CHUNKED);
        var chunk = new uint8[64 * 1024];
        GLib.Memory.set (chunk, 'c', chunk.length);
        for (var index = 0; index < 4; index++) message.get_response_body ().append_bytes (new GLib.Bytes (chunk));
    });
}

private class DownloadOutcome : Object {
    public bool completed { get; private set; default = false; }
    public bool failed { get; private set; default = false; }
    public string message { get; private set; default = ""; }
    public GLib.Error? error { get; private set; }

    public void complete () { completed = true; }
    public void fail (GLib.Error error) { failed = true; message = error.message; this.error = error; }
}

private DownloadOutcome run_download (Kitsune.ApiTransport transport, string path,
                                      GLib.File destination, GLib.Cancellable? cancellable = null) {
    var outcome = new DownloadOutcome ();
    transport.download_to_file.begin (path, destination, cancellable, (source, result) => {
        try {
            transport.download_to_file.end (result);
            outcome.complete ();
        } catch (GLib.Error error) {
            outcome.fail (error);
        }
    });
    var context = GLib.MainContext.default ();
    var deadline = GLib.get_monotonic_time () + 10 * 1000 * 1000;
    while (!outcome.completed && !outcome.failed &&
           GLib.get_monotonic_time () < deadline) {
        context.iteration (true);
    }
    return outcome;
}

private GLib.File seed_destination (GLib.File directory, string name, uint8[] data) throws GLib.Error {
    var destination = directory.get_child (name);
    destination.replace_contents (data, null, false, GLib.FileCreateFlags.NONE, null);
    return destination;
}

private uint8[] bytes_at (GLib.File file) throws GLib.Error {
    uint8[] contents;
    string etag;
    file.load_contents (null, out contents, out etag);
    return contents;
}

private void assert_sentinel (GLib.File destination) throws GLib.Error {
    var contents = bytes_at (destination);
    assert (contents.length == 8);
    for (var index = 0; index < contents.length; index++) assert (contents[index] == "sentinel".data[index]);
}

private int64 temporary_size (GLib.File directory, GLib.File destination) throws GLib.Error {
    var prefix = ".%s.".printf (destination.get_basename ());
    var enumerator = directory.enumerate_children (
        GLib.FileAttribute.STANDARD_NAME + "," + GLib.FileAttribute.STANDARD_SIZE,
        GLib.FileQueryInfoFlags.NONE);
    GLib.FileInfo? info;
    while ((info = enumerator.next_file ()) != null) {
        if (info.get_name ().has_prefix (prefix) && info.get_name ().has_suffix (".tmp")) return info.get_size ();
    }
    return 0;
}

private bool contains_only_destination (GLib.File directory, GLib.File destination) throws GLib.Error {
    var enumerator = directory.enumerate_children (
        GLib.FileAttribute.STANDARD_NAME, GLib.FileQueryInfoFlags.NONE);
    var info = enumerator.next_file ();
    if (info == null || info.get_name () != destination.get_basename ()) {
        return false;
    }
    return enumerator.next_file () == null;
}

private class RecordingLauncher : Object, Kitsune.MagnetLauncher {
    private string[] _launched = {};
    public string[] launched {
        owned get { return _launched; }
    }
    public virtual async bool launch (string uri) throws GLib.Error {
        _launched += uri;
        return true;
    }
}

private void test_validation_and_injection () {
    var torrent = new Kitsune.Torrent ();
    torrent.id = 7;
    assert (Kitsune.TorrentActions.download_path (torrent) == "/anime/torrents/7/file");
    torrent.id = 0;
    assert (Kitsune.TorrentActions.download_path (torrent) == null);
    assert (Kitsune.TorrentActions.valid_magnet ("magnet:?xt=urn:btih:abc"));
    assert (!Kitsune.TorrentActions.valid_magnet ("https://example.invalid/?xt=x"));
    assert (!Kitsune.TorrentActions.valid_magnet ("magnet:"));

    var launcher = new RecordingLauncher ();
    var actions = new Kitsune.TorrentActions (null, launcher);
    bool ok = false;
    bool bad_threw = false;
    var loop = new GLib.MainLoop (null, false);
    actions.launch_magnet.begin ("magnet:?xt=urn:btih:abc", (source, result) => {
        try {
            ok = actions.launch_magnet.end (result);
        } catch (GLib.Error error) {
            ok = false;
        }
        loop.quit ();
    });
    GLib.Timeout.add_seconds (5, () => { loop.quit (); return GLib.Source.REMOVE; });
    loop.run ();
    assert (ok);
    var loop2 = new GLib.MainLoop (null, false);
    actions.launch_magnet.begin ("not-a-magnet", (source, result) => {
        try {
            actions.launch_magnet.end (result);
        } catch (GLib.Error error) {
            bad_threw = true;
        }
        loop2.quit ();
    });
    GLib.Timeout.add_seconds (5, () => { loop2.quit (); return GLib.Source.REMOVE; });
    loop2.run ();
    assert (bad_threw);
    assert (launcher.launched.length == 1);
    assert (launcher.launched[0] == "magnet:?xt=urn:btih:abc");
}

private void test_success_atomic_replacement () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-actions-XXXXXX"));
        var destination = seed_destination (directory, "kitsune-release-actions-success.bin", "sentinel".data);
        var state = new DownloadFaultState ();
        var parent = new FaultFile (directory, state);
        var selected = new FaultFile (destination, state, parent);
        var outcome = run_download (transport, "/length/17", selected);
        assert (!outcome.failed);
        assert (state.move_destination == selected);
        assert (bytes_at (destination).length == 17);
        assert (contains_only_destination (directory, destination));
        destination.delete ();
        directory.delete ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_exact_limit_atomic_replacement () {
    try {
        var fixture = new ApiTestServer ();
        install_download_routes (fixture);
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        string[] paths = { "/length/%lld".printf (LIMIT), "/exact-limit-chunked", "/exact-limit-missing-length" };
        foreach (var path in paths) {
            var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-actions-limit-XXXXXX"));
            var destination = seed_destination (directory, "exact-limit.bin", "sentinel".data);
            var state = new DownloadFaultState ();
            var parent = new FaultFile (directory, state);
            var selected = new FaultFile (destination, state, parent);
            var outcome = run_download (transport, path, selected);
            assert (!outcome.failed);
            assert (state.move_destination == selected);
            assert (bytes_at (destination).length == LIMIT);
            assert (contains_only_destination (directory, destination));
            destination.delete ();
            directory.delete ();
        }
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_download_guards (string condition) {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url, "test", 150);
        var directory = File.new_for_path (DirUtils.make_tmp ("kitsune-download-XXXXXX"));
        var destination = seed_destination (directory, "existing.bin", "sentinel".data);
        string endpoint = "/length/17";
        var caller = new Cancellable ();
        uint watchdog = 0;
        if (condition == "closed") {
            transport.close ();
        } else if (condition == "partial" || condition == "empty") {
            endpoint = condition == "partial" ? "/status/206" : "/status/200";
        } else if (condition == "timeout") {
            endpoint = "/slow";
            watchdog = Timeout.add (800, () => {
                watchdog = 0;
                caller.cancel ();
                return Source.REMOVE;
            });
        } else if (condition == "rate-limit") {
            endpoint = "/status/429";
        } else if (condition == "session-change" || condition == "close-in-flight") {
            endpoint = "/held";
            fixture.server.add_handler (endpoint, (server, message, path, query) => {
                if (condition == "close-in-flight") {
                    transport.close ();
                } else {
                    transport.token = "next-session";
                }
                message.set_status (200, null);
                message.set_response ("application/octet-stream", Soup.MemoryUse.COPY, "obsolete".data);
            });
        }
        var result = run_download (transport, endpoint, destination, caller);
        if (watchdog != 0) {
            Source.remove (watchdog);
        }
        fixture.release_delayed ();
        assert (result.failed && !result.completed);
        assert (!transport.offline && !caller.is_cancelled ());
        if (condition == "timeout") {
            assert (result.error is IOError.TIMED_OUT);
        } else if (condition == "closed" || condition == "session-change" || condition == "close-in-flight") {
            assert (result.error is IOError.CANCELLED);
        } else if (condition == "rate-limit") {
            assert (result.error is Kitsune.ApiError.RATE_LIMIT && transport.retry_after_seconds > 0);
            var retry = run_download (transport, "/length/17", destination);
            assert (retry.error is Kitsune.ApiError.RATE_LIMIT && fixture.requests.length == 1);
        }
        if (condition == "closed") {
            assert (fixture.requests.length == 0);
        }
        assert_sentinel (destination);
        assert (contains_only_destination (directory, destination));
        transport.close ();
        destination.delete ();
        directory.delete ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_failures_preserve_destination () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-actions-XXXXXX"));
        string[] paths = {
            "/status/500",
            "/truncated",
            "/length/%lld".printf (LIMIT + 1),
            "/chunked-oversize",
            "/missing-length-oversize",
        };
        foreach (var path in paths) {
            var destination = seed_destination (directory, "kitsune-release-actions-failure.bin", "sentinel".data);
            var outcome = run_download (transport, path, destination);
            assert (outcome.failed);
            assert_sentinel (destination);
            assert (contains_only_destination (directory, destination));
            destination.delete ();
        }
        directory.delete ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_injected_io_failures_preserve_destination () {
    try {
        var fixture = new ApiTestServer ();
        install_download_routes (fixture);
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        foreach (var fault in new DownloadFault[] {
            DownloadFault.DESTINATION, DownloadFault.WRITE, DownloadFault.CLOSE, DownloadFault.MOVE
        }) {
            var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-actions-io-XXXXXX"));
            var destination = seed_destination (directory, "injected-failure.bin", "sentinel".data);
            var state = new DownloadFaultState ();
            state.fault = fault;
            var parent = new FaultFile (directory, state);
            var selected = new FaultFile (destination, state, parent);
            var outcome = run_download (transport, "/length/131072", selected);
            assert (outcome.failed);
            assert (!outcome.completed);
            assert_sentinel (destination);
            assert (contains_only_destination (directory, destination));
            if (fault == DownloadFault.WRITE) assert (state.writes == 3);
            destination.delete ();
            directory.delete ();
        }
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_cancellation_preserves_destination () {
    try {
        var fixture = new ApiTestServer ();
        install_download_routes (fixture);
        var transport = new Kitsune.ApiTransport (fixture.base_url, "test", 1000, 20);
        var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-actions-XXXXXX"));
        var destination = seed_destination (directory, "kitsune-release-actions-cancel.bin", "sentinel".data);
        var cancellable = new GLib.Cancellable ();
        var outcome = new DownloadOutcome ();
        transport.download_to_file.begin ("/cancel-after-reads", destination, cancellable, (source, result) => {
            try {
                transport.download_to_file.end (result);
                outcome.complete ();
            } catch (GLib.Error error) {
                outcome.fail (error);
            }
        });
        var context = GLib.MainContext.default ();
        while (!outcome.completed && !outcome.failed && !cancellable.is_cancelled ()) {
            context.iteration (false);
            if (temporary_size (directory, destination) >= 3 * 64 * 1024) cancellable.cancel ();
        }
        while (!outcome.completed && !outcome.failed) context.iteration (true);
        assert (outcome.failed);
        assert (!outcome.completed);
        assert (outcome.error != null);
        assert (outcome.error.matches (GLib.IOError.quark (), GLib.IOError.CANCELLED));
        assert_sentinel (destination);
        assert (contains_only_destination (directory, destination));
        destination.delete ();
        directory.delete ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private class FailingColorWriteOperations : Object, Kitsune.AtomicFileOperations {
    private Kitsune.PosixAtomicFileOperations inner = new Kitsune.PosixAtomicFileOperations ();
    public bool fail = false;

    public int create_temp (string directory, string basename, out string temp_path) throws GLib.Error {
        return inner.create_temp (directory, basename, out temp_path);
    }
    public ssize_t write (int fd, uint8[] data) throws GLib.Error {
        if (fail) throw new GLib.IOError.FAILED ("Injected color write failure");
        return inner.write (fd, data);
    }
    public void fsync_file (int fd) throws GLib.Error { inner.fsync_file (fd); }
    public void close (int fd) throws GLib.Error { inner.close (fd); }
    public void rename (string source, string destination) throws GLib.Error {
        inner.rename (source, destination);
    }
    public void fsync_directory (string directory) throws GLib.Error {
        inner.fsync_directory (directory);
    }
    public void unlink (string path) { inner.unlink (path); }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/release-actions/download-closed", () => { test_download_guards ("closed"); });
    Test.add_func ("/release-actions/download-partial", () => { test_download_guards ("partial"); });
    Test.add_func ("/release-actions/download-empty", () => { test_download_guards ("empty"); });
    Test.add_func ("/release-actions/download-timeout", () => { test_download_guards ("timeout"); });
    Test.add_func ("/release-actions/download-session-change", () => { test_download_guards ("session-change"); });
    Test.add_func ("/release-actions/download-close-in-flight", () => { test_download_guards ("close-in-flight"); });
    Test.add_func ("/release-actions/download-rate-limit", () => { test_download_guards ("rate-limit"); });
    Gtk.init ();
    Adw.init ();
    GLib.Intl.setlocale (GLib.LocaleCategory.ALL, "C");
    Kitsune.ValaApplication.register_resources ();
    Test.add_func ("/release-actions/validation-and-launcher", () => {
        test_validation_and_injection ();
    });
    Test.add_func ("/release-actions/success-atomic-replacement", () => {
        test_success_atomic_replacement ();
    });
    Test.add_func ("/release-actions/exact-limit-atomic-replacement", () => {
        test_exact_limit_atomic_replacement ();
    });
    Test.add_func ("/release-actions/failures-preserve-destination", () => {
        test_failures_preserve_destination ();
    });
    Test.add_func ("/release-actions/injected-io-failures", () => {
        test_injected_io_failures_preserve_destination ();
    });
    Test.add_func ("/release-actions/cancellation", () => {
        test_cancellation_preserves_destination ();
    });
    Test.add_func ("/release-actions/median-cut-deterministic", () => {
        test_median_cut_is_deterministic ();
    });
    Test.add_func ("/release-actions/filtering-and-fallback", () => {
        test_filtering_and_fallback ();
    });
    Test.add_func ("/release-actions/point-count-bounds", () => {
        test_point_count_bounds ();
    });
    Test.add_func ("/release-actions/gradient-css", () => {
        test_gradient_css_stability_and_glass ();
    });
    Test.add_func ("/release-actions/async-extract", () => {
        test_async_extract ();
    });
    Test.add_func ("/release-actions/async-extract-resamples-32x32", () => {
        test_async_extract_resamples_32x32 ();
    });
    Test.add_func ("/release-actions/async-extract-rgba-rowstride", () => {
        test_async_extract_rgba_rowstride ();
    });
    Test.add_func ("/release-actions/async-extract-cancellation", () => {
        test_async_extract_cancellation ();
    });
    Test.add_func ("/release-actions/search-index-update-colors", () => {
        test_search_index_update_colors ();
    });
    Test.add_func ("/release-actions/search-index-writer-failure", () => {
        test_search_index_writer_failure ();
    });
    Test.add_func ("/release-actions/torrent-row-actions", () => {
        test_torrent_row_actions ();
    });
    Test.add_func ("/release-actions/torrent-download-cancel-dispose-silent", () => {
        test_torrent_download_cancellation_and_dispose_are_silent ();
    });
    Test.add_func ("/release-actions/torrent-download-dismissed-silent-other-errors-toast", () => {
        test_torrent_download_dismissed_is_silent_but_other_errors_toast ();
    });
    Test.add_func ("/release-actions/magnet-supersede-dispose-late-inert", () => {
        test_magnet_supersede_and_dispose_ignore_late_completion ();
    });
    Test.add_func ("/release-actions/genre-identity", () => {
        test_genre_identity ();
    });
    Test.add_func ("/release-actions/accent-cached-colors", () => {
        test_accent_cached_colors ();
    });
    Test.add_func ("/release-actions/accent-extracted", () => {
        test_accent_extracted_lifecycle ();
    });
    Test.add_func ("/release-actions/accent-invalid-cached-channels", () => {
        test_accent_invalid_cached_channels ();
    });
    Test.add_func ("/release-actions/accent-classic-cleanup", () => {
        test_accent_classic_cleanup ();
    });
    Test.add_func ("/release-actions/accent-mobile-toggle", () => {
        test_accent_mobile_toggle ();
    });
    Test.add_func ("/release-actions/accent-fade-glass", () => {
        test_accent_fade_and_glass ();
    });
    Test.add_func ("/release-actions/accent-failure-fallback", () => {
        test_accent_failure_fallback ();
    });
    return Test.run ();
}
private const string SEARCH_RELEASE = """
{"id":42,"name":{"main":"Fixture","english":"English Fixture","alternative":"Альтернатива"},
 "description":"Описание Драмы","poster":{"preview":"/plain.jpg","optimized":{"preview":"/optimized.jpg"}},
 "type":{"value":"TV"},"year":2024,"age_rating":{"value":"R18_PLUS","is_adult":false},
 "episodes_total":2,"is_ongoing":true,"genres":[{"id":7,"name":"Драма"}],
 "episodes":[{"id":"episode-2","ordinal":2.0,"duration":null,"sort_order":20},
             {"id":"episode-1","ordinal":1.5,"duration":1430,"sort_order":10}]}
""";

private Json.Node search_json (string text) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (text);
        return parser.get_root ().copy ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private Json.Object parse_file (GLib.File file) throws GLib.Error {
    uint8[] contents;
    string etag;
    file.load_contents (null, out contents, out etag);
    var parser = new Json.Parser ();
    parser.load_from_data (((string) contents).substring (0, contents.length));
    return parser.get_root ().get_object ();
}

private Kitsune.RgbPoint rgb (uint8 r, uint8 g, uint8 b) {
    var point = Kitsune.RgbPoint ();
    point.r = r;
    point.g = g;
    point.b = b;
    return point;
}

private void test_median_cut_is_deterministic () {
    var red = rgb (200, 20, 30);
    var blue = rgb (20, 30, 210);
    var a = Kitsune.AccentColorExtractor.extract_from_pixels ({red, red, blue, blue}, 2);
    var b = Kitsune.AccentColorExtractor.extract_from_pixels ({red, red, blue, blue}, 2);
    assert (a.length == 2 && a.length == b.length);
    for (int i = 0; i < a.length; i++) assert (a[i].equal (b[i]));
    assert (a[1].r > a[0].r);
    assert (a[0].b > a[1].b);
}

private void test_filtering_and_fallback () {
    assert (!Kitsune.AccentColorExtractor.is_interesting (rgb (10, 10, 12)));
    assert (!Kitsune.AccentColorExtractor.is_interesting (rgb (250, 250, 251)));
    assert (!Kitsune.AccentColorExtractor.is_interesting (rgb (100, 104, 100)));
    assert (Kitsune.AccentColorExtractor.is_interesting (rgb (200, 20, 30)));
    var result = Kitsune.AccentColorExtractor.extract_from_pixels ({
        rgb (5, 5, 5), rgb (250, 250, 250), rgb (100, 102, 100)
    }, 4);
    assert (result.length == 1);
    assert (result[0].r == 80 && result[0].g == 80 && result[0].b == 120);
}

private void test_point_count_bounds () {
    Kitsune.RgbPoint[] pixels = {};
    for (int r = 20; r < 240; r += 4) {
        for (int g = 20; g < 240; g += 7) {
            pixels += rgb ((uint8) r, (uint8) g, (uint8) ((r + g) % 256));
        }
    }
    foreach (int count in new int[] {-3, 0, 1, 2, 3, 6, 9, 42}) {
        var result = Kitsune.AccentColorExtractor.extract_from_pixels (pixels, count);
        assert (result.length >= 2 && result.length <= 6);
    }
}

private void test_gradient_css_stability_and_glass () {
    var colors = new Kitsune.RgbPoint[] { rgb (200, 20, 30), rgb (20, 30, 210) };
    var plain = Kitsune.AccentColorExtractor.gradient_css (colors, 2, false);
    var plain_again = Kitsune.AccentColorExtractor.gradient_css (colors, 2, false);
    assert (plain == plain_again);
    assert (plain.contains ("radial-gradient"));
    assert (!plain.contains ("background-blend-mode"));
    var glass = Kitsune.AccentColorExtractor.gradient_css (colors, 2, true);
    assert (glass == Kitsune.AccentColorExtractor.gradient_css (colors, 2, true));
    assert (glass.contains ("background-blend-mode: normal, normal, normal"));
    assert (glass.contains ("background-size: cover, cover, 64px 64px"));
    const string noise_prefix = "url(\"data:image/png;base64,";
    int noise_start = glass.index_of (noise_prefix);
    assert (noise_start >= 0);
    noise_start += noise_prefix.length;
    int noise_end = glass.index_of ("\")", noise_start);
    assert (noise_end > noise_start);
    var noise_bytes = GLib.Base64.decode (glass.substring (noise_start, noise_end - noise_start));
    var noise_loader = new Gdk.PixbufLoader ();
    try {
        noise_loader.write_bytes (new GLib.Bytes (noise_bytes));
        noise_loader.close ();
    } catch (GLib.Error error) {
        GLib.error ("Invalid noise fixture: %s", error.message);
    }
    var noise = noise_loader.get_pixbuf ();
    assert (noise != null && noise.get_width () == 64 && noise.get_height () == 64);
    assert (noise.get_n_channels () == 4);
    unowned uint8[] noise_pixels = noise.get_pixels ();
    for (int y = 0; y < noise.get_height (); y++) {
        for (int x = 0; x < noise.get_width (); x++) {
            int offset = y * noise.get_rowstride () + x * 4;
            assert (noise_pixels[offset] == noise_pixels[offset + 1]);
            assert (noise_pixels[offset] == noise_pixels[offset + 2]);
            assert (noise_pixels[offset + 3] >= 4 && noise_pixels[offset + 3] <= 12);
        }
    }
    var clamped = Kitsune.AccentColorExtractor.gradient_css (colors, 9, false);
    assert (clamped == plain);
    var empty = Kitsune.AccentColorExtractor.gradient_css ({}, 3, false);
    assert (empty.contains ("rgba(80,80,120"));
    assert_gradient_glass_layer_counts (3);
    assert_gradient_glass_layer_counts (6);
}

private void assert_gradient_glass_layer_counts (int points) {
    var colors = new Kitsune.RgbPoint[points];
    for (int index = 0; index < points; index++) {
        colors[index] = rgb ((uint8) (40 + index * 30), (uint8) (200 - index * 20), (uint8) (60 + index * 10));
    }
    var css = Kitsune.AccentColorExtractor.gradient_css (colors, points, true);
    int image_start = css.index_of ("background-image: ") + "background-image: ".length;
    int blend_start = css.index_of ("background-blend-mode: ") + "background-blend-mode: ".length;
    int size_marker = css.index_of (" background-size: ");
    int size_start = size_marker + " background-size: ".length;
    assert (blend_start > 0 && size_marker > blend_start);
    string blend_section = css.substring (blend_start, size_marker - blend_start - 1);
    string size_section = css.substring (size_start, css.length - size_start - 1);
    string[] blend_modes = blend_section.split (", ");
    string[] sizes = size_section.split (", ");
    assert (blend_modes.length == points + 1);
    assert (sizes.length == points + 1);
    string image_section = css.substring (image_start, blend_start - image_start - 2);
    for (int index = 0; index <= points; index++) {
        assert (blend_modes[index] == "normal");
    }
    for (int index = 0; index < points; index++) {
        assert (sizes[index] == "cover");
        string layer_prefix = "radial-gradient(";
        assert (image_section.contains (layer_prefix));
        assert (image_section.contains (
            "rgba(%u,%u,%u,".printf (colors[index].r, colors[index].g, colors[index].b)));
    }
    assert (sizes[points] == "64px 64px");
    assert (image_section.has_prefix ("radial-gradient("));
    assert (image_section.contains (", url(\"data:image/png;base64,"));
}

private uint8[] pixbuf_png (Gdk.Pixbuf pixbuf) {
    uint8[] png = {};
    try {
        var saved = pixbuf.save_to_bufferv (out png, "png", {}, {});
        assert (saved);
    } catch (GLib.Error error) {
        GLib.error ("Could not create PNG fixture: %s", error.message);
    }
    return png;
}

private Gdk.Texture pixbuf_texture (Gdk.Pixbuf pixbuf) {
    return Gdk.Texture.from_bytes (new GLib.Bytes (pixbuf_png (pixbuf)));
}

private uint8[] fixture_png (uint8 r, uint8 g, uint8 b) {
    var pixbuf = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 1, 1);
    pixbuf.fill (((uint32) r << 24) | ((uint32) g << 16) | ((uint32) b << 8));
    return pixbuf_png (pixbuf);
}

private DownloadOutcome run_extract_outcome (Gdk.Texture texture, int count,
                                             GLib.Cancellable? cancellable = null) {
    var outcome = new DownloadOutcome ();
    var extractor = new Kitsune.AccentColorExtractor ();
    extractor.extract.begin (texture, count, cancellable, (source, async_result) => {
        try {
            extractor.extract.end (async_result);
            outcome.complete ();
        } catch (GLib.Error error) {
            outcome.fail (error);
        }
    });
    var context = GLib.MainContext.default ();
    var deadline = GLib.get_monotonic_time () + 10 * 1000 * 1000;
    while (!outcome.completed && !outcome.failed &&
           GLib.get_monotonic_time () < deadline) {
        context.iteration (true);
    }
    return outcome;
}

private Kitsune.RgbPoint[] run_extract (Gdk.Texture texture, int count) {
    var outcome = new DownloadOutcome ();
    Kitsune.RgbPoint[] result = {};
    var extractor = new Kitsune.AccentColorExtractor ();
    extractor.extract.begin (texture, count, null, (source, async_result) => {
        try {
            result = extractor.extract.end (async_result);
            outcome.complete ();
        } catch (GLib.Error error) {
            outcome.fail (error);
        }
    });
    var context = GLib.MainContext.default ();
    while (!outcome.completed && !outcome.failed) context.iteration (true);
    assert (!outcome.failed);
    return result;
}

private void test_async_extract () {
    var texture = Gdk.Texture.from_bytes (
        new GLib.Bytes (fixture_png (200, 20, 30)));
    var result = run_extract (texture, 6);
    assert (result.length >= 2 && result.length <= 6);
    assert (result[0].r > 150 && result[0].g < 80);
}

private void test_async_extract_resamples_32x32 () {
    var pixbuf = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 64, 64);
    unowned uint8[] data = pixbuf.get_pixels ();
    int rowstride = pixbuf.get_rowstride ();
    Kitsune.RgbPoint[] original_pixels = {};
    for (int y = 0; y < 64; y++) {
        for (int x = 0; x < 64; x++) {
            var point = rgb (
                (uint8) (30 + (x * 3 + y) % 180),
                (uint8) (30 + (x * 5 + y * 2) % 180),
                (uint8) (30 + (x * 7 + y * 3) % 180));
            int offset = y * rowstride + x * 3;
            data[offset] = point.r;
            data[offset + 1] = point.g;
            data[offset + 2] = point.b;
            original_pixels += point;
        }
    }

    var actual = run_extract (pixbuf_texture (pixbuf), 4);
    var small = pixbuf.scale_simple (32, 32, Gdk.InterpType.BILINEAR);
    var expected = run_extract (pixbuf_texture (small), 4);
    assert (actual.length == expected.length);
    for (int index = 0; index < actual.length; index++) {
        assert (actual[index].equal (expected[index]));
    }

    var unscaled = Kitsune.AccentColorExtractor.extract_from_pixels (original_pixels, 4);
    bool different = unscaled.length != actual.length;
    for (int index = 0; !different && index < actual.length; index++) {
        different = !actual[index].equal (unscaled[index]);
    }
    assert (different);
}

private void test_async_extract_rgba_rowstride () {
    uint8[] rgba = new uint8[24];
    GLib.Memory.set (rgba, 137, rgba.length);
    rgba[0] = 200; rgba[1] = 20; rgba[2] = 30; rgba[3] = 255;
    rgba[4] = 20; rgba[5] = 30; rgba[6] = 210; rgba[7] = 255;
    var pixbuf = new Gdk.Pixbuf.with_unowned_data (
        rgba, Gdk.Colorspace.RGB, true, 8, 2, 1, 12, () => { rgba = null; });
    assert (pixbuf.get_rowstride () > 8);
    var result = Kitsune.AccentColorExtractor.extract_pixbuf (pixbuf, 2);
    assert (result.length == 2);
    bool found_red = false;
    bool found_blue = false;
    foreach (var point in result) {
        if (point.r > 150 && point.g < 80 && point.b < 80) found_red = true;
        if (point.r < 80 && point.g < 80 && point.b > 150) found_blue = true;
    }
    assert (found_red && found_blue);
}

private void test_async_extract_cancellation () {
    var texture = Gdk.Texture.from_bytes (new GLib.Bytes (fixture_png (200, 20, 30)));
    var pre_cancelled = new GLib.Cancellable ();
    pre_cancelled.cancel ();
    var pre_outcome = run_extract_outcome (texture, 4, pre_cancelled);
    assert (pre_outcome.failed && !pre_outcome.completed);
    assert (pre_outcome.error.matches (GLib.IOError.quark (), GLib.IOError.CANCELLED));

    var mid_operation = new GLib.Cancellable ();
    GLib.Idle.add (() => {
        mid_operation.cancel ();
        return GLib.Source.REMOVE;
    });
    var mid_outcome = run_extract_outcome (texture, 4, mid_operation);
    assert (mid_outcome.failed && !mid_outcome.completed);
    assert (mid_outcome.error.matches (GLib.IOError.quark (), GLib.IOError.CANCELLED));
}

private void test_search_index_writer_failure () {
    try {
        var directory = GLib.DirUtils.make_tmp ("kitsune-release-actions-index-failure-XXXXXX");
        var target = GLib.File.new_for_path (directory).get_child ("index.json");
        var operations = new FailingColorWriteOperations ();
        var writer = new Kitsune.AtomicFileWriter (operations);
        var index = new Kitsune.SearchIndex (target, writer, () => 1000000);
        index.index_release (42, search_json (SEARCH_RELEASE));
        var persisted_before = bytes_at (target);
        assert (index.get_release_meta (42).colors == null);

        operations.fail = true;
        var colors = new GLib.GenericArray<Kitsune.IndexedColor> ();
        var color = new Kitsune.IndexedColor ();
        color.channels = { 200, 20, 30 };
        colors.add (color);
        bool failed = false;
        try {
            index.update_colors (42, colors);
        } catch (GLib.Error error) {
            failed = true;
        }
        assert (failed);
        var persisted_after = bytes_at (target);
        assert (persisted_after.length == persisted_before.length);
        for (int offset = 0; offset < persisted_before.length; offset++) {
            assert (persisted_after[offset] == persisted_before[offset]);
        }
        var in_memory = index.get_release_meta (42);
        assert (in_memory.colors == null);
        assert (in_memory.name.main == "Fixture");
        assert (in_memory.episodes.length == 2);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_search_index_update_colors () {
    try {
        var directory = GLib.DirUtils.make_tmp ("kitsune-release-actions-index-XXXXXX");
        var target = GLib.File.new_for_path (directory).get_child ("index.json");
        int64 now = 1000000;
        var writer = new Kitsune.AtomicFileWriter ();
        var index = new Kitsune.SearchIndex (target, writer, () => now);
        index.index_release (42, search_json (SEARCH_RELEASE));
        var before = parse_file (target);
        var updated_colors = new GLib.GenericArray<Kitsune.IndexedColor> ();
        var red = new Kitsune.IndexedColor ();
        red.channels = { 200, 20, 30 };
        updated_colors.add (red);
        var blue = new Kitsune.IndexedColor ();
        blue.channels = { 20, 30, 210 };
        updated_colors.add (blue);
        index.update_colors (42, updated_colors);
        var after = parse_file (target);
        assert (after.get_int_member ("version") == 1);
        var before_release = before.get_object_member ("releases").get_object_member ("42");
        var after_release = after.get_object_member ("releases").get_object_member ("42");
        foreach (var member in new string[] {
            "main", "english", "alternative", "description", "poster_preview",
            "type", "year", "is_ongoing", "is_adult", "episodes_total",
            "cached_at", "genres", "episodes"
        }) {
            assert (before_release.has_member (member));
            assert (after_release.get_member (member).equal (before_release.get_member (member)));
        }
        var colors = after_release.get_array_member ("colors");
        assert (colors != null && colors.get_length () == 2);
        assert (colors.get_element (0).get_array ().get_int_element (0) == 200);
        var reloaded = new Kitsune.SearchIndex (target, writer, () => now);
        var meta = reloaded.get_release_meta (42);
        assert (meta != null && meta.colors != null && meta.colors.length == 2);
        assert (meta.colors[0].channels[0] == 200 && meta.colors[0].channels[2] == 30);
        assert (meta.name.main == "Fixture");
        assert (meta.episodes.length == 2);
        index.index_release (42, search_json (SEARCH_RELEASE.replace ("/optimized.jpg", "/new.jpg")));
        assert (reloaded.get_release_meta (42).colors.length == 2);
        var updated = new Kitsune.SearchIndex (target, writer, () => now);
        updated.index_release (42, search_json (SEARCH_RELEASE.replace ("/optimized.jpg", "/new.jpg")));
        assert (updated.get_release_meta (42).colors.length == 2);
        assert (updated.get_release_meta (42).poster_preview != null);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

// --- R3: ReleaseView torrent/genre/accent integration ---------------------

[CCode (cname = "g_memory_settings_backend_new", cheader = "#define G_SETTINGS_ENABLE_BACKEND\n#include <gio/gsettingsbackend.h>\n#undef G_SETTINGS_ENABLE_BACKEND")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

private const string R3_PNG_RED =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";

private const string R3_RELEASE_JSON = """
{
  "id": 42,
  "alias": "r3-release",
  "name": {"main": "R3 Fixture"},
  "description": "R3 description",
  "type": {"value": "TV"},
  "year": 2024,
  "genres": [{"id": 7, "name": "Драма"}, {"id": 9, "name": "Комедия"}],
  "episodes": [{"id": "episode-1", "name": "Beginning", "ordinal": 1, "sort_order": 1, "duration": 125}],
  "members": [],
  "torrents": [
    {"id": 7, "size": 1073741824, "label": "Complete", "quality": {"value": "1080p"},
     "description": "1-2", "seeders": 5, "magnet": "magnet:?xt=urn:btih:abc123"},
    {"id": 0, "size": 524288000, "label": "No id", "magnet": "not-a-magnet"}
  ]
}
""";

private class R3Endpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int release_requests = 0;
    internal string release_json = R3_RELEASE_JSON;

    internal R3Endpoints () {
        server = new Soup.Server ("server-header", "Kitsune-Test");
        server.add_handler ("/", handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
                                 string path, GLib.HashTable<string, string>? query) {
        if (path.has_prefix ("/anime/releases/")) {
            release_requests++;
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                                  release_json.data);
            return;
        }
        if (path == "/anime/torrents/7/file") {
            message.set_status (200, null);
            message.get_response_headers ().set_content_type ("application/octet-stream", null);
            var chunk = new uint8[1024];
            GLib.Memory.set (chunk, 't', chunk.length);
            message.get_response_body ().append_bytes (new GLib.Bytes (chunk));
            message.get_response_body ().complete ();
            return;
        }
        if (path == "/poster.png") {
            message.set_status (200, null);
            message.set_response ("image/png", Soup.MemoryUse.COPY,
                                  GLib.Base64.decode (R3_PNG_RED));
            return;
        }
        message.set_status (404, null);
    }
}

private class R3PendingAction : Object {
    internal GLib.SourceFunc resume;
    internal GLib.Cancellable? cancellable;
    internal bool result = false;
    internal GLib.Error? error = null;

    internal R3PendingAction (owned GLib.SourceFunc resume, GLib.Cancellable? cancellable) {
        this.resume = (owned) resume;
        this.cancellable = cancellable;
    }
}

private class R3DeferredReleaseView : Kitsune.ReleaseView {
    internal GLib.GenericArray<R3PendingAction> downloads = new GLib.GenericArray<R3PendingAction> ();
    internal GLib.GenericArray<R3PendingAction> magnets = new GLib.GenericArray<R3PendingAction> ();

    internal R3DeferredReleaseView (Kitsune.Release release, Kitsune.ApiClient client,
                                    Kitsune.ImageLoader loader, Kitsune.Library? library,
                                    GLib.Settings settings, Kitsune.MagnetLauncher launcher,
                                    Kitsune.TorrentActions actions) {
        base (release, client, loader, library, settings, loader, null, launcher, actions);
    }

    protected override async bool download_torrent (Kitsune.TorrentActions actions,
        Kitsune.Torrent torrent, Kitsune.ApiTransport transport,
        GLib.Cancellable? cancellable) throws GLib.Error {
        var pending_action = new R3PendingAction (download_torrent.callback, cancellable);
        downloads.add (pending_action);
        yield;
        if (pending_action.error != null) {
            throw pending_action.error;
        }
        return pending_action.result;
    }

    protected override async bool launch_torrent_magnet (Kitsune.TorrentActions actions,
        string uri) throws GLib.Error {
        var pending_action = new R3PendingAction (launch_torrent_magnet.callback, null);
        magnets.add (pending_action);
        yield;
        if (pending_action.error != null) {
            throw pending_action.error;
        }
        return pending_action.result;
    }

    internal void complete_download (int index, bool result, GLib.Error? error = null) {
        complete (downloads, index, result, error);
    }

    internal void complete_magnet (int index, bool result, GLib.Error? error = null) {
        complete (magnets, index, result, error);
    }

    private void complete (GLib.GenericArray<R3PendingAction> pending, int index,
                           bool result, GLib.Error? error) {
        var action = pending.get (index);
        pending.remove_index (index);
        action.result = result;
        action.error = error;
        action.resume ();
    }
}

private class R3FailingLauncher : Object, Kitsune.MagnetLauncher {
    public int launches = 0;
    public async bool launch (string uri) throws GLib.Error {
        launches++;
        throw new GLib.IOError.FAILED ("Injected launcher failure");
    }
}

private class R3Fixture : Object {
    internal R3Endpoints endpoints;
    internal Kitsune.ApiClient client;
    internal string data_dir;
    internal string cache_dir;
    internal Kitsune.ImageLoader loader;
    internal GLib.Settings settings;
    internal Kitsune.Library library;
    internal Kitsune.MagnetLauncher launcher;
    internal Adw.ApplicationWindow window;
    internal Adw.NavigationView navigation;
    internal Kitsune.ReleaseView view;

    internal R3Fixture (GLib.Settings? settings = null, bool with_library = true,
                        Kitsune.MagnetLauncher? launcher = null, bool deferred_actions = false) {
        endpoints = new R3Endpoints ();
        client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        data_dir = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-r3-data-XXXXXX")).get_path ();
        cache_dir = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-r3-cache-XXXXXX")).get_path ();
        loader = new Kitsune.ImageLoader (GLib.File.new_for_path (cache_dir));
        this.settings = settings ?? new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
            new_memory_settings_backend ());
        if (with_library) {
            try {
                var paths = Kitsune.StoragePaths.for_profile (data_dir, cache_dir, "kitsune-r3");
                paths.data_dir.make_directory_with_parents (null);
                library = new Kitsune.Library (paths);
            } catch (GLib.Error error) {
                library = null;
            }
        }
        this.launcher = launcher ?? new RecordingLauncher ();
        navigation = new Adw.NavigationView ();
        window = new Adw.ApplicationWindow (null);
        window.set_content (navigation);
        window.set_default_size (1200, 900);
        var actions = new Kitsune.TorrentActions (null, this.launcher);
        var rel = r3_release ();
        if (deferred_actions) {
            view = new R3DeferredReleaseView (rel, client, loader, library,
                this.settings, this.launcher, actions);
        } else {
            view = new Kitsune.ReleaseView (rel, client, loader, library,
                this.settings, loader, null, this.launcher, actions);
            navigation.push (view);
            window.present ();
        }
    }

    internal void cleanup () {
        window.destroy ();
        endpoints.server.disconnect ();
        remove_tree (GLib.File.new_for_path (data_dir));
        remove_tree (GLib.File.new_for_path (cache_dir));
    }
}

private Kitsune.Release r3_release () {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (R3_RELEASE_JSON, -1);
        return new Kitsune.Release.from_json (parser.get_root ());
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void remove_tree (GLib.File file) {
    try {
        if (file.query_exists (null)) {
            file.delete_async.begin (-1, null, null);
        }
    } catch (GLib.Error error) {
    }
}

private bool r3_spin_until (owned GLib.SourceFunc condition, int timeout_ms = 5000) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (!condition ()) {
        if (timer.elapsed () * 1000 > timeout_ms) {
            return false;
        }
        while (GLib.MainContext.default ().iteration (false)) {}
        GLib.Thread.usleep (2000);
    }
    return true;
}

private Gtk.Widget? r3_find_by_icon (Gtk.Widget root, string icon) {
    var button = root as Gtk.Button;
    if (button != null && button.icon_name == icon) {
        return button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = r3_find_by_icon (child, icon);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.ListBox? r3_torrents_list (Gtk.Widget root) {
    var list = root as Gtk.ListBox;
    if (list != null) {
        for (var row = list.get_first_child (); row != null; row = row.get_next_sibling ()) {
            var action = row as Adw.ActionRow;
            if (action != null && r3_find_by_icon (action, "folder-download-symbolic") != null) {
                return list;
            }
        }
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = r3_torrents_list (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Picture? r3_gradient_bg (Gtk.Widget root) {
    var picture = root as Gtk.Picture;
    if (picture != null && picture.get_parent () is Gtk.Overlay) {
        return picture;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = r3_gradient_bg (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Overlay? r3_bg_wrapper (Gtk.Widget root) {
    var picture = root as Gtk.Picture;
    if (picture != null && picture.get_parent () is Gtk.Overlay) {
        return picture.get_parent () as Gtk.Overlay;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = r3_bg_wrapper (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void r3_show_torrents (Kitsune.ReleaseView view) {
    view.shown ();
    r3_spin_until (() => r3_torrents_list (view) != null &&
        r3_torrents_list (view).get_first_child () != null);
}

private void test_torrent_row_actions () {
    var fixture = new R3Fixture ();
    var recording = fixture.launcher as RecordingLauncher;
    assert (recording != null);
    try {
        var list = r3_torrents_list (fixture.view);
        assert (list != null);
        r3_show_torrents (fixture.view);
        list = r3_torrents_list (fixture.view);
        assert (list.get_first_child () != null);

        Adw.Toast? toast = null;
        int toast_count = 0;
        fixture.view.toast_requested.connect ((t) => {
            toast = t;
            toast_count++;
        });

        var download = r3_find_by_icon (list, "folder-download-symbolic") as Gtk.Button;
        assert (download != null);
        // The native save dialog cannot complete headless, so the view's
        // TorrentActions runs window-less; prove the loopback download itself
        // through the same transport the button uses.
        var torrent = fixture.view.release.torrents[0];
        var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-r3-dl-XXXXXX"));
        var destination = directory.get_child ("torrent.bin");
        var outcome = run_download (fixture.client.transport,
            Kitsune.TorrentActions.download_path (torrent), destination);
        assert (!outcome.failed);
        assert (bytes_at (destination).length == 1024);
        destination.delete ();
        directory.delete ();

        var magnet = r3_find_by_icon (list, "net.armatik.Kitsune.magnet-symbolic") as Gtk.Button;
        assert (magnet != null);
        magnet.clicked ();
        assert (r3_spin_until (() => recording.launched.length == 1 && toast_count == 1));
        assert (recording.launched.length == 1);
        assert (recording.launched[0] == "magnet:?xt=urn:btih:abc123");
        assert (toast_count == 1);
        assert (toast != null && toast.get_title () == "Magnet link opened");

        // Invalid magnet: no launch, exactly one failure toast.
        var rows = list.get_first_child ();
        var second = rows.get_next_sibling () as Adw.ActionRow;
        assert (second != null);
        var second_magnet = r3_find_by_icon (second, "net.armatik.Kitsune.magnet-symbolic") as Gtk.Button;
        assert (second_magnet != null);
        second_magnet.clicked ();
        assert (r3_spin_until (() => toast_count == 2));
        assert (recording.launched.length == 1);
        assert (toast_count == 2);
        assert (toast != null && toast.get_title () == "No magnet link");

        // Failing launcher: still exactly one toast per action.
        var failing = new R3FailingLauncher ();
        var failing_fixture = new R3Fixture (null, false, failing);
        try {
            r3_show_torrents (failing_fixture.view);
            Adw.Toast? fail_toast = null;
            int fail_count = 0;
            failing_fixture.view.toast_requested.connect ((t) => {
                fail_toast = t;
                fail_count++;
            });
            var failing_list = r3_torrents_list (failing_fixture.view);
            assert (failing_list != null);
            var failing_magnet = r3_find_by_icon (failing_list, "net.armatik.Kitsune.magnet-symbolic") as Gtk.Button;
            assert (failing_magnet != null);
            failing_magnet.clicked ();
            assert (r3_spin_until (() => fail_count == 1 && failing.launches == 1));
            assert (fail_count == 1);
            assert (failing.launches == 1);
            assert (fail_toast != null && fail_toast.get_title () == "Magnet launch failed");
        } finally {
            failing_fixture.cleanup ();
        }
    } finally {
        fixture.cleanup ();
    }
}

private void test_torrent_download_cancellation_and_dispose_are_silent () {
    var fixture = new R3Fixture (null, false, null, true);
    var actions = fixture.view as R3DeferredReleaseView;
    assert (actions != null);
    try {
        r3_show_torrents (fixture.view);
        var list = r3_torrents_list (fixture.view);
        var download = r3_find_by_icon (list, "folder-download-symbolic") as Gtk.Button;
        assert (download != null);
        Adw.Toast? toast = null;
        int toast_count = 0;
        fixture.view.toast_requested.connect ((t) => {
            toast = t;
            toast_count++;
        });

        download.clicked ();
        assert (r3_spin_until (() => actions.downloads.length == 1));
        download.clicked ();
        assert (r3_spin_until (() => actions.downloads.length == 2));
        var superseded = actions.downloads.get (0);
        assert (superseded.cancellable != null && superseded.cancellable.is_cancelled ());
        actions.complete_download (1, true);
        assert (r3_spin_until (() => toast_count == 1));
        actions.complete_download (0, false, new GLib.IOError.CANCELLED ("Superseded"));
        r3_spin_until (() => false, 100);
        assert (toast_count == 1);
        assert (toast.get_title () == "Torrent saved");

        download.clicked ();
        assert (r3_spin_until (() => actions.downloads.length == 1));
        fixture.view.dispose ();
        actions.complete_download (0, true);
        r3_spin_until (() => false, 100);
        assert (toast_count == 1);
    } finally {
        fixture.cleanup ();
    }
}

private void test_torrent_download_dismissed_is_silent_but_other_errors_toast () {
    var fixture = new R3Fixture (null, false, null, true);
    var actions = fixture.view as R3DeferredReleaseView;
    assert (actions != null);
    try {
        r3_show_torrents (fixture.view);
        var list = r3_torrents_list (fixture.view);
        var download = r3_find_by_icon (list, "folder-download-symbolic") as Gtk.Button;
        assert (download != null);
        Adw.Toast? toast = null;
        int toast_count = 0;
        fixture.view.toast_requested.connect ((t) => {
            toast = t;
            toast_count++;
        });

        download.clicked ();
        assert (r3_spin_until (() => actions.downloads.length == 1));
        actions.complete_download (0, false, new Gtk.DialogError.DISMISSED ("User dismissed"));
        r3_spin_until (() => false, 100);
        assert (toast_count == 0);

        download.clicked ();
        assert (r3_spin_until (() => actions.downloads.length == 1));
        actions.complete_download (0, false, new GLib.IOError.FAILED ("Injected failure"));
        assert (r3_spin_until (() => toast_count == 1));
        assert (toast != null && toast.get_title () == "Download failed");
    } finally {
        fixture.cleanup ();
    }
}

private void test_magnet_supersede_and_dispose_ignore_late_completion () {
    var fixture = new R3Fixture (null, false, null, true);
    var actions = fixture.view as R3DeferredReleaseView;
    assert (actions != null);
    try {
        r3_show_torrents (fixture.view);
        var list = r3_torrents_list (fixture.view);
        var magnet = r3_find_by_icon (list, "net.armatik.Kitsune.magnet-symbolic") as Gtk.Button;
        assert (magnet != null);
        int toast_count = 0;
        fixture.view.toast_requested.connect ((t) => toast_count++);

        magnet.clicked ();
        assert (r3_spin_until (() => actions.magnets.length == 1));
        magnet.clicked ();
        assert (r3_spin_until (() => actions.magnets.length == 2));
        actions.complete_magnet (1, true);
        assert (r3_spin_until (() => toast_count == 1));
        actions.complete_magnet (0, true);
        r3_spin_until (() => false, 100);
        assert (toast_count == 1);

        magnet.clicked ();
        assert (r3_spin_until (() => actions.magnets.length == 1));
        fixture.view.dispose ();
        actions.complete_magnet (0, true);
        r3_spin_until (() => false, 100);
        assert (toast_count == 1);
    } finally {
        fixture.cleanup ();
    }
}

private void test_genre_identity () {
    var fixture = new R3Fixture ();
    try {
        Kitsune.Genre? activated = null;
        int count = 0;
        fixture.view.genre_activated.connect ((genre) => {
            activated = genre;
            count++;
        });
        // Genre pills are label buttons inside the info box.
        var drama = r3_find_button_by_label (fixture.view, "Драма");
        assert (drama != null);
        drama.clicked ();
        assert (count == 1 && activated != null);
        assert (activated.id == 7 && activated.name == "Драма");
        var comedy = r3_find_button_by_label (fixture.view, "Комедия");
        assert (comedy != null);
        comedy.clicked ();
        assert (count == 2 && activated != null);
        assert (activated.id == 9 && activated.name == "Комедия");
    } finally {
        fixture.cleanup ();
    }
}

private Gtk.Button? r3_find_button_by_label (Gtk.Widget root, string label) {
    var button = root as Gtk.Button;
    if (button != null && button.get_label () == label) {
        return button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = r3_find_button_by_label (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void test_accent_cached_colors () {
    var fixture = new R3Fixture ();
    fixture.settings.set_int ("accent-fade-duration", 100);
    fixture.settings.set_boolean ("accent-mobile-enabled", true);
    try {
        fixture.settings.set_string ("release-page-style", "accent");
        fixture.library.search_index.index_release (42, search_json (R3_RELEASE_JSON));
        var colors = new GLib.GenericArray<Kitsune.IndexedColor> ();
        var red = new Kitsune.IndexedColor ();
        red.channels = { 200, 20, 30 };
        colors.add (red);
        var blue = new Kitsune.IndexedColor ();
        blue.channels = { 20, 30, 210 };
        colors.add (blue);
        fixture.library.search_index.update_colors (42, colors);

        fixture.view.shown ();
        var gradient = r3_gradient_bg (fixture.view);
        assert (gradient != null);
        assert (r3_spin_until (() => gradient.opacity > 0.0, 3000));
        assert (r3_spin_until (() => gradient.opacity >= 0.29, 3000));
        var style = gradient.get_style_context ();
        assert (style.has_class ("accent-glass") == false);
        // Cached colors must be reused: no extraction needed, poster not required.
    } finally {
        fixture.cleanup ();
    }
}

private void test_accent_extracted_lifecycle () {
    var fixture = new R3Fixture ();
    fixture.settings.set_int ("accent-fade-duration", 100);
    fixture.settings.set_boolean ("accent-mobile-enabled", true);
    GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", fixture.endpoints.base_url, true);
    try {
        fixture.settings.set_string ("release-page-style", "classic");
        // Give the release a poster served from loopback.
        fixture.endpoints.release_json = R3_RELEASE_JSON.replace (
            "\"description\": \"R3 description\",",
            "\"description\": \"R3 description\", \"poster\": {\"src\": \"%s/poster.png\"},"
                .printf (fixture.endpoints.base_url));
        try {
            fixture.library.release_cache.save (42, search_json (fixture.endpoints.release_json));
        } catch (GLib.Error error) {
            assert_not_reached ();
        }
        var release = r3_release ();
        release.poster = fixture.endpoints.base_url + "/poster.png";
        var view = new Kitsune.ReleaseView (release, fixture.client, fixture.loader,
            fixture.library, fixture.settings, fixture.loader, fixture.window,
            fixture.launcher, new Kitsune.TorrentActions (fixture.window, fixture.launcher));
        fixture.navigation.push (view);
        view.shown ();
        var gradient = r3_gradient_bg (view);
        var background = r3_bg_wrapper (view);
        assert (gradient != null && background != null);
        assert (r3_spin_until (() => background.opacity >= 0.14, 5000));
        assert (gradient.opacity == 0);
        fixture.settings.set_string ("release-page-style", "accent");
        assert (r3_spin_until (() => gradient.opacity > 0.0, 5000));
        assert (r3_spin_until (() => gradient.opacity >= 0.29, 3000));
        // Extracted colors are cached for reuse.
        assert (r3_spin_until (() => {
            var meta = fixture.library.search_index.get_release_meta (42);
            return meta != null && meta.colors != null && meta.colors.length >= 2;
        }, 3000));
    } finally {
        GLib.Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
        fixture.cleanup ();
    }
}

private void r3_add_cached_color (GLib.GenericArray<Kitsune.IndexedColor> colors, int[] channels) {
    var color = new Kitsune.IndexedColor ();
    color.channels = channels;
    colors.add (color);
}

private void test_accent_invalid_cached_channels () {
    var fixture = new R3Fixture ();
    try {
        fixture.settings.set_string ("release-page-style", "accent");
        fixture.library.search_index.index_release (42, search_json (R3_RELEASE_JSON));
        var colors = new GLib.GenericArray<Kitsune.IndexedColor> ();
        r3_add_cached_color (colors, { -1, 20, 30 });
        r3_add_cached_color (colors, { 200, -1, 30 });
        r3_add_cached_color (colors, { 200, 20, -1 });
        r3_add_cached_color (colors, { 256, 20, 30 });
        r3_add_cached_color (colors, { 200, 256, 30 });
        r3_add_cached_color (colors, { 200, 20, 256 });
        r3_add_cached_color (colors, { 200, 20 });
        r3_add_cached_color (colors, { 200, 20, 30, 40 });
        fixture.library.search_index.update_colors (42, colors);
        fixture.view.shown ();
        var gradient = r3_gradient_bg (fixture.view);
        assert (gradient != null);
        assert (!r3_spin_until (() => gradient.opacity > 0.0, 300));
        assert (gradient.opacity == 0);
    } finally {
        fixture.cleanup ();
    }
}

private void test_accent_classic_cleanup () {
    var fixture = new R3Fixture ();
    fixture.settings.set_int ("accent-fade-duration", 100);
    fixture.settings.set_boolean ("accent-mobile-enabled", true);
    try {
        fixture.settings.set_string ("release-page-style", "accent");
        fixture.library.search_index.index_release (42, search_json (R3_RELEASE_JSON));
        var colors = new GLib.GenericArray<Kitsune.IndexedColor> ();
        var red = new Kitsune.IndexedColor ();
        red.channels = { 200, 20, 30 };
        colors.add (red);
        fixture.library.search_index.update_colors (42, colors);
        fixture.view.shown ();
        var gradient = r3_gradient_bg (fixture.view);
        assert (r3_spin_until (() => gradient.opacity >= 0.29, 3000));
        fixture.settings.set_string ("release-page-style", "classic");
        assert (gradient.opacity == 0);
        assert (gradient.paintable == null);
        var style = gradient.get_style_context ();
        assert (!style.has_class ("accent-glass"));
    } finally {
        fixture.cleanup ();
    }
}

private void test_accent_mobile_toggle () {
    var fixture = new R3Fixture ();
    fixture.settings.set_int ("accent-fade-duration", 100);
    try {
        fixture.settings.set_string ("release-page-style", "accent");
        fixture.settings.set_boolean ("accent-mobile-enabled", false);
        fixture.library.search_index.index_release (42, search_json (R3_RELEASE_JSON));
        var colors = new GLib.GenericArray<Kitsune.IndexedColor> ();
        var red = new Kitsune.IndexedColor ();
        red.channels = { 200, 20, 30 };
        colors.add (red);
        fixture.library.search_index.update_colors (42, colors);
        assert (r3_spin_until (() => fixture.window.get_allocated_width () > 0, 5000));
        bool starts_wide = fixture.window.get_allocated_width () > 550;
        if (!starts_wide) {
            fixture.settings.set_boolean ("accent-mobile-enabled", true);
        }
        fixture.view.shown ();
        var gradient = r3_gradient_bg (fixture.view);
        assert (r3_spin_until (() => gradient.opacity >= 0.29, 3000));
        // Wide coverage: toggling the mobile setting live re-applies without
        // dropping the accent while the window stays wide.
        if (starts_wide) {
            fixture.settings.set_boolean ("accent-mobile-enabled", true);
            assert (r3_spin_until (() => gradient.opacity >= 0.29, 1000));
            fixture.settings.set_boolean ("accent-mobile-enabled", false);
            assert (r3_spin_until (() => gradient.opacity >= 0.29, 1000));
            // Narrow coverage: resize below the 550px breakpoint.
            fixture.window.set_default_size (400, 800);
            assert (r3_spin_until (() => fixture.view.get_allocated_width () > 0 &&
                fixture.view.get_allocated_width () <= 550, 5000));
        } else {
            fixture.settings.set_boolean ("accent-mobile-enabled", false);
        }
        assert (r3_spin_until (() => gradient.opacity == 0, 5000));
        fixture.settings.set_boolean ("accent-mobile-enabled", true);
        assert (r3_spin_until (() => gradient.opacity >= 0.29, 3000));
        fixture.settings.set_boolean ("accent-mobile-enabled", false);
        assert (r3_spin_until (() => gradient.opacity == 0, 5000));
        // Back to wide: the accent returns regardless of the mobile setting.
        if (starts_wide) {
            fixture.window.set_default_size (1200, 900);
            assert (r3_spin_until (() => fixture.view.get_allocated_width () > 550, 5000));
            assert (r3_spin_until (() => gradient.opacity >= 0.29, 5000));
        }
    } finally {
        fixture.cleanup ();
    }
}

private void test_accent_fade_and_glass () {
    var fixture = new R3Fixture ();
    fixture.settings.set_int ("accent-fade-duration", 100);
    fixture.settings.set_boolean ("accent-mobile-enabled", true);
    try {
        fixture.settings.set_string ("release-page-style", "accent");
        fixture.settings.set_boolean ("accent-glass-effect", true);
        fixture.settings.set_int ("accent-fade-duration", 100);
        fixture.library.search_index.index_release (42, search_json (R3_RELEASE_JSON));
        var colors = new GLib.GenericArray<Kitsune.IndexedColor> ();
        var red = new Kitsune.IndexedColor ();
        red.channels = { 200, 20, 30 };
        colors.add (red);
        fixture.library.search_index.update_colors (42, colors);
        fixture.view.shown ();
        var gradient = r3_gradient_bg (fixture.view);
        assert (r3_spin_until (() => gradient.opacity >= 0.29, 3000));
        var style = gradient.get_style_context ();
        assert (style.has_class ("accent-glass"));
    } finally {
        fixture.cleanup ();
    }
}

private void test_accent_failure_fallback () {
    var fixture = new R3Fixture ();
    GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", fixture.endpoints.base_url, true);
    try {
        fixture.settings.set_string ("release-page-style", "accent");
        // No cached colors and a poster that fails to load: classic stays usable.
        fixture.endpoints.release_json = R3_RELEASE_JSON.replace (
            "\"description\": \"R3 description\",",
            "\"description\": \"R3 description\", \"poster\": {\"src\": \"%s/missing.png\"},"
                .printf (fixture.endpoints.base_url));
        try {
            fixture.library.release_cache.save (42, search_json (fixture.endpoints.release_json));
        } catch (GLib.Error error) {
            assert_not_reached ();
        }
        var release = r3_release ();
        release.poster = fixture.endpoints.base_url + "/missing.png";
        var view = new Kitsune.ReleaseView (release, fixture.client, fixture.loader,
            fixture.library, fixture.settings, fixture.loader, fixture.window,
            fixture.launcher, new Kitsune.TorrentActions (fixture.window, fixture.launcher));
        fixture.navigation.push (view);
        view.shown ();
        var gradient = r3_gradient_bg (view);
        assert (gradient != null);
        assert (!r3_spin_until (() => gradient.opacity > 0.0, 1500));
        assert (gradient.opacity == 0);
        assert (gradient.paintable == null);
        // Details remain populated.
        assert (r3_find_button_by_label (view, "Драма") != null);
    } finally {
        GLib.Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
        fixture.cleanup ();
    }
}
