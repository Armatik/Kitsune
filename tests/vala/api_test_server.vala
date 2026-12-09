// SPDX-License-Identifier: GPL-3.0-or-later

internal class ApiTestServer : Object {
    internal Soup.Server server;
    internal string base_url;
    internal string method = "";
    internal string path = "";
    internal string authorization = "";
    internal string user_agent = "";
    internal string request_body = "";

    private Soup.ServerMessage? delayed_message;

    internal ApiTestServer () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        var uri = server.get_uris ().data;
        base_url = "http://127.0.0.1:%u".printf (uri.get_port ());
    }

    ~ApiTestServer () {
        release_delayed ();
        server.disconnect ();
    }

    internal void release_delayed () {
        if (delayed_message != null) {
            delayed_message.unpause ();
            delayed_message = null;
        }
    }

    private static uint8[] repeated_bytes (size_t length, uint8 value = 'x') {
        var data = new uint8[length];
        GLib.Memory.set (data, value, length);
        return data;
    }

    private static void respond (Soup.ServerMessage message, uint status, string content_type, uint8[] data) {
        message.set_status (status, null);
        message.set_response (content_type, Soup.MemoryUse.COPY, data);
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        this.method = message.get_method ();
        this.path = path;
        authorization = message.get_request_headers ().get_one ("Authorization") ?? "";
        user_agent = message.get_request_headers ().get_one ("User-Agent") ?? "";
        request_body = (string) message.get_request_body ().flatten ().get_data ();

        if (path == "/slow") {
            delayed_message = message;
            message.pause ();
            return;
        }

        if (path == "/empty") {
            message.set_status (204, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            return;
        }

        if (path == "/malformed") {
            respond (message, 200, "application/json", "not-json".data);
            return;
        }

        if (path.has_prefix ("/length/")) {
            size_t length = (size_t) uint64.parse (path.substring (8));
            respond (message, 200, "application/octet-stream", repeated_bytes (length));
            return;
        }

        if (path == "/chunked") {
            message.set_status (200, null);
            message.get_response_headers ().set_content_type ("application/json", null);
            message.get_response_headers ().set_encoding (Soup.Encoding.CHUNKED);
            message.get_response_body ().append_bytes (new GLib.Bytes ("{\"chunks\":".data));
            message.get_response_body ().append_bytes (new GLib.Bytes ("true}".data));
            message.get_response_body ().complete ();
            return;
        }

        if (path == "/chunked-oversize") {
            message.set_status (200, null);
            message.get_response_headers ().set_content_type ("application/octet-stream", null);
            message.get_response_headers ().set_encoding (Soup.Encoding.CHUNKED);
            var chunk = repeated_bytes (64 * 1024);
            for (var index = 0; index <= 160; index++) {
                message.get_response_body ().append_bytes (new GLib.Bytes (chunk));
            }
            message.get_response_body ().complete ();
            return;
        }

        var status_path = path.has_prefix ("/accounts/status/") ? path.substring (9) : path;
        if (status_path.has_prefix ("/status/")) {
            message.set_status ((uint) int.parse (status_path.substring (8)), null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            return;
        }

        respond (message, 200, "application/json", "{\"ok\":true}".data);
    }
}
