// SPDX-License-Identifier: GPL-3.0-or-later

// Crash recovery, partially saved snapshots and ownership boundaries.

private class LocalFavoriteCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.stateful_favorites = true;
        assert (yield f.engine.sync_now ());
        f.ops.fail_tags = true;
        assert (!f.library.toggle_favorite (42));
        assert (f.queue.size == 1 && !f.library.is_favorited (42));
        f.ops.fail_tags = false;
        assert (yield f.engine.drain_ready ());
        assert (f.server.favorites_json == "[42]" && f.queue.size == 0);
        f.engine.pause ();
        assert (yield f.engine.sync_now ());
        var ops = stored_ops (f);
        if (!f.library.is_favorited (42) || f.queue.size != 0) {
            Test.fail_printf ("After successful ADD, local=%s, server=%s, queued=%s",
                f.library.is_favorited (42).to_string (), f.server.favorites_json, ops.length > 0 ? ops[0].operation : "-");
        }
        f.cleanup ();
    }
}

private class LostBaselineCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        assert (yield f.engine.sync_now ());
        f.server.favorites_json = "[42]";
        f.ops.fail_checkpoint = true;
        assert (!yield f.engine.sync_now ());
        f.ops.fail_checkpoint = false;
        f.server.favorites_json = "[]";
        assert (yield f.engine.sync_now ());
        var ops = stored_ops (f);
        if (f.library.is_favorited (42) || f.queue.size != 0) {
            Test.fail_printf ("After failed remote baseline, local=%s, server=%s, queued=%s",
                f.library.is_favorited (42).to_string (), f.server.favorites_json, ops.length > 0 ? ops[0].operation : "-");
        }
        f.cleanup ();
    }
}

private class UndoFailedAckCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.stateful_favorites = true;
        assert (yield f.engine.sync_now ());
        assert (f.library.toggle_favorite (42));
        f.ops.fail_checkpoint = true;
        assert (!yield f.engine.drain_ready ());
        f.ops.fail_checkpoint = false;
        f.engine.pause ();
        assert (f.server.favorites_json == "[42]" && f.queue.size == 1);
        f.library.toggle_favorite (42);
        assert (!f.library.is_favorited (42));
        assert (yield f.engine.sync_now ());
        var ops = stored_ops (f);
        if (f.library.is_favorited (42) || f.queue.size == 0) {
            Test.fail_printf ("After failed ACK and local undo, local=%s, server=%s, queued=%s",
                f.library.is_favorited (42).to_string (), f.server.favorites_json, ops.length > 0 ? ops[0].operation : "-");
        }
        f.cleanup ();
    }
}

private class ReplayFavoriteCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.stateful_favorites = true;
        assert (yield f.engine.sync_now ());
        assert (f.library.toggle_favorite (42));
        f.queue.mark_in_flight (stored_ops (f)[0].id);
        f.library.toggle_favorite (42);
        assert (!f.library.is_favorited (42) && stored_ops (f).length == 2);
        f.server.favorites_json = "[42]";
        f.recreate_engine ();
        f.engine.set_user_id (7);
        assert (yield f.engine.drain_ready ());
        int add = f.server.count_path ("POST", "/accounts/users/me/favorites");
        int remove = f.server.count_path ("DELETE", "/accounts/users/me/favorites");
        if (add != 0 || remove != 1) {
            Test.fail_printf ("After restart with ADD already applied and REMOVE pending, POST=%d DELETE=%d",
                add, remove);
        }
        f.cleanup ();
    }
}

private class InterruptedProgressCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",20,false]]""");
        f.server.favorite_status = 503;
        f.server.timecodes_json = """[["ep",100,false]]""";
        assert (!yield f.engine.pull_from_server ());
        double applied = f.library.positions.get_position (42, 1);
        f.server.favorite_status = 200;
        f.server.timecodes_json = """[["ep",30,false]]""";
        assert (yield f.engine.pull_from_server ());
        assert (yield f.engine.sync_now ());
        double current = f.library.positions.get_position (42, 1);
        if (current != 30 || f.queue.size > 0) {
            Test.fail_printf ("Server rewind ignored after failed favorites GET: intermediate=%.1f, end=%.1f, pending=%d",
                applied, current, f.queue.size);
        }
        f.cleanup ();
    }
}

private class RestartUndoCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        assert (yield f.engine.sync_now ());
        assert (f.library.toggle_favorite (42));
        f.queue.mark_in_flight (stored_ops (f)[0].id);
        f.server.favorites_json = "[42]";
        f.recreate_engine ();
        f.engine.set_user_id (7);
        f.engine.pause ();
        f.library.toggle_favorite (42);
        assert (!f.library.is_favorited (42));
        assert (yield f.engine.sync_now ());
        var ops = stored_ops (f);
        if (f.library.is_favorited (42) || f.queue.size != 1) {
            Test.fail_printf ("Undo after restart lost pending REMOVE, local=%s, server=%s, pending=%s",
                f.library.is_favorited (42).to_string (), f.server.favorites_json, ops.length == 0 ? "-" : ops[0].operation);
        }
        f.cleanup ();
    }
}

private class RestartChainEditCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        assert (yield f.engine.sync_now ());
        assert (f.library.toggle_favorite (42));
        f.queue.mark_in_flight (stored_ops (f)[0].id);
        f.library.toggle_favorite (42);
        assert (!f.library.is_favorited (42) && stored_ops (f).length == 2);
        f.server.favorites_json = "[42]";
        f.recreate_engine ();
        f.engine.set_user_id (7);
        f.engine.pause ();
        assert (f.library.toggle_favorite (42));
        assert (yield f.engine.sync_now ());
        if (!f.library.is_favorited (42) || f.queue.size != 0) {
            Test.fail_printf ("After restart with ADD and REMOVE, latest ADD lost, local=%s, pending=%d",
                f.library.is_favorited (42).to_string (), f.queue.size);
        }
        f.cleanup ();
    }
}

private class HistoryReorderCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.history_pages = {
            history_page (1, 2, 2, history_row (91)),
            history_page (2, 2, 2, history_row (92))
        };
        f.server.fail_history_page = 2;
        assert (!yield f.engine.pull_from_server ());
        f.recreate_engine ();
        f.engine.set_user_id (7);
        f.engine.pause ();
        f.server.history_pages = {
            history_page (1, 2, 2, history_row (92, 83, "99")),
            history_page (2, 2, 2, history_row (91))
        };
        f.server.fail_history_page = 0;
        assert (yield f.engine.pull_from_server ());
        if (f.library.positions.get_position (92, 1) != 83) {
            Test.fail_printf ("Resume after reorder accepted a duplicate page, progress=%.1f count=%d, last_full=%.0f",
                f.library.positions.get_position (92, 1), f.server.history_requests.length, f.engine.last_full);
        }
        f.cleanup ();
    }
}

private class ConcurrentNewEpisodeCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("[]");
        assert (f.library.save_position (42, 1, 21, "ep"));
        f.server.timecodes_json = """[["ep",0,true]]""";
        assert (yield f.engine.pull_from_server ());
        double local = f.library.positions.get_position (42, 1);
        if (local != -1 || f.queue.size != 0) {
            Test.fail_printf ("First progress against a competing completion, local=%.1f, pending=%d",
                local, f.queue.size);
        }
        f.cleanup ();
    }
}

private class BrokenPayloadCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",70,false]]""");
        var file = f.paths.data_dir.get_child ("pending_ops.json");
        var raw = """{"version":1,"ops":[{"id":"abc","op":"save_timecode","release_id":42,"user_id":7,
            "payload":{"episode_id":"ep"},"created_at":1,"attempt_count":0,"next_retry_at":0,"last_error":null}]}""";
        StoreTest.write_file (file, raw);
        f.recreate_engine ();
        f.engine.set_user_id (7);
        yield f.engine.drain_ready ();
        assert (f.queue.sync_blocked);
        assert (f.server.count_path ("POST", PROGRESS_ENDPOINT) == 0);
        assert (StoreTest.children_with_prefix (f.paths.data_dir.get_path (), "pending_ops.json.corrupt-").length == 1);
        f.cleanup ();
    }
}

private class DuplicateIdCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        var file = f.paths.data_dir.get_child ("pending_ops.json");
        var raw = """{"version":1,"ops":[{"id":"same","op":"add_favorite","release_id":42,"user_id":7,
            "payload":{},"created_at":1,"attempt_count":0,"next_retry_at":0,"last_error":null},
            {"id":"same","op":"add_favorite","release_id":43,"user_id":8,
            "payload":{},"created_at":1,"attempt_count":0,"next_retry_at":0,"last_error":null}]}""";
        StoreTest.write_file (file, raw);
        f.recreate_engine ();
        f.engine.set_user_id (7);
        yield f.engine.drain_ready ();
        assert (f.queue.sync_blocked);
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 0);
        assert (StoreTest.children_with_prefix (f.paths.data_dir.get_path (), "pending_ops.json.corrupt-").length == 1);
        f.cleanup ();
    }
}

private class InvalidReceiptCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",70,false]]""");
        var file = f.paths.data_dir.get_child ("sync_snapshot.json");
        StoreTest.write_file (file, """{"version":1,"uid":7,"progress":{"ep":70},
            "unverified":{"ep":{"position":70,"verify":20,"sent":1000}}}""");
        f.clock.time += 60;
        f.server.timecodes_json = """[["ep",20,false]]""";
        assert (!yield f.engine.sync_now ());
        assert (f.queue.size == 0);
        assert (StoreTest.children_with_prefix (f.paths.data_dir.get_path (), "sync_snapshot.json.corrupt-").length == 1);
        f.cleanup ();
    }
}

private class SwitchedPullCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.engine.pause ();
        f.mark_reindexed ();
        f.server.hold_get_path = "/accounts/users/me/favorites/ids";
        bool done = false;
        bool success = true;
        f.engine.sync_now.begin ((obj, result) => {
            success = f.engine.sync_now.end (result);
            done = true;
        });
        yield wait_until (() => f.server.count_path ("GET", "/accounts/users/me/favorites/ids") == 1);
        f.server.profile_json = """{"id":8,"login":"other","nickname":"Other"}""";
        f.server.collections_json = """[[43,"WATCHED"]]""";
        ulong handler = f.transport.notify["token"].connect (() => {
            f.server.release_delayed ();
            f.server.hold_get_path = "/accounts/users/me/profile";
        });
        bool login_done = false;
        var cancel = new Cancellable ();
        f.session.login_with_credentials.begin ("other", "pw", cancel, (obj, result) => {
            try {
                f.session.login_with_credentials.end (result);
            } catch (Error error) {}
            login_done = true;
        });
        yield wait_until (() => done && f.server.count_path ("GET", "/accounts/users/me/profile") == 2);
        SignalHandler.disconnect (f.transport, handler);
        assert (!success && f.transport.account_pending && !login_done);
        var leaked = f.library.tags_snapshot ().release_ids_for_tag ("watched").length;
        int fetched = f.server.count_path ("GET", "/accounts/users/me/collections/ids");
        cancel.cancel ();
        yield wait_until (() => login_done);
        f.server.release_delayed ();
        if (leaked != 0 || fetched != 0) {
            Test.fail_printf ("While new credentials awaited profile verification, old pull fetched %d collection snapshots and applied %d titles",
                fetched, leaked);
        }
        f.cleanup ();
    }
}

private class ChangedPullCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",30,false]]""");
        f.server.hold_get_path = "/accounts/users/me/collections/ids";
        bool done = false;
        bool success = true;
        f.engine.sync_now.begin ((obj, result) => {
            success = f.engine.sync_now.end (result);
            done = true;
        });
        yield wait_until (() => f.server.count_path ("GET", "/accounts/users/me/collections/ids") == 2);
        f.transport.token = "replaced";
        f.server.timecodes_json = """[["ep",100,false]]""";
        f.server.release_delayed ();
        yield wait_until (() => done);
        double local = f.library.positions.get_position (42, 1);
        if (success || local != 30 || f.server.count_path ("GET", PROGRESS_ENDPOINT) != 1) {
            Test.fail_printf ("Old cycle continued after token rotation, success=%s, local=%.1f, timecodes GET=%d",
                success.to_string (), local, f.server.count_path ("GET", PROGRESS_ENDPOINT));
        }
        f.cleanup ();
    }
}

private class GuestPartialCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        assert (f.library.save_position (42, 1, 25, "guest"));
        yield f.login ();
        f.engine.pause ();
        f.mark_reindexed ();
        f.server.favorite_status = 503;
        f.server.timecodes_json = """[["guest",0,true]]""";
        assert (!yield f.engine.initial_sync (Kitsune.MergeStrategy.PREFER_LOCAL));
        double intermediate = f.library.positions.get_position (42, 1);
        f.server.favorite_status = 200;
        assert (yield f.engine.initial_sync (Kitsune.MergeStrategy.PREFER_LOCAL));
        double final_value = f.library.positions.get_position (42, 1);
        if (final_value != 25 || f.queue.size != 1) {
            Test.fail_printf ("Keep local after a transient failure: partial=%.1f, end=%.1f, pending=%d",
                intermediate, final_value, f.queue.size);
        }
        f.cleanup ();
    }
}

private class GuestTimestampCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        assert (f.library.save_position (42, 1, 25, "guest"));
        assert (f.library.save_position (42, 2, 60, "guest2"));
        yield f.login ();
        f.engine.pause ();
        f.mark_reindexed ();
        f.server.timecodes_json = """[["guest",0,true,900],["guest2",90,false,800]]""";
        assert (yield f.engine.initial_sync (Kitsune.MergeStrategy.MERGE));
        double completed = f.library.positions.get_position (42, 1);
        double progress = f.library.positions.get_position (42, 2);
        f.engine.flush_timecodes ();
        if (completed != -1 || progress != 90 || f.queue.size != 0) {
            Test.fail_printf ("Merged guest values contradicted older server timestamp: completed=%.1f, progress=%.1f, queue=%d",
                completed, progress, f.queue.size);
        }
        f.cleanup ();
    }
}

private class GuestMergePartialCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        assert (f.library.save_position (42, 1, 85, "guest"));
        yield f.login ();
        f.engine.pause ();
        f.mark_reindexed ();
        f.server.timecodes_json = """[["guest",30,false,2000],null]""";
        assert (!yield f.engine.initial_sync (Kitsune.MergeStrategy.MERGE));
        double intermediate = f.library.positions.get_position (42, 1);
        f.server.timecodes_json = """[["guest",30,false,2000]]""";
        assert (yield f.engine.initial_sync (Kitsune.MergeStrategy.MERGE));
        double final_value = f.library.positions.get_position (42, 1);
        if (final_value != 85 || f.queue.size != 1) {
            Test.fail_printf ("MERGE after initially malformed timecodes: intermediate=%.1f, end=%.1f, pending=%d",
                intermediate, final_value, f.queue.size);
        }
        f.cleanup ();
    }
}

private class GuestMembershipRetryCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        assert (f.library.toggle_favorite (12));
        yield f.login ();
        f.engine.pause ();
        f.mark_reindexed ();
        f.server.favorites_json = "[42]";
        f.server.fail_history_page = 1;
        assert (!yield f.engine.initial_sync (Kitsune.MergeStrategy.MERGE));
        f.server.fail_history_page = 0;
        f.server.favorites_json = "[]";
        assert (yield f.engine.initial_sync (Kitsune.MergeStrategy.MERGE));
        if (!f.library.is_favorited (12) || f.library.is_favorited (42) || f.queue.size != 1) {
            Test.fail_printf ("Retried guest merge resurrected server-only title, guest=%s, server-only=%s, queue=%d",
                f.library.is_favorited (12).to_string (), f.library.is_favorited (42).to_string (), f.queue.size);
        }
        f.cleanup ();
    }
}

private class InFlightUndoCase : EngineCase {
    public override async void run () throws Error {
        foreach (bool failed_receipt in new bool[] { false, true }) {
            var f = new SyncFixture (false);
            yield f.login ();
            f.mark_reindexed ();
            f.server.stateful_favorites = true;
            assert (yield f.engine.sync_now ());
            f.server.hold_favorite_receipt = true;
            assert (f.library.toggle_favorite (42));
            bool done = false;
            bool success = false;
            f.engine.drain_ready.begin ((obj, result) => {
                success = f.engine.drain_ready.end (result);
                done = true;
            });
            yield wait_until (() => f.server.favorites_json == "[42]");
            f.library.toggle_favorite (42);
            assert (f.queue.size == 2 && !f.library.is_favorited (42));
            f.ops.fail_checkpoint = failed_receipt;
            f.server.release_delayed ();
            yield wait_until (() => done);
            f.ops.fail_checkpoint = false;
            assert (success != failed_receipt);
            if (failed_receipt) {
                assert (yield f.engine.drain_ready ());
            }
            assert (f.queue.size == 0 && !f.library.is_favorited (42));
            assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 1);
            assert (f.server.count_path ("DELETE", "/accounts/users/me/favorites") == 1);
            f.cleanup ();
        }
    }
}

private class InterruptedTagMirrorCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        assert (yield f.engine.sync_now ());
        f.server.favorites_json = "[42]";
        f.ops.fail_tags = true;
        assert (!yield f.engine.sync_now ());
        assert (!f.library.is_favorited (42));
        f.ops.fail_tags = false;
        f.recreate_engine ();
        f.engine.set_user_id (7);
        f.engine.pause ();
        assert (yield f.engine.sync_now ());
        assert (f.library.is_favorited (42) && f.queue.size == 0);
        f.server.favorites_json = "[]";
        assert (yield f.engine.sync_now ());
        assert (!f.library.is_favorited (42) && f.queue.size == 0);
        f.cleanup ();
    }
}

// A token and an old snapshot can survive a settings reset. Data created
// while the session had no owner must participate in the first merge.
private class GuestPreviousBaselineCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        assert (f.library.toggle_favorite (12));
        assert (f.library.save_position (42, 1, 21, "guest"));
        StoreTest.write_file (f.paths.data_dir.get_child ("sync_snapshot.json"),
            """{"version":1,"uid":7,"last_full":500,"favorites":{"12":"favorites"},
                "collections":{},"progress":{"guest":30}}""");
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        assert (f.engine.awaiting_import && !yield f.engine.pull_from_server ());
        assert (yield f.engine.initial_sync (Kitsune.MergeStrategy.MERGE));
        assert (f.library.is_favorited (12) && f.library.positions.get_position (42, 1) == 21);
        assert (f.queue.size == 2 && !f.engine.awaiting_import);
        f.cleanup ();
    }
}

private class GuestEmptyBaselineCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        StoreTest.write_file (f.paths.data_dir.get_child ("sync_snapshot.json"),
            """{"version":1,"uid":7,"last_full":500,"favorites":{"42":"favorites"},
                "collections":{"42":"watching"}}""");
        f.server.favorites_json = "[42]";
        f.server.collections_json = """[[42,"WATCHING"]]""";
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        assert (!f.engine.awaiting_import);
        assert (yield f.engine.pull_from_server ());
        assert (f.library.is_favorited (42));
        assert (f.library.tags_snapshot ().release_ids_for_tag ("watching").length == 1);
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

private class ForeignTimecodeCase : EngineCase {
    public override async void run () throws Error {
        var f = yield progress_fixture ("""[["ep",20,false]]""");
        foreach (string owner in new string[] {"8", "0", "\"7\"", "null"}) {
            f.server.timecodes_json = """[{"release_episode_id":"ep","user_id":%s,"time":180,"is_watched":false}]"""
                .printf (owner);
            assert (!yield f.engine.sync_now ());
            assert (!yield f.engine.reset_local_data ());
            assert (f.library.positions.get_position (42, 1) == 20);
        }
        f.server.timecodes_json = """[{"release_episode_id":"ep","user_id":7,"time":180,"is_watched":false}]""";
        assert (yield f.engine.sync_now ());
        assert (f.library.positions.get_position (42, 1) == 180);
        f.cleanup ();
    }
}

private class ReceiptThenRemoteEditCase : EngineCase {
    public override async void run () throws Error {
        foreach (var target in new string[] {"favorite", "collection", "progress"}) {
            var f = new SyncFixture (false);
            yield f.login ();
            f.mark_reindexed ();
            f.engine.pause ();
            f.server.stateful_favorites = true;
            f.server.stateful_collections = true;
            f.server.collections_json = """[[42,"PLANNED"]]""";
            f.server.timecodes_json = """[["ep",10,false]]""";
            f.library.episode_index.save (new Kitsune.EpisodeIndexSnapshot (
                {"ep"}, {new Kitsune.EpisodeIndexEntry (42, 1)}));
            assert (yield f.engine.sync_now ());
            f.clock.time += 60;
            if (target == "favorite") { assert (f.library.toggle_favorite (42)); }
            if (target == "collection") { assert (f.library.move_collection (42, "planned", "watching")); }
            if (target == "progress") { assert (f.library.save_position (42, 1, 70, "ep")); }
            f.ops.fail_queue = true;
            f.engine.resume ();
            assert (!yield f.engine.drain_ready ());
            assert (f.queue.size == 1);
            f.ops.fail_queue = false;
            f.clock.time += 60;
            // Another device makes a new edit after the confirmed write.
            f.server.favorites_json = "[]";
            f.server.collections_json = """[[42,"WATCHED"]]""";
            f.server.timecodes_json = """[["ep",30,false]]""";
            f.recreate_engine ();
            f.engine.set_user_id (7);
            assert (yield f.engine.drain_ready ());
            assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == (target == "favorite" ? 1 : 0));
            assert (f.server.count_path ("POST", "/accounts/users/me/collections") == (target == "collection" ? 1 : 0));
            assert (f.server.count_path ("POST", PROGRESS_ENDPOINT) == (target == "progress" ? 1 : 0));
            assert (f.queue.size == 0 && !f.library.is_favorited (42));
            assert (f.library.positions.get_position (42, 1) == 30);
            assert (f.library.tags_snapshot ().find ("watched").contains_release (42));
            f.cleanup ();
        }
    }
}

// Both a full pull and a guarded DELETE can settle intent without a POST.
// A newer edit on the other device must survive an interrupted queue clear.
private class MembershipReadReceiptCase : EngineCase {
    public override async void run () throws Error {
        foreach (bool preflight in new bool[] { true, false }) {
            var f = new SyncFixture (false);
            yield f.login ();
            f.mark_reindexed ();
            f.engine.pause ();
            f.server.collections_json = """[[42,"PLANNED"]]""";
            assert (yield f.engine.sync_now ());
            if (preflight) {
                assert (f.library.set_membership ("planned", 42, false));
                f.server.collections_json = """[[42,"WATCHED"]]""";
                f.engine.resume ();
            } else {
                assert (f.library.toggle_favorite (42));
                f.server.favorites_json = "[42]";
            }
            f.ops.fail_queue = true;
            if (preflight) {
                assert (!yield f.engine.drain_ready ());
            } else {
                assert (!yield f.engine.sync_now ());
            }
            assert (f.queue.size == 1);
            f.ops.fail_queue = false;
            f.server.favorites_json = "[]";
            f.server.collections_json = """[[42,"PLANNED"]]""";
            f.recreate_engine ();
            f.engine.set_user_id (7);
            assert (yield f.engine.drain_ready ());
            assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 0);
            assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 0);
            assert (f.queue.size == 0 && !f.library.is_favorited (42));
            assert (f.library.tags_snapshot ().find ("planned").contains_release (42));
            f.cleanup ();
        }
    }
}

private class FailedReceiptMirrorCase : EngineCase {
    public override async void run () throws Error {
        foreach (bool changed in new bool[] {false, true}) {
            var f = new SyncFixture (false);
            yield f.login ();
            f.mark_reindexed ();
            f.server.stateful_favorites = true;
            assert (yield f.engine.sync_now ());
            f.ops.fail_tags = true;
            assert (!f.library.toggle_favorite (42));
            assert (!yield f.engine.drain_ready ());
            assert (f.queue.size == 1 && !f.library.is_favorited (42));
            assert (f.server.favorites_json == "[42]");
            if (!changed) {
                assert (!yield f.engine.drain_ready ());
                assert (f.queue.size == 1 && !f.library.is_favorited (42));
            }
            f.ops.fail_tags = false;
            if (changed) {
                f.server.favorites_json = "[]";
            }
            assert (yield f.engine.drain_ready ());
            assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 1);
            assert (f.server.count_path ("DELETE", "/accounts/users/me/favorites") == 0);
            assert (f.queue.size == 0 && f.library.is_favorited (42) == !changed);
            f.cleanup ();
        }
    }
}

// A preflight may be the first remote observation of this release. A
// failed subsequent GET must not replace that observation with a DELETE.
private class PreflightWithoutBaselineCase : EngineCase {
    public override async void run () throws Error {
        foreach (bool tags in new bool[] {false, true}) {
            var f = new SyncFixture (false);
            yield f.login ();
            f.mark_reindexed ();
            f.engine.pause ();
            assert (f.library.apply_server_membership ("planned", 42, true));
            assert (f.library.set_membership ("planned", 42, false));
            f.server.collections_json = """[[42,"WATCHED"]]""";
            f.ops.fail_tags = tags;
            f.ops.fail_queue = !tags;
            f.engine.resume ();
            assert (!yield f.engine.drain_ready ());
            assert (f.queue.size == 1);
            f.ops.fail_tags = f.ops.fail_queue = false;
            f.server.get_status_overrides["/accounts/users/me/collections/ids"] = 503;
            f.recreate_engine ();
            f.engine.set_user_id (7);
            assert (!yield f.engine.drain_ready ());
            assert (f.queue.size == 0);
            assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 0);
            assert (f.library.tags_snapshot ().find ("watched").contains_release (42));
            f.cleanup ();
        }
    }
}

internal void register_recovery_cases () {
    Test.add_func ("/net/recovery/no-baseline-receipt", () => { new PreflightWithoutBaselineCase ().execute (); });
    Test.add_func ("/net/recovery/receipt-mirror", () => { new FailedReceiptMirrorCase ().execute (); });
    Test.add_func ("/net/recovery/receipt-read", () => { new MembershipReadReceiptCase ().execute (); });
    Test.add_func ("/net/recovery/receipt-then-edit", () => { new ReceiptThenRemoteEditCase ().execute (); });
    Test.add_func ("/net/recovery/timecode-owner", () => { new ForeignTimecodeCase ().execute (); });
    Test.add_func ("/net/recovery/guest-empty-baseline", () => { new GuestEmptyBaselineCase ().execute (); });
    Test.add_func ("/net/recovery/guest-previous-baseline", () => { new GuestPreviousBaselineCase ().execute (); });
    Test.add_func ("/net/recovery/in-flight-undo", () => { new InFlightUndoCase ().execute (); });
    Test.add_func ("/net/recovery/interrupted-tag-mirror", () => { new InterruptedTagMirrorCase ().execute (); });
    Test.add_func ("/net/recovery/local-favorite", () => { new LocalFavoriteCase ().execute (); });
    Test.add_func ("/net/recovery/lost-baseline", () => { new LostBaselineCase ().execute (); });
    Test.add_func ("/net/recovery/undo-failed-ack", () => { new UndoFailedAckCase ().execute (); });
    Test.add_func ("/net/recovery/replay-favorite", () => { new ReplayFavoriteCase ().execute (); });
    Test.add_func ("/net/recovery/interrupted-progress", () => { new InterruptedProgressCase ().execute (); });
    Test.add_func ("/net/recovery/restart-undo", () => { new RestartUndoCase ().execute (); });
    Test.add_func ("/net/recovery/restart-chain-edit", () => { new RestartChainEditCase ().execute (); });
    Test.add_func ("/net/recovery/history-reorder", () => { new HistoryReorderCase ().execute (); });
    Test.add_func ("/net/recovery/concurrent-new-episode", () => { new ConcurrentNewEpisodeCase ().execute (); });
    Test.add_func ("/net/recovery/broken-payload", () => { new BrokenPayloadCase ().execute (); });
    Test.add_func ("/net/recovery/duplicate-id", () => { new DuplicateIdCase ().execute (); });
    Test.add_func ("/net/recovery/invalid-receipt", () => { new InvalidReceiptCase ().execute (); });
    Test.add_func ("/net/recovery/switched-pull", () => { new SwitchedPullCase ().execute (); });
    Test.add_func ("/net/recovery/changed-pull", () => { new ChangedPullCase ().execute (); });
    Test.add_func ("/net/recovery/guest-partial", () => { new GuestPartialCase ().execute (); });
    Test.add_func ("/net/recovery/guest-timestamp", () => { new GuestTimestampCase ().execute (); });
    Test.add_func ("/net/recovery/guest-merge-partial", () => { new GuestMergePartialCase ().execute (); });
    Test.add_func ("/net/recovery/guest-membership-retry", () => { new GuestMembershipRetryCase ().execute (); });
}
