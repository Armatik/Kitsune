// SPDX-License-Identifier: GPL-3.0-or-later

private const string PROGRESS_ENDPOINT = "/accounts/users/me/views/timecodes";

private async SyncFixture progress_fixture (string data) throws Error {
    var f = new SyncFixture (false);
    yield f.login ();
    f.engine.pause ();
    f.mark_reindexed ();
    f.library.episode_index.save (new Kitsune.EpisodeIndexSnapshot (
        {"ep"}, {new Kitsune.EpisodeIndexEntry (42, 1)}));
    f.server.timecodes_json = data;
    assert (yield f.engine.sync_now ());
    return f;
}

// A GET during the ten-second window verifies the first save but must
// not discard knowledge of its send time. The server silently skips #2.
private class EarlyProgressConfirmationCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",10,false]]""");
        f.engine.resume ();
        assert (f.library.save_position (42, 1, 21, "ep"));
        assert (yield f.engine.drain_ready ());
        f.clock.time++;
        f.server.timecodes_json = """[["ep",21,false]]""";
        assert (yield f.engine.sync_now ());
        f.clock.time += 2;
        assert (f.library.save_position (42, 1, 40, "ep"));
        assert (yield f.engine.drain_ready ());
        f.engine.pause ();
        f.clock.time += 12;
        assert (yield f.engine.sync_now ());
        double local = f.library.positions.get_position (42, 1);
        int pending = f.queue.size;
        int sent = f.server.count_path ("POST", PROGRESS_ENDPOINT);
        f.cleanup ();
        if (local != 40 || pending != 1 || sent != 2) {
            Test.fail_printf ("Silent second save after first confirmation: local=%.1f, pending=%d, sent=%d",
                local, pending, sent);
        }
    }
}

// Simulate a crash after a second edit reached disk while #1 was in flight.
// A restart forgets in-flight flags but keeps both rows on disk.
private async SyncFixture restart_with_progress_chain () throws Error {
    var f = yield progress_fixture ("""[["ep",10,false]]""");
    assert (f.library.save_position (42, 1, 21, "ep"));
    f.queue.mark_in_flight (stored_ops (f)[0].id);
    assert (f.library.save_position (42, 1, 40, "ep"));
    assert (stored_ops (f).length == 2);
    f.recreate_engine ();
    f.engine.set_user_id (7);
    f.engine.pause ();
    return f;
}

private class RestartProgressAcknowledgedCase : EngineCase {
    public override async void run () throws Error {
        var f = yield restart_with_progress_chain ();
        f.server.timecodes_json = """[["ep",60,false]]""";
        assert (yield f.engine.sync_now ());
        double local = f.library.positions.get_position (42, 1);
        int pending = f.queue.size;
        f.engine.resume ();
        yield f.engine.drain_ready ();
        int sent = f.server.count_path ("POST", PROGRESS_ENDPOINT);
        f.cleanup ();
        if (local != 60 || pending != 0 || sent != 0) {
            Test.fail_printf ("Replayed an older write after accepting remote advancement: local=%.1f, pending=%d, sent=%d",
                local, pending, sent);
        }
    }
}

private class RestartProgressReeditedCase : EngineCase {
    public override async void run () throws Error {
        var f = yield restart_with_progress_chain ();
        assert (f.library.save_position (42, 1, 71, "ep"));
        f.engine.resume ();
        assert (yield f.engine.drain_ready ());
        var request = f.server.requests[f.server.requests.length - 1];
        assert (request.method == "POST" && request.path == PROGRESS_ENDPOINT);
        var body = wire_root (request);
        var updates = body.get_array ();
        uint n = updates.get_length ();
        double last = updates.get_object_element (n - 1).get_double_member ("time");
        f.cleanup ();
        if (n != 1 || last != 71) {
            Test.fail_printf ("After restart and a later edit, sent %u rows for one UUID, last value=%.1f", n, last);
        }
    }
}

// Queue-first persistence can succeed before a local position write fails.
// A subsequent match with the durable intent must repair that local copy.
private class QueueFirstProgressCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",70,false]]""");
        f.ops.fail_positions = true;
        assert (!f.library.save_position (42, 1, 25, "ep"));
        f.ops.fail_positions = false;
        assert (f.queue.size == 1 && f.library.positions.get_position (42, 1) == 70);
        f.server.timecodes_json = """[["ep",25,false]]""";
        assert (yield f.engine.sync_now ());
        assert (yield f.engine.sync_now ());
        double local = f.library.positions.get_position (42, 1);
        int pending = f.queue.size;
        f.cleanup ();
        if (local != 25 || pending != 0) {
            Test.fail_printf ("Queue-first write followed by a confirmed rewind failed to repair local=%.1f, pending=%d",
                local, pending);
        }
    }
}

// The first of a rapid pair may already have reached the server despite
// an HTTP 503. A newer intent must not overwrite knowledge of that write.
private class UncertainRapidProgressCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",10,false]]""");
        f.engine.resume ();
        f.server.timecode_statuses = {503, 204};
        assert (f.library.save_position (42, 1, 21, "ep"));
        assert (!yield f.engine.drain_ready ());
        f.clock.time += 2;
        f.server.timecodes_json = """[["ep",21,false]]""";
        assert (f.library.save_position (42, 1, 40, "ep"));
        yield f.engine.drain_ready ();
        f.engine.pause ();
        f.clock.time += 12;
        assert (yield f.engine.sync_now ());
        double local = f.library.positions.get_position (42, 1);
        int pending = f.queue.size;
        f.cleanup ();
        if (local != 40 || pending != 1) {
            Test.fail_printf ("Uncertain first write and silently skipped second write: local=%.1f, pending=%d",
                local, pending);
        }
    }
}

// A delayed site snapshot must not turn a strictly older observation into
// a remote rewind. Both timestamps were supplied by the same server.
private class OlderDatedProgressCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",100,false,2000]]""");
        f.server.timecodes_json = """[["ep",40,false,1500]]""";
        assert (yield f.engine.sync_now ());
        double local = f.library.positions.get_position (42, 1);
        double updated = f.library.positions.get_updated_at (42, 1);
        f.cleanup ();
        if (local != 100 || updated != 2000) {
            Test.fail_printf ("An older server timestamp rolled back confirmed progress to %.1f at %.1f", local, updated);
        }
    }
}

// Several rapid saves may span two windows. The server observed #1 and
// #3, skipped #2 and #4, then reported #3 as the most recent value.
private class SuccessiveRapidWindowsCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",10,false]]""");
        f.engine.resume ();
        foreach (int position in new int[] {21, 35, 45, 60}) {
            assert (f.library.save_position (42, 1, position, "ep"));
            assert (yield f.engine.drain_ready ());
            f.clock.time += 6;
        }
        f.engine.pause ();
        f.server.timecodes_json = """[["ep",45,false]]""";
        f.clock.time += 6;
        assert (yield f.engine.sync_now ());
        double local = f.library.positions.get_position (42, 1);
        int pending = f.queue.size;
        f.cleanup ();
        if (local != 60 || pending != 1) {
            Test.fail_printf ("A skipped write in the next window was not retried: local=%.1f, pending=%d",
                local, pending);
        }
    }
}

// A GET confirming our own previous POST is the new baseline. A pending
// rewind relative to that POST is not competing forward playback.
private class RewindAfterPreviousAckCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",10,false]]""");
        f.engine.resume ();
        assert (f.library.save_position (42, 1, 50, "ep"));
        assert (yield f.engine.drain_ready ());
        f.engine.pause ();
        f.clock.time += 12;
        assert (f.library.save_position (42, 1, 25, "ep"));
        f.server.timecodes_json = """[["ep",50,false]]""";
        assert (yield f.engine.sync_now ());
        double local = f.library.positions.get_position (42, 1);
        int pending = f.queue.size;
        f.cleanup ();
        if (local != 25 || pending != 1) {
            Test.fail_printf ("Own previous acknowledgement undid explicit rewind: local=%.1f, pending=%d",
                local, pending);
        }
    }
}

// A successful HTTP exchange does not repair a previously failed local
// write. The next server confirmation must also repair the local record.
private class ConfirmedQueueFirstProgressCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",70,false]]""");
        f.ops.fail_positions = true;
        assert (!f.library.save_position (42, 1, 25, "ep"));
        f.ops.fail_positions = false;
        f.engine.resume ();
        assert (yield f.engine.drain_ready ());
        f.engine.pause ();
        f.server.timecodes_json = """[["ep",25,false]]""";
        assert (yield f.engine.sync_now ());
        double local = f.library.positions.get_position (42, 1);
        int pending = f.queue.size;
        f.cleanup ();
        if (local != 25 || pending != 0) {
            Test.fail_printf ("A successful POST followed by a GET failed to repair local=%.1f, pending=%d",
                local, pending);
        }
    }
}

// The ten-second window is shared by devices. B can have a recent
// server observation even if no prior POST originated on that client.
private class TwoDeviceProgressWindowCase : EngineCase {
    public override async void run () throws Error {
        var a = yield progress_fixture ("""[["ep",10,false]]""");
        var b = new SyncFixture (false, 10000, 2000, a.server);
        yield b.login ();
        b.engine.pause ();
        b.mark_reindexed ();
        b.library.episode_index.save (new Kitsune.EpisodeIndexSnapshot (
            {"ep"}, {new Kitsune.EpisodeIndexEntry (42, 1)}));
        assert (yield b.engine.sync_now ());
        a.engine.resume ();
        assert (a.library.save_position (42, 1, 21, "ep"));
        assert (yield a.engine.drain_ready ());
        a.server.timecodes_json = """[["ep",21,false]]""";
        b.clock.time += 2;
        assert (yield b.engine.sync_now ());
        assert (b.library.positions.get_position (42, 1) == 21);
        b.engine.resume ();
        b.clock.time++;
        assert (b.library.save_position (42, 1, 40, "ep"));
        assert (yield b.engine.drain_ready ());
        b.engine.pause ();
        b.clock.time += 12;
        assert (yield b.engine.sync_now ());
        double local = b.library.positions.get_position (42, 1);
        int pending = b.queue.size;
        // Newer forward playback by A resolves the pending progress on B.
        a.clock.time += 20;
        assert (a.library.save_position (42, 1, 70, "ep"));
        assert (yield a.engine.drain_ready ());
        a.server.timecodes_json = """[["ep",70,false]]""";
        assert (yield b.engine.sync_now ());
        assert (b.library.positions.get_position (42, 1) == 70 && b.queue.size == 0);
        assert (a.server.count_path ("POST", PROGRESS_ENDPOINT) == 3);
        a.cleanup ();
        b.cleanup ();
        if (local != 40 || pending != 1) {
            Test.fail_printf ("Client B lost progress in A's ten-second window: local=%.1f, pending=%d",
                local, pending);
        }
    }
}

// A different observation than any of the rapidly sent values must not
// be mistaken for a skipped save or hidden by the local max heuristic.
private class RemoteRewindAfterBurstCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",15,false]]""");
        f.engine.resume ();
        assert (f.library.save_position (42, 1, 21, "ep"));
        assert (yield f.engine.drain_ready ());
        f.clock.time += 3;
        assert (f.library.save_position (42, 1, 40, "ep"));
        assert (yield f.engine.drain_ready ());
        f.engine.pause ();
        f.clock.time += 12;
        f.server.timecodes_json = """[["ep",9,false]]""";
        assert (yield f.engine.sync_now ());
        double local = f.library.positions.get_position (42, 1);
        int pending = f.queue.size;
        f.cleanup ();
        if (local != 9 || pending != 0) {
            Test.fail_printf ("Remote rewind after a rapid pair lost: local=%.1f, pending=%d", local, pending);
        }
    }
}

internal void register_reconciliation_cases () {
    Test.add_func ("/net/reconciliation/two-devices", () => { new TwoDeviceProgressWindowCase ().execute (); });
    Test.add_func ("/net/reconciliation/remote-rewind", () => { new RemoteRewindAfterBurstCase ().execute (); });
    Test.add_func ("/net/reconciliation/rapid-windows", () => { new SuccessiveRapidWindowsCase ().execute (); });
    Test.add_func ("/net/reconciliation/own-rewind", () => { new RewindAfterPreviousAckCase ().execute (); });
    Test.add_func ("/net/reconciliation/queue-first-post", () => { new ConfirmedQueueFirstProgressCase ().execute (); });
    Test.add_func ("/net/reconciliation/confirmed-early", () => { new EarlyProgressConfirmationCase ().execute (); });
    Test.add_func ("/net/reconciliation/restart-ack", () => { new RestartProgressAcknowledgedCase ().execute (); });
    Test.add_func ("/net/reconciliation/restart-edit", () => { new RestartProgressReeditedCase ().execute (); });
    Test.add_func ("/net/reconciliation/queue-first", () => { new QueueFirstProgressCase ().execute (); });
    Test.add_func ("/net/reconciliation/missed-partial", () => { new UncertainRapidProgressCase ().execute (); });
    Test.add_func ("/net/reconciliation/stale-date", () => { new OlderDatedProgressCase ().execute (); });
}
