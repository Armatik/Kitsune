// SPDX-License-Identifier: GPL-3.0-or-later

private const string SOCKET = "/ws/app/test";
private const string AUTH = "/api/v1/anime/releases/watching/auth";
private const string EPISODE = "7c9e2e84-74e4-4c50-b77c-eb1d50f63195";
private const string COUNTS = """{"page":3,"watching":2,"episodes":{"7c9e2e84-74e4-4c50-b77c-eb1d50f63195":2}}""";

private bool wait_for (owned SourceFunc condition, int milliseconds = 3000) {
    var context = MainContext.ref_thread_default ();
    var deadline = get_monotonic_time () + milliseconds * 1000;
    while (!condition ()) {
        if (get_monotonic_time () > deadline) {
            return false;
        }
        context.iteration (false);
        Thread.usleep (500);
    }
    return true;
}

private class Attempt : Object {
    internal bool done;
    internal Error? failure;

    internal Attempt (Kitsune.RealtimeTransport transport, int release = 42, Cancellable? cancel = null) {
        transport.subscribe_release.begin (release, cancel, (source, result) => {
            try {
                transport.subscribe_release.end (result);
            } catch (Error error) {
                failure = (owned) error;
            }
            done = true;
        });
    }

    internal void expect (int error_code = -1) {
        assert (wait_for (() => done));
        if (error_code < 0) {
            if (failure != null) {
                Test.message ("Subscription failed: %s", failure.message);
            }
            assert (failure == null);
        } else {
            assert (failure is Kitsune.ApiError);
            assert_cmpint (failure.code, CompareOperator.EQ, error_code);
        }
    }
}

// One real Soup WebSocket and a separate, anonymous channel authorization
// request. No API or media endpoint from the environment is used.
private class Fixture : Object {
    internal Soup.Server server;
    internal Soup.WebsocketConnection? socket;
    internal Soup.ServerMessage? held;
    internal uint16 port;
    internal string origin;
    internal string channel = "";
    internal uint responses;
    internal uint upgrades;
    internal uint subscriptions;
    internal uint closed;
    internal uint pongs;
    internal uint auth_status = 200;
    internal uint upgrade_status;
    internal uint attempts;
    internal string? retry_after;
    internal string? auth_reply;
    internal bool hold_auth;
    internal bool hold_hello;
    internal bool hold_ack;
    internal bool redirect_socket;
    internal uint redirects;
    internal Kitsune.RealtimeTransport transport;
    internal Kitsune.WatchingCounts? latest;
    internal uint received;
    internal uint disconnected;
    internal uint rejected;

    internal Fixture (uint timeout = 1000, uint freshness = 5000) {
        server = new Soup.Server ("server-header", "Kitsune-Realtime-Test");
        server.add_early_handler (SOCKET, check_upgrade);
        server.add_websocket_handler (SOCKET, null, null, on_connected);
        server.add_handler (AUTH, authorize);
        server.add_handler ("/unexpected", on_redirect);
        try {
            server.listen_local (0, Soup.ServerListenOptions.IPV4_ONLY);
        } catch (Error error) {
            GLib.error ("Loopback fixture failed: %s", error.message);
        }
        port = (uint16) server.get_uris ().data.get_port ();
        origin = "http://127.0.0.1:%u".printf (port);
        transport = new Kitsune.SoupRealtimeTransport.for_server (port, timeout, freshness);
        transport.counts_received.connect (on_counts);
        transport.disconnected.connect (on_disconnected);
        transport.subscription_rejected.connect (on_rejected);
    }

    private void on_counts (Kitsune.WatchingCounts counts) {
        latest = counts;
        received++;
    }

    private void on_disconnected () {
        disconnected++;
    }

    private void on_rejected () {
        rejected++;
    }

    private static void anonymous (Soup.ServerMessage message) {
        var headers = message.get_request_headers ();
        assert (headers.get_one ("Authorization") == null);
        assert (headers.get_one ("Cookie") == null);
    }

    private void check_upgrade (Soup.Server server, Soup.ServerMessage message, string path, HashTable? query) {
        assert (path == SOCKET && message.get_method () == "GET");
        assert (message.get_uri ().get_query ().contains ("protocol=7"));
        assert (message.get_request_headers ().get_one ("Origin") == origin);
        anonymous (message);
        attempts++;
        if (redirect_socket) {
            message.set_redirect (307, origin + "/unexpected");
        } else if (upgrade_status != 0) {
            if (retry_after != null) {
                message.get_response_headers ().append ("Retry-After", retry_after);
            }
            message.set_status (upgrade_status, null);
        }
    }

    private void on_redirect (Soup.Server server, Soup.ServerMessage message, string path, HashTable? query) {
        redirects++;
        message.set_status (400, null);
    }

    private void on_connected (Soup.Server server, Soup.ServerMessage message, string path,
                               Soup.WebsocketConnection connection) {
        socket = connection;
        upgrades++;
        connection.message.connect (on_message);
        connection.closed.connect (on_closed);
        if (!hold_hello) {
            send ("pusher:connection_established",
                """{"socket_id":"101.%u","activity_timeout":30}""".printf (upgrades), "");
        }
    }

    private void on_closed () {
        closed++;
    }

    private void authorize (Soup.Server server, Soup.ServerMessage message, string path, HashTable? query) {
        anonymous (message);
        assert (message.get_method () == "POST" && path == AUTH);
        assert (message.get_request_headers ().get_one ("Content-Type") == "application/json");
        responses++;
        try {
            var bytes = message.get_request_body ().flatten ();
            var parser = new Json.Parser ();
            parser.load_from_data ((string) bytes.get_data (), (ssize_t) bytes.get_size ());
            var body = parser.get_root ().get_object ();
            assert (body.get_size () == 2);
            assert (body.get_string_member ("socket_id") == "101.%u".printf (upgrades));
            channel = body.get_string_member ("channel_name");
            assert (Regex.match_simple ("^private-release[.]watching[.][0-9]+$", channel));
        } catch (Error error) {
            assert_not_reached ();
        }
        if (auth_status == 307) {
            message.set_redirect (307, origin + "/unexpected");
        } else {
            message.set_status (auth_status, null);
            if (retry_after != null) {
                message.get_response_headers ().append ("Retry-After", retry_after);
            }
            string reply = auth_reply ?? """{"auth":"fixture-%u"}""".printf (upgrades);
            message.set_response ("application/json", Soup.MemoryUse.COPY, reply.data);
        }
        if (hold_auth) {
            held = message;
            message.pause ();
        }
    }

    private void on_message (int kind, Bytes message) {
        assert (kind == Soup.WebsocketDataType.TEXT);
        try {
            var parser = new Json.Parser ();
            parser.load_from_data ((string) message.get_data (), (ssize_t) message.get_size ());
            var frame = parser.get_root ().get_object ();
            if (frame.get_string_member ("event") == "pusher:pong") {
                pongs++;
                return;
            }
            assert (frame.get_string_member ("event") == "pusher:subscribe");
            var data = frame.get_object_member ("data");
            assert (data.get_string_member ("auth") == "fixture-%u".printf (upgrades));
            assert (data.get_string_member ("channel") == channel);
            subscriptions++;
            if (!hold_ack) {
                send ("pusher_internal:subscription_succeeded", "{}");
            }
        } catch (Error error) {
            assert_not_reached ();
        }
    }

    internal void send (string event, string payload, string? target = null) {
        var builder = new Json.Builder ();
        builder.begin_object ();
        builder.set_member_name ("event").add_string_value (event);
        if (target != "") {
            builder.set_member_name ("channel").add_string_value (target ?? channel);
        }
        builder.set_member_name ("data").add_string_value (payload);
        builder.end_object ();
        socket.send_text (Json.to_string (builder.get_root (), false));
    }

    internal void cleanup () {
        transport.close ();
        if (held != null) {
            held.unpause ();
            held = null;
        }
        server.remove_handler (SOCKET);
        server.remove_handler (AUTH);
        server.remove_handler ("/unexpected");
        server.disconnect ();
    }
}

private void test_origin () {
    var api = new Kitsune.ApiTransport (Kitsune.ApiClient.BASE_URL);
    var client = Kitsune.SoupRealtimeTransport.for_api (api);
    assert (client != null);
    client.close ();
    api.close ();
    var custom = new Kitsune.ApiTransport ("http://127.0.0.1:8000/api/v1");
    assert (Kitsune.SoupRealtimeTransport.for_api (custom) == null);
    custom.close ();
}

private void test_handshake () {
    var f = new Fixture ();
    f.hold_ack = true;
    var request = new Attempt (f.transport);
    assert (wait_for (() => f.subscriptions == 1));
    assert (!request.done && f.responses == 1 && f.channel == "private-release.watching.42");
    f.send ("pusher:subscription_error", """{"status":403}""", "private-release.watching.99");
    f.send ("pusher_internal:subscription_succeeded", "{}", "private-release.watching.99");
    f.send ("counts", COUNTS);
    f.send ("pusher:ping", "{}", "");
    assert (wait_for (() => f.pongs == 1));
    assert (!request.done && f.received == 0);
    f.send ("pusher_internal:subscription_succeeded", "{}");
    request.expect ();
    f.send ("counts", COUNTS, "private-release.watching.99");
    f.send ("counts", """{"page":0,"watching":-1,"episodes":{}}""");
    f.send ("counts", "malformed");
    f.send ("counts", COUNTS);
    assert (wait_for (() => f.received == 1));
    assert (f.latest.page == 3 && f.latest.watching == 2 && f.latest.episodes[EPISODE] == 2);
    f.send ("counts", """{"page":1,"watching":0,"episodes":[]}""");
    assert (wait_for (() => f.received == 2));
    assert (f.latest.watching == 0 && f.latest.episodes.size () == 0);
    f.transport.close ();
    f.transport.close ();
    assert (wait_for (() => f.closed == 1));
    assert (f.disconnected == 0);
    f.cleanup ();
}

private void test_replacement () {
    var f = new Fixture ();
    f.hold_auth = true;
    var first = new Attempt (f.transport);
    assert (wait_for (() => f.held != null));
    f.hold_auth = false;
    var next = new Attempt (f.transport, 77);
    first.expect (Kitsune.ApiError.CANCELLED);
    next.expect ();
    f.held.unpause ();
    f.held = null;
    f.send ("counts", COUNTS);
    assert (wait_for (() => f.received == 1));
    assert (f.channel == "private-release.watching.77" && f.subscriptions == 1);
    f.socket.close (Soup.WebsocketCloseCode.GOING_AWAY, null);
    assert (wait_for (() => f.disconnected == 1));
    var again = new Attempt (f.transport, 77);
    again.expect ();
    assert (f.upgrades == 3 && f.responses == 3 && f.subscriptions == 2);
    f.send ("counts", COUNTS);
    assert (wait_for (() => f.received == 2));
    assert (f.disconnected == 1);
    f.cleanup ();
}

private void test_cancellation () {
    var f = new Fixture ();
    var opening = new Attempt (f.transport);
    f.transport.close ();
    opening.expect (Kitsune.ApiError.CANCELLED);
    var cancel = new Cancellable ();
    cancel.cancel ();
    new Attempt (f.transport, 42, cancel).expect (Kitsune.ApiError.CANCELLED);
    assert (f.upgrades == 0);
    f.hold_hello = true;
    cancel = new Cancellable ();
    var first = new Attempt (f.transport, 42, cancel);
    assert (wait_for (() => f.upgrades == 1));
    cancel.cancel ();
    first.expect (Kitsune.ApiError.CANCELLED);
    assert (wait_for (() => f.closed == 1));
    assert (f.responses == 0 && f.disconnected == 0);
    f.hold_hello = false;
    cancel = new Cancellable ();
    new Attempt (f.transport, 42, cancel).expect ();
    cancel.cancel ();
    assert (wait_for (() => f.closed == 2));
    assert (f.disconnected == 0);
    var reference = WeakRef (cancel);
    cancel = null;
    assert (wait_for (() => reference.get () == null, 250));
    f.cleanup ();
}

private void test_errors () {
    foreach (uint status in new uint[] { 307, 401, 403, 429, 503 }) {
        var f = new Fixture ();
        f.auth_status = status;
        var expected = status == 307 ? Kitsune.ApiError.HTTP_CLIENT :
            status == 503 ? Kitsune.ApiError.HTTP_SERVER :
            status == 429 ? Kitsune.ApiError.RATE_LIMIT : Kitsune.ApiError.AUTHORIZATION;
        new Attempt (f.transport).expect (expected);
        if (status == 429) {
            assert (f.transport.retry_after_seconds () >= 29);
        } else {
            assert (f.transport.retry_after_seconds () == 0);
        }
        assert (f.subscriptions == 0 && f.disconnected == 0 && f.redirects == 0);
        f.cleanup ();
    }
    var redirected = new Fixture ();
    redirected.redirect_socket = true;
    new Attempt (redirected.transport).expect (Kitsune.ApiError.HTTP_CLIENT);
    assert (redirected.redirects == 0 && redirected.responses == 0);
    redirected.cleanup ();
    var malformed = new Fixture ();
    malformed.auth_reply = """{"auth":42}""";
    new Attempt (malformed.transport).expect (Kitsune.ApiError.DECODE);
    malformed.auth_reply = string.nfill (32768, 'x');
    new Attempt (malformed.transport).expect (Kitsune.ApiError.SIZE);
    assert (malformed.disconnected == 0 && malformed.subscriptions == 0);
    malformed.cleanup ();
}

private void test_server_rejection () {
    var f = new Fixture ();
    f.hold_hello = true;
    var request = new Attempt (f.transport);
    assert (wait_for (() => f.upgrades == 1));
    f.send ("pusher:connection_established", """{"socket_id":0}""", "");
    request.expect (Kitsune.ApiError.DECODE);
    request = new Attempt (f.transport);
    assert (wait_for (() => f.upgrades == 2));
    f.send ("pusher:error", """{"code":4001}""", "");
    request.expect (Kitsune.ApiError.AUTHORIZATION);
    request = new Attempt (f.transport);
    assert (wait_for (() => f.upgrades == 3));
    f.send ("pusher:error", """{"code":4100}""", "");
    request.expect (Kitsune.ApiError.TRANSPORT);
    assert (f.responses == 0 && f.disconnected == 0);
    f.hold_hello = false;
    f.hold_ack = true;
    request = new Attempt (f.transport);
    assert (wait_for (() => f.subscriptions == 1));
    f.socket.close (Soup.WebsocketCloseCode.GOING_AWAY, null);
    request.expect (Kitsune.ApiError.TRANSPORT);
    assert (f.disconnected == 0);
    f.cleanup ();
}

private void test_retry_after () {
    foreach (uint status in new uint[] { 429, 503 }) {
        foreach (bool upgrade in new bool[] { false, true }) {
            var f = new Fixture ();
            if (upgrade) {
                f.upgrade_status = status;
            } else {
                f.auth_status = status;
            }
            f.retry_after = status == 429 ? "7200" : "90";
            new Attempt (f.transport).expect (status == 429
                ? Kitsune.ApiError.RATE_LIMIT : Kitsune.ApiError.HTTP_SERVER);
            assert (f.transport.retry_after_seconds () >= (status == 429 ? 7199 : 89));
            f.transport.close ();
            new Attempt (f.transport).expect (Kitsune.ApiError.RATE_LIMIT);
            assert (f.attempts == 1 && f.subscriptions == 0);
            f.cleanup ();
        }
    }
    var large = new Fixture ();
    large.auth_status = 429;
    large.retry_after = "4294967295";
    new Attempt (large.transport).expect (Kitsune.ApiError.RATE_LIMIT);
    assert (large.transport.retry_after_seconds () == uint.MAX / 1000);
    large.cleanup ();
}

private void check_failure (bool after_ack, bool permanent, uint16 close_code,
                            string? event = null, string? data = null) {
    var f = new Fixture ();
    f.hold_ack = !after_ack;
    var request = new Attempt (f.transport);
    if (after_ack) {
        request.expect ();
    } else {
        assert (wait_for (() => f.subscriptions == 1));
    }
    if (event != null) {
        f.send (event, data, event == "pusher:error" || !after_ack ? "" : f.channel);
    } else {
        f.socket.close (close_code, null);
    }
    if (after_ack) {
        assert (wait_for (() => f.rejected + f.disconnected > 0));
        assert (f.rejected == (permanent ? 1 : 0));
        assert (f.disconnected == (permanent ? 0 : 1));
    } else {
        request.expect (permanent ? Kitsune.ApiError.AUTHORIZATION : Kitsune.ApiError.TRANSPORT);
        assert (f.disconnected == 0 && f.rejected == 0);
    }
    assert (wait_for (() => f.closed == 1));
    assert (f.rejected + f.disconnected == (after_ack ? 1 : 0));
    if (!permanent) {
        f.hold_ack = false;
        new Attempt (f.transport).expect ();
        assert (f.subscriptions == 2);
    }
    f.cleanup ();
}

private void test_protocol_events () {
    foreach (bool active in new bool[] { true, false }) {
        check_failure (active, true, 0, "pusher:error", """{"code":4001}""");
        check_failure (active, true, 0, "pusher:subscription_error", """{"status":403}""");
        check_failure (active, false, 0, "pusher:error", """{"code":4100}""");
        check_failure (active, false, 0, "pusher:subscription_error", """{"status":503}""");
    }
}

private void test_close_codes () {
    foreach (bool active in new bool[] { false, true }) {
        foreach (uint16 code in new uint16[] { 4000, 4001, 4099, 4300, 1002, 1003, 1007, 1008, 1009 }) {
            Test.message ("Rejected close code %u after ACK %s", code, active.to_string ());
            check_failure (active, true, code);
        }
        foreach (uint16 code in new uint16[] { 4100, 4200, 1001, 1011 }) {
            check_failure (active, false, code);
        }
    }
}

private void test_thread_context () {
    var context = new MainContext ();
    context.push_thread_default ();
    var f = new Fixture (150, 200);
    f.hold_ack = true;
    new Attempt (f.transport).expect (Kitsune.ApiError.TIMEOUT);
    f.hold_ack = false;
    new Attempt (f.transport).expect ();
    // Soup completes both close handshakes asynchronously on this context.
    assert (wait_for (() => f.disconnected == 1 && f.closed == 2));
    f.cleanup ();
    f = null;
    while (context.iteration (false)) {}
    context.pop_thread_default ();
}

private void test_dispose () {
    var f = new Fixture ();
    var client = new Kitsune.SoupRealtimeTransport.for_server (f.port, 1000, 60000);
    var cancel = new Cancellable ();
    var reference = WeakRef (client);
    var caller = WeakRef (cancel);
    new Attempt (client, 42, cancel).expect ();
    client = null;
    cancel = null;
    assert (wait_for (() => reference.get () == null && caller.get () == null && f.closed == 1));
    f.cleanup ();
}

private void test_deadlines () {
    var f = new Fixture (150, 200);
    f.hold_ack = true;
    new Attempt (f.transport).expect (Kitsune.ApiError.TIMEOUT);
    assert (f.disconnected == 0);
    f.hold_ack = false;
    new Attempt (f.transport).expect ();
    // A repeated zero snapshot is real activity. Neither a ping nor bad
    // data may keep an outdated count alive.
    for (int i = 1; i <= 3; i++) {
        f.send ("counts", """{"page":1,"watching":0,"episodes":{}}""");
        assert (wait_for (() => f.received == i));
        assert (!wait_for (() => f.disconnected > 0, 80));
    }
    uint invalid = Timeout.add (30, () => {
        if (f.socket.state == Soup.WebsocketState.OPEN) {
            f.send ("pusher:ping", "{}", "");
            f.send ("counts", """{"page":0,"watching":0,"episodes":[1]}""");
        }
        return Source.CONTINUE;
    });
    assert (wait_for (() => f.disconnected == 1));
    Source.remove (invalid);
    assert (f.pongs > 0 && f.received == 3);
    f.cleanup ();
}

private void test_message_limit () {
    var f = new Fixture ();
    new Attempt (f.transport).expect ();
    f.socket.send_text (string.nfill (300 * 1024, 'x'));
    assert (wait_for (() => f.disconnected == 1, 2000));
    assert (f.received == 0);
    f.cleanup ();
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/realtime/origin", test_origin);
    Test.add_func ("/realtime/handshake", test_handshake);
    Test.add_func ("/realtime/replacement", test_replacement);
    Test.add_func ("/realtime/cancellation", test_cancellation);
    Test.add_func ("/realtime/errors", test_errors);
    Test.add_func ("/realtime/deadlines", test_deadlines);
    Test.add_func ("/realtime/server-rejection", test_server_rejection);
    Test.add_func ("/realtime/dispose", test_dispose);
    Test.add_func ("/realtime/message-limit", test_message_limit);
    Test.add_func ("/realtime/retry-after", test_retry_after);
    Test.add_func ("/realtime/protocol-events", test_protocol_events);
    Test.add_func ("/realtime/close-codes", test_close_codes);
    Test.add_func ("/realtime/thread-context", test_thread_context);
    return Test.run ();
}
