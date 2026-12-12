// SPDX-License-Identifier: GPL-3.0-or-later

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

private const string PNG_A_BASE64 =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==";
private const string PNG_B_BASE64 =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGNgYPj/HwADAgH/5ncLrgAAAABJRU5ErkJggg==";

private string anchors_path;

private uint8[] png_bytes () {
    return GLib.Base64.decode (PNG_A_BASE64);
}

private uint8[] png_b_bytes () {
    return GLib.Base64.decode (PNG_B_BASE64);
}

private bool bytes_equal (GLib.Bytes a, GLib.Bytes b) {
    if (a.get_size () != b.get_size ()) {
        return false;
    }
    return GLib.Memory.cmp (a.get_data (), b.get_data (), a.get_size ()) == 0;
}

private void prepare_image_test_tls () throws GLib.Error {
    var anchors_dir = GLib.DirUtils.make_tmp ("kitsune-image-anchors-XXXXXX");
    anchors_path = GLib.Path.build_filename (anchors_dir, "cert.pem");
    GLib.FileUtils.set_contents (anchors_path, TEST_CERT_PEM);
}

private void cleanup_image_test_tls () {
    remove_tree (GLib.File.new_for_path (GLib.Path.get_dirname (anchors_path)));
}

private Soup.Session test_session () throws GLib.Error {
    var session = new Soup.Session ();
    session.tls_database = GLib.TlsFileDatabase.@new (anchors_path);
    return session;
}

private class ImageTestServer : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int total_hits = 0;
    internal bool paused = false;
    internal bool midbody_started = false;
    private GLib.HashTable<string, int> hits;
    private Soup.ServerMessage? paused_message = null;
    private Soup.ServerMessage? midbody_message = null;

    internal ImageTestServer () throws GLib.Error {
        var certificate = new GLib.TlsCertificate.from_pem (TEST_CERT_PEM + TEST_KEY_PEM, -1);
        server = new Soup.Server ("server-header", "Kitsune-Test", "tls-certificate", certificate);
        hits = new GLib.HashTable<string, int> (GLib.str_hash, GLib.str_equal);
        server.add_handler (null, handle_request);
        server.listen_local (0, Soup.ServerListenOptions.HTTPS);
        base_url = "https://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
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
        if (path == "/slow") {
            paused = true;
            paused_message = message;
            return;
        }
        if (path == "/slow-read") {
            message.set_status (200, null);
            message.get_response_headers ().set_content_type ("image/png", null);
            message.get_response_headers ().set_encoding (Soup.Encoding.CHUNKED);
            var data = png_bytes ();
            int split = data.length / 2;
            message.get_response_body ().append_bytes (new GLib.Bytes (data[0:split]));
            midbody_message = message;
            midbody_started = true;
            return;
        }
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
        if (path == "/missing" || path == "/missing.png") {
            respond (message, 404, "text/plain", "no".data);
            return;
        }
        respond (message, 200, "image/png", path == "/b.png" ? png_b_bytes () : png_bytes ());
    }

    internal void release () {
        if (paused_message != null) {
            var message = paused_message;
            paused_message = null;
            paused = false;
            respond (message, 200, "image/png", png_bytes ());
        }
    }

    internal void release_midbody () {
        if (midbody_message != null) {
            var message = midbody_message;
            midbody_message = null;
            midbody_started = false;
            var data = png_bytes ();
            int split = data.length / 2;
            message.get_response_body ().append_bytes (new GLib.Bytes (data[split:data.length]));
            message.get_response_body ().complete ();
        }
    }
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
