// SPDX-License-Identifier: GPL-3.0-or-later

private const size_t RESPONSE_LIMIT = 10 * 1024 * 1024;

private class RequestOutcome : Object {
    internal Kitsune.ApiResponse? response;
    internal Kitsune.ApiError? error;
    internal int completions = 0;
}

private RequestOutcome start_request (Kitsune.ApiTransport transport, string method, string path,
                                      Json.Node? body = null, GLib.Cancellable? cancellable = null) {
    var outcome = new RequestOutcome ();
    transport.request_json.begin (method, path, body, cancellable, (source, result) => {
        try {
            outcome.response = transport.request_json.end (result);
        } catch (Kitsune.ApiError error) {
            outcome.error = error;
        }
        outcome.completions++;
    });
    return outcome;
}

private RequestOutcome run_request (Kitsune.ApiTransport transport, string method, string path,
                                    Json.Node? body = null, GLib.Cancellable? cancellable = null) {
    var outcome = start_request (transport, method, path, body, cancellable);
    var context = GLib.MainContext.default ();
    while (outcome.completions == 0) {
        context.iteration (true);
    }
    return outcome;
}

private void wait_for_delayed_request (ApiTestServer fixture) {
    var context = GLib.MainContext.default ();
    while (!fixture.delayed_request_arrived) {
        context.iteration (true);
    }
}

private void finish_late_io (ApiTestServer fixture, bool abort = false) {
    fixture.release_delayed (abort);
    var context = GLib.MainContext.default ();
    while (!fixture.late_io_finished) {
        context.iteration (true);
    }
    var drained = false;
    GLib.Timeout.add (20, () => {
        drained = true;
        return GLib.Source.REMOVE;
    });
    while (!drained) {
        context.iteration (true);
    }
}

private void assert_error (RequestOutcome outcome, Kitsune.ApiError expected) {
    assert (outcome.error != null);
    assert (outcome.error.code == expected.code);
    assert (outcome.response == null);
    assert (outcome.completions == 1);
}

private Json.Node request_body () throws GLib.Error {
    return Json.from_string ("{\"name\":\"Kitsune\"}");
}

private void test_methods_headers_and_body () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url, "1.2.3") {
            token = "secret-token"
        };

        var get = run_request (transport, "GET", "/echo");
        assert (get.error == null);
        assert (get.response.status == 200);
        assert (get.response.body.get_object ().get_boolean_member ("ok"));
        assert (fixture.method == "GET");
        assert (fixture.path == "/echo");
        assert (fixture.authorization == "Bearer secret-token");
        assert (fixture.user_agent == "Kitsune/1.2.3");

        var post = run_request (transport, "POST", "/echo", request_body ());
        assert (post.error == null);
        assert (fixture.method == "POST");
        assert (fixture.request_body == "{\"name\":\"Kitsune\"}");

        var delete = run_request (transport, "DELETE", "/echo");
        assert (delete.error == null);
        assert (fixture.method == "DELETE");
        assert (fixture.request_body == "");
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_all_success_statuses () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        uint[] statuses = { 200, 201, 202, 203, 204, 205, 206 };
        foreach (var status in statuses) {
            var outcome = run_request (transport, "GET", "/status/%u".printf (status));
            assert (outcome.error == null);
            assert (outcome.response.status == status);
            assert (outcome.response.body == null);
        }
        var empty = run_request (transport, "GET", "/empty");
        assert (empty.error == null);
        assert (empty.response.body == null);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_decode_and_exact_size_limit () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        assert_error (run_request (transport, "GET", "/malformed"), new Kitsune.ApiError.DECODE ("expected"));
        assert_error (run_request (transport, "GET", "/length/%zu".printf (RESPONSE_LIMIT + 1)),
                      new Kitsune.ApiError.SIZE ("expected"));
        var exact = run_request (transport, "GET", "/length/%zu".printf (RESPONSE_LIMIT));
        assert_error (exact, new Kitsune.ApiError.DECODE ("expected"));
        var chunked = run_request (transport, "GET", "/chunked");
        assert (chunked.error == null);
        assert (chunked.response.body.get_object ().get_boolean_member ("chunks"));
        assert_error (run_request (transport, "GET", "/chunked-oversize"), new Kitsune.ApiError.SIZE ("expected"));
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_http_error_types_do_not_mark_offline () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var network_errors = 0;
        transport.network_error.connect (() => network_errors++);

        assert_error (run_request (transport, "GET", "/status/400"), new Kitsune.ApiError.HTTP_CLIENT ("expected"));
        assert_error (run_request (transport, "GET", "/status/404"), new Kitsune.ApiError.HTTP_CLIENT ("expected"));
        assert_error (run_request (transport, "GET", "/status/500"), new Kitsune.ApiError.HTTP_SERVER ("expected"));
        assert_error (run_request (transport, "GET", "/status/503"), new Kitsune.ApiError.HTTP_SERVER ("expected"));
        assert_error (run_request (transport, "GET", "/status/401"), new Kitsune.ApiError.AUTHORIZATION ("expected"));
        assert_error (run_request (transport, "GET", "/status/403"), new Kitsune.ApiError.AUTHORIZATION ("expected"));
        assert (!transport.offline);
        assert (network_errors == 0);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_token_rejected_scope () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var rejected = 0;
        transport.token_rejected.connect ((rejected_token, rejected_generation) => rejected++);

        run_request (transport, "GET", "/status/401");
        assert (rejected == 0);

        transport.token = "secret-token";
        run_request (transport, "GET", "/status/403");
        assert (rejected == 0);

        run_request (transport, "GET", "/accounts/status/401");
        assert (rejected == 1);
        run_request (transport, "GET", "/accounts/status/403");
        assert (rejected == 2);

        transport.token = null;
        run_request (transport, "GET", "/accounts/status/401");
        assert (rejected == 2);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_token_cleared_after_send_keeps_rejection () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url) {
            token = "secret-token"
        };
        var rejected = 0;
        string rejected_token = "";
        uint64 rejected_generation = 0;
        transport.token_rejected.connect ((token, generation) => {
            rejected++;
            rejected_token = token;
            rejected_generation = generation;
        });

        var outcome = start_request (transport, "GET", "/accounts/slow/401");
        wait_for_delayed_request (fixture);
        assert (fixture.authorization == "Bearer secret-token");
        transport.token = "replacement-token";
        transport.token = null;
        assert (transport.token_generation == 3);
        finish_late_io (fixture);
        while (outcome.completions == 0) {
            GLib.MainContext.default ().iteration (true);
        }
        assert_error (outcome, new Kitsune.ApiError.AUTHORIZATION ("expected"));
        assert (rejected == 1);
        assert (rejected_token == "secret-token");
        assert (rejected_generation == 1);
        assert (transport.token_generation == 3);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_token_set_after_send_does_not_reject () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var rejected = 0;
        transport.token_rejected.connect ((rejected_token, rejected_generation) => rejected++);

        var outcome = start_request (transport, "GET", "/accounts/slow/401");
        wait_for_delayed_request (fixture);
        assert (fixture.authorization == "");
        transport.token = "secret-token";
        finish_late_io (fixture);
        while (outcome.completions == 0) {
            GLib.MainContext.default ().iteration (true);
        }
        assert_error (outcome, new Kitsune.ApiError.AUTHORIZATION ("expected"));
        assert (rejected == 0);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_late_rejection_after_timeout_does_not_emit () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url, "test", 30, 20) {
            token = "secret-token"
        };
        var rejected = 0;
        transport.token_rejected.connect ((rejected_token, rejected_generation) => rejected++);

        var outcome = start_request (transport, "GET", "/accounts/slow/401");
        wait_for_delayed_request (fixture);
        while (outcome.completions == 0) {
            GLib.MainContext.default ().iteration (true);
        }
        assert_error (outcome, new Kitsune.ApiError.TIMEOUT ("expected"));
        finish_late_io (fixture);
        assert (outcome.completions == 1);
        assert (rejected == 0);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_late_rejection_after_caller_cancellation_does_not_emit () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url, "test", 500, 30) {
            token = "secret-token"
        };
        var rejected = 0;
        transport.token_rejected.connect ((rejected_token, rejected_generation) => rejected++);
        var cancellable = new GLib.Cancellable ();

        var outcome = start_request (transport, "GET", "/accounts/slow/403", null, cancellable);
        wait_for_delayed_request (fixture);
        fixture.release_delayed ();
        cancellable.cancel ();
        while (outcome.completions == 0) {
            GLib.MainContext.default ().iteration (true);
        }
        assert_error (outcome, new Kitsune.ApiError.CANCELLED ("expected"));
        finish_late_io (fixture);
        assert (outcome.completions == 1);
        assert (rejected == 0);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_timeout_offline_and_recovery () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url, "test", 500, 30);
        var network_errors = 0;
        var network_ok = 0;
        transport.network_error.connect (() => network_errors++);
        transport.network_ok.connect (() => network_ok++);

        assert_error (run_request (transport, "GET", "/slow"), new Kitsune.ApiError.TIMEOUT ("expected"));
        assert (transport.offline);
        assert (network_errors == 1);
        fixture.release_delayed ();

        var success = run_request (transport, "GET", "/echo");
        assert (success.error == null);
        assert (!transport.offline);
        assert (network_ok == 1);

        assert_error (run_request (transport, "GET", "/slow"), new Kitsune.ApiError.TIMEOUT ("expected"));
        assert (transport.offline);
        assert (network_errors == 2);
        fixture.release_delayed ();

        var started = GLib.get_monotonic_time ();
        assert_error (run_request (transport, "GET", "/slow"), new Kitsune.ApiError.TIMEOUT ("expected"));
        var elapsed_ms = (GLib.get_monotonic_time () - started) / 1000;
        assert (elapsed_ms < 400);
        assert (transport.offline);
        assert (network_errors == 2);
        fixture.release_delayed ();

        var unreachable = new Kitsune.ApiTransport ("http://127.0.0.1:1", "test", 500, 30);
        assert_error (run_request (unreachable, "GET", "/echo"), new Kitsune.ApiError.TRANSPORT ("expected"));
        assert (unreachable.offline);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_late_error_does_not_mark_offline () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url, "test", 40, 20);
        var timed_out = run_request (transport, "GET", "/slow");
        assert_error (timed_out, new Kitsune.ApiError.TIMEOUT ("expected"));
        assert (transport.offline);

        var recovered = run_request (transport, "GET", "/echo");
        assert (recovered.error == null);
        assert (!transport.offline);

        finish_late_io (fixture, true);
        assert (timed_out.completions == 1);
        assert (!transport.offline);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_cancellation_and_late_completion () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url, "test", 500, 30);
        var cancellable = new GLib.Cancellable ();
        var outcome = start_request (transport, "GET", "/slow", null, cancellable);
        var released = false;
        GLib.Timeout.add (20, () => {
            cancellable.cancel ();
            return GLib.Source.REMOVE;
        });
        GLib.Timeout.add (60, () => {
            finish_late_io (fixture);
            released = true;
            return GLib.Source.REMOVE;
        });
        var context = GLib.MainContext.default ();
        while (!released) {
            context.iteration (true);
        }
        assert_error (outcome, new Kitsune.ApiError.CANCELLED ("expected"));
        assert (!transport.offline);
        for (var index = 0; index < 10; index++) {
            context.iteration (false);
        }
        assert (outcome.completions == 1);

        var timed_out = run_request (transport, "GET", "/slow");
        assert_error (timed_out, new Kitsune.ApiError.TIMEOUT ("expected"));
        finish_late_io (fixture);
        assert (timed_out.completions == 1);
        assert (transport.offline);
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_token_generation_increments_on_every_assignment () {
    var transport = new Kitsune.ApiTransport ("http://127.0.0.1:1");
    assert (transport.token_generation == 0);
    transport.token = null;
    assert (transport.token_generation == 1);
    transport.token = null;
    assert (transport.token_generation == 2);
    transport.token = "same";
    transport.token = "same";
    assert (transport.token_generation == 4);
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/api/token-generation", test_token_generation_increments_on_every_assignment);
    Test.add_func ("/api/methods-headers-body", test_methods_headers_and_body);
    Test.add_func ("/api/all-success-statuses", test_all_success_statuses);
    Test.add_func ("/api/decode-and-size-limit", test_decode_and_exact_size_limit);
    Test.add_func ("/api/http-errors-offline", test_http_error_types_do_not_mark_offline);
    Test.add_func ("/api/token-rejected-scope", test_token_rejected_scope);
    Test.add_func ("/api/token-cleared-after-send", test_token_cleared_after_send_keeps_rejection);
    Test.add_func ("/api/token-set-after-send", test_token_set_after_send_does_not_reject);
    Test.add_func ("/api/token-rejected-after-timeout", test_late_rejection_after_timeout_does_not_emit);
    Test.add_func ("/api/token-rejected-after-cancellation", test_late_rejection_after_caller_cancellation_does_not_emit);
    Test.add_func ("/api/timeout-offline-recovery", test_timeout_offline_and_recovery);
    Test.add_func ("/api/late-error-offline", test_late_error_does_not_mark_offline);
    Test.add_func ("/api/cancellation-late-completion", test_cancellation_and_late_completion);
    return Test.run ();
}
