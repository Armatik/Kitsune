// SPDX-License-Identifier: GPL-3.0-or-later

private string history_row (int id, int seconds = 40, string fraction = "0") {
    return """{"release_episode_id":"ep-%d","user_id":7,"time":%d,"is_watched":false,
        "updated_at":"2026-01-02T03:04:05.%sZ","release_episode":{"id":"ep-%d","ordinal":1,
        "release":{"id":%d,"name":{"main":"Release %d"}}}}""".printf (id, seconds, fraction, id, id, id);
}

private string history_page (int page, int pages, int total, string entries) {
    return """{"data":[%s],"meta":{"pagination":{"current_page":%d,"total_pages":%d,"total":%d}}}"""
        .printf (entries, page, pages, total);
}

// Shape of the two published pages referenced in NET.md. Keep all
// identifiers, release metadata and progress values synthetic. Adjacent
// rows can have the same timestamp and history can lag behind timecodes.
private class AccountHistoryShapeCase : EngineCase {
    private static string sample (int page, int release, string seconds, string watched) {
        return """{"data":[{"id":%d,"time":%s,"user_id":7,"is_watched":%s,
            "updated_at":"2026-01-02T03:04:05+00:00","release_episode_id":"ep-%d",
            "release_episode":{"id":"ep-%d","ordinal":1,"release_id":%d,
            "release":{"id":%d,"name":{"main":"Example"},"rating":{"average":7,"votes":1,
            "distribution":{"1":0,"2":0,"3":0,"4":0,"5":0,"6":0,"7":1,"8":0,"9":0,"10":0}}}}}],
            "meta":{"pagination":{"current_page":%d,"count":1,"per_page":1,"total_pages":2,
            "total":2,"links":{}}}}""".printf (page, seconds, watched, release, release, release, release, page);
    }

    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.history_pages = {sample (1, 41, "39.5", "false"), sample (2, 42, "92", "true")};
        f.server.timecodes_json = """[["ep-42",92,true],["ep-41",39.5,false]]""";
        assert (yield f.engine.sync_now ());
        assert (f.server.history_requests.length == 2);
        assert (f.library.positions.get_position (41, 1) == 39.5);
        assert (f.library.positions.get_updated_at (41, 1) == 1767323045.0);
        assert (f.library.positions.get_position (42, 1) == -1);
        assert (f.queue.size == 0);
        // The newer value has no timestamp of its own. Never replace
        // it with a stale value from the delayed history index.
        f.server.timecodes_json = """[["ep-42",92,true],["ep-41",50.5,false]]""";
        assert (yield f.engine.pull_from_server ());
        assert (f.library.positions.get_position (41, 1) == 50.5);
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

private class EpisodeZeroHistoryCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        string zero_id = "541343f0-b244-4154-9a4f-2ac0b1c50934";
        string zero = """{"release_episode_id":"%s","time":28,"is_watched":false,
            "release_episode":{"id":"%s","ordinal":0,"release_id":91}}""".printf (zero_id, zero_id);
        string missing = """{"release_episode_id":"ep-92","time":40,"is_watched":false,
            "release_episode":{"id":"ep-92","release_id":92}}""";
        f.server.releases["episodes/" + zero_id] =
            """{"id":"%s","ordinal":0,"release_id":91}""".printf (zero_id);
        f.server.history_pages = {
            history_page (1, 2, 3, history_row (90)),
            history_page (2, 2, 3, zero + "," + missing)
        };
        f.server.fail_history_page = 2;
        assert (!yield f.engine.pull_from_server ());
        assert (f.engine.last_sync == 0);
        f.recreate_engine ();
        f.server.fail_history_page = 0;
        assert (yield f.engine.sync_now ());
        assert (f.engine.last_sync > 0);
        assert (f.library.positions.get_position (91, 0) == 28);
        assert (f.server.count_path ("GET", "/anime/releases/episodes/" + zero_id) == 0);
        int release_id;
        double ordinal;
        assert (!f.library.episode_index.lookup ("ep-92", out release_id, out ordinal));
        assert (f.library.episode_index.lookup (zero_id, out release_id, out ordinal));
        assert (ordinal == 0 && release_id == 91);
        assert (f.queue.size == 0);
        f.cleanup ();
    }
}

private class SparseHistoryCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.library.episode_index.save (new Kitsune.EpisodeIndexSnapshot (
            {"known"}, {new Kitsune.EpisodeIndexEntry (91, 2.5)}));
        f.server.history_pages = { history_page (1, 1, 1,
            """{"user_id":7,"release_episode_id":"known","time":31.5,"is_watched":false}""") };
        assert (yield f.engine.pull_from_server ());
        assert (f.library.positions.get_position (91, 2.5) == 31.5);
        // Where both endpoints have a value the bulk endpoint wins.
        f.server.timecodes_json = """[["known",23,false]]""";
        assert (yield f.engine.pull_from_server ());
        assert (f.library.positions.get_position (91, 2.5) == 23);
        f.cleanup ();
    }
}

private class UnorderedHistoryCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        // Do not assume that the first entry is the newest. A later
        // observation can be a rewind in the very same second.
        f.server.history_pages = { history_page (1, 1, 2,
            history_row (91, 80, "123456") + "," + history_row (91, 28, "123999")) };
        assert (yield f.engine.pull_from_server ());
        assert (f.library.positions.get_position (91, 1) == 28);
        assert (f.library.positions.get_updated_at (91, 1) > 1767323045.1239);
        f.cleanup ();
    }
}

private class InvalidHistoryResetCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.engine.pause ();
        f.mark_reindexed ();
        assert (f.library.toggle_favorite (5));
        assert (f.library.save_position (5, 1, 80, "mine"));
        string[] invalid = {
            """{"current_page":1,"total_pages":1,"count":1,"total":1}""",
            """{"current_page":1,"total_pages":1,"count":0,"total":3}""",
            """{"current_page":4294967297,"total_pages":1,"total":0}""",
            """{"current_page":1,"total_pages":4294967297,"total":0}""",
            """{"current_page":1,"total_pages":1,"count":-1,"total":0}""",
            """{"current_page":1,"total_pages":1,"total":"0"}"""
        };
        foreach (var pagination in invalid) {
            f.server.history_pages = { """{"data":[],"meta":{"pagination":%s}}""".printf (pagination) };
            assert (!yield f.engine.reset_local_data ());
            assert (f.library.is_favorited (5) && f.library.positions.get_position (5, 1) == 80);
            assert (f.engine.last_full == 0 && f.queue.size == 2);
        }
        f.cleanup ();
    }
}

private class IncompleteHistoryResetCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.engine.pause ();
        f.mark_reindexed ();
        assert (f.library.toggle_favorite (5));
        f.server.history_pages = {
            history_page (1, 3, 3, history_row (91)),
            history_page (2, 2, 2, history_row (92))
        };
        assert (!yield f.engine.reset_local_data ());
        assert (f.library.is_favorited (5) && f.library.episode_index.snapshot_size () == 0);
        f.server.history_pages = {
            history_page (1, 2, 3, history_row (91)),
            history_page (2, 2, 3, history_row (92))
        };
        assert (!yield f.engine.reset_local_data ());
        assert (f.library.is_favorited (5) && f.library.episode_index.snapshot_size () == 0);
        f.server.history_pages = {
            history_page (1, 2, 2, history_row (91)),
            history_page (2, 2, 2, history_row (92))
        };
        assert (yield f.engine.reset_local_data ());
        assert (!f.library.is_favorited (5) && f.library.episode_index.snapshot_size () == 2);
        f.cleanup ();
    }
}

private class HistoryResumeShiftCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.history_pages = {
            history_page (1, 2, 2, history_row (91)),
            history_page (2, 2, 2, history_row (92))
        };
        f.server.fail_history_page = 2;
        Test.expect_message (null, LogLevelFlags.LEVEL_MESSAGE, "*Sync failed at history page 2 (HTTP 503)*");
        assert (!yield f.engine.pull_from_server ());
        Test.assert_expected_messages ();
        f.recreate_engine ();
        // Inserting a new watch before page 1 pushed a previously committed
        // UUID onto the saved cursor's page.
        f.server.history_pages = {
            history_page (1, 3, 3, history_row (90)),
            history_page (2, 3, 3, history_row (91)),
            history_page (3, 3, 3, history_row (92))
        };
        f.server.fail_history_page = 0;
        assert (yield f.engine.pull_from_server ());
        assert (f.library.positions.get_position (90, 1) == 40);
        assert (f.library.positions.get_position (91, 1) == 40);
        assert (f.library.positions.get_position (92, 1) == 40);
        assert (f.server.history_requests.length <= 6);
        f.cleanup ();
    }
}

private class MiddayHistoryResumeCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        assert (yield f.engine.sync_now ());
        f.clock.time += 60;
        f.server.history_pages = {
            history_page (1, 2, 2, history_row (91)),
            history_page (2, 2, 2, history_row (92))
        };
        f.server.fail_history_page = 2;
        assert (!yield f.engine.sync_now ());
        f.server.fail_history_page = 0;
        f.recreate_engine ();
        f.clock.time += 300;
        assert (yield f.engine.pull_from_server ());
        assert (f.library.positions.get_position (92, 1) == 40);
        assert (f.engine.last_full == f.clock.time);
        f.cleanup ();
    }
}

private class StaleHistoryCheckpointCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        string[] pages = {};
        for (int page = 1; page <= 11; page++) {
            pages += history_page (page, 11, 11, history_row (90 + page));
        }
        f.server.history_pages = pages;
        // The progress signal runs synchronously. An account switch here
        // must invalidate the entire not-yet-committed chunk.
        ulong handler = f.engine.import_progress.connect ((page, total) => {
            if (page == 10) {
                f.engine.set_user_id (8);
            }
        });
        assert (!yield f.engine.pull_from_server ());
        f.engine.disconnect (handler);
        assert (f.library.episode_index.snapshot_size () == 0);
        assert (f.server.history_requests.length == 10);
        f.cleanup ();
    }
}

private class HistoryPosterCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.history_pages = {history_page (1, 1, 1,
            """{"user_id":7,"release_episode_id":"watch","release_episode":{"id":"watch","ordinal":1,
            "release":{"id":93,"name":{"main":"Title"},"poster":{"src":"https://example.org/a?sig=private-fixture"}}}}""")};
        assert (yield f.engine.pull_from_server ());
        string saved;
        FileUtils.get_contents (f.paths.data_dir.get_child ("sync_snapshot.json").get_path (), out saved);
        assert (!saved.contains ("private-fixture") && saved.contains ("Title"));
        f.cleanup ();
    }
}

private class HistoryTitleOnlyCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.library.search_index.index_release (93, Json.from_string ("""{"id":93,"name":{"main":"Indexed"}}"""));
        f.server.history_pages = {history_page (1, 1, 1,
            """{"user_id":7,"release_episode_id":"watch","release_episode":{"id":"watch","ordinal":1,
            "release_id":93}}""")};
        assert (yield f.engine.pull_from_server ());
        int64 until = get_monotonic_time () + 500000;
        yield wait_until (() => f.library.rating_history.score_for (93) != null || get_monotonic_time () >= until);
        assert (f.library.rating_history.score_for (93) == 6);
        var matches = f.library.rating_history.matching (6, 0);
        assert (matches.length == 1 && matches[0].release.name.main == "Indexed");
        assert (f.server.count_path ("GET", "/anime/releases/93/rating") == 1);
        assert (f.server.count_path ("GET", "/anime/catalog/releases") == 0);
        f.cleanup ();
    }
}

private class InvalidHistoryReleaseCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.history_pages = { history_page (1, 1, 1,
            """{"user_id":7,"release_episode_id":"bad","release_episode":{"id":"bad","ordinal":1,
                "release":{"id":4294967389,"name":{"main":"Wrapped"}}}}""") };
        assert (!yield f.engine.pull_from_server ());
        assert (f.engine.last_full == 0 && f.library.episode_index.snapshot_size () == 0);
        assert (f.server.count_path ("GET", "/anime/releases/93/rating") == 0);
        f.cleanup ();
    }
}

private class GrowingHistoryCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.history_pages = { history_page (1, 1, 1, history_row (91)) };
        assert (yield f.engine.pull_from_server ());
        f.server.history_pages = {
            history_page (1, 2, 2, history_row (91)),
            history_page (2, 2, 2, history_row (92))
        };
        f.clock.time += 300;
        assert (yield f.engine.pull_from_server ());
        assert (f.library.positions.get_position (92, 1) == 40);
        assert (f.server.history_requests.length == 3);
        // Keep a stable light refresh bounded even without optional totals.
        f.server.history_pages = {
            """{"data":[%s],"meta":{"pagination":{"current_page":1,"total_pages":2}}}""".printf (history_row (91)),
            history_page (2, 2, 2, history_row (92))
        };
        f.clock.time += 300;
        assert (yield f.engine.pull_from_server ());
        assert (f.server.history_requests.length == 4);
        f.cleanup ();
    }
}

private class AmbiguousHistoryCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        assert (f.library.toggle_favorite (5));
        string wrong = history_row (92).replace ("ep-92", "ep-91");
        f.server.history_pages = {
            history_page (1, 2, 2, history_row (91)),
            history_page (2, 2, 2, wrong)
        };
        assert (!yield f.engine.reset_local_data ());
        f.server.history_pages = { history_page (1, 1, 2, history_row (91) + "," + wrong) };
        assert (!yield f.engine.reset_local_data ());
        assert (f.library.is_favorited (5) && f.library.episode_index.snapshot_size () == 0);
        f.cleanup ();
    }
}

private class LegacyHistoryCheckpointCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        var file = f.paths.data_dir.get_child ("sync_snapshot.json");
        StoreTest.write_file (file, """{"version":1,"uid":7,"history_page":2}""");
        f.server.history_pages = {
            history_page (1, 2, 2, history_row (91)),
            history_page (2, 2, 2, history_row (92))
        };
        assert (yield f.engine.pull_from_server ());
        assert (f.server.history_requests[0] == 1);
        assert (f.library.positions.get_position (91, 1) == 40);
        assert (f.library.positions.get_position (92, 1) == 40);
        f.cleanup ();
    }
}

private class ShorterHistoryResumeCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.history_pages = {
            history_page (1, 2, 2, history_row (91)),
            history_page (2, 2, 2, history_row (92))
        };
        f.server.fail_history_page = 2;
        assert (!yield f.engine.pull_from_server ());
        f.recreate_engine ();
        // Some pagination implementations clamp a stale cursor to the last
        // page. Refetch the first page by its own number before accepting it.
        string only = history_page (1, 1, 1, history_row (92));
        f.server.history_pages = { only, only };
        f.server.fail_history_page = 0;
        assert (yield f.engine.pull_from_server ());
        assert (f.server.history_requests.length == 4 && f.server.history_requests[3] == 1);
        assert (f.library.positions.get_position (92, 1) == 40);
        f.cleanup ();
    }
}

private class EpisodeRecoveryCase : EngineCase {
    public override async void run () throws Error {
        string id = "00000000-0000-4000-8000-000000000042";
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        string endpoint = "/anime/releases/episodes/" + id;
        f.server.history_pages = { history_page (1, 1, 1,
            """{"user_id":7,"release_episode_id":"%s","time":31.5,"is_watched":false}""".printf (id)) };
        f.server.releases["episodes/" + id] =
            """{"id":"%s","ordinal":2.5,"release_id":42,"release":{"id":42,"name":{"main":"Title"}}}""".printf (id);
        assert (yield f.engine.pull_from_server ());
        assert (f.library.positions.get_position (42, 2.5) == 31.5);
        assert (f.server.count_path ("GET", endpoint) == 1);
        assert (yield f.engine.pull_from_server ());
        assert (f.server.count_path ("GET", endpoint) == 1);

        // A server-only reset keeps only those public coordinates which
        // were confirmed by the new account snapshot.
        f.server.get_status_overrides[endpoint] = 503;
        f.library.positions.save_position (42, 2.5, 65, id);
        assert (yield f.engine.reset_local_data ());
        assert (f.library.positions.get_position (42, 2.5) == 31.5);
        assert (f.server.count_path ("GET", endpoint) == 1);
        f.cleanup ();
    }
}

private class HistoryThrottleCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.engine.pause ();
        f.server.history_pages = {
            history_page (1, 2, 2, history_row (91)),
            history_page (2, 2, 2, history_row (92))
        };
        f.server.limit_history_once = 2;
        int64 start = get_monotonic_time ();
        assert (yield f.engine.sync_now ());
        assert (get_monotonic_time () - start >= 1000000);
        assert (f.started_count == 1 && f.complete_count == 1 && f.last_complete_success);
        assert (f.server.history_requests.length == 3 && f.server.history_requests[0] == 1 &&
            f.server.history_requests[1] == 2 && f.server.history_requests[2] == 2);
        assert (f.library.positions.get_position (92, 1) == 40);
        double first = f.engine.last_full;
        f.clock.time += 60;
        assert (yield f.engine.sync_now ());
        assert (f.server.history_requests.length == 4 && f.server.history_requests[3] == 1);
        assert (f.engine.last_full == first && f.engine.last_light == f.clock.time);

        // A changed anchor requires the tail even when the totals match.
        f.server.history_pages[0] = history_page (1, 2, 2, history_row (91, 62, "123"));
        assert (yield f.engine.sync_now ());
        assert (f.server.history_requests.length == 6 && f.server.history_requests[5] == 2);
        assert (f.engine.last_full == f.clock.time);
        f.clock.time += Kitsune.SyncEngine.FULL_INTERVAL_SECONDS;
        assert (yield f.engine.sync_now ());
        assert (f.server.history_requests.length == 8 && f.server.history_requests[7] == 2);
        f.cleanup ();
    }
}

private class CancelThrottledHistoryCase : EngineCase {
    public override async void run () throws Error {
        var f = new SyncFixture (false);
        yield f.login ();
        f.mark_reindexed ();
        f.server.limit_history_once = 1;
        bool done = false;
        f.engine.sync_now.begin ((obj, res) => {
            assert (!f.engine.sync_now.end (res));
            done = true;
        });
        yield wait_until (() => done || f.transport.retry_after_seconds > 0);
        assert (!done && f.engine.is_syncing && f.transport.scheduler.active == 0);
        f.transport.token = "new-session";
        yield wait_until (() => done);
        assert (!f.engine.is_syncing && f.engine.last_sync == 0);
        assert (f.server.history_requests.length == 1 && f.complete_count == 1);
        f.cleanup ();
    }
}

internal void register_history_cases () {
    Test.add_func ("/net/history/throttle", () => { new HistoryThrottleCase ().execute (); });
    Test.add_func ("/net/history/cancel-throttled", () => { new CancelThrottledHistoryCase ().execute (); });
    Test.add_func ("/net/history/account-shape", () => { new AccountHistoryShapeCase ().execute (); });
    Test.add_func ("/net/history/episode-fallback", () => { new EpisodeRecoveryCase ().execute (); });
    Test.add_func ("/net/history/ambiguous", () => { new AmbiguousHistoryCase ().execute (); });
    Test.add_func ("/net/history/legacy", () => { new LegacyHistoryCheckpointCase ().execute (); });
    Test.add_func ("/net/history/shorter", () => { new ShorterHistoryResumeCase ().execute (); });
    Test.add_func ("/net/history/title-only", () => { new HistoryTitleOnlyCase ().execute (); });
    Test.add_func ("/net/history/invalid-release", () => { new InvalidHistoryReleaseCase ().execute (); });
    Test.add_func ("/net/history/growth", () => { new GrowingHistoryCase ().execute (); });
    Test.add_func ("/net/history/episode-zero", () => { new EpisodeZeroHistoryCase ().execute (); });
    Test.add_func ("/net/history/sparse", () => { new SparseHistoryCase ().execute (); });
    Test.add_func ("/net/history/unordered", () => { new UnorderedHistoryCase ().execute (); });
    Test.add_func ("/net/history/invalid-reset", () => { new InvalidHistoryResetCase ().execute (); });
    Test.add_func ("/net/history/incomplete-reset", () => { new IncompleteHistoryResetCase ().execute (); });
    Test.add_func ("/net/history/resume-shift", () => { new HistoryResumeShiftCase ().execute (); });
    Test.add_func ("/net/history/midday-resume", () => { new MiddayHistoryResumeCase ().execute (); });
    Test.add_func ("/net/history/stale-checkpoint", () => { new StaleHistoryCheckpointCase ().execute (); });
    Test.add_func ("/net/history/poster", () => { new HistoryPosterCase ().execute (); });
}
