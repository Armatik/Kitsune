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

// Two real queues point at the same one-episode wire fixture. A later
// online write from a second device can arrive before its periodic GET.
private class ConcurrentOnlineProgressCase : EngineCase {
    public override async void run () throws Error {
        foreach (var first in new int[] {70, -1, 25}) {
            var a = yield progress_fixture ("""[["ep",10,false]]""");
            var b = new SyncFixture (false, 10000, 2000, a.server);
            yield b.login ();
            b.engine.pause ();
            b.mark_reindexed ();
            b.library.episode_index.save (new Kitsune.EpisodeIndexSnapshot (
                {"ep"}, {new Kitsune.EpisodeIndexEntry (42, 1)}));
            assert (yield b.engine.sync_now ());
            double position = 10;
            int sent = 0;
            a.server.server.add_handler (PROGRESS_ENDPOINT, (server, message, path, query) => {
                if (message.get_method () == "POST") {
                    sent++;
                    try {
                        var body = message.get_request_body ().flatten ();
                        var root = Json.from_string ((string) body.get_data ());
                        var item = root.get_array ().get_object_element (0);
                        assert (item.get_string_member ("release_episode_id") == "ep");
                        position = item.get_boolean_member ("is_watched") ? -1 : item.get_double_member ("time");
                        message.set_status (204, null);
                    } catch (Error error) {
                        Test.fail_printf ("Progress fixture error");
                    }
                    return;
                }
                assert (message.get_method () == "GET");
                string data = """[["ep",%s,%s]]""".printf (double.max (position, 0).to_string (),
                    (position == -1).to_string ());
                message.set_status (200, null);
                message.set_response ("application/json", Soup.MemoryUse.COPY, data.data);
            });
            a.clock.time += 40;
            a.engine.resume ();
            assert (first == -1 ? a.library.mark_completed (42, 1, "ep")
                : a.library.save_position (42, 1, first, "ep"));
            assert (yield a.engine.drain_ready ());
            assert (position == first);
            b.clock.time += 60;
            b.engine.resume ();
            assert (b.library.save_position (42, 1, 40, "ep"));
            assert (yield b.engine.drain_ready ());
            a.clock.time = b.clock.time = 1100;
            assert (yield a.engine.pull_from_server ());
            assert (yield b.engine.pull_from_server ());
            double expected = first == -1 ? -1 : int.max (first, 40);
            double aa = a.library.positions.get_position (42, 1);
            double bb = b.library.positions.get_position (42, 1);
            Test.message ("two clients: A=%d B=40, server=%.1f, readback=%.1f/%.1f, POST=%d",
                first, position, aa, bb, sent);
            if (aa != expected || bb != expected || position != expected ||
                a.engine.queue_size > 0 || b.engine.queue_size > 0 || sent != (first == 25 ? 2 : 1)) {
                Test.fail_printf ("Concurrent online progress expected %.1f but got %.1f", expected, position);
            }
            a.cleanup ();
            b.cleanup ();
        }
    }
}

// If the receipt reaches disk but clearing the old local operation
// fails, a restart must not reinterpret a lost forward edit as a rewind.
private class RecoveryAfterGreaterProgressCase : EngineCase {
    public override async void run () throws Error {
        foreach (bool restart in new bool[] {false, true}) {
            var f = yield progress_fixture ("""[["ep",10,false]]""");
            assert (f.library.save_position (42, 1, 40, "ep"));
            f.server.timecodes_json = """[["ep",70,false]]""";
            f.ops.fail_queue = true;
            f.engine.resume ();
            assert (!yield f.engine.drain_ready ());
            assert (f.queue.size == 1 && f.library.positions.get_position (42, 1) == 70);
            f.ops.fail_queue = false;
            if (restart) {
                f.recreate_engine ();
                f.engine.set_user_id (7);
            }
            yield f.engine.drain_ready ();
            int posts = f.server.count_path ("POST", PROGRESS_ENDPOINT);
            double local = f.library.positions.get_position (42, 1);
            if (posts != 0 || f.queue.size != 0 || local != 70) {
                Test.fail_printf ("After ACK failure restart=%s stale POSTs=%d local=%.1f pending=%d",
                    restart.to_string (), posts, local, f.queue.size);
            }
            f.cleanup ();
        }
    }
}

private class OnlineProgressEditCase : EngineCase {
    public override async void run () throws Error {
        foreach (var action in new string[] {"pause","cancel","close","token","replace","failure"}) {
            var f = yield progress_fixture ("""[["ep",10,false]]""");
            assert (f.library.save_position (42, 1, 40, "ep"));
            f.server.hold_get_path = PROGRESS_ENDPOINT;
            f.server.timecodes_json = """[["ep",70,false]]""";
            f.engine.resume ();
            bool done = false;
            bool ok = false;
            f.engine.drain_ready.begin ((source, result) => {
                ok = f.engine.drain_ready.end (result);
                done = true;
            });
            yield wait_until (() => done || f.server.count_path ("GET", PROGRESS_ENDPOINT) == 2);
            assert (!done);
            switch (action) {
                case "pause":
                    f.engine.pause ();
                    break;
                case "cancel":
                    f.engine.cancel_background ();
                    break;
                case "close":
                    f.engine.close ();
                    break;
                case "token":
                    f.transport.token = "new-fixture";
                    break;
                case "replace":
                    assert (f.library.save_position (42, 1, 90, "ep"));
                    break;
                case "failure":
                    f.server.get_status_overrides[PROGRESS_ENDPOINT] = 503;
                    break;
            }
            f.server.release_delayed ();
            yield wait_until (() => done);
            assert (!ok && f.queue.size == 1);
            assert (f.server.count_path ("POST", PROGRESS_ENDPOINT) == 0);
            assert (f.library.positions.get_position (42, 1) == (action == "replace" ? 90 : 40));
            f.cleanup ();
        }
    }
}

// One bulk GET may retire a subset of eligible operations. It cannot
// import an unrelated remote change or turn batched writes into N GETs.
private class BatchedAdvanceCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",10,false]]""");
        assert (f.library.save_position (42, 1, 40, "ep"));
        assert (f.library.save_position (42, 2, 60, "new"));
        Kitsune.PendingOperationInput[] pending = {};
        for (int i = 0; i < 100; i++) {
            pending += tc_input ("batch-%d".printf (i), 60, false);
        }
        f.queue.enqueue_many (pending, 7);
        var body = new StringBuilder ("""[["ep",80,false],["new",0,true]""");
        for (int i = 0; i < 10000; i++) {
            body.append_printf (""",["other-%d",90,false]""", i);
        }
        body.append ("]");
        f.server.timecodes_json = body.str;
        f.engine.resume ();
        assert (yield f.engine.drain_ready ());
        assert (f.queue.size == 0);
        assert (f.library.positions.get_position (42, 1) == 80);
        assert (f.library.positions.get_position (42, 2) == -1);
        assert (f.server.count_path ("GET", PROGRESS_ENDPOINT) == 2);
        assert (f.server.count_path ("POST", PROGRESS_ENDPOINT) == 2);
        string snapshot = StoreTest.read_file (f.paths.data_dir.get_child ("sync_snapshot.json"));
        assert (!snapshot.contains ("other-"));
        f.cleanup ();
    }
}

// A newer edit preserves the ID of the operation awaiting deletion.
// Even the exact same value can now be an intentional rewind.
private class EditedAfterProgressReceiptCase : EngineCase {
    public override async void run () throws Error {
        foreach (var target in new int[] {20, 30, 40}) {
            bool posted = target == 20;
            var f = yield progress_fixture ("""[["ep",10,false]]""");
            f.clock.time += 60;
            assert (f.library.save_position (42, 1, 40, "ep"));
            string id = stored_ops (f)[0].id;
            if (!posted) {
                f.server.timecodes_json = """[["ep",70,false]]""";
            }
            f.ops.fail_queue = true;
            f.engine.resume ();
            assert (!yield f.engine.drain_ready ());
            f.ops.fail_queue = false;
            f.engine.pause ();
            assert (f.library.positions.get_position (42, 1) == (posted ? 40 : 70));
            f.server.timecodes_json = """[["ep",70,false]]""";
            var file = f.paths.data_dir.get_child ("sync_snapshot.json");
            var receipt = Json.from_string (StoreTest.read_file (file));
            assert (receipt.get_object ().get_object_member ("applied_operations").get_int_member (id) == 0);
            if (target == 30) {
                // Older development snapshots stored only progress receipts.
                StoreTest.write_file (file, StoreTest.read_file (file).replace ("applied_operations", "applied_progress"));
            }
            assert (f.library.save_position (42, 1, target, "ep"));
            assert (stored_ops (f)[0].id == id);
            f.recreate_engine ();
            f.engine.set_user_id (7);
            assert (yield f.engine.drain_ready ());
            assert (f.server.count_path ("POST", PROGRESS_ENDPOINT) == (posted ? 2 : 1) && f.queue.size == 0);
            var request = f.server.requests[f.server.requests.length - 1];
            assert (request.method == "POST" && request.path == PROGRESS_ENDPOINT);
            var root = wire_root (request);
            var item = root.get_array ().get_object_element (0);
            assert (item.get_double_member ("time") == target && !item.has_member ("edit_revision"));
            assert (f.library.positions.get_position (42, 1) == target);
            receipt = Json.from_string (StoreTest.read_file (file));
            assert (receipt.get_object ().get_object_member ("applied_operations").get_int_member (id) == 1);
            f.cleanup ();
        }
    }
}

// A different episode may enter the queue after the first preflight.
// It must be checked before being allowed to advance.
private class AdvanceBetweenBatchesCase : EngineCase {
    public override async void run () throws Error {
        foreach (bool same_episode in new bool[] {false, true}) {
            var f = yield progress_fixture ("""[["ep",10,false]]""");
            f.server.hold_timecodes = true;
            assert (f.library.save_position (42, 1, 30, "ep"));
            f.engine.resume ();
            bool done = false;
            bool ok = false;
            f.engine.drain_ready.begin ((source, result) => {
                ok = f.engine.drain_ready.end (result);
                done = true;
            });
            yield wait_until (() => done || f.server.count_path ("POST", PROGRESS_ENDPOINT) == 1);
            assert (!done);
            string episode = same_episode ? "ep" : "another";
            int ordinal = same_episode ? 1 : 2;
            assert (f.library.save_position (42, ordinal, 40, episode));
            f.server.timecodes_json = """[["%s",80,false]]""".printf (episode);
            f.server.hold_timecodes = false;
            f.server.release_delayed ();
            yield wait_until (() => done);
            assert (ok && f.queue.size == 0);
            assert (f.library.positions.get_position (42, ordinal) == 80);
            assert (f.server.count_path ("GET", PROGRESS_ENDPOINT) == 3);
            assert (f.server.count_path ("POST", PROGRESS_ENDPOINT) == 1);
            f.cleanup ();
        }
    }
}

// A repeated autosave at the baseline is not a request to rewind
// another client. Real backward edits are still sent.
private class PlaybackIntentCase : EngineCase {
    public override async void run () throws Error {
        foreach (var action in new string[] {"repeat", "rewind", "reset", "rewatch", "complete"}) {
            var f = yield progress_fixture (action == "rewatch"
                ? """[["ep",0,true]]""" : """[["ep",40,false]]""");
            f.server.timecodes_json = """[["ep",80,false]]""";
            int seconds = action == "repeat" ? 40 : action == "reset" ? 0 : 20;
            if (action == "complete") {
                assert (f.library.mark_completed (42, 1, "ep"));
            } else {
                assert (f.library.save_position (42, 1, seconds, "ep"));
            }
            f.engine.resume ();
            assert (yield f.engine.drain_ready ());
            assert (f.queue.size == 0);
            if (action == "repeat") {
                assert (f.server.count_path ("POST", PROGRESS_ENDPOINT) == 0);
                assert (f.library.positions.get_position (42, 1) == 80);
            } else {
                assert (f.server.count_path ("POST", PROGRESS_ENDPOINT) == 1);
                var request = f.server.requests[f.server.requests.length - 1];
                var root = wire_root (request);
                var item = root.get_array ().get_object_element (0);
                assert (item.get_boolean_member ("is_watched") == (action == "complete"));
                assert (item.get_double_member ("time") == (action == "complete" ? 0 : seconds));
            }
            f.cleanup ();
        }
    }
}

// A recently observed remote save may be newer than the shared
// checkpoint. Its ten-second window also applies to the second device.
private class SilentConcurrentAdvanceCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",10,false]]""");
        f.clock.time += 60;
        f.server.timecodes_json = """[["ep",25,false]]""";
        assert (f.library.save_position (42, 1, 40, "ep"));
        f.engine.resume ();
        assert (yield f.engine.drain_ready ());
        f.engine.pause ();
        f.clock.time += 11;
        assert (yield f.engine.sync_now ());
        double local = f.library.positions.get_position (42, 1);
        int queued = f.queue.size;
        assert (local == 40 && queued == 1);
        // Observing 25 a second time must not open another ten-second
        // window and cause repeated retries after a genuine rewind.
        f.engine.resume ();
        assert (yield f.engine.drain_ready ());
        f.engine.pause ();
        f.clock.time += 11;
        assert (yield f.engine.sync_now ());
        assert (f.queue.size == 0 && f.library.positions.get_position (42, 1) == 25);
        assert (f.server.count_path ("POST", PROGRESS_ENDPOINT) == 2);
        f.cleanup ();
    }
}

// An unrelated uncertain mutation must not disable verification of a
// ready timecode that follows it in the same drain.
private class ConcurrentAfterFailureCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",10,false]]""");
        assert (f.library.toggle_favorite (42));
        assert (f.library.save_position (42, 1, 40, "ep"));
        f.server.mutation_status = 503;
        f.server.timecode_statuses = {204};
        f.server.timecodes_json = """[["ep",70,false]]""";
        f.engine.resume ();
        assert (!yield f.engine.drain_ready ());
        int posts = f.server.count_path ("POST", PROGRESS_ENDPOINT);
        if (posts != 0 || f.library.positions.get_position (42, 1) != 70 || f.queue.size != 1) {
            Test.fail_printf ("Unrelated failure permitted %d stale progress POSTs", posts);
        }
        f.cleanup ();
    }
}

internal void register_reconciliation_cases () {
    Test.add_func ("/net/reconciliation/independent-progress", () => { new ConcurrentAfterFailureCase ().execute (); });
    Test.add_func ("/net/reconciliation/silent-concurrent", () => { new SilentConcurrentAdvanceCase ().execute (); });
    Test.add_func ("/net/reconciliation/applied-progress-edit", () => { new EditedAfterProgressReceiptCase ().execute (); });
    Test.add_func ("/net/reconciliation/new-batch", () => { new AdvanceBetweenBatchesCase ().execute (); });
    Test.add_func ("/net/reconciliation/playback-intent", () => { new PlaybackIntentCase ().execute (); });
    Test.add_func ("/net/reconciliation/broken-ack", () => { new RecoveryAfterGreaterProgressCase ().execute (); });
    Test.add_func ("/net/reconciliation/online-edit", () => { new OnlineProgressEditCase ().execute (); });
    Test.add_func ("/net/reconciliation/online-batches", () => { new BatchedAdvanceCase ().execute (); });
    Test.add_func ("/net/reconciliation/concurrent-online", () => { new ConcurrentOnlineProgressCase ().execute (); });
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
