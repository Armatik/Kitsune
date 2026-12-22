// SPDX-License-Identifier: GPL-3.0-or-later

private class FakeRealtimeTransport : Object, Kitsune.RealtimeTransport {
    internal int subscribe_calls = 0;
    internal int close_calls = 0;
    internal uint cooldown;
    public uint retry_after_seconds () { return cooldown; }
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

private class TestWatchingSession : Kitsune.WatchingSession {
    internal uint[] delays = {};
    internal bool hold_delays = false;
    private SourceFunc? pending_resume;

    internal TestWatchingSession (Kitsune.RealtimeTransport transport) {
        Object (transport: transport);
    }

    protected override void schedule_retry (uint seconds, owned SourceFunc retry) {
        delays += seconds;
        if (hold_delays) {
            pending_resume = (owned) retry;
            return;
        }
        Idle.add ((owned) retry);
    }

    internal void resume_delay () {
        var resume = (owned) pending_resume;
        if (resume != null) {
            resume ();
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

private void start_watching (Kitsune.WatchingSession indicator, int release_id) {
    indicator.watch_release (release_id);
    drain_main_context ();
}

private void drain_main_context () {
    while (GLib.MainContext.default ().iteration (false)) {
    }
}

private void test_episode_count_uses_only_its_uuid () {
    var badge = new Kitsune.WatchingIndicator ("7C9E2E84-74E4-4C50-B77C-EB1D50F63195");
    assert (!badge.visible);
    badge.update (make_watching_counts (300, 50, 3));
    assert (badge.visible && badge.viewer_count == 3);
    assert (badge.tooltip_text == "3 people are watching this episode");
    assert (((Gtk.Label) badge.get_last_child ()).label == "3");
    badge.update (make_watching_counts (400, 60, 0));
    assert (!badge.visible && badge.tooltip_text == null);
    badge.update (make_watching_counts (1, 25, 1));
    assert (badge.visible && badge.tooltip_text == "1 person is watching this episode");
    badge.set_episode ("ffffffff-0000-4000-8000-000000000000", make_watching_counts (9, 8, 3));
    assert (!badge.visible && badge.viewer_count == 0);
    badge.set_episode ("7c9e2e84-74e4-4c50-b77c-eb1d50f63195", make_watching_counts (9, 8, 3));
    assert (badge.visible);
    badge.update (null);
    assert (!badge.visible && badge.viewer_count == 0);
}

private void test_rapid_count_updates () {
    var badge = new Kitsune.WatchingIndicator ("7c9e2e84-74e4-4c50-b77c-eb1d50f63195");
    var label = badge.get_last_child () as Gtk.Label;
    var window = new Gtk.Window () { child = badge };
    window.present ();
    drain_main_context ();
    var settings = badge.get_settings ();
    bool animations = settings.gtk_enable_animations;
    foreach (bool enabled in new bool[] { true, false }) {
        settings.gtk_enable_animations = enabled;
        foreach (int value in new int[] { 1, 10, 4, 0, 3, 5, 101 }) {
            badge.update (make_watching_counts (300, 150, value));
            assert (badge.viewer_count == value);
            if (value > 0) {
                assert (badge.visible && label.label == value.to_string ());
            }
        }
        badge.update (make_watching_counts (300, 150, 0));
        badge.update (null);
        assert (!badge.visible && badge.opacity == 1 && label.label == "");
    }
    settings.gtk_enable_animations = animations;
    window.destroy ();
}

private void test_indicator_subscribes_once () {
    var transport = new FakeRealtimeTransport ();
    var indicator = new TestWatchingSession (transport);
    start_watching (indicator, 42);
    start_watching (indicator, 42);
    drain_main_context ();
    assert (transport.subscribe_calls == 1);
    assert (transport.release_ids.length == 1);
    assert (transport.release_ids[0] == 42);
    assert (indicator.counts == null);

    transport.emit_counts (make_watching_counts (2, 7, 3));
    assert (indicator.counts != null);
    assert (indicator.counts.page == 2);
    assert (indicator.counts.watching == 7);
    assert (indicator.counts.episodes["7c9e2e84-74e4-4c50-b77c-eb1d50f63195"] == 3);
    indicator.close ();
}

private void test_indicator_ignores_stale_release_counts () {
    var transport = new FakeRealtimeTransport ();
    var indicator = new TestWatchingSession (transport);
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
    var indicator = new TestWatchingSession (transport);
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
    assert (indicator.counts == null);
    indicator.close ();
}

private void test_indicator_accepts_counts_during_subscription_handshake () {
    var transport = new FakeRealtimeTransport ();
    transport.hold_subscribe = true;
    transport.counts_before_completion = make_watching_counts (4, 11, 6);
    var indicator = new TestWatchingSession (transport);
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
    var indicator = new TestWatchingSession (transport);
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
    var indicator = new TestWatchingSession (transport);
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
    var indicator = new TestWatchingSession (transport);
    start_watching (indicator, 42);
    drain_main_context ();
    assert (transport.subscribe_calls == 1);
    assert (indicator.delays.length == 0);
    assert (indicator.counts == null);
    indicator.close ();
}

private void test_watch_transient_failure_and_pause () {
    var transport = new FakeRealtimeTransport ();
    transport.subscribe_failure = new Kitsune.ApiError.RATE_LIMIT ("HTTP 429");
    transport.cooldown = 75;
    var session = new TestWatchingSession (transport);
    session.hold_delays = true;
    start_watching (session, 42);
    assert (session.delays.length == 1 && session.delays[0] == 75);
    start_watching (session, 42);
    assert (transport.subscribe_calls == 1);
    transport.subscribe_failure = null;
    transport.cooldown = 0;
    session.resume_delay ();
    assert (transport.subscribe_calls == 2);
    transport.emit_counts (make_watching_counts (4, 8, 2));
    transport.emit_disconnected ();
    assert (session.counts == null);
    session.stop ();
    session.resume_delay ();
    assert (transport.subscribe_calls == 2 && session.release_id == 0);
    start_watching (session, 42);
    assert (transport.subscribe_calls == 3 && session.release_id == 42);
    session.close ();
}

private void test_watch_does_not_hold_session () {
    var transport = new FakeRealtimeTransport ();
    transport.hold_subscribe = true;
    Kitsune.WatchingSession? session = new Kitsune.WatchingSession (transport);
    var reference = WeakRef (session);
    start_watching (session, 42);
    session = null;
    assert (reference.get () == null && transport.subscribe_cancelled && transport.close_calls == 1);
    transport.complete_subscribe ();
    drain_main_context ();
}

private void test_watch_rejection_after_subscription () {
    var transport = new FakeRealtimeTransport ();
    var session = new TestWatchingSession (transport);
    start_watching (session, 42);
    transport.emit_counts (make_watching_counts (4, 9, 3));
    assert (session.counts != null);
    transport.subscription_rejected ();
    transport.emit_disconnected ();
    start_watching (session, 42);
    assert (session.counts == null && session.delays.length == 0 && transport.subscribe_calls == 1);
    start_watching (session, 43);
    assert (transport.subscribe_calls == 2);
    session.close ();
}

void main (string[] args) {
    Gtk.init ();
    GLib.Test.init (ref args);
    GLib.Test.add_func ("/watching-indicator/episode-count", test_episode_count_uses_only_its_uuid);
    GLib.Test.add_func ("/watching-indicator/rapid-updates", test_rapid_count_updates);
    GLib.Test.add_func ("/watching-indicator/subscribe-once", test_indicator_subscribes_once);
    GLib.Test.add_func ("/watching-indicator/stale-release", test_indicator_ignores_stale_release_counts);
    GLib.Test.add_func ("/watching-indicator/reconnect-resync", test_indicator_reconnects_with_capped_backoff_and_resyncs);
    GLib.Test.add_func ("/watching-indicator/handshake-counts", test_indicator_accepts_counts_during_subscription_handshake);
    GLib.Test.add_func ("/watching-indicator/handshake-disconnect", test_indicator_reconnects_when_disconnected_during_handshake);
    GLib.Test.add_func ("/watching-indicator/dispose", test_indicator_close_stops_pending_reconnect_and_is_idempotent);
    GLib.Test.add_func ("/watching-indicator/auth-failure", test_indicator_auth_failure_does_not_block_content_or_retry);
    GLib.Test.add_func ("/watching-indicator/cooldown-and-pause", test_watch_transient_failure_and_pause);
    GLib.Test.add_func ("/watching-indicator/handshake-release", test_watch_does_not_hold_session);
    GLib.Test.add_func ("/watching-indicator/rejection", test_watch_rejection_after_subscription);
    GLib.Test.run ();
}
