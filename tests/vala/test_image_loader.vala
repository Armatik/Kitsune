// SPDX-License-Identifier: GPL-3.0-or-later

// Self-signed test-only certificate for the loopback HTTPS server
// (CN=localhost, SAN IP:127.0.0.1). Never used outside this test.
private const string TEST_CERT_PEM = """-----BEGIN CERTIFICATE-----
MIIDJDCCAgygAwIBAgIUOQz/zQhQLPa2DlQNV3XC9Frcom0wDQYJKoZIhvcNAQEL
BQAwFDESMBAGA1UEAwwJbG9jYWxob3N0MCAXDTI2MTIwOTIxNTIzMloYDzIxMjYx
MTE1MjE1MjMyWjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwggEiMA0GCSqGSIb3DQEB
AQUAA4IBDwAwggEKAoIBAQCT+PJWzaZgdInC9WuJNmxPq5RVQx16+I8ZBSSSF1Bs
L8kvM+/9Eg7sY3RTRAHhqcNQmGcm2+qRxaQ4RCe8YOMHtYvL4PUcgk+7s39SLkOL
T81aPMEvhXlLuQ6SOqWh4kVM++RGqtST8RoVL3Lvfqc5TL5OLaYtCLVJgW0FJeNj
3OzP3TFwW+rhceHixSarYmfHqCN5wTnOZAW7T4F//eP9viPZ2sRnohjq110O2gCX
E9ZZXdHA4qQMifOIAy0E8qmhm6gHB4UTlgg0uzjBFYL57I3rDX0MJnnHpn+T/9H6
uO/EBwqWHZO9zgEwzGMYJuPSq9a2M4MV0zbzg1MEvk8LAgMBAAGjbDBqMB0GA1Ud
DgQWBBT8hfD2JseTSUc9Rq8ULzgYJxiNzjAfBgNVHSMEGDAWgBT8hfD2JseTSUc9
Rq8ULzgYJxiNzjAMBgNVHRMEBTADAQH/MBoGA1UdEQQTMBGHBH8AAAGCCWxvY2Fs
aG9zdDANBgkqhkiG9w0BAQsFAAOCAQEAiMZ1Dg3mp2slO2BFuRPJ1BuVAQA3Q+ez
Y7jQDLwTY+7pVUt25PQxvo001O2r+YdLkx1zCz0qZACv225/6rJPLWzldT8KSaq8
zWXLxBz2O4NSoYeKBoGOPl9yyFK6WblzSWyqF2B7bUJpq5TPSsxv4976YPom/O2X
x/gvmRrSND9tdWuEMKsHhaHECoiSHgjzJFwxf74Z7xWn+kQTSsHieQcTQdZvPlDY
ftl84DEEE6wYNB85jqAV93MU9236R7/8/082qnel78gcYiee5WSuFSvN+e+CMxrs
qK3+gCD5ByRRxxakouxGU8surExUBsl4Ej0d48+i/x+oRoOGv0kstA==
-----END CERTIFICATE-----
""";

private const string TEST_KEY_PEM = """-----BEGIN PRIVATE KEY-----
MIIEvAIBADANBgkqhkiG9w0BAQEFAASCBKYwggSiAgEAAoIBAQCT+PJWzaZgdInC
9WuJNmxPq5RVQx16+I8ZBSSSF1BsL8kvM+/9Eg7sY3RTRAHhqcNQmGcm2+qRxaQ4
RCe8YOMHtYvL4PUcgk+7s39SLkOLT81aPMEvhXlLuQ6SOqWh4kVM++RGqtST8RoV
L3Lvfqc5TL5OLaYtCLVJgW0FJeNj3OzP3TFwW+rhceHixSarYmfHqCN5wTnOZAW7
T4F//eP9viPZ2sRnohjq110O2gCXE9ZZXdHA4qQMifOIAy0E8qmhm6gHB4UTlgg0
uzjBFYL57I3rDX0MJnnHpn+T/9H6uO/EBwqWHZO9zgEwzGMYJuPSq9a2M4MV0zbz
g1MEvk8LAgMBAAECggEAAQcXGR7nhhROdUytY7AS6NYTuyiIAWJ4N/UZr8FlXRhT
M4vkTE5+TQpUdKmXFmv5P8uMgoVqJ9CxbHSeDrMLkJz5rL+nZCchik0GWC9FvSd0
5n4Kh3EhX7MYKfrUoKmzeoPmA3mh7VRyLm3RxLO3/Jq5raL9MaM1rcjY1X18X/qr
ntOhVTLfOqnk63Qb34iGosUoKrirAiEWqjoBcs+jWldYwmldUCBIPHuDENhDC4Jc
7EFhKHBrAi+gOMgji6wFRCvgQxfMw1HjGH2bL1lmvFIOz1L8Tle586iOVswN/nlT
tDEVBIGCTjF0F1QnfnUvTyOGAZrNFIBDMp38nR5y8QKBgQDGPR+1a4CjcaQLwBeu
qMMghV+N4XpeEuycrKJmzGyPi27KztspAXbPuqF8ALJABQz2OC7LtYu3RtiLrkPV
scF63MeCYnNwI1EIFH+dncDbJaVphd19TquE1yGsjPLg6ej9ntZ3bjFv1CPqRvt9
K3nN122qaBch4+2z7GnSF9D/MQKBgQC/FmVHzx93sSoHPxB13jbyKk8udQe8oaJF
WmorlW3N8X6hE41+oGvC/kuxbEWfhASR+pSvWCmVuW5vNtB/pS0Xyed+nkNcNM1A
B9dM/DF0te3UaK1ZE2ubA+sYMgrnNQCXBVhjxLtommdID6Rg2LP3VZt0gWaERUuT
N+1pDnM6+wKBgFJejXFVZNME4hPb0jtJdiJqKKUMXkr+dAA5nxU1tZoDZpqwTtIA
AL0ZoAWlSGtfbd5Uw+Ty30XdExce5qLBRFJnsCJWA/9BPWctFUWJidvFDbEF5V0u
tgfxV9WZj0WzC5NuT1C6oaIEtJOgwNhmmyrTa4bVz17OlTMgdWvNZ5LRAoGAeP2d
M1KaAhdTHTN5IKiK8dqIOEoxk+Zj8LXG88GxvOxj2Wmf9cVtdhG9q6F6k/3rRuL6
seuIqRy4KAL1EV1sp9tXkHx0+jUUoK5WTJCCX/uxkwSUfgol4AkjGjbVYH/W18iy
prkyUJEzRBVjZ07O5JR30dT9LFMT/ysyT4quu3ECgYB0AC8DcFKume0xqR3itXB6
rqPrySE4JsZeXXIjsrD5r9ATBgdvIijVfdVXK/YRN1Jbw8fq78TcUT+G135xIxg9
7Z+JkGwHMgLN3s446kfv7VjqETHuuymPa0+vO0zNhKthw4fzNhwP8nCdEo3hn6sl
lHFMHP0T+WKtEVXB8Y3n/w==
-----END PRIVATE KEY-----
""";

private const string PNG_1X1_BASE64 =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";

private string anchors_path;

private uint8[] png_bytes () {
    return GLib.Base64.decode (PNG_1X1_BASE64);
}

private class ImageTestServer : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int total_hits = 0;
    private GLib.HashTable<string, int> hits;

    internal ImageTestServer () throws GLib.Error {
        var certificate = new GLib.TlsCertificate.from_pem (TEST_CERT_PEM + TEST_KEY_PEM, -1);
        server = new Soup.Server ("server-header", "Kitsune-Test", "tls-certificate", certificate);
        hits = new GLib.HashTable<string, int> (GLib.str_hash, GLib.str_equal);
        server.add_handler (null, handle_request);
        server.listen_local (0, Soup.ServerListenOptions.HTTPS);
        var uri = server.get_uris ().data;
        base_url = "https://127.0.0.1:%u".printf (uri.get_port ());
    }

    ~ImageTestServer () {
        server.disconnect ();
    }

    internal int hits_for (string path) {
        int? count = hits.get (path);
        return count ?? 0;
    }

    private static void respond (Soup.ServerMessage message, uint status, string content_type, uint8[] data) {
        message.set_status (status, null);
        message.set_response (content_type, Soup.MemoryUse.COPY, data);
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        total_hits++;
        hits.set (path, hits_for (path) + 1);

        if (path == "/oversize") {
            var data = new uint8[30 * 1024 * 1024 + 1];
            GLib.Memory.set (data, 'x', data.length);
            respond (message, 200, "application/octet-stream", data);
            return;
        }
        if (path == "/garbage.png") {
            respond (message, 200, "image/png", "not-an-image".data);
            return;
        }
        if (path == "/missing.png") {
            respond (message, 404, "text/plain", "nope".data);
            return;
        }
        respond (message, 200, "image/png", png_bytes ());
    }
}

private Soup.Session test_session () throws GLib.Error {
    var session = new Soup.Session ();
    session.tls_database = GLib.TlsFileDatabase.@new (anchors_path);
    return session;
}

private class LoadOutcome : Object {
    internal Gdk.Texture? texture;
    internal int completions = 0;
}

private LoadOutcome run_load (Kitsune.ImageLoader loader, string url) {
    var outcome = new LoadOutcome ();
    loader.load.begin (url, (source, result) => {
        outcome.texture = loader.load.end (result);
        outcome.completions++;
    });
    var context = GLib.MainContext.default ();
    while (outcome.completions == 0) {
        context.iteration (true);
    }
    return outcome;
}

private bool bytes_equal (GLib.Bytes a, GLib.Bytes b) {
    if (a.get_size () != b.get_size ()) {
        return false;
    }
    return GLib.Memory.cmp (a.get_data (), b.get_data (), a.get_size ()) == 0;
}

private GLib.File disk_path (GLib.File root, string url, string ext) {
    var hash = GLib.Checksum.compute_for_string (GLib.ChecksumType.SHA256, url);
    return root.get_child (hash.substring (0, 16) + ext);
}

private void remove_tree (GLib.File file) {
    try {
        var enumerator = file.enumerate_children ("standard::name,standard::type",
            GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        GLib.FileInfo? info;
        while ((info = enumerator.next_file (null)) != null) {
            var child = file.get_child (info.get_name ());
            if (info.get_file_type () == GLib.FileType.DIRECTORY) {
                remove_tree (child);
            } else {
                child.delete (null);
            }
        }
        file.delete (null);
    } catch (GLib.Error error) {
    }
}

private void test_rejects_non_https () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());

        var uri = GLib.Uri.parse (fixture.base_url, GLib.UriFlags.NONE);
        string http_url = "http://127.0.0.1:%u/poster.png".printf (uri.get_port ());
        assert (run_load (loader, http_url).texture == null);
        assert (run_load (loader, "//127.0.0.1/poster.png").texture == null);
        assert (run_load (loader, "ftp://127.0.0.1/poster.png").texture == null);
        assert (run_load (loader, "").texture == null);
        assert (run_load (loader, "not a url").texture == null);
        assert (fixture.total_hits == 0);

        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_miss_memory_hit_and_disk_hit () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        string url = fixture.base_url + "/poster.png";

        var miss = run_load (loader, url);
        assert (miss.texture != null);
        assert (miss.texture.get_width () == 1);
        assert (miss.texture.get_height () == 1);
        assert (fixture.hits_for ("/poster.png") == 1);

        var file = disk_path (root, url, ".png");
        assert (file.query_exists (null));
        var stored = file.load_bytes (null, null);
        assert (bytes_equal (stored, new GLib.Bytes (png_bytes ())));

        var memory_hit = run_load (loader, url);
        assert (memory_hit.texture == miss.texture);
        assert (fixture.hits_for ("/poster.png") == 1);

        var fresh_loader = new Kitsune.ImageLoader (root, test_session ());
        var disk_hit = run_load (fresh_loader, url);
        assert (disk_hit.texture != null);
        assert (disk_hit.texture.get_width () == 1);
        assert (fixture.hits_for ("/poster.png") == 1);

        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_corrupt_disk_file_removed_and_refetched () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        string url = fixture.base_url + "/poster.png";

        var file = disk_path (root, url, ".png");
        file.replace_contents ("corrupted".data, null, false, GLib.FileCreateFlags.NONE, null, null);
        assert (file.query_exists (null));

        var outcome = run_load (loader, url);
        assert (outcome.texture != null);
        assert (fixture.hits_for ("/poster.png") == 1);
        var stored = file.load_bytes (null, null);
        assert (bytes_equal (stored, new GLib.Bytes (png_bytes ())));

        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_oversize_rejected_and_not_cached () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        string url = fixture.base_url + "/oversize";

        assert (run_load (loader, url).texture == null);
        assert (!disk_path (root, url, ".jpg").query_exists (null));
        assert (run_load (loader, url).texture == null);
        assert (fixture.hits_for ("/oversize") == 2);

        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_extension_whitelist_and_fallback () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());

        string[] paths = { "/pic.gif", "/noext", "/photo.JPEG", "/a.webp", "/b.avif", "/c.jpg" };
        string[] exts = { ".jpg", ".jpg", ".jpeg", ".webp", ".avif", ".jpg" };
        for (var index = 0; index < paths.length; index++) {
            string url = fixture.base_url + paths[index];
            var outcome = run_load (loader, url);
            assert (outcome.texture != null);
            assert (disk_path (root, url, exts[index]).query_exists (null));
        }

        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_decode_failure_not_cached () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        string url = fixture.base_url + "/garbage.png";

        assert (run_load (loader, url).texture == null);
        assert (!disk_path (root, url, ".png").query_exists (null));
        assert (run_load (loader, url).texture == null);
        assert (fixture.hits_for ("/garbage.png") == 2);

        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_http_error_returns_null () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());
        string url = fixture.base_url + "/missing.png";

        assert (run_load (loader, url).texture == null);
        assert (!disk_path (root, url, ".png").query_exists (null));

        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_connection_failure_returns_null () {
    try {
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());

        assert (run_load (loader, "https://127.0.0.1:1/poster.png").texture == null);

        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_memory_lru_eviction_at_300 () {
    try {
        var fixture = new ImageTestServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-image-loader-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, test_session ());

        string first_url = fixture.base_url + "/p0.png";
        string last_url = fixture.base_url + "/p300.png";
        for (var index = 0; index <= 300; index++) {
            string url = fixture.base_url + "/p%u.png".printf (index);
            assert (run_load (loader, url).texture != null);
        }
        assert (fixture.total_hits == 301);

        // Disk copies would mask memory eviction, so drop them for the probes.
        disk_path (root, first_url, ".png").delete (null);
        disk_path (root, last_url, ".png").delete (null);

        assert (run_load (loader, first_url).texture != null);
        assert (fixture.hits_for ("/p0.png") == 2);
        assert (run_load (loader, last_url).texture != null);
        assert (fixture.hits_for ("/p300.png") == 1);

        remove_tree (root);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);

    try {
        var anchors_dir = GLib.DirUtils.make_tmp ("kitsune-image-anchors-XXXXXX");
        anchors_path = GLib.Path.build_filename (anchors_dir, "cert.pem");
        GLib.FileUtils.set_contents (anchors_path, TEST_CERT_PEM);
    } catch (GLib.Error error) {
        GLib.error ("Could not prepare TLS anchors: %s", error.message);
    }

    Test.add_func ("/image-loader/rejects-non-https", test_rejects_non_https);
    Test.add_func ("/image-loader/miss-memory-hit-disk-hit", test_miss_memory_hit_and_disk_hit);
    Test.add_func ("/image-loader/corrupt-disk-removed", test_corrupt_disk_file_removed_and_refetched);
    Test.add_func ("/image-loader/oversize-rejected", test_oversize_rejected_and_not_cached);
    Test.add_func ("/image-loader/extension-whitelist", test_extension_whitelist_and_fallback);
    Test.add_func ("/image-loader/decode-failure-not-cached", test_decode_failure_not_cached);
    Test.add_func ("/image-loader/http-error", test_http_error_returns_null);
    Test.add_func ("/image-loader/connection-failure", test_connection_failure_returns_null);
    Test.add_func ("/image-loader/memory-lru-eviction", test_memory_lru_eviction_at_300);

    int result = Test.run ();

    remove_tree (GLib.File.new_for_path (GLib.Path.get_dirname (anchors_path)));
    return result;
}
