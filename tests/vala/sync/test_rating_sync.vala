// SPDX-License-Identifier: GPL-3.0-or-later

private class RatingsClock : Kitsune.PositionClock {
    internal double time = 1700000000;
    public override double now () { return time; }
}

private Kitsune.Release title (int id) {
    var release = new Kitsune.Release ();
    release.id = id;
    release.name.main = "Local %d".printf (id);
    return release;
}

private bool wait_for (owned SourceFunc condition) {
    var timer = new Timer ();
    while (!condition ()) {
        if (timer.elapsed () > 4) {
            return false;
        }
        while (MainContext.default ().iteration (false)) {}
        Thread.usleep (1000);
    }
    return true;
}

private class RatingServer : Object {
    internal Soup.Server server;
    internal Kitsune.ApiTransport transport;
    internal Kitsune.ApiClient client;
    internal Kitsune.RatingHistoryStore history;
    internal Kitsune.RatingSync sync;
    internal RatingsClock clock = new RatingsClock ();
    internal string directory;
    internal File file;
    internal int[] ids = {};
    internal HashTable<int, Soup.ServerMessage> pending =
        new HashTable<int, Soup.ServerMessage> (direct_hash, direct_equal);

    internal RatingServer () throws Error {
        directory = StoreTest.make_directory ();
        file = StoreTest.data_file (directory, "ratings.json");
        server = new Soup.Server (null);
        server.add_handler (null, on_request);
        server.listen_local (0, 0);
        transport = new Kitsune.ApiTransport ("http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ()));
        transport.token = "fixture";
        client = new Kitsune.ApiClient (transport);
        restart ();
    }

    internal void restart () {
        history = new Kitsune.RatingHistoryStore (file, null, clock);
        sync = new Kitsune.RatingSync (client, history);
    }

    private void on_request (Soup.Server server, Soup.ServerMessage message, string path, HashTable? query) {
        assert (message.get_method () == "GET" && query == null);
        assert (message.get_request_headers ().get_one ("Authorization") == "Bearer fixture");
        int id = int.parse (path.split ("/")[3]);
        assert (path == "/anime/releases/%d/rating".printf (id));
        assert (id > 0 && !pending.contains (id));
        ids += id;
        pending.insert (id, message);
        message.pause ();
    }

    internal void reply (int id, int? score, uint status = 200) {
        var message = pending.lookup (id);
        assert (message != null);
        pending.remove (id);
        message.set_status (status, null);
        if (status == 200) {
            var body = """{"release_id":%d,"score":%s}""".printf (id, score == null ? "null" : score.to_string ());
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
        }
        message.unpause ();
    }

    internal void close () {
        sync.cancel ();
        transport.close ();
        server.disconnect ();
        StoreTest.remove_tree (File.new_for_path (directory));
    }
}

private void test_priority_bound_daily_and_checkpoint () {
    try {
        var f = new RatingServer ();
        f.sync.refresh (7, {title (1), title (2)}, {title (2), title (3)}, {title (4), title (0)}, true);
        assert (wait_for (() => f.pending.size () == 2));
        assert (f.pending.contains (1) && f.pending.contains (2));
        assert (f.transport.scheduler.active == 2 && f.transport.scheduler.queued == 0);
        f.reply (2, null);
        assert (wait_for (() => f.pending.contains (3)));
        assert (f.history.state_for (2) == Kitsune.RatingState.NONE);
        f.reply (1, 8);
        assert (wait_for (() => f.pending.contains (4)));
        f.sync.cancel ();
        f.reply (3, 5);
        f.reply (4, 6);
        assert (wait_for (() => f.transport.scheduler.active == 0));
        f.restart ();
        f.sync.refresh (7, {title (1), title (2)}, {title (3)}, {title (4)}, false);
        assert (wait_for (() => f.pending.size () == 2));
        assert (f.pending.contains (3) && f.pending.contains (4));
        assert (f.history.state_for (4) == Kitsune.RatingState.UNKNOWN);
        assert (f.history.matching (8, 0)[0].release.name.main == "Local 1");
        f.reply (3, 7);
        f.reply (4, 7);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.matching (7, 0).length == 2);
        f.restart ();
        f.clock.time += 300;
        f.sync.refresh (7, {title (2)}, {title (3)}, {title (4)}, false);
        assert (wait_for (() => f.pending.contains (2)));
        f.reply (2, 9);
        assert (wait_for (() => !f.sync.running));
        assert (f.ids.length == 7);
        f.sync.refresh (7, {}, {}, {title (4)}, true);
        assert (!f.sync.running);
        f.clock.time += 86400;
        f.sync.refresh (7, {}, {title (3)}, {title (4)}, true);
        assert (wait_for (() => f.pending.size () == 2));
        assert (f.pending.contains (3) && f.pending.contains (4));
        f.reply (3, 7);
        f.reply (4, null);
        assert (wait_for (() => f.pending.size () == 2));
        assert (f.pending.contains (1) && f.pending.contains (2));
        f.reply (1, null);
        f.reply (2, 9);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.state_for (4) == Kitsune.RatingState.NONE);
        f.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_late_get_manual_write_and_logout () {
    try {
        var f = new RatingServer ();
        f.sync.refresh (7, {title (1), title (2)}, {}, {}, false);
        assert (wait_for (() => f.pending.size () == 2));
        f.history.record (title (1), 10);
        uint64 revision = f.history.begin_write (title (2), 8);
        f.reply (1, 3);
        f.reply (2, null);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.score_for (1) == 10);
        assert (f.history.state_for (2) == Kitsune.RatingState.PENDING);
        assert (f.history.finish_write (title (2), revision, true, 8));
        f.sync.refresh (7, {title (3), title (4), title (5)}, {}, {}, false);
        assert (wait_for (() => f.pending.size () == 2));
        f.transport.token = null;
        f.history.clear_all ();
        f.reply (3, 6);
        f.reply (4, 7);
        assert (wait_for (() => !f.sync.running));
        assert (f.ids.length == 4);
        assert (f.history.state_for (3) == Kitsune.RatingState.UNKNOWN);
        assert (f.history.state_for (4) == Kitsune.RatingState.UNKNOWN);
        f.sync.refresh (7, {title (9)}, {}, {}, true);
        assert (!f.sync.running);
        // Replacing a token also invalidates requests if the UID and the token
        // string both happen to be identical and no local data was wiped.
        f.transport.token = "fixture";
        f.sync.refresh (7, {title (6)}, {}, {}, false);
        assert (wait_for (() => f.pending.contains (6)));
        f.transport.token = "fixture";
        f.reply (6, 8);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.state_for (6) == Kitsune.RatingState.UNKNOWN);
        f.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_error_does_not_checkpoint_or_erase () {
    try {
        var f = new RatingServer ();
        f.sync.refresh (7, {title (1)}, {}, {}, false);
        assert (wait_for (() => f.pending.contains (1)));
        f.reply (1, 9);
        assert (wait_for (() => !f.sync.running));
        f.clock.time += 500;
        f.sync.refresh (7, {title (1)}, {}, {}, false);
        assert (wait_for (() => f.pending.contains (1)));
        f.reply (1, null, 500);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.score_for (1) == 9);
        f.restart ();
        f.sync.refresh (7, {title (1)}, {}, {}, false);
        assert (wait_for (() => f.pending.contains (1)));
        f.reply (1, 6);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.score_for (1) == 6);
        f.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_local_titles_and_interrupted_manual_change () {
    try {
        var f = new RatingServer ();
        f.history.bind_account (7);
        f.history.begin_write (title (12), 10);
        f.restart ();
        var unnamed = title (1);
        unnamed.name.main = "";
        f.sync.refresh (7, {unnamed}, {}, {title (1), title (8)}, false);
        assert (wait_for (() => f.pending.size () == 2));
        assert (f.pending.contains (1) && f.pending.contains (12));
        f.reply (1, 8);
        f.reply (12, 10);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.matching (8, 0).length == 1);
        assert (f.history.matching (8, 0)[0].release.name.main == "Local 1");
        assert (f.history.state_for (12) == Kitsune.RatingState.RATED);
        assert (f.ids.length == 2);
        f.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_daily_refresh_includes_unrated_local_title () {
    try {
        var f = new RatingServer ();
        f.history.bind_account (7);
        f.history.record (title (12), null);
        f.clock.time += 86400;
        f.restart ();
        f.sync.refresh (7, {}, {}, {}, false);
        assert (!f.sync.running);
        f.sync.refresh (7, {}, {}, {}, true);
        assert (f.sync.running);
        assert (wait_for (() => f.pending.contains (12)));
        f.reply (12, 8);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.score_for (12) == 8);
        f.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_missing_title_does_not_restart_the_sweep () {
    try {
        var f = new RatingServer ();
        f.sync.refresh (7, {}, {}, { title (91), title (92) }, true);
        assert (wait_for (() => f.pending.size () == 2));
        f.reply (91, null, 404);
        f.reply (92, 7);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.score_for (92) == 7);
        assert (f.history.state_for (91) == Kitsune.RatingState.UNKNOWN);
        f.clock.time += 300;
        f.restart ();
        // A terminal absence does not leave a full scan permanently pending.
        f.sync.refresh (7, {}, {}, { title (91), title (92), title (93) }, false);
        assert (!f.sync.running);
        assert (f.ids.length == 2);
        f.clock.time += 86400;
        f.sync.refresh (7, {}, {}, { title (91), title (92), title (93) }, true);
        assert (wait_for (() => f.pending.size () == 2));
        assert (f.pending.contains (91) && f.pending.contains (92));
        f.reply (91, 8);
        f.reply (92, null);
        assert (wait_for (() => f.pending.contains (93)));
        f.reply (93, null);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.score_for (91) == 8);
        assert (f.history.state_for (93) == Kitsune.RatingState.NONE);
        f.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_recent_deleted_title_preserves_pending_and_account_scope () {
    try {
        var f = new RatingServer ();
        f.history.bind_account (7);
        f.history.record (title (12), 7);
        f.history.begin_write (title (13), 9);
        f.restart ();
        f.clock.time += 301;
        f.sync.refresh (7, {title (12)}, {}, {}, false);
        assert (wait_for (() => f.pending.size () == 2));
        f.reply (12, null, 404);
        f.reply (13, null, 410);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.score_for (12) == 7);
        assert (f.history.state_for (13) == Kitsune.RatingState.PENDING);
        f.clock.time += 300;
        f.sync.refresh (7, {title (12)}, {}, {}, false);
        assert (!f.sync.running);
        f.clock.time += 86400;
        f.sync.refresh (7, {title (12)}, {}, {}, false);
        assert (wait_for (() => f.pending.size () == 2));
        f.reply (12, null, 404);
        f.reply (13, 9);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.score_for (13) == 9);
        f.transport.token = "fixture";
        f.sync.refresh (8, {title (12)}, {}, {}, false);
        assert (wait_for (() => f.pending.contains (12)));
        f.reply (12, 4);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.score_for (12) == 4);
        assert (f.history.state_for (13) == Kitsune.RatingState.UNKNOWN);
        f.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_late_missing_title_after_manual_rating () {
    try {
        var f = new RatingServer ();
        f.sync.refresh (7, {title (12)}, {}, {}, false);
        assert (wait_for (() => f.pending.contains (12)));
        f.history.record (title (12), 9);
        f.reply (12, null, 404);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.score_for (12) == 9);
        f.clock.time += 300;
        f.sync.refresh (7, {title (12)}, {}, {}, false);
        assert (wait_for (() => f.pending.contains (12)));
        f.reply (12, 6);
        assert (wait_for (() => !f.sync.running));
        assert (f.history.score_for (12) == 6);
        f.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_unchanged_scores_refresh_the_age_only () {
    try {
        var f = new RatingServer ();
        f.history.bind_account (7);
        f.history.record (title (12), 7);
        f.history.record (title (13), null);
        f.history.record (title (14), 7);
        f.restart ();
        int signals = 0;
        f.history.changed.connect ((id, previous, current) => { signals++; });
        f.clock.time += 300;
        f.sync.refresh (7, {title (12), title (13)}, {}, {}, false);
        assert (wait_for (() => f.pending.size () == 2));
        f.reply (12, 7);
        f.reply (13, null);
        assert (wait_for (() => !f.sync.running));
        assert (signals == 0);
        f.restart ();
        f.clock.time += 299;
        f.sync.refresh (7, {title (12), title (13)}, {}, {}, false);
        assert (!f.sync.running);
        assert (f.history.matching (7, 0)[0].release.id == 14);
        f.clock.time += 1;
        var renamed = title (12);
        renamed.name.main = "Renamed";
        f.history.changed.connect ((id, previous, current) => { signals++; });
        f.sync.refresh (7, {renamed}, {}, {}, false);
        assert (wait_for (() => f.pending.contains (12)));
        f.reply (12, 7);
        assert (wait_for (() => !f.sync.running));
        assert (signals == 1 && f.history.matching (7, 0)[0].release.name.main == "Renamed");
        f.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_change_account_during_title_discovery () {
    try {
        var f = new RatingServer ();
        f.history.bind_account (7);
        f.history.record (new Kitsune.Release () {id = 1}, 9);
        bool switched = false;
        ulong handler = f.history.changed.connect ((id, previous, current) => {
            if (id != 1 || switched) {
                return;
            }
            switched = true;
            f.transport.token = "fixture";
            try {
                f.history.bind_account (8);
                f.history.record (new Kitsune.Release () {id = 2}, 5);
            } catch (Error error) {
                Test.fail_printf ("%s", error.message);
            }
        });
        f.sync.refresh (7, {title (1), title (2)}, {}, {}, true);
        f.history.disconnect (handler);
        assert (switched && !f.sync.running && f.transport.scheduler.dispatched == 0);
        // UID 7's second title may not be learned by account 8.
        assert (f.history.matching (5, 0).length == 0);
        assert (!StoreTest.parse_file (f.file).get_object ().get_boolean_member ("daily_pending"));
        f.close ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/rating-sync/change-during-plan", test_change_account_during_title_discovery);
    Test.add_func ("/rating-sync/unchanged", test_unchanged_scores_refresh_the_age_only);
    Test.add_func ("/rating-sync/missing-checkpoint", test_missing_title_does_not_restart_the_sweep);
    Test.add_func ("/rating-sync/missing-account", test_recent_deleted_title_preserves_pending_and_account_scope);
    Test.add_func ("/rating-sync/late-missing", test_late_missing_title_after_manual_rating);
    Test.add_func ("/rating-sync/priority-bound-checkpoint", test_priority_bound_daily_and_checkpoint);
    Test.add_func ("/rating-sync/manual-and-logout", test_late_get_manual_write_and_logout);
    Test.add_func ("/rating-sync/error", test_error_does_not_checkpoint_or_erase);
    Test.add_func ("/rating-sync/local-titles-and-pending", test_local_titles_and_interrupted_manual_change);
    Test.add_func ("/rating-sync/daily-unrated", test_daily_refresh_includes_unrated_local_title);
    return Test.run ();
}
