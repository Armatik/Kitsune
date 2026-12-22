// SPDX-License-Identifier: GPL-3.0-or-later

// The DELETE endpoint only takes a release ID. A malformed status list
// must never authorize removal of a different collection after a retry.
private class AmbiguousCollectionCase : EngineCase {
    public override async void run () throws Error {
        foreach (var source in new string[] {"sync", "reset", "reindex", "counts", "malformed"}) {
            var f = new SyncFixture (false);
            yield f.login ();
            f.mark_reindexed ();
            f.engine.pause ();
            f.server.collections_json = """[[42,"WATCHING"]]""";
            assert (yield f.engine.sync_now ());
            assert (f.library.set_membership ("watching", 42, false));
            f.server.collections_json = """[[42,"WATCHING"],[42,"WATCHED"]]""";
            switch (source) {
            case "reset":
                assert (!yield f.engine.reset_local_data ());
                break;
            case "reindex":
                assert (!yield f.engine.reindex_library ());
                break;
            case "counts":
                assert ((yield f.engine.fetch_server_counts ()) == null);
                break;
            case "malformed":
                f.server.collections_json = """[[42,"WATCHING"],[42]]""";
                assert (!yield f.engine.pull_from_server ());
                break;
            default:
                assert (!yield f.engine.sync_now ());
                break;
            }
            assert (f.engine.collections_paused && f.queue.size == 1);
            f.engine.resume ();
            yield f.engine.drain_ready ();
            assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 0);
            assert (f.queue.size == 1);

            // An unambiguous resource may still drain independently.
            assert (f.library.toggle_favorite (43));
            assert (yield f.engine.drain_ready ());
            assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 1);
            assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 0);
            assert (f.queue.size == 1);
            f.engine.pause ();
            f.server.favorites_json = "[43]";
            f.server.collections_json = """[[42,"WATCHING"]]""";
            assert (yield f.engine.sync_now ());
            assert (!f.engine.collections_paused);
            f.engine.resume ();
            assert (yield f.engine.drain_ready ());
            assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 1);
            assert (f.queue.size == 0);
            f.cleanup ();
        }
    }
}

// Removing WATCHING from a release must not delete WATCHED if the user
// has since moved the same release to that collection on another device.
private class ConcurrentCollectionRemovalCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.collections_json = """[[42,"WATCHING"]]""";
        assert (yield f.engine.sync_now ());
        assert (f.library.set_membership ("watching", 42, false));
        f.server.collections_json = """[[42,"WATCHING"],[42,"WATCHED"]]""";
        assert (!yield f.engine.sync_now ());
        assert (f.engine.collections_paused && f.queue.size == 1);
        f.server.collections_json = """[[42,"WATCHED"]]""";
        assert (yield f.engine.sync_now ());
        assert (!f.engine.collections_paused && f.engine.conflicts == 1);
        assert (f.queue.size == 0 && f.library.tags_snapshot ().find ("watched").contains_release (42));
        f.engine.resume ();
        yield f.engine.drain_ready ();
        assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 0);
        f.cleanup ();
    }
}

private class InterruptedRemovalCase : EngineCase {
    public override async void run () throws Error {
        foreach (var target in new string[] {"tags", "queue"}) {
            var f = new SyncFixture (false);
            yield f.login ();
            f.mark_reindexed ();
            f.engine.pause ();
            f.server.collections_json = """[[42,"WATCHING"]]""";
            assert (yield f.engine.sync_now ());
            assert (f.library.set_membership ("watching", 42, false));
            f.server.collections_json = """[[42,"WATCHED"]]""";
            // The new snapshot reaches disk before the tag mirror or receipt.
            f.ops.fail_tags = target == "tags";
            f.ops.fail_queue = target == "queue";
            assert (!yield f.engine.sync_now ());
            assert (f.queue.size == 1);
            f.ops.fail_tags = f.ops.fail_queue = false;
            f.recreate_engine ();
            f.engine.set_user_id (7);
            assert (yield f.engine.drain_ready ());
            assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 0);
            assert (f.queue.size == 0 && f.library.tags_snapshot ().find ("watched").contains_release (42));
            f.cleanup ();
        }
    }
}

private class LocalMoveThenRemovalCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.collections_json = """[[42,"PLANNED"],[43,"PLANNED"]]""";
        assert (yield f.engine.sync_now ());
        assert (f.library.move_collection (42, "planned", "watching"));
        assert (f.library.set_membership ("watching", 43, true));
        for (int id = 42; id <= 43; id++) {
            assert (f.library.set_membership ("watching", id, false));
        }
        f.recreate_engine ();
        f.engine.set_user_id (7);
        assert (yield f.engine.drain_ready ());
        assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 0);
        assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 2);
        assert (f.queue.size == 0 && f.library.tags_snapshot ().find ("planned").get_releases ().length == 0);
        f.cleanup ();
    }
}

private class FailedResetPauseCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.collections_json = """[[42,"WATCHING"]]""";
        assert (yield f.engine.sync_now ());
        assert (f.library.set_membership ("watching", 42, false));
        f.server.collections_json = """[[42,"WATCHING"],[42,"WATCHED"]]""";
        assert (!yield f.engine.sync_now ());
        assert (f.engine.collections_paused);
        f.server.collections_json = """[[42,"WATCHED"]]""";
        f.server.history_pages = {history_page (1, 1, 1, history_row (42))};
        f.ops.fail_positions = true;
        assert (!yield f.engine.reset_local_data ());
        f.ops.fail_positions = false;
        assert (f.engine.collections_paused && f.queue.size == 1);
        assert (!f.library.tags_snapshot ().find ("watched").contains_release (42));
        f.server.releases["42"] = """{"id":42,"episodes":[]}""";
        assert (yield f.engine.reset_local_data ());
        assert (!f.engine.collections_paused && f.queue.size == 0);
        f.cleanup ();
    }
}

// A normal online drain can run well before the next five-minute pull.
// Refresh the unscoped DELETE targets together, even on a healthy network.
private class OnlineRemovalCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.collections_json = """[[42,"WATCHING"],[43,"WATCHING"],[44,"WATCHING"],[45,"WATCHING"],[46,"PLANNED"]]""";
        assert (yield f.engine.sync_now ());
        for (int id = 42; id <= 45; id++) {
            assert (f.library.set_membership ("watching", id, false));
        }
        // 42 moved, 43 was already removed. Only 44 and 45 still match.
        f.server.collections_json = """[[42,"WATCHED"],[44,"WATCHING"],[45,"WATCHING"]]""";
        f.engine.resume ();
        assert (yield f.engine.drain_ready ());
        assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 2);
        foreach (var request in f.server.requests) {
            if (request.method == "DELETE") {
                assert (request.body.contains ("\"release_id\":44") || request.body.contains ("\"release_id\":45"));
            }
        }
        assert (f.server.count_path ("GET", "/accounts/users/me/collections/ids") == 2);
        assert (f.queue.size == 0 && f.engine.conflicts == 1);
        assert (f.library.tags_snapshot ().find ("watched").contains_release (42));
        assert (f.library.tags_snapshot ().find ("watching").get_releases ().length == 0);
        // Preflight must not turn a missing unrelated row into a deletion.
        assert (f.library.tags_snapshot ().find ("planned").contains_release (46));
        f.cleanup ();
    }
}

// A successful HTTP exchange may still return the old list. Verify
// the affected ID before acknowledging any user edit on disk.
private class MembershipReceiptCase : EngineCase {
    public override async void run () throws Error {
        foreach (var tag in new string[] {"watching", "favorites"}) {
            foreach (bool adding in new bool[] {true, false}) {
                var f = new SyncFixture (false);
                yield f.login ();
                f.mark_reindexed ();
                f.engine.pause ();
                bool favorite = tag == "favorites";
                string with_id = favorite ? "[42]" : """[[42,"WATCHING"]]""";
                string before = adding ? "[]" : with_id;
                string after = adding ? with_id : "[]";
                if (favorite) { f.server.favorites_json = before; }
                else { f.server.collections_json = before; }
                assert (yield f.engine.sync_now ());
                assert (f.library.set_membership (tag, 42, adding));
                f.server.mutation_status = 200;
                f.server.membership_receipt = before;
                f.engine.resume ();
                assert (!yield f.engine.drain_ready ());
                assert (f.queue.size == 1 && f.engine.queue_has_errors);
                assert (f.library.tags_snapshot ().find (tag).contains_release (42) == adding);
                // The next read confirms the delayed write. It must not be sent twice.
                if (favorite) { f.server.favorites_json = after; }
                else { f.server.collections_json = after; }
                f.clock.time += 11;
                assert (yield f.engine.drain_ready ());
                assert (f.queue.size == 0);
                assert (f.server.count_path (adding ? "POST" : "DELETE", favorite ?
                    "/accounts/users/me/favorites" : "/accounts/users/me/collections") == 1);
                f.cleanup ();
            }
        }
    }
}

private class DistinctServerCountsCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.server.favorites_json = "[43,43,44]";
        f.server.collections_json = """[[42,"WATCHING"],[42,"WATCHING"],[43,"WATCHED"]]""";
        var totals = yield f.engine.fetch_server_counts ();
        assert (totals != null && totals.favorites == 2);
        assert (totals.collections["watching"] == 1 && totals.collections["watched"] == 1);
        f.cleanup ();
    }
}

// A successful DELETE can return a more recent status for a different
// release. The receipt supersedes the earlier shared GET for that release.
private class NewerCollectionReceiptCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.collections_json = """[[42,"WATCHING"],[43,"WATCHING"]]""";
        assert (yield f.engine.sync_now ());
        assert (f.library.set_membership ("watching", 42, false));
        assert (f.library.set_membership ("watching", 43, false));
        f.server.mutation_status = 200;
        f.server.membership_receipt = """[[43,"WATCHED"]]""";
        f.engine.resume ();
        assert (yield f.engine.drain_ready ());
        assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 1);
        assert (f.server.count_path ("GET", "/accounts/users/me/collections/ids") == 2);
        assert (f.library.tags_snapshot ().find ("watched").contains_release (43));
        assert (f.queue.size == 0 && f.engine.conflicts == 1);
        f.cleanup ();
    }
}

// A preflight GET cannot reserve a queued removal. User edits and
// session replacement during the read supersede the original operation.
private class RemovalDuringReadCase : EngineCase {
    public override async void run () throws Error {
        foreach (var action in new string[] {"move", "token", "invalid", "temporary"}) {
            var f = new SyncFixture (false);
            yield f.login ();
            f.mark_reindexed ();
            f.engine.pause ();
            f.server.collections_json = """[[42,"PLANNED"]]""";
            assert (yield f.engine.sync_now ());
            assert (f.library.set_membership ("planned", 42, false));
            string path = "/accounts/users/me/collections/ids";
            f.server.hold_get_path = path;
            f.engine.resume ();
            bool done = false;
            bool ok = false;
            f.engine.drain_ready.begin ((obj, result) => {
                ok = f.engine.drain_ready.end (result);
                done = true;
            });
            yield wait_until (() => f.server.count_path ("GET", path) == 2);
            switch (action) {
                case "move":
                    assert (f.library.set_membership ("watched", 42, true));
                    break;
                case "token":
                    f.transport.token = "new-fixture";
                    break;
                case "invalid":
                    f.server.collections_json = """[[42,"WATCHING"],[42,"PLANNED"]]""";
                    break;
                case "temporary":
                    f.server.get_status_overrides[path] = 503;
                    break;
            }
            f.server.release_delayed ();
            yield wait_until (() => done);
            assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 0);
            assert (f.engine.collections_paused == (action == "invalid"));
            assert (ok == (action == "move"));
            assert (f.queue.size == (ok ? 0 : 1));
            if (ok) {
                assert (f.library.tags_snapshot ().find ("watched").contains_release (42));
                assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 1);
            }
            f.cleanup ();
        }
    }
}

// Replay the response shapes described in NET.md with synthetic IDs.
// A move is one POST. Restore the original status after deletion and
// confirm it with an independent GET on a later pull.
private class MembershipRoundTripCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        string initial = """[[40,"PLANNED"],[41,"PLANNED"],[42,"PLANNED"]]""";
        string moved = """[[40,"PLANNED"],[41,"PLANNED"],[42,"WATCHED"]]""";
        string removed = """[[40,"PLANNED"],[41,"PLANNED"]]""";
        f.server.collections_json = initial;
        f.server.favorites_json = "[42]";
        assert (yield f.engine.sync_now ());
        f.server.mutation_status = 200;
        f.engine.resume ();
        assert (f.library.move_collection (42, "planned", "watched"));
        f.server.membership_receipt = moved;
        assert (yield f.engine.drain_ready ());
        f.server.collections_json = moved;
        assert (yield f.engine.sync_now ());
        assert (f.library.tags_snapshot ().find ("watched").contains_release (42));
        assert (!f.library.tags_snapshot ().find ("planned").contains_release (42));
        assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 0);
        assert (f.library.set_membership ("watched", 42, false));
        f.server.membership_receipt = removed;
        assert (yield f.engine.drain_ready ());
        f.server.collections_json = removed;
        assert (yield f.engine.sync_now ());
        assert (!f.library.tags_snapshot ().find ("watched").contains_release (42));
        assert (f.library.set_membership ("planned", 42, true));
        f.server.membership_receipt = initial;
        assert (yield f.engine.drain_ready ());
        f.server.collections_json = initial;
        assert (yield f.engine.sync_now ());
        var tags = f.library.tags_snapshot ();
        assert (tags.find ("planned").get_releases ().length == 3 && tags.is_favorited (42));
        assert (tags.find ("planned").contains_release (42));
        assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 2);
        assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 1);
        assert (f.queue.size == 0 && f.engine.conflicts == 0);
        f.cleanup ();
    }
}

// set_membership emits a removal and an addition per transition. The
// original server status must survive both transitions and a restart.
private class MoreThanOneMoveCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.collections_json = """[[42,"PLANNED"]]""";
        assert (yield f.engine.sync_now ());
        assert (f.library.set_membership ("watching", 42, true));
        assert (f.library.set_membership ("watched", 42, true));
        assert (f.library.set_membership ("watched", 42, false));
        f.recreate_engine ();
        f.engine.set_user_id (7);
        assert (yield f.engine.drain_ready ());
        assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 1);
        assert (!f.library.tags_snapshot ().find ("planned").contains_release (42));
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

// A response showing the old status cannot erase the original source.
private class RejectedMoveThenRemovalCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.collections_json = """[[42,"PLANNED"]]""";
        assert (yield f.engine.sync_now ());
        assert (f.library.move_collection (42, "planned", "watching"));
        f.engine.resume ();
        f.server.mutation_status = 200;
        f.server.membership_receipt = f.server.collections_json;
        assert (!yield f.engine.drain_ready ());
        f.engine.pause ();
        assert (f.library.set_membership ("watching", 42, false));
        f.server.mutation_status = 204;
        f.server.membership_receipt = null;
        f.clock.time += 11;
        f.engine.resume ();
        assert (yield f.engine.drain_ready ());
        assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 1);
        assert (!f.library.tags_snapshot ().find ("planned").contains_release (42));
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

// After interruption the first move may have reached the server. A later
// unsent destination chosen on another device must remain untouched.
private class InterruptedMoveChainCase : EngineCase {
    public override async void run () throws Error {
        foreach (var remote in new string[] {"PLANNED", "WATCHING", "POSTPONED"}) {
            var f = new SyncFixture (false);
            yield f.login ();
            f.mark_reindexed ();
            f.engine.pause ();
            f.server.collections_json = """[[42,"PLANNED"]]""";
            assert (yield f.engine.sync_now ());
            assert (f.library.move_collection (42, "planned", "watching"));
            f.queue.mark_in_flight (stored_ops (f)[0].id);
            assert (f.library.move_collection (42, "watching", "postponed"));
            assert (f.library.move_collection (42, "postponed", "watched"));
            assert (f.library.set_membership ("watched", 42, false));
            assert (stored_ops (f).length == 2);
            f.server.collections_json = """[[42,"%s"]]""".printf (remote);
            f.recreate_engine ();
            f.engine.set_user_id (7);
            assert (yield f.engine.drain_ready ());
            bool preserve = remote == "POSTPONED";
            assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == (preserve ? 0 : 1));
            assert (f.library.tags_snapshot ().find ("postponed").contains_release (42) == preserve);
            assert (f.queue.size == 0);
            f.cleanup ();
        }
    }
}

private void assert_single_status (SyncFixture f, string? expected, int release_id = 42) {
    var tags = f.library.tags_snapshot ();
    foreach (var definition in Kitsune.CollectionRegistry.all ()) {
        assert (tags.find (definition.tag_id).contains_release (release_id) == (expected == definition.tag_id));
    }
}

// One endpoint shared by two clients with independent tags, checkpoints
// and operation queues. Exercise both light and manual synchronization.
private class SiteCollectionMoveCase : EngineCase {
    public override async void run () throws Error {
        var site = new SyncFixture (false);
        var app = new SyncFixture (false, 10000, 2000, site.server);
        var server = site.server;
        server.stateful_collections = true;
        server.collections_json = """[[42,"ABANDONED"]]""";
        server.favorites_json = "[42]";
        server.releases["42"] = """{"id":42,"episodes":[]}""";
        foreach (var client in new SyncFixture[] {site, app}) {
            yield client.login ();
            client.mark_reindexed ();
            assert (yield client.engine.sync_now ());
            assert_single_status (client, "abandoned");
        }
        var custom = app.library.create_tag ("Local", "emoji", "x");
        assert (app.library.set_membership (custom.id, 42, true));
        assert (site.library.move_collection (42, "abandoned", "watched"));
        assert (yield site.engine.drain_ready ());
        assert (server.collections_json == """[[42,"WATCHED"]]""");
        assert_single_status (app, "abandoned");
        app.clock.time += 300;
        assert (yield app.engine.pull_from_server ());
        assert_single_status (app, "watched");
        assert (app.engine.last_light == app.clock.time);
        assert (site.library.move_collection (42, "watched", "watching"));
        assert (yield site.engine.drain_ready ());
        assert (yield app.engine.sync_now ());
        assert_single_status (app, "watching");
        assert (app.library.move_collection (42, "watching", "abandoned"));
        assert (yield app.engine.drain_ready ());
        assert (yield site.engine.sync_now ());
        assert_single_status (site, "abandoned");
        assert (site.library.set_membership ("abandoned", 42, false));
        assert (yield site.engine.drain_ready ());
        assert (server.collections_json == "[]");
        app.recreate_engine ();
        app.engine.set_user_id (7);
        assert (yield app.engine.sync_now ());
        assert (yield app.engine.pull_from_server ());
        assert_single_status (app, null);
        assert (app.library.is_favorited (42));
        assert (app.library.tags_snapshot ().find (custom.id).contains_release (42));
        assert (server.count_path ("POST", "/accounts/users/me/collections") == 3);
        assert (server.count_path ("DELETE", "/accounts/users/me/collections") == 1);
        assert (site.queue.size == 0 && app.queue.size == 0 && app.engine.conflicts == 0);
        app.cleanup ();
        site.cleanup ();
    }
}

private class TwoCollectionChoicesCase : EngineCase {
    public override async void run () throws Error {
        foreach (var change in new string[] {"move", "remove", "remove-old"}) {
            var site = new SyncFixture (false);
            var app = new SyncFixture (false, 10000, 2000, site.server);
            var server = site.server;
            server.stateful_collections = true;
            server.collections_json = """[[42,"ABANDONED"]]""";
            server.releases["42"] = """{"id":42,"episodes":[]}""";
            foreach (var client in new SyncFixture[] {site, app}) {
                yield client.login ();
                client.mark_reindexed ();
                assert (yield client.engine.sync_now ());
            }
            app.engine.pause ();
            if (change == "remove-old") {
                assert (app.library.set_membership ("abandoned", 42, false));
            } else {
                assert (app.library.move_collection (42, "abandoned", "watching"));
            }
            if (change == "remove") {
                assert (site.library.set_membership ("abandoned", 42, false));
            } else {
                assert (site.library.move_collection (42, "abandoned", "watched"));
            }
            assert (yield site.engine.drain_ready ());
            assert (yield app.engine.pull_from_server ());
            string winner = change == "remove-old" ? "watched" : "watching";
            assert_single_status (app, winner);
            assert (app.engine.conflicts == 1);
            app.engine.resume ();
            if (change != "remove-old") {
                assert (yield app.engine.drain_ready ());
            }
            assert (yield site.engine.sync_now ());
            assert (yield app.engine.sync_now ());
            assert_single_status (site, winner);
            assert_single_status (app, winner);
            assert (app.queue.size == 0 && site.queue.size == 0);
            assert (server.count_path ("DELETE", "/accounts/users/me/collections") == (change == "remove" ? 1 : 0));
            app.cleanup ();
            site.cleanup ();
        }
    }
}

private class FirstCollectionMergeCase : EngineCase {
    public override async void run () throws Error {
        foreach (var remote in new string[] {"WATCHED", "WATCHING", ""}) {
            var f = new SyncFixture (false);
            assert (f.library.set_membership ("abandoned", 42, true));
            f.server.collections_json = remote == "" ? "[]" : """[[42,"%s"]]""".printf (remote);
            yield f.login ();
            f.engine.pause ();
            f.mark_reindexed ();
            assert (f.engine.awaiting_import);
            assert (yield f.engine.initial_sync (Kitsune.MergeStrategy.MERGE));
            assert_single_status (f, remote == "" ? "abandoned" : Kitsune.CollectionRegistry.tag_for_type (remote));
            assert (f.queue.size == (remote == "" ? 1 : 0));
            f.cleanup ();
        }
    }
}

// Old clients can leave two local tags for a single release. Never
// mistake registry order for the user's most recent choice.
private class LegacyDuplicateCollectionCase : EngineCase {
    public override async void run () throws Error {
        foreach (var remote in new string[] {"WATCHING", "ABANDONED"}) {
            var f = new SyncFixture (false);
            yield f.login ();
            f.engine.pause ();
            f.mark_reindexed ();
            f.server.collections_json = """[[42,"%s"]]""".printf (remote);
            assert (yield f.engine.sync_now ());
            string extra = remote == "WATCHING" ? "abandoned" : "watching";
            f.library.tags_store.save (f.library.tags_snapshot ().add_release (extra, 42));
            assert (yield f.engine.sync_now ());
            assert_single_status (f, Kitsune.CollectionRegistry.tag_for_type (remote));
            assert (f.queue.size == 0 && f.engine.conflicts == 1);
            // A deliberate local choice also resolves both stale tags.
            f.library.tags_store.save (f.library.tags_snapshot ().add_release (extra, 42));
            assert (f.library.move_collection (42, "watching", "watched"));
            assert_single_status (f, "watched");
            assert (yield f.engine.pull_from_server ());
            assert_single_status (f, "watched");
            assert (f.queue.size == 1);
            f.cleanup ();
        }
    }
}

// Cover all five statuses and absence in either direction in one pull.
// A later full sync must not echo any of these site-only edits.
private class CollectionMatrixCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        string[] statuses = {""};
        foreach (var item in Kitsune.CollectionRegistry.all ()) {
            statuses += item.api_type;
        }
        int id = 100;
        string[] before = {};
        string[] after = {};
        foreach (string from in statuses) {
            foreach (string to in statuses) {
                if (from != "") { before += """[%d,"%s"]""".printf (id, from); }
                if (to != "") { after += """[%d,"%s"]""".printf (id, to); }
                f.server.releases[id.to_string ()] = """{"id":%d,"episodes":[]}""".printf (id);
                id++;
            }
        }
        f.server.collections_json = "[" + string.joinv (",", before) + "]";
        assert (yield f.engine.sync_now ());
        f.server.collections_json = "[" + string.joinv (",", after) + "]";
        f.clock.time += 300;
        assert (yield f.engine.pull_from_server ());
        assert (yield f.engine.sync_now ());
        id = 100;
        foreach (string from in statuses) {
            foreach (string to in statuses) {
                assert_single_status (f, Kitsune.CollectionRegistry.tag_for_type (to), id++);
            }
        }
        assert (id == 136);
        assert (f.queue.size == 0 && f.engine.conflicts == 0);
        f.engine.resume ();
        assert (!yield f.engine.drain_ready ());
        assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 0);
        assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 0);
        f.cleanup ();
    }
}

internal void register_membership_cases () {
    Test.add_func ("/net/membership/site-matrix", () => { new CollectionMatrixCase ().execute (); });
    Test.add_func ("/net/membership/site-move", () => { new SiteCollectionMoveCase ().execute (); });
    Test.add_func ("/net/membership/two-choices", () => { new TwoCollectionChoicesCase ().execute (); });
    Test.add_func ("/net/membership/first-merge", () => { new FirstCollectionMergeCase ().execute (); });
    Test.add_func ("/net/membership/legacy-duplicate", () => { new LegacyDuplicateCollectionCase ().execute (); });
    Test.add_func ("/net/membership/multi-move", () => { new MoreThanOneMoveCase ().execute (); });
    Test.add_func ("/net/membership/rejected-move", () => { new RejectedMoveThenRemovalCase ().execute (); });
    Test.add_func ("/net/membership/interrupted-move-chain", () => { new InterruptedMoveChainCase ().execute (); });
    Test.add_func ("/net/membership/newer-receipt", () => { new NewerCollectionReceiptCase ().execute (); });
    Test.add_func ("/net/membership/round-trip", () => { new MembershipRoundTripCase ().execute (); });
    Test.add_func ("/net/membership/change-during-read", () => { new RemovalDuringReadCase ().execute (); });
    Test.add_func ("/net/membership/membership-receipt", () => { new MembershipReceiptCase ().execute (); });
    Test.add_func ("/net/membership/interrupted-removal", () => { new InterruptedRemovalCase ().execute (); });
    Test.add_func ("/net/membership/move-then-remove", () => { new LocalMoveThenRemovalCase ().execute (); });
    Test.add_func ("/net/membership/failed-reset-pause", () => { new FailedResetPauseCase ().execute (); });
    Test.add_func ("/net/membership/online-removal", () => { new OnlineRemovalCase ().execute (); });
    Test.add_func ("/net/membership/moved-before-removal", () => { new ConcurrentCollectionRemovalCase ().execute (); });
    Test.add_func ("/net/membership/ambiguous-collection", () => { new AmbiguousCollectionCase ().execute (); });
    Test.add_func ("/net/membership/distinct-counts", () => { new DistinctServerCountsCase ().execute (); });
}
