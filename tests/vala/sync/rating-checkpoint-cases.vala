// SPDX-License-Identifier: GPL-3.0-or-later

// Restore a large, unordered history. NONE is a valid observation, the most
// recent 20 IDs are chosen by date, and an interrupted manual write outside
// that group remains eligible for a GET even during a light sync.
private class RatingCheckpointCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        var state = new StringBuilder ("""{"version":1,"uid":7,"last_full":500,"titles":{""");
        var ratings = new StringBuilder ("""{"version":1,"uid":7,"entries":[""");
        for (int i = 0; i < 10000; i++) {
            int id = 1 + (i * 7919) % 10000;
            if (i > 0) { state.append (","); }
            state.append_printf (""""%d":{"updated":%d,"watched":%s,"name":"Title %d"}""",
                id, id, id % 2 == 1 ? "true" : "false", id);
            if (id == 1) {
                continue; // An unseen completed title outside the recent group.
            }
            ratings.append_printf ("""{"release":{"id":%d,"name":{"main":"Title %d"}},"score":%s,"updated_at":500,"checked_at":%d},""",
                id, id, id % 2 == 1 ? "7" : "null", id == 10000 ? 900 : 500);
        }
        state.append ("}}");
        ratings.append ("""{"release":{"id":10001,"name":{"main":"Pending"}},"score":null,"requested":6,"updated_at":0,"checked_at":900}]}""");
        StoreTest.write_file (f.paths.data_dir.get_child ("sync_snapshot.json"), state.str);
        StoreTest.write_file (f.paths.data_dir.get_child ("rating_history.json"), ratings.str);
        f.settings.set_int ("last-user-id", 7);
        yield f.login ();
        f.mark_reindexed ();
        assert (f.library.rating_history.state_for (10001) == Kitsune.RatingState.PENDING);
        int64 start = get_monotonic_time ();
        assert (yield f.engine.pull_from_server ());
        int64 ready = get_monotonic_time ();
        assert (f.engine.last_full == 500 && f.engine.last_light == 1000);
        int64 until = get_monotonic_time () + 4000000;
        yield wait_until (() => (f.library.rating_history.score_for (10001) == 6 &&
            f.library.rating_history.score_for (1) == 6) || get_monotonic_time () >= until);
        assert (f.library.rating_history.score_for (10001) == 6);
        assert (f.library.rating_history.score_for (1) == 6);
        assert (f.library.rating_history.state_for (10000) == Kitsune.RatingState.NONE);
        assert (f.library.rating_history.state_for (9980) == Kitsune.RatingState.NONE);
        int total = 0;
        foreach (var request in f.server.requests) {
            if (request.path.has_suffix ("/rating")) {
                assert (request.method == "GET");
                total++;
            }
        }
        assert (total == 21);
        for (int id = 9981; id < 10000; id++) {
            assert (f.server.count_path ("GET", "/anime/releases/%d/rating".printf (id)) == 1);
            assert (f.library.rating_history.score_for (id) == 6);
        }
        Test.message ("10k restored titles: %.1f ms light pull, %.1f ms including %d rating GETs",
            (ready - start) / 1000.0, (get_monotonic_time () - start) / 1000.0, total);
        f.cleanup ();
    }
}

internal void register_rating_checkpoint_cases () {
    Test.add_func ("/net/sync/rating-checkpoint", () => { new RatingCheckpointCase ().execute (); });
}
