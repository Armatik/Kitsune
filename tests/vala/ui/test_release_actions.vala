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
    while (!outcome.completed && !outcome.failed) context.iteration (true);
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
    public bool launch (string uri) {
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
    actions.launch_magnet ("magnet:?xt=urn:btih:abc");
    actions.launch_magnet ("https://example.invalid/torrent");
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

private void test_failures_preserve_destination () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-actions-XXXXXX"));
        string[] paths = {
            "/status/500",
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
    assert (glass.contains ("background-blend-mode: normal, overlay"));
    assert (glass.contains ("background-size: 64px 64px, cover"));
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
    assert (blend_modes[0] == "normal");
    assert (sizes[0] == "64px 64px");
    string image_section = css.substring (image_start, blend_start - image_start - 2);
    for (int index = 1; index <= points; index++) {
        assert (blend_modes[index] == "overlay");
        assert (sizes[index] == "cover");
    }
    assert (image_section.has_prefix ("url(\"data:image/png;base64,"));
    int noise_end = image_section.index_of ("\")");
    assert (noise_end > 0);
    int position = noise_end + 4;
    for (int index = 0; index < points; index++) {
        string layer = image_section.substring (position);
        print ("P[%d]=[%s]\n", position, layer.substring (0, 40));
        int next = layer.index_of (", radial-gradient(");
        if (next >= 0) layer = layer.substring (0, next);
        assert (layer.has_prefix ("radial-gradient("));
        assert (layer.contains (
            "rgba(%u,%u,%u,".printf (colors[index].r, colors[index].g, colors[index].b)));
        position += layer.length + 2;
    }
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
    while (!outcome.completed && !outcome.failed) context.iteration (true);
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
