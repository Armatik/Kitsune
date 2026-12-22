// SPDX-License-Identifier: GPL-3.0-or-later

private const string COMMENTS_PAGE_JSON = """
{
  "data": [
    {
      "id": "root-deleted",
      "parent_id": null,
      "message": "deleted",
      "is_spoiler": true,
      "is_spoiler_by_moderator": false,
      "status": "REMOVED_BY_AUTHOR",
      "likes_count": 2,
      "replies_count": 1,
      "is_liked": true,
      "is_editable": false,
      "edited_at": null,
      "created_at": "2026-01-01T00:00:00Z",
      "author": {
        "id": null,
        "nickname": "Deleted user",
        "avatar": {
          "thumbnail": null,
          "preview": null,
          "optimized": {"thumbnail": null, "preview": null}
        }
      },
      "replies": [
        {
          "id": "reply-moderated",
          "parent_id": "root-deleted",
          "message": "moderated",
          "is_spoiler": false,
          "is_spoiler_by_moderator": true,
          "status": "REMOVED_BY_MODERATOR",
          "likes_count": 0,
          "replies_count": 0,
          "is_liked": false,
          "is_editable": false,
          "edited_at": "2026-01-02T00:00:00Z",
          "created_at": "2026-01-02T00:00:00Z",
          "author": null,
          "replies": []
        }
      ]
    },
    {
      "id": "optimized-thumbnail",
      "author": {"id": 7, "nickname": "One", "avatar": {
        "thumbnail": "/ordinary.jpg", "preview": "/preview.jpg",
        "optimized": {"thumbnail": "/optimized.jpg", "preview": "/optimized-preview.jpg"}
      }},
      "replies": []
    },
    {
      "id": "ordinary-thumbnail",
      "author": {"id": 8, "avatar": {
        "thumbnail": "/ordinary.jpg", "preview": "/preview.jpg",
        "optimized": {"thumbnail": null, "preview": "/optimized-preview.jpg"}
      }},
      "replies": []
    },
    {
      "id": "optimized-preview",
      "author": {"avatar": {"optimized": {"preview": "/optimized-preview.jpg"}}},
      "replies": []
    },
    {
      "id": "ordinary-preview",
      "author": {"avatar": {"preview": "/preview.jpg"}},
      "replies": []
    }
  ],
  "meta": {
    "next": "a363e795-3d24-43b6-9e97-415d44961433",
    "has_more": true,
    "comments_count": 5
  }
}
""";

private const string LIVE_COMMENTS_PAGE_JSON = """
{"data":[],"meta":{"cursor":{"next":"opaque/+ =?&%","has_more":true},"comments_count":12}}
""";

private const string EMPTY_COMMENTS_PAGE_JSON = """
{"data":[],"meta":{"next":null,"has_more":false,"comments_count":0}}
""";

private Json.Node parse_comment_json (string source) throws GLib.Error {
    var parser = new Json.Parser ();
    parser.load_from_data (source, -1);
    return parser.get_root ().copy ();
}

private void assert_comment_decode_error (string source) {
    try {
        new Kitsune.CommentPage.from_json (parse_comment_json (source));
        assert_not_reached ();
    } catch (GLib.Error error) {
        assert (error is Kitsune.CoreError);
        assert (((Kitsune.CoreError) error).code == Kitsune.CoreError.DECODE);
    }
}

private void test_comment_page_defensive_decoding () {
    try {
        var page = new Kitsune.CommentPage.from_json (parse_comment_json (COMMENTS_PAGE_JSON));
        assert (page.comments.length == 5);
        assert (page.comments_count == 5);
        assert (page.next_cursor == "a363e795-3d24-43b6-9e97-415d44961433");
        assert (page.has_more);

        var root = page.comments[0];
        assert (root.id == "root-deleted");
        assert (root.parent_id == null);
        assert (root.author.id == null);
        assert (root.author.nickname == "Deleted user");
        assert (root.author.avatar_thumbnail == null);
        assert (root.is_spoiler);
        assert (!root.is_spoiler_by_moderator);
        assert (root.status == "REMOVED_BY_AUTHOR");
        assert (root.is_tombstone);
        assert (root.likes_count == 2);
        assert (root.replies_count == 1);
        assert (root.is_liked);
        assert (!root.is_editable);
        assert (root.edited_at == null);
        assert (root.created_at == "2026-01-01T00:00:00Z");
        assert (root.replies.length == 1);
        assert (root.replies[0].id == "reply-moderated");
        assert (root.replies[0].parent_id == "root-deleted");
        assert (root.replies[0].author.id == null);
        assert (root.replies[0].author.nickname == "");
        assert (root.replies[0].is_spoiler_by_moderator);
        assert (root.replies[0].status == "REMOVED_BY_MODERATOR");
        assert (root.replies[0].is_tombstone);
        assert (root.replies[0].edited_at == "2026-01-02T00:00:00Z");

        assert (page.comments[1].author.id == 7);
        assert (page.comments[1].author.avatar_thumbnail == "https://anilibria.top/optimized.jpg");
        assert (page.comments[2].author.avatar_thumbnail == "https://anilibria.top/ordinary.jpg");
        assert (page.comments[3].author.avatar_thumbnail == "https://anilibria.top/optimized-preview.jpg");
        assert (page.comments[4].author.avatar_thumbnail == "https://anilibria.top/preview.jpg");
        assert (!page.comments[1].is_tombstone);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_comment_page_live_nested_cursor () {
    try {
        var page = new Kitsune.CommentPage.from_json (parse_comment_json (LIVE_COMMENTS_PAGE_JSON));
        assert (page.comments.length == 0);
        assert (page.next_cursor == "opaque/+ =?&%");
        assert (page.has_more);
        assert (page.comments_count == 12);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_comment_page_empty_cursor () {
    try {
        var page = new Kitsune.CommentPage.from_json (parse_comment_json (EMPTY_COMMENTS_PAGE_JSON));
        assert (page.comments.length == 0);
        assert (page.next_cursor == null);
        assert (!page.has_more);
        assert (page.comments_count == 0);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_comment_page_rejects_malformed_shapes () {
    string[] invalid = {
        "[]",
        "{}",
        "{\"data\":null,\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":0}}",
        "{\"data\":[],\"meta\":null}",
        "{\"data\":[null],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":1}}",
        "{\"data\":[{\"replies\":{}}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":1}}",
        "{\"data\":[{\"replies\":[false]}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":1}}",
        "{\"data\":[],\"meta\":{\"next\":7,\"has_more\":false,\"comments_count\":0}}",
        "{\"data\":[],\"meta\":{\"next\":null,\"has_more\":\"no\",\"comments_count\":0}}",
        "{\"data\":[],\"meta\":{\"next\":null,\"has_more\":false}}",
        "{\"data\":[],\"meta\":{\"cursor\":null,\"comments_count\":0}}",
        "{\"data\":[],\"meta\":{\"cursor\":{\"next\":7,\"has_more\":false},\"comments_count\":0}}",
        "{\"data\":[],\"meta\":{\"cursor\":{\"next\":null,\"has_more\":\"no\"},\"comments_count\":0}}",
        "{\"data\":[],\"meta\":{\"cursor\":{\"next\":null,\"has_more\":false},\"comments_count\":-1}}",
        "{\"data\":[],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":-1}}",
        "{\"data\":[],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":-4294967296}}",
        "{\"data\":[],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":4294967296}}",
        "{\"data\":[{\"likes_count\":-1}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":1}}",
        "{\"data\":[{\"likes_count\":-4294967296}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":1}}",
        "{\"data\":[{\"likes_count\":4294967296}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":1}}",
        "{\"data\":[{\"replies_count\":-1}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":1}}",
        "{\"data\":[{\"replies_count\":-4294967296}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":1}}",
        "{\"data\":[{\"replies_count\":4294967296}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":1}}"
    };
    foreach (var source in invalid) {
        assert_comment_decode_error (source);
    }
}

private void test_comment_optional_count_defaults () {
    try {
        var page = new Kitsune.CommentPage.from_json (parse_comment_json (
            "{\"data\":[{\"likes_count\":\"bad\",\"replies_count\":{}}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":1}}"
        ));
        assert (page.comments[0].likes_count == 0);
        assert (page.comments[0].replies_count == 0);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private class CommentEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal string method = "";
    internal string target = "";
    internal string authorization = "";
    internal string request_body = "";
    internal bool delayed_request_arrived = false;
    private Soup.ServerMessage? delayed_message;

    internal CommentEndpoints () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Comments-Test");
        server.add_handler ("/anime", handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~CommentEndpoints () {
        release_delayed ();
        server.disconnect ();
    }

    internal void release_delayed () {
        if (delayed_message != null) {
            var message = delayed_message;
            delayed_message = null;
            message.unpause ();
        }
    }

    private static void respond_json (Soup.ServerMessage message, uint status, string body) {
        message.set_status (status, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
                                 string path, GLib.HashTable? query) {
        method = message.get_method ();
        var uri = message.get_uri ();
        target = uri.get_path ();
        if (uri.get_query () != null) {
            target += "?" + uri.get_query ();
        }
        authorization = message.get_request_headers ().get_one ("Authorization") ?? "";
        request_body = (string) message.get_request_body ().flatten ().get_data ();

        if (message.get_method () != "GET" && path.has_prefix ("/anime/releases/")) {
            if (path.has_prefix ("/anime/releases/401/")) {
                respond_json (message, 401, "");
            } else if (path.has_prefix ("/anime/releases/403/")) {
                respond_json (message, 403, "");
            } else if (path.has_prefix ("/anime/releases/404/")) {
                respond_json (message, 404, "");
            } else if (path.has_prefix ("/anime/releases/422/")) {
                respond_json (message, 422, "");
            } else if (path.has_prefix ("/anime/releases/429/")) {
                respond_json (message, 429, "");
            } else if (path.has_prefix ("/anime/releases/500/")) {
                respond_json (message, 500, "");
            } else if (path.has_prefix ("/anime/releases/204/")) {
                message.set_status (204, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
            } else if (path.has_prefix ("/anime/releases/1/")) {
                respond_json (message, 200, "not-json");
            } else if (path.has_prefix ("/anime/releases/2/")) {
                respond_json (message, 200, "{}");
            } else if (path.has_prefix ("/anime/releases/3/")) {
                respond_json (message, 200, "{\"message\":\"missing server id\"}");
            } else {
                respond_json (message, 200,
                    "{\"id\":\"server-comment\",\"message\":\"  preserved \\n text  \",\"parent_id\":null,\"is_spoiler\":true,\"is_spoiler_by_moderator\":false,\"likes_count\":0,\"replies_count\":0,\"is_liked\":false,\"author\":{\"nickname\":\"Alice\"},\"replies\":[]}");
            }
            return;
        }

        if (path == "/anime/releases/99/comments") {
            delayed_request_arrived = true;
            delayed_message = message;
            message.pause ();
            return;
        }
        if (path == "/anime/releases/403/comments") {
            respond_json (message, 403, "");
            return;
        }
        if (path == "/anime/releases/404/comments") {
            respond_json (message, 404, "");
            return;
        }
        if (path == "/anime/releases/204/comments") {
            message.set_status (204, null);
            message.set_response (null, Soup.MemoryUse.COPY, null);
            return;
        }
        if (path == "/anime/releases/1/comments") {
            respond_json (message, 200, "not-json");
            return;
        }
        if (path == "/anime/releases/2/comments") {
            respond_json (message, 200, "[]");
            return;
        }
        if (path == "/anime/releases/3/comments") {
            respond_json (message, 200,
                "{\"data\":[],\"meta\":{\"next\":7,\"has_more\":false,\"comments_count\":0}}");
            return;
        }
        if (path == "/anime/releases/4/comments") {
            respond_json (message, 200,
                "{\"data\":[],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":-1}}");
            return;
        }
        if (path == "/anime/releases/5/comments") {
            respond_json (message, 200,
                "{\"data\":[],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":-4294967296}}");
            return;
        }
        if (path == "/anime/releases/6/comments") {
            respond_json (message, 200,
                "{\"data\":[],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":4294967296}}");
            return;
        }
        if (path == "/anime/releases/0/comments") {
            respond_json (message, 200, EMPTY_COMMENTS_PAGE_JSON);
            return;
        }
        if (path == "/anime/releases/42/comments" || path.has_suffix ("/replies")) {
            respond_json (message, 200, COMMENTS_PAGE_JSON);
            return;
        }
        respond_json (message, 404, "");
    }
}

private class RawCommentCapture : Object {
    internal string base_url;
    internal string request_line = "";
    internal string authorization = "";
    internal bool completed = false;
    private GLib.SocketService service;

    internal RawCommentCapture () throws GLib.Error {
        service = new GLib.SocketService ();
        var loopback = new GLib.InetSocketAddress (
            new GLib.InetAddress.loopback (GLib.SocketFamily.IPV4), 0);
        GLib.SocketAddress effective;
        service.add_address (loopback, GLib.SocketType.STREAM,
            GLib.SocketProtocol.DEFAULT, null, out effective);
        base_url = "http://127.0.0.1:%u".printf (
            ((GLib.InetSocketAddress) effective).get_port ());
        service.incoming.connect ((connection, source_object) => {
            handle_connection.begin (connection);
            return true;
        });
    }

    ~RawCommentCapture () {
        service.stop ();
        service.close ();
    }

    private static string strip_cr (string line) {
        return line.has_suffix ("\r") ? line.substring (0, line.length - 1) : line;
    }

    private async void handle_connection (GLib.SocketConnection connection) {
        try {
            var input = new GLib.DataInputStream (connection.input_stream);
            var line = yield input.read_line_utf8_async ();
            request_line = line == null ? "" : strip_cr (line);
            while ((line = yield input.read_line_utf8_async ()) != null) {
                var header = strip_cr (line);
                if (header.length == 0) {
                    break;
                }
                if (header.has_prefix ("Authorization:")) {
                    authorization = header.substring ("Authorization:".length).strip ();
                }
            }
            var head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n".printf (
                COMMENTS_PAGE_JSON.length);
            size_t written;
            yield connection.output_stream.write_all_async (head.data,
                GLib.Priority.DEFAULT, null, out written);
            yield connection.output_stream.write_all_async (COMMENTS_PAGE_JSON.data,
                GLib.Priority.DEFAULT, null, out written);
            connection.close ();
            completed = true;
        } catch (GLib.Error error) {
            GLib.error ("Raw comment capture failed: %s", error.message);
        }
    }
}

private class CommentOutcome : Object {
    internal Kitsune.CommentPage? page;
    internal Kitsune.ApiError? error;
    internal int completions = 0;
}

private CommentOutcome start_roots (Kitsune.ApiClient client, int release_id,
                                    int limit = 5, string? cursor = null,
                                    GLib.Cancellable? cancellable = null) {
    var outcome = new CommentOutcome ();
    client.get_release_comments.begin (release_id, limit, cursor, cancellable, (source, result) => {
        try {
            outcome.page = client.get_release_comments.end (result);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private CommentOutcome start_replies (Kitsune.ApiClient client, string comment_id,
                                      int limit = 50, string? cursor = null) {
    var outcome = new CommentOutcome ();
    client.get_comment_replies.begin (42, comment_id, limit, cursor, null, (source, result) => {
        try {
            outcome.page = client.get_comment_replies.end (result);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private CommentOutcome wait_comment (CommentOutcome outcome) {
    var context = GLib.MainContext.default ();
    while (outcome.completions == 0) {
        context.iteration (true);
    }
    return outcome;
}

private void assert_comment_api_error (CommentOutcome outcome, Kitsune.ApiError expected) {
    assert (outcome.error != null);
    assert (outcome.error.code == expected.code);
    assert (outcome.completions == 1);
}

private void test_comment_api_anonymous_roots_and_opaque_cursor () {
    try {
        var endpoints = new CommentEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        var outcome = wait_comment (start_roots (client, 42, 5, "opaque/+ =?&%"));
        assert (outcome.error == null);
        assert (outcome.page.next_cursor == "a363e795-3d24-43b6-9e97-415d44961433");
        assert (endpoints.method == "GET");
        assert (endpoints.target ==
            "/anime/releases/42/comments?limit=5&cursor=opaque%2F%2B%20%3D%3F%26%25");
        assert (endpoints.authorization == "");
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_comment_api_anonymous_replies () {
    try {
        var endpoints = new CommentEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        var outcome = wait_comment (start_replies (client, "root-1"));
        assert (outcome.error == null);
        assert (outcome.page.comments.length == 5);
        assert (endpoints.method == "GET");
        assert (endpoints.target == "/anime/releases/42/comments/root-1/replies?limit=50");
        assert (endpoints.authorization == "");
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_comment_api_replies_bearer_and_path_encoding () {
    try {
        var capture = new RawCommentCapture ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (capture.base_url));
        client.transport.token = "fixture-token";
        var outcome = wait_comment (start_replies (client, "comment /+?&#%"));
        while (!capture.completed) {
            GLib.MainContext.default ().iteration (true);
        }
        assert (outcome.error == null);
        assert (outcome.page.comments.length == 5);
        assert (capture.request_line ==
            "GET /anime/releases/42/comments/comment%20%2F%2B%3F%26%23%25/replies?limit=50 HTTP/1.1");
        assert (capture.authorization == "Bearer fixture-token");
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_comment_api_empty_and_errors () {
    try {
        var endpoints = new CommentEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));

        var empty = wait_comment (start_roots (client, 0));
        assert (empty.error == null);
        assert (empty.page.comments.length == 0);
        assert (empty.page.next_cursor == null);
        assert (!empty.page.has_more);
        assert (empty.page.comments_count == 0);

        assert_comment_api_error (wait_comment (start_roots (client, 403)),
            new Kitsune.ApiError.AUTHORIZATION ("expected"));
        assert_comment_api_error (wait_comment (start_roots (client, 404)),
            new Kitsune.ApiError.HTTP_CLIENT ("expected"));
        assert_comment_api_error (wait_comment (start_roots (client, 204)),
            new Kitsune.ApiError.DECODE ("expected"));
        assert_comment_api_error (wait_comment (start_roots (client, 1)),
            new Kitsune.ApiError.DECODE ("expected"));
        assert_comment_api_error (wait_comment (start_roots (client, 2)),
            new Kitsune.ApiError.DECODE ("expected"));
        assert_comment_api_error (wait_comment (start_roots (client, 3)),
            new Kitsune.ApiError.DECODE ("expected"));
        assert_comment_api_error (wait_comment (start_roots (client, 4)),
            new Kitsune.ApiError.DECODE ("expected"));
        assert_comment_api_error (wait_comment (start_roots (client, 5)),
            new Kitsune.ApiError.DECODE ("expected"));
        assert_comment_api_error (wait_comment (start_roots (client, 6)),
            new Kitsune.ApiError.DECODE ("expected"));
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_comment_api_cancellation () {
    try {
        var endpoints = new CommentEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        var cancellable = new GLib.Cancellable ();
        var outcome = start_roots (client, 99, 5, null, cancellable);
        while (!endpoints.delayed_request_arrived) {
            GLib.MainContext.default ().iteration (true);
        }
        cancellable.cancel ();
        wait_comment (outcome);
        assert_comment_api_error (outcome, new Kitsune.ApiError.CANCELLED ("expected"));
        endpoints.release_delayed ();
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private class CommentWriteOutcome : Object {
    internal Kitsune.Comment? comment;
    internal Kitsune.ApiError? error;
    internal int completions = 0;
}

private CommentWriteOutcome start_create (Kitsune.ApiClient client, int release_id,
                                          string message, string? parent_id, bool spoiler) {
    var outcome = new CommentWriteOutcome ();
    client.create_comment.begin (release_id, message, parent_id, spoiler, null, (source, result) => {
        try {
            outcome.comment = client.create_comment.end (result);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private CommentWriteOutcome start_like (Kitsune.ApiClient client, int release_id,
                                        string id, bool liked) {
    var outcome = new CommentWriteOutcome ();
    client.set_comment_liked.begin (release_id, id, liked, null, (source, result) => {
        try {
            client.set_comment_liked.end (result);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private CommentWriteOutcome wait_write (CommentWriteOutcome outcome) {
    while (outcome.completions == 0) {
        GLib.MainContext.default ().iteration (true);
    }
    return outcome;
}

private void assert_write_error (CommentWriteOutcome outcome, Kitsune.ApiError expected) {
    assert (outcome.error != null);
    assert (outcome.error.code == expected.code);
    assert (outcome.completions == 1);
}

private void test_comment_api_create_body_and_returned_id () {
    try {
        var endpoints = new CommentEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        client.transport.token = "fixture-token";
        var outcome = wait_write (start_create (client, 42, "  preserved \n text  ", null, true));
        assert (outcome.error == null);
        assert (outcome.comment.id == "server-comment");
        assert (outcome.comment.message == "  preserved \n text  ");
        assert (endpoints.method == "POST");
        assert (endpoints.target == "/anime/releases/42/comments");
        assert (endpoints.authorization == "Bearer fixture-token");
        var parser = new Json.Parser ();
        parser.load_from_data (endpoints.request_body, -1);
        var body = parser.get_root ().get_object ();
        assert (body.get_size () == 3);
        assert (body.get_string_member ("message") == "  preserved \n text  ");
        assert (body.has_member ("parent_id"));
        assert (body.get_null_member ("parent_id"));
        assert (body.get_boolean_member ("is_spoiler"));

        wait_write (start_create (client, 42, "reply", "parent-1", false));
        parser.load_from_data (endpoints.request_body, -1);
        assert (parser.get_root ().get_object ().get_string_member ("parent_id") == "parent-1");
        assert (!parser.get_root ().get_object ().get_boolean_member ("is_spoiler"));
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_comment_api_like_routes () {
    try {
        var endpoints = new CommentEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        var liked = wait_write (start_like (client, 42, "comment-1", true));
        assert (liked.error == null);
        assert (endpoints.method == "POST");
        assert (endpoints.target == "/anime/releases/42/comments/comment-1/like");
        assert (endpoints.request_body == "");
        var unliked = wait_write (start_like (client, 42, "comment-1", false));
        assert (unliked.error == null);
        assert (endpoints.method == "DELETE");
        assert (endpoints.target == "/anime/releases/42/comments/comment-1/like");
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_comment_api_write_validation_is_local () {
    try {
        var endpoints = new CommentEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        assert_write_error (wait_write (start_create (client, 0, "message", null, false)),
            new Kitsune.ApiError.HTTP_CLIENT ("expected"));
        assert_write_error (wait_write (start_create (client, 42, " \n\t ", null, false)),
            new Kitsune.ApiError.HTTP_CLIENT ("expected"));
        assert_write_error (wait_write (start_like (client, 0, "id", true)),
            new Kitsune.ApiError.HTTP_CLIENT ("expected"));
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void test_comment_api_write_errors_and_malformed_comment () {
    try {
        var endpoints = new CommentEndpoints ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        assert_write_error (wait_write (start_create (client, 401, "message", null, false)),
            new Kitsune.ApiError.AUTHORIZATION ("expected"));
        assert_write_error (wait_write (start_create (client, 403, "message", null, false)),
            new Kitsune.ApiError.AUTHORIZATION ("expected"));
        assert_write_error (wait_write (start_create (client, 422, "message", null, false)),
            new Kitsune.ApiError.HTTP_CLIENT ("expected"));
        assert_write_error (wait_write (start_like (client, 500, "id", true)),
            new Kitsune.ApiError.HTTP_SERVER ("expected"));
        assert_write_error (wait_write (start_create (client, 204, "message", null, false)),
            new Kitsune.ApiError.DECODE ("expected"));
        assert_write_error (wait_write (start_create (client, 1, "message", null, false)),
            new Kitsune.ApiError.DECODE ("expected"));
        assert_write_error (wait_write (start_create (client, 2, "message", null, false)),
            new Kitsune.ApiError.DECODE ("expected"));
        assert_write_error (wait_write (start_create (client, 3, "message", null, false)),
            new Kitsune.ApiError.DECODE ("expected"));
        assert (wait_write (start_like (client, 204, "id", true)).error == null);
        assert_write_error (wait_write (start_like (client, 429, "id", true)),
            new Kitsune.ApiError.RATE_LIMIT ("expected"));
        uint64 before = client.transport.scheduler.dispatched;
        assert_write_error (wait_write (start_create (client, 42, "message", null, false)),
            new Kitsune.ApiError.RATE_LIMIT ("expected"));
        assert (client.transport.scheduler.dispatched == before);
        client.transport.close ();
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/comments/defensive-decoding", test_comment_page_defensive_decoding);
    Test.add_func ("/comments/live-nested-cursor", test_comment_page_live_nested_cursor);
    Test.add_func ("/comments/empty-cursor", test_comment_page_empty_cursor);
    Test.add_func ("/comments/malformed-shapes", test_comment_page_rejects_malformed_shapes);
    Test.add_func ("/comments/optional-count-defaults", test_comment_optional_count_defaults);
    Test.add_func ("/comments/api-anonymous-roots-cursor", test_comment_api_anonymous_roots_and_opaque_cursor);
    Test.add_func ("/comments/api-anonymous-replies", test_comment_api_anonymous_replies);
    Test.add_func ("/comments/api-replies-bearer-path", test_comment_api_replies_bearer_and_path_encoding);
    Test.add_func ("/comments/api-empty-errors", test_comment_api_empty_and_errors);
    Test.add_func ("/comments/api-cancellation", test_comment_api_cancellation);
    Test.add_func ("/comments/api-create-body-returned-id", test_comment_api_create_body_and_returned_id);
    Test.add_func ("/comments/api-like-routes", test_comment_api_like_routes);
    Test.add_func ("/comments/api-write-validation", test_comment_api_write_validation_is_local);
    Test.add_func ("/comments/api-write-errors", test_comment_api_write_errors_and_malformed_comment);
    return Test.run ();
}
