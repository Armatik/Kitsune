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

private void test_reject_concatenated_documents () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        foreach (var invalid in new string[] {"[] []", "{}{}", "[1][2]", "[] , []"}) {
            fixture.timecodes_response = invalid;
            var outcome = run_request (transport, "GET", "/accounts/users/me/views/timecodes");
            assert_error (outcome, new Kitsune.ApiError.DECODE ("expected"));
            assert (!transport.offline);
        }
        fixture.timecodes_response = "[[],{}]";
        var valid = run_request (transport, "GET", "/accounts/users/me/views/timecodes");
        assert (valid.error == null && valid.response.body.get_array ().get_length () == 2);
        transport.close ();
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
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

private void wait_outcome (RequestOutcome outcome) {
    while (outcome.completions == 0) {
        MainContext.default ().iteration (true);
    }
    assert (outcome.completions == 1);
}

private void test_shared_cancel_and_session () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var cancel = new Cancellable ();
        var first = start_request (transport, "GET", "/accounts/slow/200", null, cancel);
        var second = start_request (transport, "GET", "/accounts/slow/200");
        wait_for_delayed_request (fixture);
        assert (transport.scheduler.shared == 1 && fixture.requests.length == 1);
        cancel.cancel ();
        wait_outcome (first);
        assert_error (first, new Kitsune.ApiError.CANCELLED ("expected"));
        assert (second.completions == 0);
        fixture.release_delayed ();
        wait_outcome (second);
        assert (second.error == null && !transport.offline);

        fixture.delayed_request_arrived = false;
        transport.token = "one";
        var stale = start_request (transport, "GET", "/accounts/slow/200");
        wait_for_delayed_request (fixture);
        transport.token = "two";
        fixture.release_delayed ();
        wait_outcome (stale);
        assert_error (stale, new Kitsune.ApiError.CANCELLED ("expected"));
        assert (!transport.offline);
        assert_error (run_request (transport, "GET", "/echo", null, cancel),
            new Kitsune.ApiError.CANCELLED ("expected"));
        assert (fixture.requests.length == 2);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
}

private void test_priority_and_close () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var held = new GenericArray<Soup.ServerMessage> ();
        fixture.server.add_handler ("/pool", (server, message, path, query) => {
            message.pause ();
            held.add (message);
        });
        int cancelled = 0;
        for (int i = 0; i < 10; i++) {
            transport.request_background.begin ("/pool/%d".printf (i), null, (obj, res) => {
                try {
                    transport.request_background.end (res);
                    assert_not_reached ();
                } catch (Kitsune.ApiError error) {
                    assert (error is Kitsune.ApiError.CANCELLED);
                    cancelled++;
                }
            });
        }
        while (held.length < Kitsune.RequestScheduler.BACKGROUND_LIMIT) {
            MainContext.default ().iteration (true);
        }
        assert (run_request (transport, "GET", "/echo").response.status == 200);
        assert (held.length == 4 && transport.scheduler.queued == 6);
        transport.close ();
        while (cancelled < 10) {
            MainContext.default ().iteration (true);
        }
        assert (!transport.offline && transport.scheduler.active == 0 && transport.scheduler.queued == 0);
        for (uint i = 0; i < held.length; i++) {
            held.get (i).set_status (204, null);
            held.get (i).unpause ();
        }
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
}

private void test_background_pacing () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        // No mandatory cooldown: only the scheduler's response to the
        // observed 429 should space out the next two background reads.
        install_limit (fixture, "0");
        assert_error (run_request (transport, "GET", "/limited"), new Kitsune.ApiError.RATE_LIMIT ("expected"));
        var start = get_monotonic_time ();
        int done = 0;
        for (int i = 0; i < 2; i++) {
            transport.request_background.begin ("/echo?item=%d".printf (i), null, (obj, res) => {
                try {
                    assert (transport.request_background.end (res).status == 200);
                } catch (Kitsune.ApiError error) {
                    assert_not_reached ();
                }
                done++;
            });
        }
        while (done == 0) {
            MainContext.default ().iteration (true);
        }
        assert (transport.scheduler.active == 0 && transport.scheduler.queued == 1);
        assert (run_request (transport, "GET", "/echo").response.status == 200);
        assert (done == 1);
        while (done < 2) {
            MainContext.default ().iteration (true);
        }
        assert (get_monotonic_time () - start >= 450000);
        assert (transport.scheduler.dispatched == 4);
        transport.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_rate_limit () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        install_limit (fixture, "90");
        assert_error (run_request (transport, "GET", "/limited"), new Kitsune.ApiError.RATE_LIMIT ("expected"));
        assert (transport.retry_after_seconds > 85 && transport.retry_after_seconds <= 90);
        assert (transport.availability == Kitsune.ApiAvailability.RATE_LIMITED);
        assert (!transport.offline);
        assert_error (run_request (transport, "POST", "/echo"), new Kitsune.ApiError.RATE_LIMIT ("expected"));
        assert (transport.scheduler.dispatched == 1);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
}

private void test_observation_order (bool late_server_error) {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var first = start_request (transport, "GET", late_server_error ? "/accounts/slow/503" : "/accounts/slow/200");
        wait_for_delayed_request (fixture);
        var second = run_request (transport, "GET", late_server_error ? "/echo" : "/status/503");
        assert ((second.error == null) == late_server_error);
        var expected = late_server_error ? Kitsune.ApiAvailability.AVAILABLE : Kitsune.ApiAvailability.UNAVAILABLE;
        assert (transport.availability == expected);
        fixture.release_delayed ();
        wait_outcome (first);
        assert ((first.error != null) == late_server_error);
        assert (!transport.offline && transport.availability == expected);
        assert (transport.last_http_status == (late_server_error ? 200 : 503));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_cancel_entire_shared_get_then_retry () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var a = new Cancellable ();
        var b = new Cancellable ();
        var first = start_request (transport, "GET", "/echo", null, a);
        var second = start_request (transport, "GET", "/echo", null, b);
        a.cancel ();
        b.cancel ();
        // Retry before either cancellation source runs on the main loop.
        var retry = start_request (transport, "GET", "/echo");
        wait_outcome (retry);
        wait_outcome (first);
        wait_outcome (second);
        assert_error (first, new Kitsune.ApiError.CANCELLED ("expected"));
        assert_error (second, new Kitsune.ApiError.CANCELLED ("expected"));
        assert (retry.error == null && retry.response.status == 200);
        assert (transport.scheduler.shared == 1 && fixture.requests.length == 1);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_cancel_during_subscription () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var cancel = new Cancellable ();
        ulong handler = transport.scheduler.notify["shared"].connect (cancel.cancel);
        var first = start_request (transport, "GET", "/echo", null, cancel);
        var second = start_request (transport, "GET", "/echo");
        wait_outcome (first);
        wait_outcome (second);
        transport.scheduler.disconnect (handler);
        assert_error (first, new Kitsune.ApiError.CANCELLED ("expected"));
        assert (second.error == null && second.response.status == 200);
        assert (fixture.requests.length == 1);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_close_during_subscription () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        ulong handler = transport.scheduler.notify["shared"].connect (transport.close);
        var first = start_request (transport, "GET", "/echo");
        var second = start_request (transport, "GET", "/echo");
        int64 until = get_monotonic_time () + 500 * TimeSpan.MILLISECOND;
        while ((first.completions == 0 || second.completions == 0) && get_monotonic_time () < until) {
            MainContext.default ().iteration (false);
            Thread.usleep (1000);
        }
        transport.scheduler.disconnect (handler);
        assert_error (first, new Kitsune.ApiError.CANCELLED ("expected"));
        assert_error (second, new Kitsune.ApiError.CANCELLED ("expected"));
        assert (transport.scheduler.active == 0 && transport.scheduler.queued == 0);
        assert (fixture.requests.length == 0);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_late_status_after_session_change () {
    try {
        foreach (var status in new int[] { 200, 429, 503 }) {
            var fixture = new ApiTestServer ();
            var transport = new Kitsune.ApiTransport (fixture.base_url) { token = "first" };
            var stale = start_request (transport, "GET", "/accounts/slow/%d".printf (status));
            wait_for_delayed_request (fixture);
            transport.token = "second";
            assert (run_request (transport, "GET", "/echo").response.status == 200);
            fixture.release_delayed ();
            wait_outcome (stale);
            assert_error (stale, new Kitsune.ApiError.CANCELLED ("expected"));
            assert (transport.availability == Kitsune.ApiAvailability.AVAILABLE);
            assert (transport.last_http_status == 200 && transport.retry_after_seconds == 0);
        }
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void install_limit (ApiTestServer fixture, string value) {
    fixture.server.add_handler ("/limited", (server, message, path, query) => {
        message.get_response_headers ().append ("Retry-After", value);
        message.set_status (429, null);
    });
}

private void test_retry_after (bool date) {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        install_limit (fixture, date ? Soup.date_time_to_string (new DateTime.now_utc ().add_seconds (10),
                                                                Soup.DateFormat.HTTP) : "010");
        assert_error (run_request (transport, "GET", "/limited"), new Kitsune.ApiError.RATE_LIMIT ("expected"));
        assert (transport.retry_after_seconds >= 9 && transport.retry_after_seconds <= 10);
        transport.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_late_error_during_rate_limit (uint status) {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        install_limit (fixture, "90");
        var first = start_request (transport, "GET", "/accounts/slow/%u".printf (status));
        wait_for_delayed_request (fixture);
        assert_error (run_request (transport, "GET", "/limited"), new Kitsune.ApiError.RATE_LIMIT ("expected"));
        fixture.release_delayed ();
        wait_outcome (first);
        if (status == 429) {
            // The older response has no Retry-After (30-second fallback).
            assert_error (first, new Kitsune.ApiError.RATE_LIMIT ("expected"));
        } else {
            assert_error (first, new Kitsune.ApiError.HTTP_SERVER ("expected"));
        }
        assert (transport.availability == Kitsune.ApiAvailability.RATE_LIMITED);
        assert (transport.last_http_status == 429 && transport.retry_after_seconds > 85);
        transport.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_timer_releases_transport () {
    try {
        var fixture = new ApiTestServer ();
        Kitsune.ApiTransport? transport = new Kitsune.ApiTransport (fixture.base_url);
        var weak_transport = WeakRef (transport);
        install_limit (fixture, "90");
        assert_error (run_request (transport, "GET", "/limited"), new Kitsune.ApiError.RATE_LIMIT ("expected"));
        transport = null;
        while (MainContext.default ().iteration (false)) {}
        assert (weak_transport.get () == null);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_valid_json_in_incomplete_response () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url);
        var outcome = run_request (transport, "GET", "/truncated");
        assert_error (outcome, new Kitsune.ApiError.DECODE ("expected"));
        assert (!transport.offline);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_session_changed_at_dispatch () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url) { token = "first" };
        var client = new Kitsune.ApiClient (transport);
        ulong handler = transport.scheduler.notify["dispatched"].connect (() => {
            transport.token = "next";
        });
        var outcome = new RequestOutcome ();
        client.add_favorites.begin ({42}, null, (source, result) => {
            try {
                client.add_favorites.end (result);
            } catch (Kitsune.ApiError error) {
                outcome.error = error;
            }
            outcome.completions++;
        });
        wait_outcome (outcome);
        transport.scheduler.disconnect (handler);
        assert_error (outcome, new Kitsune.ApiError.CANCELLED ("expected"));
        assert (fixture.authorization != "Bearer next");
        assert (fixture.requests.length == 0);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_session_changed_before_finish () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url) { token = "first" };
        ulong handler = transport.scheduler.notify["active"].connect (() => {
            if (transport.scheduler.active == 0) {
                transport.token = "next";
            }
        });
        var result = run_request (transport, "GET", "/status/503");
        transport.scheduler.disconnect (handler);
        assert_error (result, new Kitsune.ApiError.CANCELLED ("expected"));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_pending_probe_releases_transport () {
    try {
        var fixture = new ApiTestServer ();
        Kitsune.ApiTransport? transport = new Kitsune.ApiTransport (fixture.base_url, "test", 150);
        var weak_transport = WeakRef (transport);
        transport.start_monitoring ();
        assert_error (run_request (transport, "GET", "/slow"), new Kitsune.ApiError.TIMEOUT ("expected"));
        fixture.release_delayed ();
        transport = null;
        while (MainContext.default ().iteration (false)) {}
        assert (weak_transport.get () == null);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_older_timeout_after_http_response () {
    try {
        foreach (var status in new int[] {401, 404, 429}) {
            var fixture = new ApiTestServer ();
            var transport = new Kitsune.ApiTransport (fixture.base_url, "test", 150);
            var first = start_request (transport, "GET", "/slow");
            wait_for_delayed_request (fixture);
            var recent = run_request (transport, "GET", "/status/%d".printf (status));
            assert (recent.error != null && transport.last_http_status == status);
            wait_outcome (first);
            assert_error (first, new Kitsune.ApiError.TIMEOUT ("expected"));
            fixture.release_delayed ();
            assert (!transport.offline);
            transport.close ();
        }
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_incomplete_read_does_not_resume_writes () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url, "test", 150, 1000);
        int recovered = 0;
        transport.network_ok.connect (() => recovered++);
        assert_error (run_request (transport, "GET", "/slow"), new Kitsune.ApiError.TIMEOUT ("expected"));
        fixture.release_delayed ();
        foreach (var code in new uint[] {202, 206, 204, 200}) {
            // The raw response is still visible to a low-level caller.
            var result = run_request (transport, "GET", "/status/%u".printf (code));
            assert (result.error == null && result.response.status == code);
            assert (transport.offline && recovered == 0);
            assert (transport.availability != Kitsune.ApiAvailability.AVAILABLE);
        }
        assert (run_request (transport, "GET", "/echo").error == null);
        assert (!transport.offline && recovered == 1);
        transport.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_anonymous_recovery_probe () {
    try {
        var fixture = new ApiTestServer ();
        var transport = new Kitsune.ApiTransport (fixture.base_url, "test", 150, 1000) { token = "session" };
        string? auth = null;
        uint status = 200;
        fixture.server.add_handler ("/anime/catalog/references/sorting", (server, message, path, query) => {
            auth = message.get_request_headers ().get_one ("Authorization");
            message.set_status (status, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, "[]".data);
        });
        assert_error (run_request (transport, "GET", "/slow"), new Kitsune.ApiError.TIMEOUT ("expected"));
        fixture.release_delayed ();
        foreach (var code in new uint[] {202, 206, 200}) {
            status = code;
            transport.probe.begin ();
            while (transport.probing) {
                MainContext.default ().iteration (true);
            }
            assert (transport.offline == (code != 200));
            assert (auth == null);
        }
        assert (!transport.offline && transport.availability == Kitsune.ApiAvailability.AVAILABLE);
        transport.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/api/older-timeout-after-http", test_older_timeout_after_http_response);
    Test.add_func ("/api/incomplete-read-offline", test_incomplete_read_does_not_resume_writes);
    Test.add_func ("/api/probe-anonymous", test_anonymous_recovery_probe);
    Test.add_func ("/api/truncated", test_valid_json_in_incomplete_response);
    Test.add_func ("/api/single-document", test_reject_concatenated_documents);
    Test.add_func ("/api/overlapping-limits", () => { test_late_error_during_rate_limit (429); });
    Test.add_func ("/api/late-error-session", test_session_changed_before_finish);
    Test.add_func ("/api/probe-release", test_pending_probe_releases_transport);
    Test.add_func ("/api/late-server-error", () => { test_observation_order (true); });
    Test.add_func ("/api/late-success", () => { test_observation_order (false); });
    Test.add_func ("/api/session-changed-at-dispatch", test_session_changed_at_dispatch);
    Test.add_func ("/api/abandon-shared-retry", test_cancel_entire_shared_get_then_retry);
    Test.add_func ("/api/close-during-subscription", test_close_during_subscription);
    Test.add_func ("/api/cancel-during-subscription", test_cancel_during_subscription);
    Test.add_func ("/api/stale-session-status", test_late_status_after_session_change);
    Test.add_func ("/api/retry-after-date", () => { test_retry_after (true); });
    Test.add_func ("/api/retry-after-decimal", () => { test_retry_after (false); });
    Test.add_func ("/api/late-error-during-rate-limit", () => { test_late_error_during_rate_limit (503); });
    Test.add_func ("/api/limit-releases-transport", test_timer_releases_transport);
    Test.add_func ("/api/shared-cancel-session", test_shared_cancel_and_session);
    Test.add_func ("/api/priority-close", test_priority_and_close);
    Test.add_func ("/api/background-pacing", test_background_pacing);
    Test.add_func ("/api/rate-limit", test_rate_limit);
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
