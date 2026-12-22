// SPDX-License-Identifier: GPL-3.0-or-later

private Kitsune.Release one_episode_title () {
    var release = new Kitsune.Release () { id = 42 };
    release.episodes_total = 1;
    return release;
}

// A site edit can land between the last pull and a watch event or idle
// scan. Exercise the immediate, pull-first and restored queue paths.
private class StaleAutoCollectionCase : EngineCase {
    public override async void run () throws Error {
        foreach (var event in new string[] {"idle", "completion", "first", "removed", "already"}) {
            foreach (var mode in new string[] {"online", "pull", "restart"}) {
                var f = new SyncFixture ();
                yield f.login ();
                f.mark_reindexed ();
                f.engine.pause ();
                f.server.favorites_json = "[42]";
                f.server.collections_json = event == "first" ? "[]" : """[[42,"WATCHING"]]""";
                assert (yield f.engine.sync_now ());
                var custom = f.library.create_tag ("Custom", "emoji", "x");
                assert (custom != null && f.library.set_membership (custom.id, 42, true));
                string remote = event == "idle" || event == "already" ? "WATCHED" : "ABANDONED";
                f.server.collections_json = event == "removed" ? "[]" : """[[42,"%s"]]""".printf (remote);
                if (event == "idle") {
                    f.settings.set_boolean ("auto-collections-idle-scan", true);
                    f.library.positions.save_position (42, 1, 23, "episode");
                    var moves = f.library.run_idle_scan (f.clock.time + 190 * 86400.0);
                    assert (moves.length == 1 && moves[0].to_tag == "abandoned");
                } else if (event == "first") {
                    assert (f.library.save_position (42, 1, 23, "episode"));
                } else {
                    assert (f.library.mark_completed (42, 1, "episode", one_episode_title ()));
                }
                var queued = stored_ops (f);
                assert (queued[queued.length - 1].payload.get_object ().get_boolean_member ("automatic"));
                if (mode == "pull") {
                    assert (yield f.engine.sync_now ());
                } else if (mode == "restart") {
                    f.recreate_engine ();
                    f.engine.set_user_id (7);
                }
                f.engine.resume ();
                yield f.engine.drain_ready ();
                var tags = f.library.tags_snapshot ();
                string? expected = event == "removed" ? null : Kitsune.CollectionRegistry.tag_for_type (remote);
                assert (Kitsune.AutoCollections.current_user_collection (42, tags) == expected);
                assert (tags.find (custom.id).contains_release (42) && tags.is_favorited (42));
                assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 0);
                assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 0);
                assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == (event == "idle" ? 0 : 1));
                assert (f.queue.size == 0);
                f.cleanup ();
            }
        }
    }
}

// One GET covers ordinary first watch, automatic completion and a
// one-episode chain from no status straight to WATCHED.
private class ValidAutoCollectionCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.collections_json = """[[42,"WATCHING"]]""";
        assert (yield f.engine.sync_now ());
        assert (f.library.mark_completed (42, 1, "a", one_episode_title ()));
        assert (f.library.save_position (43, 1, 35, "b"));
        var short_title = one_episode_title ();
        short_title.id = 44;
        assert (f.library.mark_completed (44, 1, "c", short_title));
        f.engine.resume ();
        assert (yield f.engine.drain_ready ());
        assert (f.server.count_path ("GET", "/accounts/users/me/collections/ids") == 2);
        assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 3);
        foreach (var request in f.server.requests) {
            if (request.method == "POST" && request.path == "/accounts/users/me/collections") {
                var data = wire_root (request).get_array ().get_object_element (0);
                int64 id = data.get_int_member ("release_id");
                assert (data.get_string_member ("type_of_collection") == (id == 43 ? "WATCHING" : "WATCHED"));
                assert (data.get_size () == 2);
            }
        }
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

// A pending manual status wins in either order. The heuristic should
// neither overwrite it nor promote a later manual edit to an automatic one.
private class ManualAutoCollectionCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.collections_json = """[[43,"WATCHING"]]""";
        assert (yield f.engine.sync_now ());
        assert (f.library.set_membership ("watching", 42, true));
        assert (f.library.mark_completed (42, 1, "a", one_episode_title ()));
        assert (f.library.set_membership ("watching", 43, false));
        assert (f.library.save_position (43, 1, 25, "b"));
        assert (f.library.save_position (44, 1, 35, "c"));
        assert (f.library.move_collection (44, "watching", "planned"));
        var tags = f.library.tags_snapshot ();
        assert (tags.find ("watching").contains_release (42));
        assert (Kitsune.AutoCollections.current_user_collection (43, tags) == null);
        assert (tags.find ("planned").contains_release (44));
        foreach (var op in stored_ops (f)) {
            assert (!op.payload.get_object ().has_member ("automatic"));
        }
        f.server.collections_json = """[[42,"ABANDONED"],[43,"WATCHING"],[44,"ABANDONED"]]""";
        assert (yield f.engine.sync_now ());
        f.engine.resume ();
        assert (yield f.engine.drain_ready ());
        assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 2);
        assert (f.server.count_path ("DELETE", "/accounts/users/me/collections") == 1);
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

// A recent manual status starts a new idle period, even when the most
// recent episode was played long ago. Automatic pausing must not restart it.
private class IdleAfterStatusChangeCase : EngineCase {
    public override async void run () throws Error {
        double day = 86400.0;
        foreach (var tag in new string[] {"watching", "postponed"}) {
            foreach (bool manual in new bool[] {false, true}) {
                var f = new SyncFixture (false);
                yield f.login ();
                f.mark_reindexed ();
                f.server.collections_json = """[[42,"ABANDONED"]]""";
                assert (yield f.engine.sync_now ());
                f.settings.set_boolean ("auto-collections-idle-scan", true);
                f.library.positions.save_position (42, 1, 23, "episode");
                double watched_at = f.clock.time;
                double changed_at = watched_at + 190 * day;
                f.clock.time = changed_at;
                if (manual) {
                    assert (f.library.move_collection (42, "abandoned", tag));
                    assert (yield f.engine.drain_ready ());
                    assert (f.engine.collection_changed_at (42) == changed_at);
                }
                f.server.collections_json = """[[42,"%s"]]""".printf (tag.ascii_up ());
                assert (yield f.engine.sync_now ());
                assert (f.engine.collection_changed_at (42) == changed_at);
                assert (f.library.run_idle_scan (changed_at + 31).length == 0);
                assert (f.library.positions.get_updated_at (42, 1) == watched_at);

                f.recreate_engine ();
                f.engine.set_user_id (7);
                f.clock.time = changed_at + 29 * day;
                assert (yield f.engine.sync_now ());
                assert (f.engine.collection_changed_at (42) == changed_at);
                assert (f.library.run_idle_scan (f.clock.time).length == 0);

                f.clock.time = changed_at + 30 * day;
                var moves = f.library.run_idle_scan (f.clock.time);
                if (tag == "watching") {
                    assert (moves.length == 1 && moves[0].to_tag == "postponed");
                    assert (yield f.engine.drain_ready ());
                    f.server.collections_json = """[[42,"POSTPONED"]]""";
                } else {
                    assert (moves.length == 0);
                }
                f.clock.time = changed_at + 179 * day;
                assert (yield f.engine.sync_now ());
                assert (f.engine.collection_changed_at (42) == changed_at);
                assert (f.library.run_idle_scan (f.clock.time).length == 0);
                f.clock.time = changed_at + 180 * day;
                moves = f.library.run_idle_scan (f.clock.time);
                assert (moves.length == 1 && moves[0].to_tag == "abandoned");
                assert (yield f.engine.drain_ready ());
                assert (f.engine.collection_changed_at (42) == 0);
                assert (f.library.positions.get_updated_at (42, 1) == watched_at);
                f.cleanup ();
            }
        }
    }
}

private class IdleCheckpointCompatibilityCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        var file = f.paths.data_dir.get_child ("sync_snapshot.json");
        var old = """{"version":1,"uid":7,"collections":{"42":"watching"}}""";
        StoreTest.write_file (file, old);
        f.recreate_engine ();
        f.engine.set_user_id (7);
        assert (f.engine.collection_changed_at (42) == 0);
        assert (StoreTest.read_file (file) == old);
        f.server.collections_json = """[[42,"WATCHING"]]""";
        assert (yield f.engine.sync_now ());
        assert (f.engine.collection_changed_at (42) == 0);
        f.server.collections_json = """[[42,"POSTPONED"]]""";
        assert (yield f.engine.sync_now ());
        assert (f.engine.collection_changed_at (42) == f.clock.time);
        f.engine.set_user_id (8);
        assert (f.engine.collection_changed_at (42) == 0);
        var future = """{"version":2,"uid":7,"collection_activity":{"future":"format"}}""";
        StoreTest.write_file (file, future);
        f.engine.set_user_id (7);
        assert (!yield f.engine.sync_now ());
        assert (StoreTest.read_file (file) == future);
        f.cleanup ();
    }
}

private class IdlePreflightCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.collections_json = """[[42,"WATCHING"]]""";
        assert (yield f.engine.sync_now ());
        f.library.positions.save_position (42, 1, 23, "episode");
        f.clock.time += 190 * 86400.0;
        assert (f.library.run_idle_scan (f.clock.time).length == 1);
        f.server.collections_json = """[[42,"POSTPONED"]]""";
        assert (yield f.engine.drain_ready ());
        assert (f.engine.collection_changed_at (42) == f.clock.time);
        f.clock.time += 86400.0;
        assert (f.library.run_idle_scan (f.clock.time).length == 0);
        assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 0);
        f.cleanup ();
    }
}

private class CollectionPreflightFailureCase : EngineCase {
    public override async void run () throws Error {
        foreach (var status in new uint[] {500, 503, 401, 403, 429}) {
            var f = new SyncFixture ();
            yield f.login ();
            f.mark_reindexed ();
            f.engine.pause ();
            assert (yield f.engine.sync_now ());
            string path = "/accounts/users/me/collections/ids";
            f.server.get_status_overrides[path] = status;
            assert (f.library.save_position (42, 1, 23, "episode"));
            assert (f.library.toggle_favorite (43));
            assert (f.library.save_position (44, 1, 35, "another"));
            f.engine.resume ();
            assert (!yield f.engine.drain_ready ());
            assert (f.server.count_path ("GET", path) == 2);
            assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 0);
            int favorites = f.server.count_path ("POST", "/accounts/users/me/favorites");
            int batches = f.server.count_path ("POST", "/accounts/users/me/views/timecodes");
            Test.message ("preflight %u, favorites=%d, progress=%d, queued=%d", status, favorites, batches, f.queue.size);
            if (status >= 500) {
                assert (favorites == 1 && batches == 1 && f.queue.size == 2);
                f.server.get_status_overrides.remove (path);
                f.server.collections_json = """[[42,"ABANDONED"],[44,"WATCHED"]]""";
                assert (yield f.engine.drain_ready ());
                assert (f.server.count_path ("GET", path) == 3);
                assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 0);
                assert (f.queue.size == 0);
            } else {
                assert (favorites == 0 && batches == 0 && f.queue.size == 5);
            }
            f.cleanup ();
        }
    }
}

private class CollectionPreflightBarrierCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture ();
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        assert (yield f.engine.sync_now ());
        // The favorite POST is already uncertain when the collection GET
        // fails. The endpoint-specific fallback must not bypass recovery.
        assert (f.library.toggle_favorite (43));
        assert (f.library.save_position (42, 1, 23, "episode"));
        f.server.mutation_status = 503;
        f.server.get_status_overrides["/accounts/users/me/collections/ids"] = 503;
        f.engine.resume ();
        assert (!yield f.engine.drain_ready ());
        assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 1);
        assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 0);
        assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 0);
        assert (f.queue.size == 3);
        f.cleanup ();
    }
}

private class CollectionPreflightInterruptedCase : EngineCase {
    public override async void run () throws Error {
        foreach (bool rotate in new bool[] {false, true}) {
            var f = new SyncFixture (true, 500, 100);
            yield f.login ();
            f.mark_reindexed ();
            f.engine.pause ();
            assert (yield f.engine.sync_now ());
            assert (f.library.save_position (42, 1, 23, "episode"));
            assert (f.library.toggle_favorite (43));
            string path = "/accounts/users/me/collections/ids";
            f.server.hold_get_path = path;
            f.engine.resume ();
            bool done = false;
            bool drained = true;
            f.engine.drain_ready.begin ((obj, result) => {
                drained = f.engine.drain_ready.end (result);
                done = true;
            });
            yield wait_until (() => f.server.count_path ("GET", path) == 2);
            if (rotate) {
                f.transport.token = "new-fixture";
                f.server.release_delayed ();
            }
            yield wait_until (() => done);
            if (!rotate) {
                f.server.release_delayed ();
                assert (f.transport.offline);
            }
            assert (!drained && f.queue.size == 3);
            assert (f.server.count_path ("POST", "/accounts/users/me/favorites") == 0);
            assert (f.server.count_path ("POST", "/accounts/users/me/collections") == 0);
            assert (f.server.count_path ("POST", "/accounts/users/me/views/timecodes") == 0);
            f.cleanup ();
        }
    }
}

internal void register_auto_collection_cases () {
    Test.add_func ("/net/auto-collection/interrupted-check", () => { new CollectionPreflightInterruptedCase ().execute (); });
    Test.add_func ("/net/auto-collection/recovery-barrier", () => { new CollectionPreflightBarrierCase ().execute (); });
    Test.add_func ("/net/auto-collection/temporary-failure", () => { new CollectionPreflightFailureCase ().execute (); });
    Test.add_func ("/net/auto-collection/idle-preflight", () => { new IdlePreflightCase ().execute (); });
    Test.add_func ("/net/auto-collection/idle-compatibility", () => { new IdleCheckpointCompatibilityCase ().execute (); });
    Test.add_func ("/net/auto-collection/idle-after-sync", () => { new IdleAfterStatusChangeCase ().execute (); });
    Test.add_func ("/net/auto-collection/remote-status", () => { new StaleAutoCollectionCase ().execute (); });
    Test.add_func ("/net/auto-collection/valid-source", () => { new ValidAutoCollectionCase ().execute (); });
    Test.add_func ("/net/auto-collection/manual-priority", () => { new ManualAutoCollectionCase ().execute (); });
}
