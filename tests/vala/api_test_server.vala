// SPDX-License-Identifier: GPL-3.0-or-later

internal class ApiTestServer : Object {
    internal Soup.Server server;
    internal string base_url;
    internal string method = "";
    internal string path = "";
    internal string authorization = "";
    internal string user_agent = "";
    internal string request_body = "";
    internal string last_query = "";
    internal string[] requests = {};
    internal string[] queries = {};
    internal string token_response = "{\"token\":\"fixture-token\"}";
    internal string otp_response = "{\"code\":\"058 701\",\"remaining_time\":60}";
    internal string profile_response = "{\"id\":7,\"login\":\"u\",\"nickname\":\"Fox\"}";
    internal string favorites_response = "[1,2]";
    internal string collections_response = "[{\"release_id\":1,\"type_of_collection\":\"WATCHING\"},[2,\"WATCHED\"]]";
    internal string timecodes_response = "[]";
    internal string catalog_response = "{\"data\":[{\"id\":1,\"name\":{\"main\":\"Fixture\"},\"year\":2020}],\"meta\":{\"current_page\":1,\"total_pages\":1,\"total\":1}}";
    internal string catalog_asc_response = "{\"data\":[{\"id\":2,\"name\":{\"main\":\"Oldest\"},\"year\":1998}]}";
    internal string catalog_desc_response = "{\"data\":[{\"id\":3,\"name\":{\"main\":\"Newest\"},\"year\":2024}]}";
    internal uint catalog_asc_status = 200;
    internal string search_response = "[{\"id\":1,\"name\":{\"main\":\"Fixture\"},\"year\":2020}]";
    internal string genres_response = "[{\"id\":7,\"name\":\"Seinen\",\"total_releases\":3}]";
    internal string franchises_response = "[{\"id\":\"franchise\",\"name\":\"Fixture Franchise\"}]";
    internal string franchise_response = "{\"id\":\"franchise\",\"name\":\"Fixture Franchise\",\"first_year\":1998}";
    internal bool delay_discovery = false;
    internal uint mutation_status = 204;

    internal bool delayed_request_arrived = false;
    internal bool late_io_finished = false;

    private Soup.ServerMessage? delayed_message;
    private uint delayed_status = 0;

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

    internal void release_delayed (bool abort = false) {
        if (delayed_message != null) {
            var message = delayed_message;
            delayed_message = null;
            if (delayed_status != 0) {
                message.set_status (delayed_status, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
            }
            delayed_status = 0;
            if (abort) {
                try {
                    message.get_socket ().close ();
                } catch (GLib.Error error) {
                }
            }
            message.unpause ();
        }
    }

    private void watch_delayed (Soup.ServerMessage message) {
        late_io_finished = false;
        ulong finished_id = 0;
        ulong aborted_id = 0;
        finished_id = server.request_finished.connect (finished_message => {
            if (finished_message == message && !late_io_finished) {
                late_io_finished = true;
                GLib.SignalHandler.disconnect (server, finished_id);
                GLib.SignalHandler.disconnect (server, aborted_id);
            }
        });
        aborted_id = server.request_aborted.connect (aborted_message => {
            if (aborted_message == message && !late_io_finished) {
                late_io_finished = true;
                GLib.SignalHandler.disconnect (server, finished_id);
                GLib.SignalHandler.disconnect (server, aborted_id);
            }
        });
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
        last_query = message.get_uri ().get_query () ?? "";
        requests += "%s %s".printf (method, path);
        queries += last_query;

        if (path == "/anime/catalog/releases") {
            var response = catalog_response;
            var status = 200U;
            if (last_query.has_prefix ("page=1&limit=1") && last_query.contains ("YEAR_ASC")) {
                response = catalog_asc_response;
                status = catalog_asc_status;
            } else if (last_query.has_prefix ("page=1&limit=1") && last_query.contains ("YEAR_DESC")) {
                response = catalog_desc_response;
            }
            respond (message, status, "application/json", response.data);
            if (delay_discovery) {
                delayed_request_arrived = true;
                delayed_message = message;
                watch_delayed (message);
                message.pause ();
            }
            return;
        }
        if (path == "/app/search/releases") {
            respond (message, 200, "application/json", search_response.data);
            if (delay_discovery) {
                delayed_request_arrived = true;
                delayed_message = message;
                watch_delayed (message);
                message.pause ();
            }
            return;
        }
        if (path == "/teams/users") {
            respond (message, 200, "application/json", """[
                {"nickname":"Third","roles":[null,{"title":"Designer"}],"team":{"title":"Academy","sort_order":6}},
                {"nickname":"Second","sort_order":2,"team":{"title":"I League","description":"Council","sort_order":1}},
                {"nickname":"First","sort_order":1,
                 "roles":[{"title":"Lead","sort_order":22},{"title":"Actor","sort_order":3}],"team":{"title":"I League","description":"Council","sort_order":1}},
                {"nickname":"Fake https://example.invalid","team":{"title":"Academy","sort_order":6}},
                {"team":null}
            ]""".data);
            return;
        }
        if (path == "/anime/genres") {
            respond (message, 200, "application/json", genres_response.data);
            return;
        }
        if (path == "/anime/franchises") {
            respond (message, 200, "application/json", franchises_response.data);
            return;
        }
        if (path.has_prefix ("/anime/franchises/")) {
            respond (message, 200, "application/json", franchise_response.data);
            return;
        }

        if (path == "/accounts/users/auth/login" || path == "/accounts/otp/login") {
            respond (message, 200, "application/json", token_response.data);
            return;
        }
        if (path == "/accounts/users/me/profile") {
            respond (message, 200, "application/json", profile_response.data);
            return;
        }
        if (path == "/accounts/users/me/favorites/ids") {
            respond (message, 200, "application/json", favorites_response.data);
            return;
        }
        if (path == "/accounts/users/me/collections/ids") {
            respond (message, 200, "application/json", collections_response.data);
            return;
        }
        if (path == "/accounts/users/me/views/timecodes" && method == "GET") {
            respond (message, 200, "application/json", timecodes_response.data);
            return;
        }
        if (path == "/accounts/otp/get") {
            respond (message, 200, "application/json", otp_response.data);
            return;
        }
        if (path == "/accounts/users/auth/logout" ||
            path == "/accounts/users/me/favorites" ||
            path == "/accounts/users/me/collections" ||
            path == "/accounts/users/me/views/timecodes") {
            message.set_status (mutation_status, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            return;
        }

        if (path == "/slow" || path.has_prefix ("/accounts/slow/")) {
            delayed_request_arrived = true;
            delayed_message = message;
            watch_delayed (message);
            if (path.has_prefix ("/accounts/slow/")) {
                delayed_status = (uint) int.parse (path.substring (15));
            }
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

        if (path == "/truncated") {
            // A syntactically valid prefix must not be accepted as a full
            // response when the server closes before the promised size.
            var connection = message.steal_connection ();
            string response = "HTTP/1.1 200 OK\r\nContent-Length: 42\r\nConnection: close\r\n\r\n[]";
            try {
                size_t written;
                connection.output_stream.write_all (response.data, out written);
                connection.close ();
            } catch (Error error) {
                Test.fail_printf ("Truncation fixture failed (%d)", error.code);
            }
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

        if (path == "/missing-length-oversize") {
            message.set_status (200, null);
            message.get_response_headers ().set_content_type ("application/octet-stream", null);
            message.get_response_headers ().remove ("content-length");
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
