// SPDX-License-Identifier: GPL-3.0-or-later

private class MembershipReconcileCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.favorites_json = "[10,11]";
        f.server.collections_json = "[[10,\"WATCHING\"]]";
        assert (yield f.engine.pull_from_server ());
        assert (f.engine.last_full == 1000 && f.engine.last_light == 0);

        // Independent local and remote changes. A pending collection move
        // must not protect the remote favorite removal for the same title.
        assert (f.library.move_collection (10, "watching", "watched"));
        assert (f.library.apply_server_membership ("favorites", 12, true));
        f.server.favorites_json = "[11,13]";
        f.server.collections_json = "[[10,\"POSTPONED\"]]";
        f.clock.time += 300;
        assert (yield f.engine.pull_from_server ());
        assert (f.engine.last_full == 1000 && f.engine.last_light == 1300);
        assert (!f.library.is_favorited (10) && f.library.is_favorited (12) && f.library.is_favorited (13));
        assert (f.library.tags_snapshot ().release_ids_for_tag ("watched")[0] == 10);
        assert (f.engine.conflicts == 1 && f.queue.size == 2);
        // Server caught up before dispatch. No duplicate mutations.
        f.server.favorites_json = "[11,12,13]";
        f.server.collections_json = "[[10,\"WATCHED\"]]";
        f.clock.time += 86400;
        assert (yield f.engine.pull_from_server ());
        assert (f.queue.size == 0 && f.engine.last_full == f.clock.time);
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 0);
        f.recreate_engine ();
        f.engine.set_user_id (7);
        assert (f.engine.last_full == f.clock.time && f.engine.conflicts == 1);
        f.server.favorites_json = "[]";
        assert (yield f.engine.sync_now ());
        assert (!f.library.is_favorited (11) && !f.library.is_favorited (12));
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

private class InvalidResetCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.engine.pause ();
        assert (f.library.toggle_favorite (42));
        assert (f.library.save_position (42, 1, 21, "ep"));
        f.server.collections_json = "[[42,\"WATCHING\"],[42,\"WATCHED\"]]";
        assert (!yield f.engine.reset_local_data ());
        f.server.collections_json = "[]";
        f.server.timecodes_json = "[[null,12,true]]";
        assert (!yield f.engine.reset_local_data ());
        f.server.get_status_overrides["/accounts/users/me/views/timecodes"] = 500;
        assert (!yield f.engine.reset_local_data ());
        assert (f.library.is_favorited (42));
        assert (f.library.positions.get_position (42, 1) == 21);
        assert (f.engine.queue_size == 2 && f.engine.last_full == 0);

        var file = f.paths.data_dir.get_child ("sync_snapshot.json");
        var future = "{\"version\":2,\"uid\":7}";
        StoreTest.write_file (file, future);
        assert (!yield f.engine.sync_now ());
        assert (StoreTest.read_file (file) == future);
        f.cleanup ();
    }
}

private class ProgressReconcileCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.engine.pause ();
        f.mark_reindexed ();
        f.library.episode_index.save (new Kitsune.EpisodeIndexSnapshot (
            {"ep"}, {new Kitsune.EpisodeIndexEntry (42, 1)}));
        f.server.timecodes_json = "[[\"ep\",40,false]]";
        assert (yield f.engine.sync_now ());
        assert (f.library.save_position (42, 1, 50, "ep"));
        f.server.timecodes_json = "[[\"ep\",60,false]]";
        assert (yield f.engine.sync_now ());
        assert (f.library.positions.get_position (42, 1) == 60 && f.queue.size == 0);
        f.server.timecodes_json = "[[\"ep\",0,true]]";
        assert (yield f.engine.sync_now ());
        assert (f.library.positions.get_position (42, 1) == -1);
        // A server-side rewatch after confirmed completion has no timestamp.
        f.server.timecodes_json = "[[\"ep\",9,false]]";
        assert (yield f.engine.sync_now ());
        assert (f.library.positions.get_position (42, 1) == 9);
        assert (f.library.mark_completed (42, 1, "ep"));
        f.server.timecodes_json = "[[\"ep\",90,false,50000]]";
        assert (yield f.engine.sync_now ());
        assert (f.library.positions.get_position (42, 1) == -1 && f.queue.size == 1);
        // Missing in a partial response does not imply deletion.
        f.server.timecodes_json = "[]";
        assert (yield f.engine.sync_now ());
        assert (f.library.positions.get_position (42, 1) == -1 && f.queue.size == 1);
        f.cleanup ();
    }
}

private class TwoClientsCase : EngineCase {
    public override async void run () throws Error {
        var a = new SyncFixture (false);
        var b = new SyncFixture (false, 10000, 2000, a.server);
        a.server.stateful_favorites = true;
        yield a.login ();
        yield b.login ();
        a.mark_reindexed ();
        b.mark_reindexed ();
        assert (yield a.engine.sync_now ());
        assert (yield b.engine.sync_now ());
        assert (a.library.toggle_favorite (42));
        assert (yield a.engine.drain_ready ());
        assert (yield b.engine.sync_now ());
        assert (b.library.is_favorited (42));
        b.library.toggle_favorite (42);
        assert (yield b.engine.drain_ready ());
        assert (yield a.engine.sync_now ());
        assert (!a.library.is_favorited (42));
        assert (a.queue.size == 0 && b.queue.size == 0);
        assert (a.server.count_path ("POST", "/accounts/users/me/favorites") == 1);
        assert (a.server.count_path ("DELETE", "/accounts/users/me/favorites") == 1);
        a.cleanup ();
        b.cleanup ();
    }
}

private class LostResponseCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false, 200, 200);
        yield f.login ();
        f.mark_reindexed ();
        f.server.stateful_favorites = true;
        f.server.drop_favorite_response = true;
        assert (f.library.toggle_favorite (42));
        assert (!yield f.engine.drain_ready ());
        assert (f.queue.size == 1 && f.transport.offline);
        f.clock.time += 30;
        yield f.client.get_profile ();
        yield wait_until (() => !f.engine.is_syncing && f.queue.size == 0);
        assert (f.server.count_path ("GET", "/accounts/users/me/favorites/ids") == 1);
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 1);
        assert (f.library.is_favorited (42));
        f.cleanup ();
    }
}

private class HistoryResumeCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.history_pages = {
            """{"data":[{"user_id":7,"time":46.5,"is_watched":false,"updated_at":"2026-01-02T00:00:00Z",
                 "release_episode_id":"ep-91","release_episode":{"id":"ep-91","ordinal":1.5,
                 "release":{"id":91,"name":{"main":"Outside collection"}}}}],
                 "meta":{"pagination":{"current_page":1,"total_pages":2,"total":2}}}""",
            """{"data":[{"user_id":7,"time":0,"is_watched":true,"updated_at":"2026-01-01T00:00:00Z",
                 "release_episode_id":"ep-92","release_episode":{"id":"ep-92","ordinal":2,
                 "release":{"id":92,"name":{"main":"Finished"}}}}],
                 "meta":{"pagination":{"current_page":2,"total_pages":2,"total":2}}}"""
        };
        f.server.timecodes_json = """[["ep-91",46.5,false],["ep-92",0,true]]""";
        f.server.fail_history_page = 2;
        assert (!yield f.engine.pull_from_server ());
        assert (f.engine.last_full == 0);
        f.recreate_engine ();
        f.server.fail_history_page = 0;
        assert (yield f.engine.pull_from_server ());
        assert (f.server.history_requests.length == 3 && f.server.history_requests[2] == 2);
        assert (f.library.positions.get_position (91, 1.5) == 46.5);
        assert (f.library.positions.get_position (92, 2) == -1);
        assert (!f.library.is_favorited (91) && !f.library.is_favorited (92));
        f.clock.time += 300;
        assert (yield f.engine.pull_from_server ());
        assert (f.server.history_requests.length == 4 && f.server.history_requests[3] == 1);
        assert (f.engine.last_full == 1000 && f.engine.last_light == 1300);
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 0);
        f.cleanup ();
    }
}

private class RapidProgressCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        assert (f.library.save_position (42, 1, 21.178, "ep"));
        assert (yield f.engine.drain_ready ());
        f.clock.time += 3;
        assert (f.library.save_position (42, 1, 25.678, "ep"));
        assert (yield f.engine.drain_ready ());
        f.engine.pause ();
        f.server.timecodes_json = """[["ep",21.178,false]]""";
        assert (yield f.engine.sync_now ());
        assert (f.queue.size == 0);
        f.clock.time += 11;
        assert (yield f.engine.sync_now ());
        assert (f.queue.size == 1);
        assert (f.library.positions.get_position (42, 1) == 25.7);
        f.engine.resume ();
        assert (yield f.engine.drain_ready ());
        f.server.timecodes_json = """[["ep",25.678,false]]""";
        assert (yield f.engine.sync_now ());
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 3);
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

private class ParallelIndexCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.server.favorites_json = "[11,12,13,14,15,16]";
        for (int id = 11; id <= 16; id++) {
            f.server.releases[id.to_string ()] = """{"id":%d,"name":{"main":"Title"},"episodes":[{"id":"ep-%d","ordinal":1}]}""".printf (id, id);
        }
        f.server.hold_get_path = "/anime/releases/11";
        bool done = false;
        bool ok = false;
        f.engine.sync_now.begin ((obj, res) => {
            ok = f.engine.sync_now.end (res);
            done = true;
        });
        yield wait_until (() => f.server.count_path ("GET", "/anime/releases/11") == 1);
        f.server.release_delayed ();
        yield wait_until (() => done);
        assert (ok);
        assert (f.library.episode_index.snapshot_size () == 6);
        assert (f.library.search_index.get_count () == 6);
        assert (f.ops.writes_for ("episode_index.json") == 1);
        assert (f.ops.writes_for ("index.json") == 1);
        f.cleanup ();
    }
}

private class TransientIndexCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.server.favorites_json = "[21,22]";
        f.server.releases["21"] = """{"id":21,"episodes":[]}""";
        f.server.releases["22"] = """{"id":22,"episodes":[]}""";
        f.server.get_status_overrides["/anime/releases/22"] = 503;
        assert (!yield f.engine.sync_now ());
        assert (f.engine.needs_reindex);
        f.server.get_status_overrides.remove ("/anime/releases/22");
        assert (yield f.engine.sync_now ());
        assert (!f.engine.needs_reindex);
        assert (f.server.count_path ("GET", "/anime/releases/21") == 1);
        assert (f.server.count_path ("GET", "/anime/releases/22") == 2);
        f.cleanup ();
    }
}

private class CloseMidImportCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false, 5000, 1000);
        yield f.login ();
        f.mark_reindexed ();
        f.server.hold_get_path = "/accounts/users/me/views/history";
        bool done = false;
        f.engine.sync_now.begin ((obj, res) => {
            assert (!f.engine.sync_now.end (res));
            done = true;
        });
        yield wait_until (() => f.server.count_path ("GET", "/accounts/users/me/views/history") == 1);
        f.engine.close ();
        int64 until = get_monotonic_time () + 500000;
        yield wait_until (() => done || get_monotonic_time () >= until);
        assert (done && f.engine.last_full == 0);
        f.server.release_delayed ();
        f.cleanup ();
    }
}

private class HistoryRatingsCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.history_pages = {
            """{"data":[{"user_id":7,"time":46.5,"is_watched":false,"updated_at":"2026-01-02T00:00:00Z",
                 "release_episode_id":"ep-91","release_episode":{"id":"ep-91","ordinal":1.5,
                 "release":{"id":91,"name":{"main":"Outside collection"}}}}],
                 "meta":{"pagination":{"current_page":1,"total_pages":1,"total":1}}}"""
        };
        assert (yield f.engine.pull_from_server ());
        int64 until = get_monotonic_time () + 500000;
        yield wait_until (() => f.library.rating_history.score_for (91) != null || get_monotonic_time () >= until);
        assert (f.library.rating_history.score_for (91) == 6);
        assert (f.library.rating_history.matching (6, 0).length == 1);
        assert (f.server.count_path ("GET", "/anime/releases/91/rating") == 1);
        assert (f.server.count_path ("GET", "/anime/catalog/releases") == 0);
        f.clock.time += 301;
        f.server.rating_score = 9;
        assert (yield f.engine.pull_from_server ());
        until = get_monotonic_time () + 500000;
        yield wait_until (() => f.library.rating_history.score_for (91) == 9 || get_monotonic_time () >= until);
        assert (f.library.rating_history.score_for (91) == 9);
        yield f.session.logout ();
        assert (f.library.rating_history.state_for (91) == Kitsune.RatingState.UNKNOWN);
        f.cleanup ();
    }
}

private class GuestProgressCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        assert (f.library.save_position (42, 1, 25.678, "guest"));
        assert (f.library.mark_completed (42, 2, "completed"));
        assert (f.library.save_position (42, 3, 35, "advanced"));
        assert (f.library.save_position (42, 4, 91, "watched-on-site"));
        assert (f.library.save_position (42, 5, 65, "same"));
        assert (f.library.save_position (42, 6, 90, "local-ahead"));
        assert (f.library.save_position (42, 7, 85, "latest-edit"));
        assert (f.queue.size == 0);
        yield f.login ();
        assert (f.engine.awaiting_import);
        assert (!yield f.engine.sync_now ());
        assert (!yield f.engine.pull_from_server ());
        f.engine.flush_timecodes ();
        assert (f.queue.size == 0 && f.server.count_path ("GET", PROGRESS_ENDPOINT) == 0);
        f.mark_reindexed ();
        f.engine.pause ();
        assert (f.library.save_position (42, 7, 15, "latest-edit"));
        f.server.timecodes_json = """[["completed",90,false],["advanced",50,false],
            ["watched-on-site",0,true],["same",65,false],["local-ahead",10,false],
            ["latest-edit",85,false]]""";
        assert (yield f.engine.initial_sync (Kitsune.MergeStrategy.MERGE));
        assert (f.library.positions.get_position (42, 2) == -1);
        assert (f.library.positions.get_position (42, 3) == 50);
        assert (f.library.positions.get_position (42, 4) == -1);
        assert (f.library.positions.get_position (42, 7) == 15);
        var ops = stored_ops (f);
        assert (ops.length == 4);
        var pending = new HashTable<string, double?> (str_hash, str_equal);
        foreach (var op in ops) {
            assert (op.operation == "save_timecode" && op.user_id == 7 && op.release_id == 42);
            var payload = op.payload;
            pending[payload.get_object ().get_string_member ("episode_id")] =
                payload.get_object ().get_double_member ("time");
        }
        assert (pending["latest-edit"] == 15 && pending["guest"] == 25.7);
        assert (pending["completed"] == -1 && pending["local-ahead"] == 90);
        f.recreate_engine ();
        assert (yield f.engine.drain_ready ());
        assert (f.queue.size == 0);
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);
        f.cleanup ();

        var local = new SyncFixture (false);
        assert (local.library.save_position (42, 1, 15, "rewind"));
        yield local.login ();
        local.mark_reindexed ();
        local.engine.pause ();
        local.server.timecodes_json = """[["rewind",0,true]]""";
        assert (yield local.engine.initial_sync (Kitsune.MergeStrategy.PREFER_LOCAL));
        assert (local.library.positions.get_position (42, 1) == 15 && local.queue.size == 1);
        local.cleanup ();
    }
}

private class ProgressWhileEditingCase : EngineCase {
    public override async void run () throws Error {
        foreach (bool interrupt in new bool[] { false, true }) {
            var f = new SyncFixture (false);
            assert (f.library.save_position (42, 1, 80, "playing"));
            // Seeded state already belongs to this user. No guest import.
            f.settings.set_int ("last-user-id", 7);
            yield f.login ();
            f.engine.pause ();
            f.mark_reindexed ();
            var times = new StringBuilder ("""[["playing",90,false,5000]""");
            for (int i = 0; i < 2000; i++) {
                times.append_printf (""",["other-%d",30,false]""", i);
            }
            times.append ("]");
            f.server.timecodes_json = times.str;
            var cancel = new Cancellable ();
            bool scheduled = false;
            bool edited = false;
            // The first clock read after history snapshots local edits for
            // reconciliation. Run a player callback on the very next turn.
            ulong observer = f.clock.observed.connect (() => {
                if (!scheduled && f.server.history_requests.length != 0) {
                    scheduled = true;
                    Idle.add (() => {
                        edited = f.library.save_position (42, 1, 15, "playing");
                        if (interrupt) {
                            cancel.cancel ();
                        }
                        return Source.REMOVE;
                    }, Priority.HIGH);
                }
            });
            bool ok = yield f.engine.initial_sync (Kitsune.MergeStrategy.PREFER_SERVER, cancel);
            f.clock.disconnect (observer);
            assert (edited && ok != interrupt);
            assert (f.library.positions.get_position (42, 1) == 15);
            assert (f.queue.size == 1 && stored_ops (f)[0].payload.get_object ().get_double_member ("time") == 15);
            assert ((f.engine.last_full > 0) == !interrupt);
            f.cleanup ();
        }
    }
}

private class CheckpointBeforeSendCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        var file = f.paths.data_dir.get_child ("sync_snapshot.json");
        var future = """{"version":2,"uid":7}""";
        StoreTest.write_file (file, future);
        assert (f.library.toggle_favorite (42));
        assert (!yield f.engine.drain_ready ());
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 0);
        assert (f.queue.size == 1 && StoreTest.read_file (file) == future);
        f.cleanup ();
    }
}

private class CheckpointChangedDuringWriteCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.hold_timecodes = true;
        assert (f.library.save_position (42, 1, 21, "ep"));
        bool done = false;
        bool success = true;
        f.engine.drain_ready.begin ((source, result) => {
            success = f.engine.drain_ready.end (result);
            done = true;
        });
        yield wait_until (() => f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);
        var file = f.paths.data_dir.get_child ("sync_snapshot.json");
        var future = """{"version":2,"uid":7}""";
        StoreTest.write_file (file, future);
        f.server.release_delayed ();
        yield wait_until (() => done);
        assert (!success && f.queue.size == 1 && StoreTest.read_file (file) == future);
        assert (StoreTest.children_with_prefix (f.paths.data_dir.get_path (), ".sync_snapshot.json.").length == 0);
        f.cleanup ();
    }
}

private class ForeignPendingCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        var id = f.queue.enqueue ("add_favorite", 41, 8, empty_node ());
        f.queue.mark_failure (id, "other-account");
        assert (f.queue.size == 1);
        assert (f.engine.queue_size == 0 && !f.engine.queue_has_errors && f.engine.last_queue_error == null);
        f.engine.force_drain ();
        assert (f.queue.peek_ready (f.clock.time).length == 0);
        assert (f.library.toggle_favorite (42));
        assert (f.engine.queue_size == 1);
        assert (yield f.engine.drain_ready ());
        assert (f.engine.queue_size == 0 && f.queue.size == 1);
        yield f.session.logout ();
        var retained = stored_ops (f);
        assert (retained.length == 1 && retained[0].user_id == 8 && retained[0].next_retry_at > f.clock.time);
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 1);
        f.cleanup ();
    }
}

internal void register_net_sync_cases () {
    Test.add_func ("/net/sync/foreign-pending", () => { new ForeignPendingCase ().execute (); });
    Test.add_func ("/net/sync/checkpoint-changed", () => { new CheckpointChangedDuringWriteCase ().execute (); });
    Test.add_func ("/net/sync/checkpoint-before-send", () => { new CheckpointBeforeSendCase ().execute (); });
    Test.add_func ("/net/sync/progress-while-editing", () => { new ProgressWhileEditingCase ().execute (); });
    Test.add_func ("/net/sync/guest-progress", () => { new GuestProgressCase ().execute (); });
    Test.add_func ("/net/sync/history-ratings", () => { new HistoryRatingsCase ().execute (); });
    Test.add_func ("/net/regression/undo", () => { new UndoUncertainFavoriteCase ().execute (); });
    Test.add_func ("/net/regression/logout-cleanup", () => { new LogoutCleanupLeakCase ().execute (); });
    Test.add_func ("/net/regression/reset", () => { new ResetFailureCase ().execute (); });
    Test.add_func ("/net/regression/stale", () => { new StaleDispatchCase ().execute (); });
    Test.add_func ("/net/regression/logout", () => { new OfflineLogoutCase ().execute (); });
    Test.add_func ("/net/regression/timing", () => { new TimedPullCase ().execute (); });
    Test.add_func ("/net/regression/owner", () => { new MismatchedOwnerCase ().execute (); });
    Test.add_func ("/net/regression/secret", () => { new DelayedSecretCase ().execute (); });
    Test.add_func ("/net/regression/history", () => { new HistoryOnlyCase ().execute (); });
    Test.add_func ("/net/regression/206", () => { new PartialContentCase ().execute (); });
    Test.add_func ("/net/regression/accepted-timecode", () => { new AcceptedTimecodeCase ().execute (); });
    Test.add_func ("/net/regression/new-title", () => { new NewRemoteTitleCase ().execute (); });
    Test.add_func ("/net/regression/partial", () => { new InterruptedPullCase ().execute (); });
    Test.add_func ("/net/regression/flush", () => { new ConfirmedProgressFlushCase ().execute (); });
    Test.add_func ("/net/regression/round", () => { new RoundedProgressCase ().execute (); });
    Test.add_func ("/net/regression/ack", () => { new FailedAckCase ().execute (); });
    Test.add_func ("/net/regression/collection", () => { new CollectionSwitchBackCase ().execute (); });
    Test.add_func ("/net/regression/429", () => { new RateLimitResumeCase ().execute (); });
    Test.add_func ("/net/sync/close-mid-import", () => { new CloseMidImportCase ().execute (); });
    Test.add_func ("/net/sync/parallel-index", () => { new ParallelIndexCase ().execute (); });
    Test.add_func ("/net/sync/transient-index", () => { new TransientIndexCase ().execute (); });
    Test.add_func ("/net/sync/rapid-progress", () => { new RapidProgressCase ().execute (); });
    Test.add_func ("/net/sync/history-resume", () => { new HistoryResumeCase ().execute (); });
    Test.add_func ("/net/sync/membership", () => { new MembershipReconcileCase ().execute (); });
    Test.add_func ("/net/sync/invalid-reset", () => { new InvalidResetCase ().execute (); });
    Test.add_func ("/net/sync/progress", () => { new ProgressReconcileCase ().execute (); });
    Test.add_func ("/net/sync/two-clients", () => { new TwoClientsCase ().execute (); });
    Test.add_func ("/net/sync/lost-response", () => { new LostResponseCase ().execute (); });
}

private class InterruptedPullCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        assert (yield f.engine.sync_now ());
        f.server.favorites_json = "[42]";
        f.server.fail_history_page = 1;
        assert (!yield f.engine.sync_now ());
        f.server.fail_history_page = 0;
        f.server.favorites_json = "[]";
        assert (yield f.engine.sync_now ());
        if (f.queue.size != 0 || f.library.is_favorited (42)) {
            Test.fail_printf ("Remote-only change resurrected after interrupted pull, queue = %d, favorite = %s",
                f.queue.size, f.library.is_favorited (42).to_string ());
        }
        f.cleanup ();
    }
}

private class ConfirmedProgressFlushCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        assert (f.library.save_position (42, 1, 21.178, "ep"));
        f.server.timecodes_json = """[["ep",21.178,false]]""";
        assert (yield f.engine.sync_now ());
        assert (f.queue.size == 0);
        f.engine.flush_timecodes ();
        if (f.queue.size != 0) {
            Test.fail_printf ("Closing the app re-queued a confirmed server timecode, queue = %d", f.queue.size);
        }
        f.cleanup ();
    }
}

private class RoundedProgressCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        assert (f.library.save_position (42, 1, 21.178, "ep"));
        assert (yield f.engine.drain_ready ());
        f.engine.pause ();
        f.server.timecodes_json = """[["ep",21.178,false]]""";
        assert (yield f.engine.sync_now ());
        f.server.timecodes_json = """[["ep",10,false]]""";
        assert (yield f.engine.sync_now ());
        double local = f.library.positions.get_position (42, 1);
        if (local != 10) {
            Test.fail_printf ("Remote rewind after confirmed fractional timecode ignored, local = %.3f", local);
        }
        f.cleanup ();
    }
}

private class FailedAckCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        assert (f.library.toggle_favorite (42));
        f.ops.fail_queue = true;
        assert (!yield f.engine.drain_ready ());
        f.ops.fail_queue = false;
        f.engine.force_drain ();
        if (f.queue.size > 0 && f.queue.peek_ready (double.MAX).length == 0) {
            Test.fail_printf ("A failed queue save left a permanently in-flight op after retry");
        }
        f.cleanup ();
    }
}

private class CollectionSwitchBackCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.collections_json = """[[42,"WATCHING"]]""";
        assert (yield f.engine.sync_now ());
        assert (f.library.move_collection (42, "watching", "watched"));
        assert (f.library.move_collection (42, "watched", "planned"));
        assert (f.library.move_collection (42, "planned", "watched"));
        assert (yield f.engine.sync_now ());
        if (f.library.tags_snapshot ().release_ids_for_tag ("watched").length == 0) {
            Test.fail_printf ("WATCHING -> WATCHED -> PLANNED -> WATCHED was replayed as PLANNED");
        }
        f.cleanup ();
    }
}

private class RateLimitResumeCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.mutation_status = 429;
        assert (f.library.toggle_favorite (42));
        assert (!yield f.engine.drain_ready ());
        assert (f.transport.retry_after_seconds > 0);
        f.clock.time += 60;
        f.server.mutation_status = 204;
        int64 until = get_monotonic_time () + 3500000;
        yield wait_until (() => f.queue.size == 0 || get_monotonic_time () >= until);
        if (f.queue.size != 0) {
            Test.fail_printf ("After 429 retry_after=%u, queue=%d, dispatchable=%s, POST count=%d",
                f.transport.retry_after_seconds, f.queue.size, f.engine.can_dispatch.to_string (),
                f.server.count_path ("POST", "/accounts/users/me/favorites"));
        }
        f.cleanup ();
    }
}

private class MismatchedOwnerCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        var tokens = new FakeTokens ();
        tokens.value = "fixture-token";
        f.session.close ();
        f.settings.set_int ("last-user-id", 7);
        f.session = new Kitsune.SessionManager (f.client, tokens, f.paths.data_dir.get_child ("device_id"),
            f.settings, f.engine);
        f.engine.set_session (f.session);
        yield f.session.initialize ();
        f.server.profile_json = """{"id":8,"login":"other","nickname":"Other"}""";
        f.server.favorites_json = "[42]";
        f.ops.fail_tags = true;
        bool failed = false;
        try {
            yield f.session.validate_session ();
        } catch (Kitsune.SessionError.CLEANUP error) {
            failed = true;
        }
        assert (failed && f.settings.get_int ("last-user-id") == 7 && f.session.user == null);
        f.ops.fail_tags = false;
        f.mark_reindexed ();
        bool synced = yield f.engine.sync_now ();
        if (synced || f.library.is_favorited (42)) {
            Test.fail_printf ("Imported UID 8 into UID 7 after cleanup failure, sync=%s favorite=%s",
                synced.to_string (), f.library.is_favorited (42).to_string ());
        }
        f.cleanup ();
    }
}

private class DelayedSecretStore : Object, Kitsune.TokenStore {
    public bool release;
    public async string? load () throws Kitsune.TokenStoreError {
        yield wait_until (() => release);
        throw new Kitsune.TokenStoreError.TIMEOUT ("Secret Service timed out");
    }
    public async void save (string token) throws Kitsune.TokenStoreError {}
    public async void clear () throws Kitsune.TokenStoreError {}
}

private class DelayedSecretCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        var tokens = new DelayedSecretStore ();
        f.session.close ();
        f.settings.set_int ("last-user-id", 7);
        f.session = new Kitsune.SessionManager (f.client, tokens, f.paths.data_dir.get_child ("device_id"),
            f.settings, f.engine);
        f.engine.set_session (f.session);
        bool finished = false;
        f.session.initialize.begin ((obj, res) => {
            f.session.initialize.end (res);
            finished = true;
        });
        bool accepted = f.library.toggle_favorite (42);
        tokens.release = true;
        yield wait_until (() => finished);
        assert (f.session.credentials_unavailable && !f.transport.offline);
        if (accepted && f.queue.size == 0) {
            Test.fail_printf ("Stored UID 7 was treated as guest while waiting for Secret Service");
        }
        f.cleanup ();
    }
}

private class HistoryOnlyCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.history_pages = {
            """{"data":[{"user_id":7,"time":46.5,"is_watched":false,"updated_at":"2026-01-02T00:00:00Z",
                 "release_episode_id":"ep-91","release_episode":{"id":"ep-91","ordinal":1.5,
                 "release":{"id":91,"name":{"main":"Outside collection"}}}}],
                 "meta":{"pagination":{"current_page":1,"total_pages":1,"total":1}}}"""
        };
        assert (yield f.engine.sync_now ());
        double local = f.library.positions.get_position (91, 1.5);
        if (local != 46.5) {
            Test.fail_printf ("History timecode absent from bulk timecodes ignored, local = %.1f", local);
        }
        f.cleanup ();
    }
}

private class PartialContentCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.favorites_json = "[42,43]";
        assert (yield f.engine.sync_now ());
        f.server.favorites_json = "[43]";
        foreach (var status in new uint[] {206, 202}) {
            f.server.favorite_status = status;
            yield f.engine.sync_now ();
            if (!f.library.is_favorited (42)) {
                Test.fail_printf ("HTTP %u deleted an absent favorite", status);
            }
        }
        f.cleanup ();
    }
}

private class AcceptedTimecodeCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.server.timecode_statuses = {202};
        f.queue.enqueue_many ({tc_input ("ep", 42, false)}, 7);
        bool success = yield f.engine.drain_ready ();
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);
        assert (!success && f.queue.size == 1);
        f.cleanup ();
    }
}

private class NewRemoteTitleCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        assert (yield f.engine.pull_from_server ());
        f.clock.time += 300;
        f.server.favorites_json = "[42]";
        f.server.releases["42"] = """{"id":42,"name":{"main":"Title"},"episodes":[{"id":"ep","ordinal":1}]}""";
        f.server.timecodes_json = """[["ep",30,false]]""";
        assert (yield f.engine.pull_from_server ());
        if (f.library.positions.get_position (42, 1) != 30) {
            Test.fail_printf ("Favorite added since first pull left unmapped, GET /anime/releases/42 count=%d",
                f.server.count_path ("GET", "/anime/releases/42"));
        }
        f.cleanup ();
    }
}

private class StaleDispatchCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.hold_timecodes = true;
        f.server.delayed_status = 503;
        assert (f.library.save_position (42, 1, 21, "ep"));
        bool finished = false;
        f.engine.drain_ready.begin ((obj, res) => {
            f.engine.drain_ready.end (res);
            finished = true;
        });
        yield wait_until (() => f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);
        assert (f.library.save_position (42, 1, 40, "ep"));
        f.server.hold_timecodes = false;
        f.server.release_delayed ();
        yield wait_until (() => finished);
        // The unknown result of 21 must be checked before sending 40,
        // even if the second edit entered the queue during the first POST.
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1);
        assert (f.queue.size == 1);
        f.clock.time += 60;
        f.server.timecodes_json = """[["ep",40,false]]""";
        yield f.engine.drain_ready ();
        assert (f.server.count_path ("GET", "/accounts/users/me/views/timecodes") >= 1);
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 1 && f.queue.size == 0);
        var last = f.server.requests[f.server.requests.length - 1];
        if (last.method == "POST" && wire_root (last).get_array ().get_object_element (0).get_double_member ("time") == 21) {
            Test.fail_printf ("Older 21 s timecode re-sent after newer confirmed 40 s timecode, POST count = %d",
                f.server.count_path ("POST", "/accounts/users/me/views/timecodes"));
        }
        f.cleanup ();
    }
}

private class FailingClearStore : Object, Kitsune.TokenStore {
    public string? token;
    public async string? load () throws Kitsune.TokenStoreError { return token; }
    public async void save (string token) throws Kitsune.TokenStoreError { this.token = token; }
    public async void clear () throws Kitsune.TokenStoreError {
        throw new Kitsune.TokenStoreError.TIMEOUT ("Secret Service timed out");
    }
}

private class OfflineLogoutCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false, 100, 100);
        var tokens = new FailingClearStore ();
        f.session.close ();
        f.session = new Kitsune.SessionManager (f.client, tokens, f.paths.data_dir.get_child ("device_id"),
            f.settings, f.engine);
        f.engine.set_session (f.session);
        yield f.login ();
        f.server.hold_get_path = "/accounts/users/me/profile";
        try {
            yield f.client.get_profile ();
        } catch (Kitsune.ApiError.TIMEOUT error) {
        }
        assert (f.transport.offline);
        Test.expect_message (null, LogLevelFlags.LEVEL_WARNING, "*token backend clear failed*");
        yield f.session.logout ();
        Test.assert_expected_messages ();
        assert (!f.session.is_logged_in);
        f.server.release_delayed ();
        f.session.close ();
        f.session = new Kitsune.SessionManager (f.client, tokens, f.paths.data_dir.get_child ("device_id"),
            f.settings, f.engine);
        f.engine.set_session (f.session);
        yield f.session.initialize ();
        if (f.session.is_logged_in) {
            Test.fail_printf ("Offline logout silently restored session on restart after secret clear failed");
        }
        f.cleanup ();
    }
}

private class TimedPullCase : EngineCase {
    public override async void run () throws Error {
        foreach (int count in new int[] {1000, 5000, 10000}) {
            var f = new SyncFixture (false);
            yield f.login ();
            f.mark_reindexed ();
            string[] ids = {};
            Kitsune.EpisodeIndexEntry[] entries = {};
            var times = new StringBuilder ("[");
            for (int i = 0; i < count; i++) {
                string episode = "ep-" + i.to_string ();
                ids += episode;
                entries += new Kitsune.EpisodeIndexEntry (1000 + (i / 10), 1 + (i % 10));
                if (i != 0) { times.append (","); }
                times.append_printf ("[\"%s\",40,false]", episode);
            }
            times.append ("]");
            f.library.episode_index.save (new Kitsune.EpisodeIndexSnapshot (ids, entries));
            f.server.timecodes_json = times.str;
            int events = 0;
            f.library.positions_changed.connect ((id) => { events++; });
            for (int pass = 1; pass <= 2; pass++) {
                events = 0;
                int64 start = get_monotonic_time ();
                int64 previous = start;
                int64 max_pause = 0;
                uint heartbeat = Timeout.add (2, () => {
                    int64 now = get_monotonic_time ();
                    max_pause = int64.max (max_pause, now - previous);
                    previous = now;
                    return Source.CONTINUE;
                });
                assert (yield f.engine.pull_from_server ());
                Source.remove (heartbeat);
                int64 end = get_monotonic_time ();
                max_pause = int64.max (max_pause, end - previous);
                if (pass == 2) {
                    assert (events == 0);
                }
                Test.message ("TIMING entries=%d pass=%d elapsed=%.1fms longest heartbeat gap=%.1fms signals=%d",
                    count, pass, (end - start) / 1000.0, max_pause / 1000.0, events);
            }
            f.cleanup ();
        }
    }
}

private class UndoUncertainFavoriteCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.stateful_favorites = true;
        assert (yield f.engine.sync_now ());
        f.server.mutation_status = 503;
        assert (f.library.toggle_favorite (42));
        assert (!yield f.engine.drain_ready ());
        assert (f.server.favorites_json == "[42]" && f.queue.size == 1);
        f.engine.pause ();
        f.server.mutation_status = 204;
        f.library.toggle_favorite (42);
        assert (!f.library.is_favorited (42));
        assert (yield f.engine.sync_now ());
        if (f.library.is_favorited (42) || f.queue.size == 0) {
            Test.fail_printf ("Undo after uncertain ADD lost the final REMOVE, favorite=%s, queued=%d",
                f.library.is_favorited (42).to_string (), f.queue.size);
        }
        f.cleanup ();
    }
}

private class LogoutCleanupLeakCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.engine.pause ();
        assert (f.library.toggle_favorite (42));
        f.ops.fail_tags = true;
        Test.expect_message (null, LogLevelFlags.LEVEL_WARNING, "*local synced data wipe failed*");
        yield f.session.logout ();
        Test.assert_expected_messages ();
        f.ops.fail_tags = false;
        f.server.profile_json = """{"id":8,"login":"other","nickname":"Other"}""";
        yield f.login ();
        f.engine.pause ();
        assert (yield f.engine.initial_sync (Kitsune.MergeStrategy.MERGE));
        if (f.queue.size != 0 && stored_ops (f)[0].release_id == 42) {
            Test.fail_printf ("Failed logout wipe queued prior UID 7's favorite for UID %d", stored_ops (f)[0].user_id);
        }
        f.cleanup ();
    }
}

private class ResetFailureCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.favorites_json = "[42]";
        assert (yield f.engine.sync_now ());
        assert (f.library.save_position (42, 1, 21, "ep"));
        f.ops.fail_tags = true;
        assert (!yield f.engine.reset_local_data ());
        f.ops.fail_tags = false;
        if (f.library.positions.get_position (42, 1) != 21 || f.engine.last_full == 0) {
            Test.fail_printf ("Failed RESET_TO_SERVER lost position or checkpoint, local=%.1f, last_full=%.0f",
                f.library.positions.get_position (42, 1), f.engine.last_full);
        }
        f.cleanup ();
    }
}
