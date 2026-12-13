// SPDX-License-Identifier: GPL-3.0-or-later

private static string fixture_path (string name) {
    return GLib.Path.build_filename (
        GLib.Environment.get_variable ("KITSUNE_TEST_MEDIA_DIR") ?? "tests/fixtures/media", name);
}

private class MediaFixtureServer : Object {
    public Soup.Server server;
    public string base_url;
    private Soup.ServerMessage? withheld_message = null;
    private uint8[] withheld_body = {};
    private Soup.ServerMessage? pending_message = null;
    private uint8[] pending_body = {};
    public bool hold_next_fragment {
        get { return withheld_message != null; }
        set {
            if (value && pending_message != null) {
                withheld_message = pending_message;
                withheld_body = pending_body;
            }
        }
    }
    public bool fragment_withheld { get { return withheld_message != null; } }

    public void release_withheld () {
        assert (withheld_message != null);
        withheld_message.set_status (200, null);
        withheld_message.set_response ("application/octet-stream", Soup.MemoryUse.COPY, withheld_body);
        withheld_message.unpause ();
        withheld_message = null;
        pending_message = null;
    }

    public MediaFixtureServer () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Media-Test");
        server.add_handler (null, (server, msg, path, query) => {
            var name = path.substring (1);
            uint8[] contents;
            try {
                GLib.FileUtils.get_data (fixture_path (name), out contents);
            } catch (GLib.Error e) {
                msg.set_status (404, null);
                return;
            }
            if (path == "/hls/seg00003.ts") {
                pending_message = msg;
                pending_body = contents;
                msg.pause ();
                return;
            }
            Soup.Range[] ranges;
            if (msg.get_request_headers ().get_ranges (contents.length, out ranges)) {
                int64 range_start = ranges[0].start;
                int64 range_end = ranges[0].end;
                msg.set_status (206, null);
                msg.get_response_headers ().append ("Accept-Ranges", "bytes");
                msg.get_response_headers ().set_content_range (range_start, range_end, contents.length);
                var partial = contents[range_start:range_end + 1];
                msg.set_response ("application/octet-stream", Soup.MemoryUse.COPY, partial);
                return;
            }
            msg.set_status (200, null);
            msg.set_response ("application/octet-stream", Soup.MemoryUse.COPY, contents);
        });
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }
}

private static bool wait_for (owned GLib.SourceFunc cond, uint timeout_ms = 15000) {
    var loop = new GLib.MainLoop ();
    uint elapsed = 0;
    bool ok = false;
    GLib.Timeout.add (50, () => {
        if (cond ()) { ok = true; loop.quit (); return GLib.Source.REMOVE; }
        elapsed += 50;
        if (elapsed >= timeout_ms) { loop.quit (); return GLib.Source.REMOVE; }
        return GLib.Source.CONTINUE;
    });
    loop.run ();
    return ok;
}

int main (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    GLib.Environment.set_variable ("KITSUNE_TEST_MEDIA_DIR",
        GLib.Environment.get_variable ("KITSUNE_TEST_MEDIA_DIR") ?? "tests/fixtures/media", true);

    Test.add_func ("/gst-player/refuses-non-https", () => {
        try {
            var player = new Kitsune.GstPlayer ();
            string? err = null;
            player.error.connect ((m) => { err = m; });
            player.play_uri ("http://evil.example/x.m3u8");
            assert (err == "Invalid stream URL");
            player.play_uri ("file:///tmp/x.ogg");
            assert (err == "Invalid stream URL");
            player.cleanup ();
        } catch (Kitsune.PlayerError e) {
            GLib.Test.fail_printf ("playbin unavailable: %s", e.message);
        }
    });

    Test.add_func ("/gst-player/plays-loopback-fixture", () => {
        try {
            var server = new MediaFixtureServer ();
            GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", server.base_url, true);
            var player = new Kitsune.GstPlayer ();
            assert (player.paintable != null);
            string last_state = "";
            player.state_changed.connect ((s) => { last_state = s; });
            int pos = -1; int dur = -1;
            player.position_updated.connect ((p, d) => { pos = p; dur = d; });
            player.play_uri (server.base_url + "/clip.ogg");
            assert (wait_for (() => last_state == "playing"));
            assert (wait_for (() => pos > 0 && dur >= 11 && dur <= 13));
            assert (player.is_playing);
            assert (player.get_duration () >= 11.0);
            player.pause ();
            assert (wait_for (() => last_state == "paused"));
            assert (!player.is_playing);
            player.play ();
            assert (wait_for (() => player.is_playing));
            player.seek (5.0);
            assert (wait_for (() => player.get_position () >= 4.5));
            player.pause ();
            assert (wait_for (() => !player.is_playing));
            player.set_volume (2.0);
            assert (player.get_volume () == 1.0);
            player.set_volume (-1.0);
            assert (player.get_volume () == 0.0);
            player.set_rate (9.0);   // clamps to 3.0; observable via no crash + successful resume
            player.play ();
            assert (wait_for (() => player.is_playing));
            player.cleanup ();
            player.cleanup ();       // idempotent
            server.server.disconnect ();
            GLib.Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("fixture server/pipeline error: %s", e.message);
        }
    });

    Test.add_func ("/gst-player/eos-and-reset", () => {
        try {
            var server = new MediaFixtureServer ();
            GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", server.base_url, true);
            var player = new Kitsune.GstPlayer ();
            bool got_eos = false;
            bool playing_again = false;
            player.state_changed.connect ((s) => { if (s == "playing") playing_again = true; });
            player.eos.connect (() => {
                got_eos = true;
                assert (!player.is_playing);   // old pipeline stopped BEFORE eos()
                playing_again = false;
                player.play_uri (server.base_url + "/clip.ogg"); // auto-advance analogue
            });
            player.play_uri (server.base_url + "/clip-eos.ogg");
            assert (wait_for (() => got_eos && playing_again, 20000));
            assert (player.is_playing);        // no stale stop after the new play_uri
            player.reset_pipeline ();
            assert (player.paintable != null);
            playing_again = false;
            player.state_changed.connect ((s) => { if (s == "playing") playing_again = true; });
            player.play_uri (server.base_url + "/clip.ogg");
            assert (wait_for (() => playing_again));
            player.cleanup ();
            server.server.disconnect ();
            GLib.Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("eos/reset error: %s", e.message);
        }
    });

    Test.add_func ("/gst-player/buffering-pause-resume", () => {
        try {
            var server = new MediaFixtureServer ();
            GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", server.base_url, true);
            var player = new Kitsune.GstPlayer ();
            string last_state = "";
            int position = 0;
            int buffering_percent = 100;
            player.state_changed.connect ((s) => { last_state = s; });
            player.position_updated.connect ((p, d) => { position = p; });
            player.buffering.connect ((p) => { buffering_percent = p; });
            player.play_uri (server.base_url + "/hls/master.m3u8");
            // Initial preroll PAUSED does not count: prove actual playback first.
            assert (wait_for (() => last_state == "playing" && position > 0));
            assert (player.is_playing);
            // The server has paused a later fragment before prefetch can finish.
            // Arm it only after playback; releasing it must end a real BUFFERING pause.
            server.hold_next_fragment = true;
            assert (wait_for (() => server.fragment_withheld, 20000));
            assert (wait_for (() => buffering_percent < 100 && last_state == "paused"));
            assert (!player.is_playing);
            server.release_withheld ();
            assert (wait_for (() => buffering_percent == 100 && last_state == "playing"));
            assert (player.is_playing);
            player.cleanup ();
            server.server.disconnect ();
            GLib.Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("buffering fixture error: %s", e.message);
        }
    });

    Test.add_func ("/gst-player/constructs-without-playback", () => {
        try {
            var player = new Kitsune.GstPlayer ();
            assert (player.paintable != null);
            assert (!player.is_playing);
            assert (player.get_position () == 0.0);
            player.cleanup ();
        } catch (Kitsune.PlayerError e) {
            GLib.Test.fail_printf ("playbin unavailable: %s", e.message);
        }
    });

    return Test.run ();
}
