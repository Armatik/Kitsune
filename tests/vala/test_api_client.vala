// SPDX-License-Identifier: GPL-3.0-or-later

private const string RELEASE_JSON = """{"id":42,"alias":"test-alias","name":{"main":"Тестовый релиз","english":"Test Release"},"year":2024,"type":{"value":"TV"},"rating":{"average":8.5,"votes":6,"distribution":{"1":0,"2":0,"3":0,"4":0,"5":0,"6":0,"7":0,"8":0,"9":1,"10":5}},"comments_count":12,"is_comments_closed":false,"genres":[{"id":7,"name":"комедия"}],"episodes":[{"id":"e2","ordinal":2,"sort_order":2},{"id":"e1","ordinal":1,"sort_order":1}]}""";

private const string CATALOG_JSON = """{"data":[{"id":42,"alias":"test-alias","name":{"main":"Тестовый релиз"}},{"id":43,"alias":"second-alias","name":{"main":"Второй релиз"}}],"meta":{"pagination":{"current_page":2,"total_pages":5,"total":97}}}""";

private const string FRANCHISE_LIST_JSON = """[{"id":"f-1","name":"Тестовая франшиза","first_year":2020,"franchise_releases":[{"release":{"id":42,"alias":"test-alias","name":{"main":"Тестовый релиз"}}}]}]""";

private class AnimeEndpoints : Object {
    internal ApiTestServer fixture;
    internal string method = "";
    internal string path = "";
    internal string authorization = "";
    internal string query_page = "";
    internal string query_limit = "";
    internal bool delayed_request_arrived = false;

    private Soup.ServerMessage? delayed_message;

    internal AnimeEndpoints () throws GLib.Error {
        fixture = new ApiTestServer ();
        fixture.server.add_handler ("/anime", handle_anime);
    }

    ~AnimeEndpoints () {
        release_delayed ();
    }

    internal void release_delayed () {
        if (delayed_message != null) {
            var message = delayed_message;
            delayed_message = null;
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, RELEASE_JSON.data);
            message.unpause ();
        }
    }

    private static void respond_json (Soup.ServerMessage message, uint status, string body) {
        message.set_status (status, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
    }

    private void handle_anime (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        method = message.get_method ();
        this.path = path;
        authorization = message.get_request_headers ().get_one ("Authorization") ?? "";
        query_page = "";
        query_limit = "";
        try {
            var params = GLib.Uri.parse_params (message.get_uri ().get_query () ?? "", -1, "&", GLib.UriParamsFlags.NONE);
            query_page = params.get ("page") ?? "";
            query_limit = params.get ("limit") ?? "";
        } catch (GLib.UriError error) {
        }

        if (path == "/anime/catalog/releases") {
            var page = int.parse (query_page);
            if (page < 0) {
                message.set_status ((uint) (-page), null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
                return;
            }
            if (page == 0) {
                respond_json (message, 200, "[1,2]");
                return;
            }
            respond_json (message, 200, CATALOG_JSON);
            return;
        }

        if (path.has_prefix ("/anime/releases/")) {
            var alias = path.substring ("/anime/releases/".length);
            if (alias == "slow") {
                delayed_request_arrived = true;
                delayed_message = message;
                message.pause ();
                return;
            }
            if (alias == "missing") {
                message.set_status (404, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
                return;
            }
            if (alias == "boom") {
                message.set_status (500, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
                return;
            }
            if (alias == "malformed") {
                respond_json (message, 200, "not-json");
                return;
            }
            if (alias == "wrong-shape") {
                respond_json (message, 200, "[1,2]");
                return;
            }
            if (alias == "empty") {
                message.set_status (204, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
                return;
            }
            respond_json (message, 200, RELEASE_JSON);
            return;
        }

        if (path.has_prefix ("/anime/franchises/release/")) {
            var release_id = int.parse (path.substring ("/anime/franchises/release/".length));
            if (release_id == 404 || release_id == 500) {
                message.set_status ((uint) release_id, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
                return;
            }
            if (release_id == 0) {
                respond_json (message, 200, "[]");
                return;
            }
            if (release_id == 1) {
                respond_json (message, 200, "{\"id\":\"f-1\"}");
                return;
            }
            if (release_id == 2) {
                respond_json (message, 200, "[\"not-an-object\"]");
                return;
            }
            respond_json (message, 200, FRANCHISE_LIST_JSON);
            return;
        }

        message.set_status (404, null);
        message.set_response (null, Soup.MemoryUse.COPY, null);
    }
}

private class RawHttpCapture : Object {
    internal string request_line = "";
    internal string base_url;
    internal bool completed = false;

    private GLib.SocketService service;
    private string response_body;

    internal RawHttpCapture (string response_body) throws GLib.Error {
        this.response_body = response_body;
        service = new GLib.SocketService ();
        var loopback = new GLib.InetSocketAddress (new GLib.InetAddress.loopback (GLib.SocketFamily.IPV4), 0);
        GLib.SocketAddress effective;
        service.add_address (loopback, GLib.SocketType.STREAM, GLib.SocketProtocol.DEFAULT, null, out effective);
        base_url = "http://127.0.0.1:%u".printf (((GLib.InetSocketAddress) effective).get_port ());
        service.incoming.connect ((connection, source_object) => {
            handle_connection.begin (connection);
            return true;
        });
    }

    ~RawHttpCapture () {
        service.stop ();
        service.close ();
    }

    // read_line_utf8_async strips the trailing \n but keeps the \r of CRLF.
    private static string? strip_cr (string? line) {
        if (line != null && line.has_suffix ("\r")) {
            return line.substring (0, line.length - 1);
        }
        return line;
    }

    private async void handle_connection (GLib.SocketConnection connection) {
        try {
            var input = new GLib.DataInputStream (connection.input_stream);
            var line = yield input.read_line_utf8_async ();
            request_line = strip_cr (line) ?? "";
            string? header = null;
            do {
                line = yield input.read_line_utf8_async ();
                header = strip_cr (line);
            } while (header != null && header != "");
            var body = response_body.data;
            var head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n".printf (body.length);
            size_t written;
            yield connection.output_stream.write_all_async (head.data, GLib.Priority.DEFAULT, null, out written);
            yield connection.output_stream.write_all_async (body, GLib.Priority.DEFAULT, null, out written);
            if (!connection.is_closed ()) {
                connection.close ();
            }
            completed = true;
        } catch (GLib.Error error) {
            GLib.error ("Raw capture failed: %s", error.message);
        }
    }
}

private class OwnRatingApiEndpoints : Object {
    internal ApiTestServer fixture;
    internal string response = "{\"release_id\":42,\"score\":null}";
    internal uint status = 200;
    internal bool delay_response = false;
    internal bool delayed_request_arrived = false;
    internal int request_count = 0;
    internal string last_request = "";
    internal string authorization = "";
    internal string request_body = "";
    private Soup.ServerMessage? delayed_message = null;

    internal OwnRatingApiEndpoints () throws GLib.Error {
        fixture = new ApiTestServer ();
        fixture.server.add_handler ("/anime/releases/42/rating", handle_rating);
    }

    ~OwnRatingApiEndpoints () {
        release_delayed ();
    }

    internal void release_delayed () {
        if (delayed_message == null) {
            return;
        }
        var message = delayed_message;
        delayed_message = null;
        message.set_status (status, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, response.data);
        message.unpause ();
    }

    private void handle_rating (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        request_count++;
        last_request = "%s %s".printf (message.get_method (), path);
        authorization = message.get_request_headers ().get_one ("Authorization") ?? "";
        request_body = (string) message.get_request_body ().flatten ().get_data ();
        delayed_request_arrived = delay_response;
        if (delay_response) {
            delayed_message = message;
            message.pause ();
            return;
        }
        message.set_status (status, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, response.data);
    }
}

private class ViewApiEndpoints : Object {
    internal string authorization = "";
    internal ApiTestServer fixture;
    internal string method = "";
    internal string path = "";
    internal string query = "";
    internal string request_body = "";
    internal string response = "{}";
    internal uint status = 200;

    internal ViewApiEndpoints () throws GLib.Error {
        fixture = new ApiTestServer ();
        fixture.server.add_handler ("/accounts/users/me/views/history", handle_history);
        fixture.server.add_handler ("/anime/releases/test-alias/episodes/timecodes", handle_release_timecodes);
        fixture.server.add_handler ("/anime/releases/episodes/episode-uuid", handle_episode);
        fixture.server.add_handler ("/anime/releases/episodes/episode-uuid/timecode", handle_episode_timecode);
    }

    private void capture (Soup.ServerMessage message, string path) {
        authorization = message.get_request_headers ().get_one ("Authorization") ?? "";
        method = message.get_method ();
        this.path = path;
        query = message.get_uri ().get_query () ?? "";
        request_body = (string) message.get_request_body ().flatten ().get_data ();
        message.set_status (status, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, response.data);
    }

    private void handle_history (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        capture (message, path);
    }

    private void handle_release_timecodes (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        capture (message, path);
    }

    private void handle_episode (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        capture (message, path);
    }

    private void handle_episode_timecode (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        capture (message, path);
    }
}

private class ViewOutcome : Object {
    internal Kitsune.ViewHistoryPage? history;
    internal Kitsune.ViewHistoryEntry[] entries = {};
    internal Kitsune.ViewHistoryEntry? entry;
    internal Kitsune.ViewHistoryEpisode? episode;
    internal Kitsune.ApiError? error;
    internal int completions = 0;
}

private ViewOutcome wait_view (ViewOutcome outcome) {
    var context = GLib.MainContext.default ();
    while (outcome.completions == 0) {
        context.iteration (true);
    }
    return outcome;
}

private ViewOutcome start_history (Kitsune.ApiClient client) {
    var outcome = new ViewOutcome ();
    client.get_view_history.begin (3, 10, null, (source, result) => {
        try { outcome.history = client.get_view_history.end (result); }
        catch (Kitsune.ApiError error) { outcome.error = error; }
        outcome.completions++;
    });
    return outcome;
}

private ViewOutcome start_filtered_history (Kitsune.ApiClient client, string period, string status) {
    var outcome = new ViewOutcome ();
    client.get_filtered_history.begin (1, 50, period, status, null, (source, result) => {
        try { outcome.history = client.get_filtered_history.end (result); }
        catch (Kitsune.ApiError error) { outcome.error = error; }
        outcome.completions++;
    });
    return outcome;
}

private ViewOutcome start_release_timecodes (Kitsune.ApiClient client) {
    var outcome = new ViewOutcome ();
    client.get_release_timecodes.begin ("test-alias", null, (source, result) => {
        try { outcome.entries = client.get_release_timecodes.end (result); }
        catch (Kitsune.ApiError error) { outcome.error = error; }
        outcome.completions++;
    });
    return outcome;
}

private ViewOutcome start_episode (Kitsune.ApiClient client, bool timecode = false) {
    var outcome = new ViewOutcome ();
    if (timecode) {
        client.get_episode_timecode.begin ("episode-uuid", null, (source, result) => {
            try { outcome.entry = client.get_episode_timecode.end (result); }
            catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
    } else {
        client.get_episode.begin ("episode-uuid", null, (source, result) => {
            try { outcome.episode = client.get_episode.end (result); }
            catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
    }
    return outcome;
}

private class ClientOutcome : Object {
    internal Kitsune.CatalogResponse? catalog;
    internal Kitsune.Release? release;
    internal Kitsune.Franchise? franchise;
    internal Json.Node? raw;
    internal bool franchise_completed = false;
    internal Kitsune.ApiError? error;
    internal int completions = 0;
}

private class AuthOutcome : Object {
    internal string? token;
    internal Kitsune.OwnRating? own_rating;
    internal Kitsune.User? user;
    internal Json.Node? raw;
    internal int[] ids = {};
    internal Kitsune.CollectionEntry[] collections = {};
    internal Kitsune.ApiError? error;
    internal int completions = 0;
}

private AuthOutcome wait_auth (AuthOutcome outcome) {
    var context = GLib.MainContext.default ();
    while (outcome.completions == 0) {
        context.iteration (true);
    }
    return outcome;
}

private AuthOutcome start_login (Kitsune.ApiClient client, bool otp = false) {
    var outcome = new AuthOutcome ();
    if (otp) {
        client.login_otp.begin ("058 701", "device-1", null, (source, result) => {
            try {
                outcome.token = client.login_otp.end (result);
            } catch (Kitsune.ApiError error) {
                outcome.error = error;
            }
            outcome.completions++;
        });
    } else {
        client.login.begin ("fox", "p a s s", null, (source, result) => {
            try {
                outcome.token = client.login.end (result);
            } catch (Kitsune.ApiError error) {
                outcome.error = error;
            }
            outcome.completions++;
        });
    }
    return outcome;
}

private AuthOutcome start_own_rating (Kitsune.ApiClient client, string operation,
                                      int score = 0, GLib.Cancellable? cancellable = null) {
    var outcome = new AuthOutcome ();
    switch (operation) {
    case "get":
        client.get_own_rating.begin (42, cancellable, (source, result) => {
            try { outcome.own_rating = client.get_own_rating.end (result); }
            catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
        break;
    case "set":
        client.set_own_rating.begin (42, score, cancellable, (source, result) => {
            try { outcome.own_rating = client.set_own_rating.end (result); }
            catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
        break;
    default:
        client.clear_own_rating.begin (42, cancellable, (source, result) => {
            try { outcome.own_rating = client.clear_own_rating.end (result); }
            catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
        break;
    }
    return outcome;
}

private AuthOutcome start_get_otp (Kitsune.ApiClient client) {
    var outcome = new AuthOutcome ();
    client.get_otp.begin ("device-1", null, (source, result) => {
        try {
            outcome.raw = client.get_otp.end (result);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private AuthOutcome start_profile (Kitsune.ApiClient client) {
    var outcome = new AuthOutcome ();
    client.get_profile.begin (null, (source, result) => {
        try {
            outcome.user = client.get_profile.end (result);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private AuthOutcome start_ids (Kitsune.ApiClient client, bool collections = false) {
    var outcome = new AuthOutcome ();
    if (collections) {
        client.get_collection_ids.begin (null, (source, result) => {
            try {
                outcome.collections = client.get_collection_ids.end (result);
            } catch (Kitsune.ApiError error) {
                outcome.error = error;
            }
            outcome.completions++;
        });
    } else {
        client.get_favorite_ids.begin (null, (source, result) => {
            try {
                outcome.ids = client.get_favorite_ids.end (result);
            } catch (Kitsune.ApiError error) {
                outcome.error = error;
            }
            outcome.completions++;
        });
    }
    return outcome;
}

private AuthOutcome start_timecodes (Kitsune.ApiClient client) {
    var outcome = new AuthOutcome ();
    client.get_timecodes.begin (null, (source, result) => {
        try {
            outcome.raw = client.get_timecodes.end (result);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private AuthOutcome start_mutation (Kitsune.ApiClient client, string operation) {
    var outcome = new AuthOutcome ();
    switch (operation) {
    case "create-comment":
        client.create_comment.begin (42, "Offline comment", null, false, null, (source, result) => {
            try { client.create_comment.end (result); } catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
        break;
    case "like-comment":
        client.set_comment_liked.begin (42, "comment-1", true, null, (source, result) => {
            try { client.set_comment_liked.end (result); } catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
        break;
    case "logout":
        client.logout.begin (null, (source, result) => {
            try { client.logout.end (result); } catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
        break;
    case "add-favorites":
        client.add_favorites.begin ({1, 2}, null, (source, result) => {
            try { client.add_favorites.end (result); } catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
        break;
    case "remove-favorites":
        client.remove_favorites.begin ({1, 2}, null, (source, result) => {
            try { client.remove_favorites.end (result); } catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
        break;
    case "add-collection":
        client.add_to_collection.begin (1, "WATCHING", null, (source, result) => {
            try { client.add_to_collection.end (result); } catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
        break;
    case "remove-collection":
        client.remove_from_collection.begin ({2}, null, (source, result) => {
            try { client.remove_from_collection.end (result); } catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
        break;
    case "delete-timecodes":
        client.delete_timecodes.begin ({"episode-uuid"}, null, (source, result) => {
            try { client.delete_timecodes.end (result); } catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
        break;
    default:
        var timecodes = new Kitsune.Timecode[] { new Kitsune.Timecode () {
            episode_id = "ep-1", time = 12.25, is_watched = false
        }};
        client.save_timecodes.begin (timecodes, null, (source, result) => {
            try { client.save_timecodes.end (result); } catch (Kitsune.ApiError error) { outcome.error = error; }
            outcome.completions++;
        });
        break;
    }
    return outcome;
}

private ClientOutcome start_catalog (Kitsune.ApiClient client, int page, int limit, GLib.Cancellable? cancellable = null) {
    var outcome = new ClientOutcome ();
    client.get_catalog.begin (page, limit, cancellable, (source, result) => {
        try {
            outcome.catalog = client.get_catalog.end (result);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private ClientOutcome start_release (Kitsune.ApiClient client, string id_or_alias, GLib.Cancellable? cancellable = null) {
    var outcome = new ClientOutcome ();
    client.get_release.begin (id_or_alias, cancellable, (source, result) => {
        try {
            outcome.release = client.get_release.end (result);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private ClientOutcome start_release_raw (Kitsune.ApiClient client, string id_or_alias) {
    var outcome = new ClientOutcome ();
    client.get_release_raw.begin (id_or_alias, null, (source, result) => {
        try {
            outcome.raw = client.get_release_raw.end (result);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private ClientOutcome start_franchise (Kitsune.ApiClient client, int release_id, GLib.Cancellable? cancellable = null) {
    var outcome = new ClientOutcome ();
    client.get_franchise_for_release.begin (release_id, cancellable, (source, result) => {
        try {
            outcome.franchise = client.get_franchise_for_release.end (result);
            outcome.franchise_completed = true;
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private ClientOutcome wait_outcome (ClientOutcome outcome) {
    var context = GLib.MainContext.default ();
    while (outcome.completions == 0) {
        context.iteration (true);
    }
    return outcome;
}

private void wait_capture (RawHttpCapture capture) {
    var context = GLib.MainContext.default ();
    while (!capture.completed) {
        context.iteration (true);
    }
}

private void wait_for_delayed_request (AnimeEndpoints endpoints) {
    var context = GLib.MainContext.default ();
    while (!endpoints.delayed_request_arrived) {
        context.iteration (true);
    }
}

private void assert_error (ClientOutcome outcome, Kitsune.ApiError expected) {
    assert (outcome.error != null);
    assert (outcome.error.code == expected.code);
    assert (outcome.completions == 1);
}

private void test_base_url_constant () {
    assert (Kitsune.ApiClient.BASE_URL == "https://anilibria.top/api/v1");
}

private void test_catalog_query_and_decode () {
    try {
        var endpoints = new AnimeEndpoints ();
        var transport = new Kitsune.ApiTransport (endpoints.fixture.base_url);
        var client = new Kitsune.ApiClient (transport);

        var outcome = wait_outcome (start_catalog (client, 2, 40));
        assert (outcome.error == null);
        assert (endpoints.method == "GET");
        assert (endpoints.path == "/anime/catalog/releases");
        assert (endpoints.query_page == "2");
        assert (endpoints.query_limit == "40");
        assert (endpoints.authorization == "");
        assert (outcome.catalog.releases.length == 2);
        assert (outcome.catalog.releases[0].id == 42);
        assert (outcome.catalog.releases[0].name.main == "Тестовый релиз");
        assert (outcome.catalog.releases[1].alias == "second-alias");
        assert (outcome.catalog.meta.current_page == 2);
        assert (outcome.catalog.meta.last_page == 5);
        assert (outcome.catalog.meta.total == 97);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_catalog_errors () {
    try {
        var endpoints = new AnimeEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));

        assert_error (wait_outcome (start_catalog (client, -404, 20)), new Kitsune.ApiError.HTTP_CLIENT ("expected"));
        assert_error (wait_outcome (start_catalog (client, -500, 20)), new Kitsune.ApiError.HTTP_SERVER ("expected"));
        assert_error (wait_outcome (start_catalog (client, 0, 20)), new Kitsune.ApiError.DECODE ("expected"));
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_release_decode () {
    try {
        var endpoints = new AnimeEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));

        var outcome = wait_outcome (start_release (client, "test-alias"));
        assert (outcome.error == null);
        assert (endpoints.path == "/anime/releases/test-alias");
        assert (endpoints.authorization == "");
        assert (outcome.release.id == 42);
        assert (outcome.release.name.main == "Тестовый релиз");
        assert (outcome.release.name.english == "Test Release");
        assert (outcome.release.year == 2024);
        assert (outcome.release.type == "TV");
        assert (outcome.release.rating.average == 8.5);
        assert (outcome.release.rating.votes == 6);
        assert (outcome.release.rating.distribution[9] == 5);
        assert (outcome.release.comments_count == 12);
        assert (!outcome.release.is_comments_closed);
        assert (outcome.release.genres.length == 1);
        assert (outcome.release.episodes.length == 2);
        assert (outcome.release.episodes[0].id == "e1");

        var numeric = wait_outcome (start_release (client, "42"));
        assert (numeric.error == null);
        assert (endpoints.path == "/anime/releases/42");
        assert (numeric.release.id == 42);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_release_alias_percent_encoding () {
    try {
        var spaced_capture = new RawHttpCapture (RELEASE_JSON);
        var spaced_client = new Kitsune.ApiClient (new Kitsune.ApiTransport (spaced_capture.base_url));
        var spaced = wait_outcome (start_release (spaced_client, "some alias"));
        assert (spaced.error == null);
        wait_capture (spaced_capture);
        assert (spaced.release.id == 42);
        assert (spaced_capture.request_line.has_prefix ("GET /anime/releases/some%20alias HTTP/"));

        var unicode_capture = new RawHttpCapture (RELEASE_JSON);
        var unicode_client = new Kitsune.ApiClient (new Kitsune.ApiTransport (unicode_capture.base_url));
        var unicode = wait_outcome (start_release (unicode_client, "аниме-тест"));
        assert (unicode.error == null);
        wait_capture (unicode_capture);
        assert (unicode_capture.request_line.has_prefix ("GET /anime/releases/%D0%B0%D0%BD%D0%B8%D0%BC%D0%B5-%D1%82%D0%B5%D1%81%D1%82 HTTP/"));

        var slashed_capture = new RawHttpCapture (RELEASE_JSON);
        var slashed_client = new Kitsune.ApiClient (new Kitsune.ApiTransport (slashed_capture.base_url));
        var slashed = wait_outcome (start_release (slashed_client, "a/b"));
        assert (slashed.error == null);
        wait_capture (slashed_capture);
        assert (slashed_capture.request_line.has_prefix ("GET /anime/releases/a/b HTTP/"));

        var special_capture = new RawHttpCapture (RELEASE_JSON);
        var special_client = new Kitsune.ApiClient (new Kitsune.ApiTransport (special_capture.base_url));
        var special = wait_outcome (start_release (special_client, "a+b&c=d?e"));
        assert (special.error == null);
        wait_capture (special_capture);
        assert (special_capture.request_line.has_prefix ("GET /anime/releases/a%2Bb%26c%3Dd%3Fe HTTP/"));
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_release_errors () {
    try {
        var endpoints = new AnimeEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));

        assert_error (wait_outcome (start_release (client, "missing")), new Kitsune.ApiError.HTTP_CLIENT ("expected"));
        assert_error (wait_outcome (start_release (client, "boom")), new Kitsune.ApiError.HTTP_SERVER ("expected"));
        assert_error (wait_outcome (start_release (client, "malformed")), new Kitsune.ApiError.DECODE ("expected"));
        assert_error (wait_outcome (start_release (client, "wrong-shape")), new Kitsune.ApiError.DECODE ("expected"));
        assert_error (wait_outcome (start_release (client, "empty")), new Kitsune.ApiError.DECODE ("expected"));
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_release_raw () {
    try {
        var endpoints = new AnimeEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));

        // Raw releases are persisted under a shared public cache key.
        client.transport.token = "fixture-token";
        var outcome = wait_outcome (start_release_raw (client, "test-alias"));
        assert (endpoints.authorization == "");
        assert (outcome.error == null);
        assert (endpoints.method == "GET");
        assert (endpoints.path == "/anime/releases/test-alias");
        assert (outcome.raw != null);
        assert (outcome.raw.get_node_type () == Json.NodeType.OBJECT);
        assert (outcome.raw.get_object ().get_int_member ("id") == 42);
        assert (outcome.raw.get_object ().get_array_member ("episodes").get_length () == 2);

        // Public and session GETs must remain separate even for identical paths.
        uint64 dispatched = client.transport.scheduler.dispatched;
        var personal = start_release (client, "same");
        var shared = start_release_raw (new Kitsune.ApiClient.background (client.transport), "same");
        assert (wait_outcome (personal).error == null);
        assert (wait_outcome (shared).error == null);
        assert (client.transport.scheduler.dispatched == dispatched + 2);

        // Raw passthrough does not model-decode: a non-object body is returned
        // as-is (the cache layer decides what is storable).
        var shaped = wait_outcome (start_release_raw (client, "wrong-shape"));
        assert (shaped.error == null);
        assert (shaped.raw.get_node_type () == Json.NodeType.ARRAY);

        assert_error (wait_outcome (start_release_raw (client, "missing")),
            new Kitsune.ApiError.HTTP_CLIENT ("expected"));
        assert_error (wait_outcome (start_release_raw (client, "empty")),
            new Kitsune.ApiError.DECODE ("expected"));
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_franchise_decode_and_empty () {
    try {
        var endpoints = new AnimeEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));

        var outcome = wait_outcome (start_franchise (client, 42));
        assert (outcome.error == null);
        assert (outcome.franchise_completed);
        assert (endpoints.path == "/anime/franchises/release/42");
        assert (outcome.franchise != null);
        assert (outcome.franchise.id == "f-1");
        assert (outcome.franchise.name == "Тестовая франшиза");
        assert (outcome.franchise.first_year == 2020);
        assert (outcome.franchise.releases.length == 1);
        assert (outcome.franchise.releases[0].id == 42);

        var empty = wait_outcome (start_franchise (client, 0));
        assert (empty.error == null);
        assert (empty.franchise_completed);
        assert (empty.franchise == null);

        var non_array = wait_outcome (start_franchise (client, 1));
        assert (non_array.error == null);
        assert (non_array.franchise_completed);
        assert (non_array.franchise == null);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_franchise_errors () {
    try {
        var endpoints = new AnimeEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));

        assert_error (wait_outcome (start_franchise (client, 404)), new Kitsune.ApiError.HTTP_CLIENT ("expected"));
        assert_error (wait_outcome (start_franchise (client, 500)), new Kitsune.ApiError.HTTP_SERVER ("expected"));
        assert_error (wait_outcome (start_franchise (client, 2)), new Kitsune.ApiError.DECODE ("expected"));
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_timeout () {
    try {
        var endpoints = new AnimeEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url, "test", 40, 20));

        var outcome = wait_outcome (start_release (client, "slow"));
        assert_error (outcome, new Kitsune.ApiError.TIMEOUT ("expected"));
        endpoints.release_delayed ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_cancellation () {
    try {
        var endpoints = new AnimeEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url, "test", 5000, 2000));
        var cancellable = new GLib.Cancellable ();

        var outcome = start_release (client, "slow", cancellable);
        wait_for_delayed_request (endpoints);
        cancellable.cancel ();
        wait_outcome (outcome);
        assert_error (outcome, new Kitsune.ApiError.CANCELLED ("expected"));
        endpoints.release_delayed ();

        var context = GLib.MainContext.default ();
        for (var index = 0; index < 10; index++) {
            context.iteration (false);
        }
        assert (outcome.completions == 1);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_own_rating_wire_surface () {
    try {
        var endpoints = new OwnRatingApiEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));
        client.transport.token = "fixture-token";

        var fetched = wait_auth (start_own_rating (client, "get"));
        assert (fetched.error == null);
        assert (fetched.own_rating.release_id == 42);
        assert (fetched.own_rating.score == null);
        assert (endpoints.last_request == "GET /anime/releases/42/rating");
        assert (endpoints.authorization == "Bearer fixture-token");
        assert (endpoints.request_body == "");

        endpoints.response = "{\"release_id\":42,\"score\":7}";
        var saved = wait_auth (start_own_rating (client, "set", 7));
        assert (saved.error == null);
        assert (saved.own_rating.score == 7);
        assert (endpoints.last_request == "POST /anime/releases/42/rating");
        assert (endpoints.request_body == "{\"score\":7}");
        assert (endpoints.authorization == "Bearer fixture-token");

        endpoints.response = "{\"release_id\":42,\"score\":null}";
        var cleared = wait_auth (start_own_rating (client, "clear"));
        assert (cleared.error == null);
        assert (cleared.own_rating.score == null);
        assert (endpoints.last_request == "DELETE /anime/releases/42/rating");
        assert (endpoints.request_body == "");
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_own_rating_validation_and_errors () {
    try {
        var endpoints = new OwnRatingApiEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));

        foreach (int invalid_score in new int[] { 0, 11 }) {
            var invalid = wait_auth (start_own_rating (client, "set", invalid_score));
            assert (invalid.error != null);
            assert (invalid.error.code == Kitsune.ApiError.HTTP_CLIENT);
            assert (invalid.error.message == "Score must be between 1 and 10");
        }
        assert (endpoints.request_count == 0);

        endpoints.status = 403;
        var forbidden = wait_auth (start_own_rating (client, "get"));
        assert (forbidden.error != null && forbidden.error.code == Kitsune.ApiError.AUTHORIZATION);
        endpoints.status = 404;
        var missing = wait_auth (start_own_rating (client, "get"));
        assert (missing.error != null && missing.error.code == Kitsune.ApiError.HTTP_CLIENT);

        endpoints.status = 200;
        foreach (string malformed in new string[] {
            "not-json", "[]", "{\"score\":7}", "{\"release_id\":42}",
            "{\"release_id\":42,\"score\":\"7\"}", "{\"release_id\":42,\"score\":11}"
        }) {
            endpoints.response = malformed;
            var decoded = wait_auth (start_own_rating (client, "get"));
            assert (decoded.error != null && decoded.error.code == Kitsune.ApiError.DECODE);
        }
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_own_rating_cancellation () {
    try {
        var endpoints = new OwnRatingApiEndpoints ();
        endpoints.delay_response = true;
        endpoints.response = "{\"release_id\":42,\"score\":7}";
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));
        var cancellable = new GLib.Cancellable ();
        var outcome = start_own_rating (client, "get", 0, cancellable);
        while (!endpoints.delayed_request_arrived) {
            GLib.MainContext.default ().iteration (true);
        }
        cancellable.cancel ();
        wait_auth (outcome);
        assert (outcome.error != null && outcome.error.code == Kitsune.ApiError.CANCELLED);
        endpoints.release_delayed ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_offline_account_mutations_are_rejected_before_http () {
    try {
        var server = new ApiTestServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (server.base_url, "test", 40, 20));
        client.transport.token = "fixture-token";

        var timeout = new ClientOutcome ();
        client.transport.request_json.begin ("GET", "/slow", null, null, (source, result) => {
            try { client.transport.request_json.end (result); }
            catch (Kitsune.ApiError error) { timeout.error = error; }
            timeout.completions++;
        });
        wait_outcome (timeout);
        assert_error (timeout, new Kitsune.ApiError.TIMEOUT ("expected"));
        assert (client.transport.offline);
        int requests_before = server.requests.length;

        foreach (string operation in new string[] {
            "create-comment", "like-comment", "add-favorites", "remove-favorites",
            "add-collection", "remove-collection", "save-timecodes", "delete-timecodes"
        }) {
            var rejected = wait_auth (start_mutation (client, operation));
            assert (rejected.error != null && rejected.error.code == Kitsune.ApiError.TRANSPORT);
            assert (rejected.completions == 1);
        }
        foreach (string operation in new string[] { "set", "clear" }) {
            var rejected = wait_auth (start_own_rating (client, operation, 7));
            assert (rejected.error != null && rejected.error.code == Kitsune.ApiError.TRANSPORT);
            assert (rejected.completions == 1);
        }
        assert (server.requests.length == requests_before);

        server.release_delayed ();
        var profile = wait_auth (start_profile (client));
        assert (profile.error == null && profile.user.id == 7);
        assert (!client.transport.offline);
        assert (server.requests.length == requests_before + 1);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_auth_and_sync_wire_surface () {
    try {
        var server = new ApiTestServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (server.base_url));

        client.transport.token = "prior-session";
        var login = wait_auth (start_login (client));
        assert (login.error == null);
        assert (server.authorization == "");
        assert (login.token == "fixture-token");
        assert (server.requests[0] == "POST /accounts/users/auth/login");
        assert (server.request_body.contains ("\"login\":\"fox\""));
        assert (server.request_body.contains ("\"password\":\"p a s s\""));

        var logout = wait_auth (start_mutation (client, "logout"));
        assert (logout.error == null);
        assert (server.requests[1] == "POST /accounts/users/auth/logout");
        assert (server.authorization == "Bearer prior-session");
        assert (server.request_body == "");

        var otp = wait_auth (start_get_otp (client));
        assert (otp.error == null);
        assert (server.requests[2] == "POST /accounts/otp/get");
        assert (server.authorization == "");
        assert (server.request_body == "{\"device_id\":\"device-1\"}");
        assert (otp.raw.get_object ().get_string_member ("code") == "058 701");

        var otp_login = wait_auth (start_login (client, true));
        assert (otp_login.error == null);
        assert (otp_login.token == "fixture-token");
        assert (server.requests[3] == "POST /accounts/otp/login");
        assert (server.authorization == "");
        assert (server.request_body.contains ("\"code\":\"058 701\""));
        assert (server.request_body.contains ("\"device_id\":\"device-1\""));

        client.transport.token = "fixture-token";
        var profile = wait_auth (start_profile (client));
        assert (profile.error == null);
        assert (profile.user.id == 7 && profile.user.nickname == "Fox");
        assert (server.requests[4] == "GET /accounts/users/me/profile");
        assert (server.authorization == "Bearer fixture-token");

        var favorites = wait_auth (start_ids (client));
        assert (favorites.error == null);
        assert (favorites.ids.length == 2 && favorites.ids[0] == 1 && favorites.ids[1] == 2);
        assert (server.requests[5] == "GET /accounts/users/me/favorites/ids");

        var collections = wait_auth (start_ids (client, true));
        assert (collections.error == null);
        assert (collections.collections.length == 2);
        assert (collections.collections[0].release_id == 1);
        assert (collections.collections[0].type_of_collection == "WATCHING");
        assert (collections.collections[1].release_id == 2);
        assert (collections.collections[1].type_of_collection == "WATCHED");
        assert (server.requests[6] == "GET /accounts/users/me/collections/ids");

        assert (wait_auth (start_mutation (client, "add-favorites")).error == null);
        assert (server.requests[7] == "POST /accounts/users/me/favorites");
        assert (server.request_body == "[{\"release_id\":1},{\"release_id\":2}]");
        assert (wait_auth (start_mutation (client, "remove-favorites")).error == null);
        assert (server.requests[8] == "DELETE /accounts/users/me/favorites");
        assert (server.request_body == "[{\"release_id\":1},{\"release_id\":2}]");
        assert (wait_auth (start_mutation (client, "add-collection")).error == null);
        assert (server.requests[9] == "POST /accounts/users/me/collections");
        assert (server.request_body == "[{\"release_id\":1,\"type_of_collection\":\"WATCHING\"}]");
        assert (wait_auth (start_mutation (client, "remove-collection")).error == null);
        assert (server.requests[10] == "DELETE /accounts/users/me/collections");
        assert (server.request_body == "[{\"release_id\":2}]");

        var timecodes = wait_auth (start_timecodes (client));
        assert (timecodes.error == null);
        assert (timecodes.raw.get_node_type () == Json.NodeType.ARRAY);
        assert (timecodes.raw.get_array ().get_length () == 0);
        assert (server.requests[11] == "GET /accounts/users/me/views/timecodes");
        assert (wait_auth (start_mutation (client, "save-timecodes")).error == null);
        assert (server.requests[12] == "POST /accounts/users/me/views/timecodes");
        assert (server.request_body.contains ("\"release_episode_id\":\"ep-1\""));
        assert (server.request_body.contains ("\"time\":12.25"));
        assert (server.request_body.contains ("\"is_watched\":false"));
        assert (!server.request_body.contains ("\"episode_id\""));

        server.mutation_status = 201;
        assert (wait_auth (start_mutation (client, "add-favorites")).error == null);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_membership_receipts () {
    try {
        var fixture = new ApiTestServer ();
        string response = "[]";
        uint status = 200;
        foreach (var endpoint in new string[] {"/accounts/users/me/favorites", "/accounts/users/me/collections"}) {
            fixture.server.add_handler (endpoint, (server, message, path, query) => {
                message.set_status (status, null);
                message.set_response ("application/json", Soup.MemoryUse.COPY, response.data);
            });
        }
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (fixture.base_url));
        response = "[1,2,3]";
        int[] input = {1, 2};
        var sent = new AuthOutcome ();
        client.add_favorites.begin (input, null, (source, result) => {
            try { client.add_favorites.end (result); }
            catch (Kitsune.ApiError error) { sent.error = error; }
            sent.completions++;
        });
        input[1] = 99;
        assert (wait_auth (sent).error == null);
        assert (wait_auth (start_mutation (client, "add-favorites")).error == null);
        assert_auth_decode (wait_auth (start_mutation (client, "remove-favorites")));
        response = "[1,3]";
        assert_auth_decode (wait_auth (start_mutation (client, "add-favorites")));
        assert_auth_decode (wait_auth (start_mutation (client, "remove-favorites")));
        response = "[3]";
        assert (wait_auth (start_mutation (client, "remove-favorites")).error == null);
        response = """[[1,"WATCHING"],[2,"PLANNED"]]""";
        assert (wait_auth (start_mutation (client, "add-collection")).error == null);
        assert_auth_decode (wait_auth (start_mutation (client, "remove-collection")));
        response = """[[1,"WATCHING"]]""";
        assert (wait_auth (start_mutation (client, "remove-collection")).error == null);
        foreach (var bad in new string[] {
            """[[1,"PLANNED"]]""", """[[1,"WATCHING"],[1,"PLANNED"]]""",
            """[[1,"WATCHING"],[2,"FUTURE"]]""", """[[1,"WATCHING"],[0,"PLANNED"]]""", "[]", "{}", ""
        }) {
            response = bad;
            assert_auth_decode (wait_auth (start_mutation (client, "add-collection")));
        }
        status = 202;
        response = """[[1,"WATCHING"]]""";
        assert_auth_decode (wait_auth (start_mutation (client, "add-collection")));
        client.transport.close ();
    } catch (Error error) {
        Test.fail_printf ("Membership receipt fixture failed");
    }
}

private void test_view_history_wire_and_decode () {
    try {
        var endpoints = new ViewApiEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));
        client.transport.token = "fixture-token";
        endpoints.response = "{\"data\":[{\"id\":123,\"time\":127.45,\"user_id\":7,\"is_watched\":true,\"updated_at\":\"2025-06-23T14:00:00+00:00\",\"release_episode_id\":\"episode-uuid\"}],\"meta\":{\"pagination\":{\"current_page\":3,\"total_pages\":6,\"total\":51},\"counts\":{\"today\":3,\"unwatched\":6}}}";
        var outcome = wait_view (start_history (client));
        assert (outcome.error == null);
        assert (endpoints.method == "GET");
        assert (endpoints.path == "/accounts/users/me/views/history");
        assert (endpoints.query == "page=3&limit=10");
        assert (endpoints.authorization == "Bearer fixture-token");
        assert (outcome.history.entries.length == 1);
        assert (outcome.history.entries[0].id == 123);
        assert (outcome.history.entries[0].release_episode_id == "episode-uuid");
        assert (outcome.history.meta.current_page == 3);
        assert (outcome.history.meta.last_page == 6);
        assert (outcome.history.meta.total == 51);
        assert (outcome.history.counts.today == 3);
        assert (outcome.history.counts.unwatched == 6);

        endpoints.response = "[]";
        assert (wait_view (start_history (client)).error.code == Kitsune.ApiError.DECODE);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_history_filter_and_validation () {
    try {
        var endpoints = new ViewApiEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));
        endpoints.response = """{"data":[{"time":0,"is_watched":true,"user_id":7,
            "release_episode":{"id":"ep","ordinal":2,"release":{"id":42,"name":{"main":"Example"}}}}],
            "meta":{"pagination":{"current_page":1,"total_pages":1,"total":1}}}""";
        foreach (var period in new string[] {"today", "yesterday", "week", "month"}) {
            foreach (var status in new string[] {"watched", "unwatched"}) {
                var response = wait_view (start_filtered_history (client, period, status));
                assert (response.error == null);
                assert (response.history.entries[0].release_episode_id == "ep");
                assert (response.history.entries[0].release_episode.release_id == 42);
                assert (Uri.unescape_string (endpoints.query) ==
                    "page=1&limit=50&f[period]=" + period + "&f[status]=" + status);
            }
        }
        uint64 before = client.transport.scheduler.dispatched;
        assert (wait_view (start_filtered_history (client, "day", "watched")).error.code ==
            Kitsune.ApiError.HTTP_CLIENT);
        assert (wait_view (start_filtered_history (client, "week", "finished")).error.code ==
            Kitsune.ApiError.HTTP_CLIENT);
        assert (client.transport.scheduler.dispatched == before);
        // Page mismatch, contradictory identifiers and a malformed account
        // must never advance the import cursor or enter the episode index.
        assert (wait_view (start_history (client)).error.code == Kitsune.ApiError.DECODE);
        string[] malformed = {
            """{"release_episode_id":"bad","user_id":"7"}""",
            """{"release_episode_id":"bad","user_id":-2}""",
            """{"release_episode_id":"bad","time":-5}""",
            """{"release_episode_id":"bad","release_episode":{"id":"other"}}""",
            """{"release_episode_id":"bad","release_episode":{"id":"bad","release_id":3,"release":{"id":42}}}"""
        };
        foreach (var row in malformed) {
            endpoints.response = """{"data":[""" + row +
                """],"meta":{"pagination":{"current_page":3,"total_pages":6}}}""";
            var result = wait_view (start_history (client));
            assert (result.error != null && result.error.code == Kitsune.ApiError.DECODE);
        }
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_release_and_episode_timecode_wire_surface () {
    try {
        var endpoints = new ViewApiEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));
        endpoints.response = "[{\"id\":123,\"time\":12.5,\"release_episode_id\":\"episode-uuid\"}]";
        var release = wait_view (start_release_timecodes (client));
        assert (release.error == null);
        assert (endpoints.method == "GET");
        assert (endpoints.path == "/anime/releases/test-alias/episodes/timecodes");
        assert (release.entries.length == 1);
        assert (release.entries[0].time == 12.5);

        endpoints.response = "{\"id\":123,\"time\":42.5,\"is_watched\":false,\"release_episode_id\":\"episode-uuid\"}";
        var episode = wait_view (start_episode (client, true));
        assert (episode.error == null);
        assert (endpoints.method == "GET");
        assert (endpoints.path == "/anime/releases/episodes/episode-uuid/timecode");
        assert (episode.entry.id == 123);
        assert (episode.entry.time == 42.5);
        assert (!episode.entry.is_watched);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_episode_uuid_wire_and_decode () {
    try {
        var endpoints = new ViewApiEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));
        endpoints.response = "{\"id\":\"episode-uuid\",\"name\":\"Пролог\",\"ordinal\":1,\"release\":{\"id\":42,\"name\":{\"main\":\"Тестовый релиз\"}}}";
        var outcome = wait_view (start_episode (client));
        assert (outcome.error == null);
        assert (endpoints.method == "GET");
        assert (endpoints.path == "/anime/releases/episodes/episode-uuid");
        assert (outcome.episode.id == "episode-uuid");
        assert (outcome.episode.name == "Пролог");
        assert (outcome.episode.release != null);
        assert (outcome.episode.release.id == 42);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private AuthOutcome send_timecode_batch (Kitsune.ApiClient client, Kitsune.Timecode[] entries) {
    var outcome = new AuthOutcome ();
    client.save_timecodes.begin (entries, null, (source, result) => {
        try { client.save_timecodes.end (result); }
        catch (Kitsune.ApiError error) { outcome.error = error; }
        outcome.completions++;
    });
    return wait_auth (outcome);
}

private AuthOutcome delete_timecode_batch (Kitsune.ApiClient client, string[] ids) {
    var outcome = new AuthOutcome ();
    client.delete_timecodes.begin (ids, null, (source, result) => {
        try { client.delete_timecodes.end (result); }
        catch (Kitsune.ApiError error) { outcome.error = error; }
        outcome.completions++;
    });
    return wait_auth (outcome);
}

private void assert_invalid_batch (AuthOutcome result) {
    assert (result.completions == 1);
    assert (result.error is Kitsune.ApiError.HTTP_CLIENT);
}

private void test_timecode_batch_limits () {
    try {
        var server = new ApiTestServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (server.base_url));
        Kitsune.Timecode[] entries = {};
        string[] ids = {};
        assert_invalid_batch (send_timecode_batch (client, entries));
        assert_invalid_batch (delete_timecode_batch (client, ids));
        assert_invalid_batch (delete_timecode_batch (client, {"valid", "  "}));
        assert_invalid_batch (send_timecode_batch (client, {new Kitsune.Timecode () { episode_id = " " }}));
        foreach (double value in new double[] {-1.0, double.NAN, double.INFINITY}) {
            var invalid = new Kitsune.Timecode () { episode_id = "episode", time = value };
            assert_invalid_batch (send_timecode_batch (client, {invalid}));
        }
        for (int i = 0; i < 1000; i++) {
            var id = "episode-%d".printf (i);
            ids += id;
            entries += new Kitsune.Timecode () { episode_id = id, time = i + 0.25 };
        }
        assert (server.requests.length == 0);
        assert (send_timecode_batch (client, entries).error == null);
        var parser = new Json.Parser ();
        parser.load_from_data (server.request_body);
        unowned var saved = parser.get_root ().get_array ();
        assert (saved.get_length () == 1000);
        assert (saved.get_object_element (999).get_double_member ("time") == 999.25);
        assert (delete_timecode_batch (client, ids).error == null);
        parser.load_from_data (server.request_body);
        unowned var removed = parser.get_root ().get_array ();
        assert (removed.get_length () == 1000);
        assert (removed.get_object_element (999).get_string_member ("release_episode_id") == "episode-999");
        ids += "extra";
        entries += new Kitsune.Timecode () { episode_id = "extra" };
        assert_invalid_batch (send_timecode_batch (client, entries));
        assert_invalid_batch (delete_timecode_batch (client, ids));
        assert (server.requests.length == 2);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void check_contract (AccountContract contract, string? failure_step = null, bool history_only = false) {
    bool done = false;
    bool ok = false;
    contract.inspect.begin (history_only, (obj, result) => {
        try {
            contract.inspect.end (result);
            ok = true;
        } catch (Error error) {
            assert (error is IOError.INVALID_DATA || error is Kitsune.ApiError.DECODE);
        }
        done = true;
    });
    while (!done) {
        MainContext.default ().iteration (true);
    }
    assert (ok == (failure_step == null));
    if (failure_step != null) {
        assert (contract.step == failure_step);
    }
}

private void test_account_contract_pagination () {
    try {
        var fixture = new ApiTestServer ();
        string pagination = "";
        fixture.server.add_handler ("/accounts/users/me/views/history", (server, message, path, query) => {
            assert (message.get_method () == "GET" && message.get_request_body ().length == 0);
            string body = """{"data":[],"meta":{"pagination":{""" + pagination + "}}}";
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
        });
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var contract = new AccountContract (transport);
        foreach (var invalid in new string[] {
            """"current_page":"1","total_pages":1""",
            """"current_page":1,"total_pages":1,"count":3""",
            """"current_page":1,"total_pages":1,"total":4"""
        }) {
            pagination = invalid;
            check_contract (contract, "history");
        }
        assert (fixture.requests.length == 3);
        transport.close ();
    } catch (Error error) {
        Test.fail_printf ("Contract pagination fixture failed");
    }
}

private void test_account_contract_filter_totals () {
    try {
        var fixture = new ApiTestServer ();
        int scenario = 0;
        fixture.server.add_handler ("/accounts/users/me/views/history", (server, message, path, query) => {
            assert (message.get_method () == "GET" && message.get_request_body ().length == 0);
            string args = message.get_uri ().get_query () ?? "";
            bool empty = args.has_suffix ("=yesterday") || args.has_suffix ("=unwatched");
            string row = empty ? "" : """{"user_id":7,"time":15,"is_watched":true,
                "release_episode_id":"example","updated_at":"2026-03-01T10:00:00Z"}""";
            int expected = scenario == 1 ? 1 : 0;
            string total = empty && scenario == 2 ? "" : ""","total":%d""".printf (empty ? 0 : 1);
            string body = """{"data":[%s],"meta":{"counts":{"today":1,"yesterday":%d,"week":1,
                "month":1,"watched":1,"unwatched":%d},"pagination":{"current_page":1,"total_pages":1%s}}}"""
                .printf (row, expected, expected, total);
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
        });
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var contract = new AccountContract (transport, new DateTime.utc (2026, 3, 1, 13, 0, 0));
        for (scenario = 0; scenario < 3; scenario++) {
            check_contract (contract, null, true);
            assert (contract.results["history.complete_counts"]);
            assert (!contract.results["history.all_period_samples_available"]);
            assert (!contract.results["history.both_status_samples_available"]);
            assert (contract.results["history.period_totals_match_counts"] == (scenario == 0));
            assert (contract.results["history.status_totals_match_counts"] == (scenario == 0));
            assert (contract.results["history.status_counts_cover_history"] == (scenario != 1));
        }
        transport.close ();
    } catch (Error error) {
        Test.fail_printf ("Contract filter totals fixture failed");
    }
}

private void test_account_contract_field_ownership () {
    try {
        var fixture = new ApiTestServer ();
        bool personal = false;
        string wrong_owner = "";
        bool status_partial = false;
        bool old_today = false;
        var now = new DateTime.utc (2026, 3, 1, 13, 0, 0);
        fixture.server.add_handler ("/accounts/users/me/views/history", (server, message, path, query) => {
            assert (message.get_method () == "GET" && message.get_request_body ().length == 0);
            var args = message.get_uri ().get_query () ?? "";
            int page = args.has_prefix ("page=2&") ? 2 : 1;
            string body;
            if (args.contains ("limit=1")) {
                int uid = wrong_owner != "" && args.has_suffix (wrong_owner) ? 8 : 7;
                int days = args.has_suffix ("=yesterday") ? -1 : args.has_suffix ("=week") ? -6 :
                    args.has_suffix ("=month") ? -29 : old_today ? -1 : 0;
                string status = status_partial ? "" :
                    (args.has_suffix ("=watched") ? """"is_watched":true,""" : """"is_watched":false,""");
                body = """{"data":[{"release_episode_id":"filtered","time":10,"user_id":%d,%s
                       "updated_at":"%sT12:00:00Z"}],"meta":{"pagination":{"current_page":1,"total_pages":1,"total":1}}}"""
                       .printf (uid, status, now.add_days (days).format ("%Y-%m-%d"));
            } else {
                // An aggregate with a score key does not identify a personal
                // rating. The explicit personal field is only on page two.
                body = """{"data":[{"release_episode_id":"e-%d","time":10,"is_watched":false,
                       "updated_at":"2026-03-01T10:00:00Z","release_episode":{"id":"e-%d","release":{"id":42,%s"rating":{
                       "score":7,"votes":1,"distribution":{"1":0,"2":0,"3":0,"4":0,"5":0,"6":0,"7":1,"8":0,"9":0,"10":0}}}}}],
                       "meta":{"counts":{},"pagination":{"current_page":%d,"total_pages":2,"total":2}}}"""
                       .printf (page, page, personal && page == 2 ? """"own_rating":{"release_id":42,"score":7},""" : "", page);
            }
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
        });
        fixture.server.add_handler ("/anime/releases/42/rating", (server, message, path, query) => {
            assert (message.get_method () == "GET" && message.get_request_body ().length == 0);
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, """{"release_id":42,"score":7}""".data);
        });
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var contract = new AccountContract (transport, now);
        check_contract (contract);
        assert (!contract.results["history.known_personal_rating_fields"]);
        assert (contract.results["history.counts"] && !contract.results["history.complete_counts"]);
        assert (!contract.results["history.descending_sample"]);
        assert (contract.results["history.period_sample_within_utc_bounds"]);
        assert (contract.results["history.all_period_samples_available"]);
        assert (contract.results["history.both_status_samples_available"]);
        assert (contract.results["history.status_sample_matches"]);
        assert (!contract.results["timecodes.nonempty_sample"]);

        personal = true;
        status_partial = true;
        old_today = true;
        check_contract (contract);
        assert (contract.results["history.known_personal_rating_fields"]);
        assert (!contract.results["history.period_sample_within_utc_bounds"]);
        assert (!contract.results["history.status_sample_matches"]);

        wrong_owner = "=month";
        check_contract (contract, "period filters");
        wrong_owner = "=unwatched";
        check_contract (contract, "status filters");
        transport.close ();
    } catch (Error error) {
        Test.fail_printf ("Contract field fixture failed");
    }
}

private void test_account_contract_timecodes () {
    try {
        var fixture = new ApiTestServer ();
        fixture.server.add_handler ("/accounts/users/me/views/history", (server, message, path, query) => {
            assert (message.get_method () == "GET" && message.get_request_body ().length == 0);
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                """{"data":[],"meta":{"pagination":{"current_page":1,"total_pages":1,"total":0}}}""".data);
        });
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var contract = new AccountContract (transport);
        foreach (var invalid in new string[] {
            """[{"updated_at":"2026-01-03T02:01:00Z"}]""",
            """[{"episode_id":"test","time":2,"is_watched":false,"user_id":8}]""",
            """[["first",-2,false,12]]""",
            """[["first",3,"true",12]]""",
            """[["first",3,false],["first",4,true]]"""
        }) {
            fixture.timecodes_response = invalid;
            check_contract (contract, "timecodes");
        }
        fixture.timecodes_response = """[{"release_episode_id":"test","time":2.5,"is_watched":false,"updated_at":12},
                                      ["other",60,true,"invalid"]]""";
        check_contract (contract);
        assert (contract.results["timecodes.objects"] && contract.results["timecodes.tuples"]);
        assert (contract.results["timecodes.numeric_timestamp"] && contract.results["timecodes.unrecognized_timestamp"]);
        assert (!contract.results["history.status_sample_matches"]);
        assert (!contract.results["history.all_period_samples_available"] && !contract.results["history.both_status_samples_available"]);
        assert (!contract.results["history.nonempty_sample"] && !contract.results.contains ("rating.response_decoded"));
        transport.close ();
    } catch (Error error) {
        Test.fail_printf ("Contract timecode fixture failed");
    }
}

private void test_account_contract_is_read_only () {
    try {
        var fixture = new ApiTestServer ();
        int history_requests = 0;
        int rating_requests = 0;
        fixture.server.add_handler ("/accounts/users/me/views/history", (server, message, path, query) => {
            assert (message.get_method () == "GET" && message.get_request_body ().length == 0);
            history_requests++;
            var args = message.get_uri ().get_query () ?? "";
            int page = args.has_prefix ("page=2&") ? 2 : 1;
            string body = args.contains ("limit=1")
                ? """{"data":[],"meta":{"pagination":{"current_page":1,"total_pages":0,"total":0}}}"""
                : """{"data":[{"release_episode_id":"example-%d","time":10,"is_watched":false,
                     "updated_at":"2026-01-03T02:01:0%dZ","release_episode":{"id":"example-%d",
                     "release":{"id":42,"name":{"main":"Do not report"},"rating":{"votes":5,
                     "distribution":{"1":0,"2":0,"3":0,"4":0,"5":0,"6":0,"7":5,"8":0,"9":0,"10":0}}}}}],
                     "meta":{"pagination":{"current_page":%d,"total_pages":2,"total":2}}}"""
                     .printf (page, 3 - page, page, page);
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
        });
        fixture.server.add_handler ("/anime/releases/42/rating", (server, message, path, query) => {
            assert (message.get_method () == "GET" && message.get_request_body ().length == 0);
            rating_requests++;
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                """{"release_id":42,"score":7}""".data);
        });
        fixture.timecodes_response = """[["first",50,false],["other",0,true,"2026-01-01T01:00:00Z"]]""";
        fixture.collections_response = """[[42,"WATCHING"],[42,"WATCHED"]]""";
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var contract = new AccountContract (transport);
        check_contract (contract);
        assert (history_requests == 8 && rating_requests == 1);
        assert (fixture.requests.length == 3);
        assert (fixture.requests[0] == "GET /accounts/users/me/profile");
        assert (fixture.requests[1] == "GET /accounts/users/me/views/timecodes");
        assert (fixture.requests[2] == "GET /accounts/users/me/collections/ids");
        assert (contract.results["profile.accepted"]);
        assert (contract.results["history.nested_release"]);
        assert (contract.results["history.rating_field"]);
        assert (!contract.results["history.known_personal_rating_fields"]);
        assert (contract.results["history.descending_sample"]);
        assert (contract.results["history.second_page_checked"]);
        assert (!contract.results["history.period_sample_available"]);
        assert (contract.results["timecodes.timestamp_slot_present"]);
        assert (contract.results["timecodes.iso_timestamp"]);
        assert (!contract.results["timecodes.numeric_timestamp"]);
        assert (!contract.results["timecodes.unrecognized_timestamp"]);
        assert (contract.results["timecodes.rows_without_timestamp"]);
        assert (contract.results["collections.multiple_statuses_observed"]);

        check_contract (contract, null, true);
        assert (history_requests == 16 && rating_requests == 1 && fixture.requests.length == 4);
        assert (fixture.requests[3] == "GET /accounts/users/me/profile");
        assert (contract.results["history.second_page_checked"]);
        foreach (var key in contract.results.get_keys ()) {
            assert (key.has_prefix ("history.") || key == "profile.accepted");
        }
        fixture.server.add_handler ("/accounts/users/me/profile", (server, message, path, query) => {
            assert (message.get_method () == "GET" && message.get_request_body ().length == 0);
            message.set_status (403, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
        });
        bool done = false;
        bool rejected = false;
        contract.inspect.begin (false, (obj, result) => {
            try { contract.inspect.end (result); }
            catch (Error error) { rejected = error is Kitsune.ApiError.AUTHORIZATION; }
            done = true;
        });
        while (!done) {
            MainContext.default ().iteration (true);
        }
        assert (rejected && contract.step == "profile" && contract.results.size () == 0);
        assert (history_requests == 16 && rating_requests == 1 && fixture.requests.length == 4);
        transport.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_delete_timecodes_wire_surface () {
    try {
        var endpoints = new ViewApiEndpoints ();
        endpoints.status = 200;
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.fixture.base_url));
        endpoints.fixture.server.add_handler ("/accounts/users/me/views/timecodes", (server, message, path, query) => {
            endpoints.method = message.get_method ();
            endpoints.path = path;
            endpoints.request_body = (string) message.get_request_body ().flatten ().get_data ();
            message.set_status (200, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
        });
        var outcome = wait_auth (start_mutation (client, "delete-timecodes"));
        assert (outcome.error == null);
        assert (endpoints.method == "DELETE");
        assert (endpoints.path == "/accounts/users/me/views/timecodes");
        assert (endpoints.request_body == "[{\"release_episode_id\":\"episode-uuid\"}]");
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void assert_auth_decode (AuthOutcome outcome) {
    assert (outcome.error != null);
    assert (outcome.error.code == Kitsune.ApiError.DECODE);
    assert (outcome.completions == 1);
}

private void test_auth_and_sync_defensive_decoding () {
    try {
        var server = new ApiTestServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (server.base_url));
        string[] invalid_tokens = { "not-json", "{}", "{\"token\":\"\"}", "{\"token\":7}" };
        foreach (var response in invalid_tokens) {
            server.token_response = response;
            assert_auth_decode (wait_auth (start_login (client)));
            assert_auth_decode (wait_auth (start_login (client, true)));
        }

        server.otp_response = "[]";
        assert_auth_decode (wait_auth (start_get_otp (client)));
        server.profile_response = "[]";
        assert_auth_decode (wait_auth (start_profile (client)));
        server.favorites_response = "[1,\"2\"]";
        assert_auth_decode (wait_auth (start_ids (client)));
        server.collections_response = "[{\"type_of_collection\":\"WATCHING\"}]";
        assert_auth_decode (wait_auth (start_ids (client, true)));
        server.collections_response = "[[1]]";
        assert_auth_decode (wait_auth (start_ids (client, true)));
        server.collections_response = "[[1,2]]";
        assert_auth_decode (wait_auth (start_ids (client, true)));
        server.timecodes_response = "{}";
        assert_auth_decode (wait_auth (start_timecodes (client)));
        server.timecodes_response = "";
        assert_auth_decode (wait_auth (start_timecodes (client)));
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/api-client/view-history-wire", test_view_history_wire_and_decode);
    Test.add_func ("/api-client/release-episode-timecodes-wire", test_release_and_episode_timecode_wire_surface);
    Test.add_func ("/api-client/episode-uuid-wire", test_episode_uuid_wire_and_decode);
    Test.add_func ("/api-client/history-filters", test_history_filter_and_validation);
    Test.add_func ("/api-client/delete-timecodes-wire", test_delete_timecodes_wire_surface);
    Test.add_func ("/api-client/timecode-batch-limits", test_timecode_batch_limits);
    Test.add_func ("/api-client/membership-receipts", test_membership_receipts);
    Test.add_func ("/api-client/account-contract-read-only", test_account_contract_is_read_only);
    Test.add_func ("/api-client/account-contract-pagination", test_account_contract_pagination);
    Test.add_func ("/api-client/account-contract-filter-totals", test_account_contract_filter_totals);
    Test.add_func ("/api-client/account-contract-fields", test_account_contract_field_ownership);
    Test.add_func ("/api-client/account-contract-timecodes", test_account_contract_timecodes);
    Test.add_func ("/api-client/own-rating-wire", test_own_rating_wire_surface);
    Test.add_func ("/api-client/own-rating-validation-errors", test_own_rating_validation_and_errors);
    Test.add_func ("/api-client/own-rating-cancellation", test_own_rating_cancellation);
    Test.add_func ("/api-client/offline-account-mutations", test_offline_account_mutations_are_rejected_before_http);
    Test.add_func ("/api-client/auth-sync-wire", test_auth_and_sync_wire_surface);
    Test.add_func ("/api-client/auth-sync-defensive-decoding", test_auth_and_sync_defensive_decoding);
    Test.add_func ("/api-client/base-url", test_base_url_constant);
    Test.add_func ("/api-client/catalog-query-decode", test_catalog_query_and_decode);
    Test.add_func ("/api-client/catalog-errors", test_catalog_errors);
    Test.add_func ("/api-client/release-decode", test_release_decode);
    Test.add_func ("/api-client/release-percent-encoding", test_release_alias_percent_encoding);
    Test.add_func ("/api-client/release-errors", test_release_errors);
    Test.add_func ("/api-client/release-raw", test_release_raw);
    Test.add_func ("/api-client/franchise-decode-empty", test_franchise_decode_and_empty);
    Test.add_func ("/api-client/franchise-errors", test_franchise_errors);
    Test.add_func ("/api-client/timeout", test_timeout);
    Test.add_func ("/api-client/cancellation", test_cancellation);
    return Test.run ();
}
