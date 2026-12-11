// SPDX-License-Identifier: GPL-3.0-or-later

private const int64 LIMIT = 10 * 1024 * 1024;

private class ApiTestServer : Object {
    private Soup.Server server;
    internal string base_url;

    internal ApiTestServer () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~ApiTestServer () {
        server.disconnect ();
    }

    private static uint8[] repeated_bytes (size_t length) {
        var data = new uint8[length];
        GLib.Memory.set (data, 'x', length);
        return data;
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
                                 string path, GLib.HashTable? query) {
        if (path.has_prefix ("/length/")) {
            var data = repeated_bytes ((size_t) uint64.parse (path.substring (8)));
            message.set_status (200, null);
            message.set_response ("application/octet-stream", Soup.MemoryUse.COPY, data);
            return;
        }
        if (path.has_prefix ("/status/")) {
            message.set_status ((uint) int.parse (path.substring (8)), null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            return;
        }
        if (path == "/chunked-oversize" || path == "/missing-length-oversize") {
            message.set_status (200, null);
            message.get_response_headers ().set_content_type ("application/octet-stream", null);
            if (path == "/chunked-oversize") {
                message.get_response_headers ().set_encoding (Soup.Encoding.CHUNKED);
            } else {
                message.get_response_headers ().remove ("content-length");
            }
            var chunk = repeated_bytes (64 * 1024);
            for (var index = 0; index <= 160; index++) {
                message.get_response_body ().append_bytes (new GLib.Bytes (chunk));
            }
            message.get_response_body ().complete ();
            return;
        }
        message.set_status (404, null);
        message.set_response (null, Soup.MemoryUse.COPY, null);
    }
}

private class DownloadOutcome : Object {
    public bool completed { get; private set; default = false; }
    public bool failed { get; private set; default = false; }
    public string message { get; private set; default = ""; }

    public void complete () { completed = true; }
    public void fail (string text) { failed = true; message = text; }
}

private DownloadOutcome run_download (Kitsune.ApiTransport transport, string path,
                                      GLib.File destination, GLib.Cancellable? cancellable = null) {
    var outcome = new DownloadOutcome ();
    transport.download_to_file.begin (path, destination, cancellable, (source, result) => {
        try {
            transport.download_to_file.end (result);
            outcome.complete ();
        } catch (GLib.Error error) {
            outcome.fail (error.message);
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
        var outcome = run_download (transport, "/length/17", destination);
        assert (!outcome.failed);
        assert (bytes_at (destination).length == 17);
        assert (contains_only_destination (directory, destination));
        destination.delete ();
        directory.delete ();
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
            assert (bytes_at (destination).length == 8);
            assert (contains_only_destination (directory, destination));
            destination.delete ();
        }
        directory.delete ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_cancellation_preserves_destination () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url, "test", 1000, 20);
        var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-actions-XXXXXX"));
        var destination = seed_destination (directory, "kitsune-release-actions-cancel.bin", "sentinel".data);
        var cancellable = new GLib.Cancellable ();
        var outcome = new DownloadOutcome ();
        transport.download_to_file.begin ("/missing-length-oversize", destination, cancellable, (source, result) => {
            try {
                transport.download_to_file.end (result);
                outcome.complete ();
            } catch (GLib.Error error) {
                outcome.fail (error.message);
            }
        });
        var context = GLib.MainContext.default ();
        while (!outcome.completed && !outcome.failed) {
            context.iteration (true);
            cancellable.cancel ();
        }
        assert (outcome.failed);
        assert (bytes_at (destination).length == 8);
        assert (contains_only_destination (directory, destination));
        destination.delete ();
        directory.delete ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/release-actions/validation-and-launcher", () => {
        test_validation_and_injection ();
    });
    Test.add_func ("/release-actions/success-atomic-replacement", () => {
        test_success_atomic_replacement ();
    });
    Test.add_func ("/release-actions/failures-preserve-destination", () => {
        test_failures_preserve_destination ();
    });
    Test.add_func ("/release-actions/cancellation", () => {
        test_cancellation_preserves_destination ();
    });
    return Test.run ();
}