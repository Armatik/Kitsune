// SPDX-License-Identifier: GPL-3.0-or-later

private class FakeRealtimeTransport : Object, Kitsune.RealtimeTransport {
    internal int subscribe_calls = 0;
    internal int close_calls = 0;
    internal int[] release_ids = {};
    internal GLib.Error? subscribe_failure = null;
    internal bool hold_subscribe = false;
    internal Kitsune.WatchingCounts? counts_before_completion = null;
    internal bool disconnect_before_completion = false;
    internal bool subscribe_cancelled = false;
    private CompleteSubscribe? pending_completion = null;
    private delegate void CompleteSubscribe ();

    public async void subscribe_release (int release_id,
        GLib.Object? cancellable = null) throws GLib.Error {
        subscribe_calls++;
        release_ids += release_id;
        var subscription_cancellable = cancellable as GLib.Cancellable;
        if (subscription_cancellable != null) {
            subscription_cancellable.cancelled.connect (() => {
                subscribe_cancelled = true;
            });
        }
        if (subscribe_failure != null) {
            throw subscribe_failure;
        }
        if (counts_before_completion != null) {
            counts_received (counts_before_completion);
        }
        if (disconnect_before_completion) {
            disconnected ();
        }
        if (hold_subscribe) {
            pending_completion = () => {
                subscribe_release.callback ();
            };
            yield;
        }
    }

    internal void complete_subscribe () {
        if (pending_completion != null) {
            pending_completion ();
            pending_completion = null;
        }
    }

    public void close () {
        close_calls++;
    }

    internal void emit_counts (Kitsune.WatchingCounts counts) {
        counts_received (counts);
    }

    internal void emit_disconnected () {
        disconnected ();
    }
}

private class TestWatchingIndicator : Kitsune.WatchingIndicator {
    internal uint[] delays = {};
    internal bool hold_delays = false;
    private ResumeDelay? pending_resume = null;
    private delegate void ResumeDelay ();

    internal TestWatchingIndicator (Kitsune.RealtimeTransport transport) {
        Object (transport: transport, visible: false);
    }

    protected override async void wait_for_reconnect (uint seconds,
        GLib.Cancellable cancellable) {
        delays += seconds;
        if (hold_delays) {
            pending_resume = () => {
                wait_for_reconnect.callback ();
            };
            yield;
        }
    }

    internal void resume_delay () {
        if (pending_resume != null) {
            pending_resume ();
            pending_resume = null;
        }
    }

    internal void emit_counts_for_generation (uint source_generation,
        Kitsune.WatchingCounts counts) {
        accept_counts (source_generation, counts);
    }

    internal uint current_generation () {
        return generation;
    }
}

private Kitsune.WatchingCounts make_watching_counts (int page, int watching,
    int episode_count = 0) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data ("""{
            "page": %d,
            "watching": %d,
            "episodes": {"7c9e2e84-74e4-4c50-b77c-eb1d50f63195": %d}
        }""".printf (page, watching, episode_count), -1);
        return new Kitsune.WatchingCounts.from_json (parser.get_root ());
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void start_watching (Kitsune.WatchingIndicator indicator, int release_id) {
    indicator.watch_release.begin (release_id, null, (source, result) => {
        try {
            indicator.watch_release.end (result);
        } catch (GLib.Error error) {
            assert_not_reached ();
        }
    });
    drain_main_context ();
}

private void drain_main_context () {
    while (GLib.MainContext.default ().iteration (false)) {
    }
}

private void test_indicator_subscribes_once_and_stays_hidden () {
    var transport = new FakeRealtimeTransport ();
    var base_indicator = new Kitsune.WatchingIndicator (transport);
    assert (!base_indicator.visible);
    var indicator = new TestWatchingIndicator (transport);
    start_watching (indicator, 42);
    start_watching (indicator, 42);
    drain_main_context ();
    assert (transport.subscribe_calls == 1);
    assert (transport.release_ids.length == 1);
    assert (transport.release_ids[0] == 42);
    assert (!indicator.visible);

    transport.emit_counts (make_watching_counts (2, 7, 3));
    assert (indicator.counts != null);
    assert (indicator.counts.page == 2);
    assert (indicator.counts.watching == 7);
    assert (indicator.counts.episodes["7c9e2e84-74e4-4c50-b77c-eb1d50f63195"] == 3);
    assert (!indicator.visible);
    indicator.close ();
}

private void test_indicator_ignores_stale_release_counts () {
    var transport = new FakeRealtimeTransport ();
    var indicator = new TestWatchingIndicator (transport);
    start_watching (indicator, 42);
    uint stale_generation = indicator.current_generation ();
    transport.emit_counts (make_watching_counts (1, 4));
    start_watching (indicator, 43);
    transport.emit_counts (make_watching_counts (2, 9));
    assert (indicator.counts != null);
    indicator.emit_counts_for_generation (stale_generation, make_watching_counts (8, 99));
    assert (indicator.counts.page == 2);
    assert (indicator.counts.watching == 9);
    assert (transport.subscribe_calls == 2);
    assert (transport.release_ids[1] == 43);
    indicator.close ();
}

private void test_indicator_reconnects_with_capped_backoff_and_resyncs () {
    var transport = new FakeRealtimeTransport ();
    var indicator = new TestWatchingIndicator (transport);
    start_watching (indicator, 42);
    uint[] expected = {1, 2, 4, 8, 16, 30, 30};
    foreach (var delay in expected) {
        transport.emit_disconnected ();
        drain_main_context ();
    }
    assert (indicator.delays.length == expected.length);
    for (int index = 0; index < expected.length; index++) {
        assert (indicator.delays[index] == expected[index]);
    }
    assert (transport.subscribe_calls == 8);
    transport.emit_counts (make_watching_counts (3, 12, 5));
    assert (indicator.counts.page == 3);
    assert (indicator.counts.watching == 12);
    assert (indicator.counts.episodes["7c9e2e84-74e4-4c50-b77c-eb1d50f63195"] == 5);
    transport.emit_disconnected ();
    assert (indicator.delays[indicator.delays.length - 1] == 1);
    indicator.close ();
}

private void test_indicator_accepts_counts_during_subscription_handshake () {
    var transport = new FakeRealtimeTransport ();
    transport.hold_subscribe = true;
    transport.counts_before_completion = make_watching_counts (4, 11, 6);
    var indicator = new TestWatchingIndicator (transport);
    start_watching (indicator, 42);
    assert (transport.subscribe_calls == 1);
    assert (indicator.counts != null);
    assert (indicator.counts.page == 4);
    assert (indicator.counts.watching == 11);
    transport.complete_subscribe ();
    drain_main_context ();
    transport.emit_counts (make_watching_counts (5, 12));
    assert (indicator.counts.page == 5);
    indicator.close ();
}

private void test_indicator_reconnects_when_disconnected_during_handshake () {
    var transport = new FakeRealtimeTransport ();
    transport.hold_subscribe = true;
    transport.disconnect_before_completion = true;
    var indicator = new TestWatchingIndicator (transport);
    indicator.hold_delays = true;
    start_watching (indicator, 42);
    assert (transport.subscribe_cancelled);
    assert (indicator.delays.length == 1);
    assert (indicator.delays[0] == 1);

    transport.complete_subscribe ();
    drain_main_context ();
    assert (transport.subscribe_calls == 1);
    transport.hold_subscribe = false;
    transport.disconnect_before_completion = false;
    indicator.resume_delay ();
    drain_main_context ();
    assert (transport.subscribe_calls == 2);
    transport.emit_counts (make_watching_counts (3, 8));
    assert (indicator.counts != null);
    assert (indicator.counts.watching == 8);
    indicator.close ();
}

private void test_indicator_close_stops_pending_reconnect_and_is_idempotent () {
    var transport = new FakeRealtimeTransport ();
    var indicator = new TestWatchingIndicator (transport);
    indicator.hold_delays = true;
    start_watching (indicator, 42);
    transport.emit_disconnected ();
    assert (indicator.delays.length == 1);
    indicator.dispose ();
    indicator.close ();
    indicator.resume_delay ();
    drain_main_context ();
    transport.emit_disconnected ();
    start_watching (indicator, 43);
    assert (transport.subscribe_calls == 1);
    assert (transport.close_calls == 1);
}

private void test_indicator_auth_failure_does_not_block_content_or_retry () {
    var transport = new FakeRealtimeTransport ();
    transport.subscribe_failure = new GLib.IOError.PERMISSION_DENIED ("Private auth failed");
    var indicator = new TestWatchingIndicator (transport);
    start_watching (indicator, 42);
    drain_main_context ();
    assert (transport.subscribe_calls == 1);
    assert (indicator.delays.length == 0);
    assert (indicator.counts == null);
    assert (!indicator.visible);
    indicator.close ();
}

void main (string[] args) {
    Gtk.init ();
    GLib.Test.init (ref args);
    GLib.Test.add_func ("/watching-indicator/subscribe-hidden", test_indicator_subscribes_once_and_stays_hidden);
    GLib.Test.add_func ("/watching-indicator/stale-release", test_indicator_ignores_stale_release_counts);
    GLib.Test.add_func ("/watching-indicator/reconnect-resync", test_indicator_reconnects_with_capped_backoff_and_resyncs);
    GLib.Test.add_func ("/watching-indicator/handshake-counts", test_indicator_accepts_counts_during_subscription_handshake);
    GLib.Test.add_func ("/watching-indicator/handshake-disconnect", test_indicator_reconnects_when_disconnected_during_handshake);
    GLib.Test.add_func ("/watching-indicator/dispose", test_indicator_close_stops_pending_reconnect_and_is_idempotent);
    GLib.Test.add_func ("/watching-indicator/auth-failure", test_indicator_auth_failure_does_not_block_content_or_retry);
    GLib.Test.run ();
}
