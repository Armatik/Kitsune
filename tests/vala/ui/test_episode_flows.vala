// SPDX-License-Identifier: GPL-3.0-or-later

private Kitsune.Episode episode (string name, double ordinal, int? duration = null) {
    var ep = new Kitsune.Episode ();
    ep.name = name;
    ep.ordinal = ordinal;
    ep.duration = duration;
    return ep;
}

private GLib.HashTable<double?, double?> positions () {
    return new GLib.HashTable<double?, double?> (GLib.double_hash, GLib.double_equal);
}

private void test_filter_watch_before_text_and_casefold () {
    var first = episode ("Beginning", 1.5, 10);
    var second = episode ("Финал", 2.0, 20);
    var pos = positions ();
    pos.insert (1.5, -1.0);

    var result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "ФИН", false, pos);
    assert (result.length == 1 && result[0] == second);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "watched", "", true, pos);
    assert (result.length == 1 && result[0] == first);

    // Watched is excluded before text matching: "1.5" matches the
    // unwatched first episode's ordinal, but the filter drops it first.
    result = Kitsune.EpisodeFlows.filter ({first, second}, "unwatched", "1.5", false, pos);
    assert (result.length == 0);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "", true, pos);
    assert (result.length == 2 && result[0] == second && result[1] == first);
}

private void test_filter_ordinal_and_name_search () {
    var first = episode ("Beginning", 1.5, 10);
    var second = episode ("Финал", 2.0, 20);
    var pos = positions ();

    // Casefold folds both ASCII and non-ASCII cases (GLib and Python agree).
    var result = Kitsune.EpisodeFlows.filter ({new Kitsune.Episode () {name = "Финал", ordinal = 9.0}}, "all", "ФИНАЛ", false, pos);
    assert (result.length == 1);

    result = Kitsune.EpisodeFlows.filter ({new Kitsune.Episode () {name = "Beginning", ordinal = 9.0}}, "all", "gIn", false, pos);
    assert (result.length == 1);

    // "1" also matches the first episode's ordinal "1.5"; only "Фин" is unique.
    result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "Фин", false, pos);
    assert (result.length == 1 && result[0] == second);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "нет такого", false, pos);
    assert (result.length == 0);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "all", "  финал  ", false, pos);
    assert (result.length == 1 && result[0] == second);
}

private void test_filter_zero_and_unset_positions_are_unwatched () {
    var first = episode ("A", 1.0, 10);
    var second = episode ("B", 2.0, 10);
    var pos = positions ();
    pos.insert (1.0, 0.0);
    pos.insert (2.0, -1.0);

    var result = Kitsune.EpisodeFlows.filter ({first, second}, "unwatched", "", false, pos);
    assert (result.length == 1 && result[0] == first);

    result = Kitsune.EpisodeFlows.filter ({first, second}, "watched", "", false, pos);
    assert (result.length == 1 && result[0] == second);

    // Missing entries behave as unwatched even with zero duration.
    var third = episode ("C", 3.0, 0);
    result = Kitsune.EpisodeFlows.filter ({first, second, third}, "unwatched", "", false, pos);
    assert (result.length == 2 && result[0] == first && result[1] == third);
}

private void test_filter_newest_first_is_reversal_only () {
    var first = episode ("A", 1.0, 10);
    var second = episode ("B", 2.0, 10);
    var third = episode ("C", 3.0, 10);
    var pos = positions ();

    var result = Kitsune.EpisodeFlows.filter ({first, second, third}, "all", "", false, pos);
    assert (result.length == 3 && result[0] == first && result[2] == third);

    result = Kitsune.EpisodeFlows.filter ({first, second, third}, "all", "", true, pos);
    assert (result.length == 3 && result[0] == third && result[1] == second && result[2] == first);
}

private void test_title_formatting () {
    assert (Kitsune.EpisodeFlows.title (episode ("Beginning", 1.0)) == "1. Beginning");
    assert (Kitsune.EpisodeFlows.title (episode ("Финал", 2.5)) == "2.5. Финал");
    assert (Kitsune.EpisodeFlows.title (episode ("", 3.0)) == "Episode 3");
    // null name must not trip the non-null property assertion.
    assert (Kitsune.EpisodeFlows.title (new Kitsune.Episode () {ordinal = 5.0}) == "Episode 5");
}

private void test_subtitle_formatting () {
    // Completed via sentinel -1 with duration.
    // Completed subtitle uses the standalone "min" msgid, not "min)".
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), -1.0) == "Watched (2 min)");
    // Completed via sentinel without duration.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, null), -1.0) == "Watched");
    // Completed via 90% threshold.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 100), 95.0) == "Watched (1 min)");
    // Partial progress.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), 62.0) == "Remaining: 1 min of 2 min");
    // Zero position with duration: plain duration, not remaining.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), 0.0) == "2 min");
    // Zero position without duration: empty.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, null), 0.0) == "");
    // Qualities follow Python truthiness: null and empty are both absent.
    var mixed = episode ("A", 1.0, 125);
    mixed.hls_1080 = "";
    mixed.hls_720 = "720";
    mixed.hls_480 = null;
    assert (Kitsune.EpisodeFlows.subtitle (mixed, 0.0) == "2 min — 720p");
    var empty_all = episode ("A", 1.0, 125);
    empty_all.hls_1080 = "";
    empty_all.hls_720 = "";
    empty_all.hls_480 = "";
    assert (Kitsune.EpisodeFlows.subtitle (empty_all, 0.0) == "2 min");
    var full = episode ("A", 1.0, 125);
    full.hls_1080 = "1080";
    full.hls_720 = "720";
    full.hls_480 = "480";
    assert (Kitsune.EpisodeFlows.subtitle (full, 0.0) == "2 min — 1080p / 720p / 480p");
}

private void test_ordinal_formatting_parity () {
    // Fractional ordinals use the shortest round-tripping representation,
    // matching Python 1.0.0 str(float) rather than raw binary noise.
    assert (Kitsune.EpisodeFlows.title (episode ("A", 0.1)) == "0.1. A");
    assert (Kitsune.EpisodeFlows.title (episode ("A", 1e15)) == "1000000000000000. A");
    assert (Kitsune.EpisodeFlows.title (episode ("A", 1e15 + 2)) == "1000000000000002. A");
    // The decimal separator must be a dot regardless of the active locale.
    GLib.Environment.set_variable ("LC_NUMERIC", "de_DE.UTF-8", true);
    assert (Kitsune.EpisodeFlows.title (episode ("A", 2.5)) == "2.5. A");
    GLib.Environment.set_variable ("LC_NUMERIC", "C.UTF-8", true);
}

private void test_gettext_msgids () {
    // The msgids must match upstream 1.0.0 exactly: "Episode {}",
    // "Remaining: {} min of {} min", and a standalone "min".
    GLib.Environment.set_variable ("LC_MESSAGES", "C", true);
    assert (Kitsune.EpisodeFlows.title (new Kitsune.Episode () {ordinal = 7.0}) == "Episode 7");
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), 62.0) == "Remaining: 1 min of 2 min");
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), -1.0) == "Watched (2 min)");
    // The Russian catalog is only loaded when the app initializes gettext
    // (approved Phase 6C scope), so the pure suite asserts the msgid-bearing
    // English behavior and the standalone "min" msgid instead.
    assert (Kitsune.EpisodeFlows.subtitle (episode ("A", 1.0, 125), -1.0) == "Watched (2 min)");
}


// --- E2: EpisodePreviewCard and cancellable ImageLoader -----------------

private const string TEST_CERT_PEM = """-----BEGIN CERTIFICATE-----
MIIDJDCCAgygAwIBAgIUOQz/zQhQLPa2DlQNV3XC9Frcom0wDQYJKoZIhvcNAQEL
BQAwFDESMBAGA1UEAwwJbG9jYWxob3N0MCAXDTI2MTIwOTIxNTIzMloYDzIxMjYx
MTE1MjE1MjMyWjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwggEiMA0GCSqGSIb3DQEB
AQUAA4IBDwAwggEKAoIBAQCT+PJWzaZgdInC9WuJNmxPq5RVQx16+I8ZBSSSF1Bs
L8kvM+/9Eg7sY3RTRAHhqcNQmGcm2+qRxaQ4RCe8YOMHtYvL4PUcgk+7s39SLkOL
T81aPMEvhXlLuQ6SOqWh4kVM++RGqtST8RoVL3Lvfqc5TL5OLaYtCLVJgW0FJeNj
3OzP3TFwW+rhceHixSarYmfHqCN5wTnOZAW7T4F//eP9viPZ2sRnohjq110O2gCX
E9ZZXdHA4qQMifOIAy0E8qmhm6gHB4UTlgg0uzjBFYL57I3rDX0MJnnHpn+T/9H6
uO/EBwqWHZO9zgEwzGMYJuPSq9a2M4MV0zbzg1MEvk8LAgMBAAGjbDBqMB0GA1Ud
DgQWBBT8hfD2JseTSUc9Rq8ULzgYJxiNzjAfBgNVHSMEGDAWgBT8hfD2JseTSUc9
Rq8ULzgYJxiNzjAMBgNVHRMEBTADAQH/MBoGA1UdEQQTMBGHBH8AAAGCCWxvY2Fs
aG9zdDANBgkqhkiG9w0BAQsFAAOCAQEAiMZ1Dg3mp2slO2BFuRPJ1BuVAQA3Q+ez
Y7jQDLwTY+7pVUt25PQxvo001O2r+YdLkx1zCz0qZACv225/6rJPLWzldT8KSaq8
zWXLxBz2O4NSoYeKBoGOPl9yyFK6WblzSWyqF2B7bUJpq5TPSsxv4976YPom/O2X
x/gvmRrSND9tdWuEMKsHhaHECoiSHgjzJFwxf74Z7xWn+kQTSsHieQcTQdZvPlDY
ftl84DEEE6wYNB85jqAV93MU9236R7/8/082qnel78gcYiee5WSuFSvN+e+CMxrs
qK3+gCD5ByRRxxakouxGU8surExUBsl4Ej0d48+i/x+oRoOGv0kstA==
-----END CERTIFICATE-----
""";

private const string TEST_KEY_PEM = """-----BEGIN PRIVATE KEY-----
MIIEvAIBADANBgkqhkiG9w0BAQEFAASCBKYwggSiAgEAAoIBAQCT+PJWzaZgdInC
9WuJNmxPq5RVQx16+I8ZBSSSF1BsL8kvM+/9Eg7sY3RTRAHhqcNQmGcm2+qRxaQ4
RCe8YOMHtYvL4PUcgk+7s39SLkOLT81aPMEvhXlLuQ6SOqWh4kVM++RGqtST8RoV
L3Lvfqc5TL5OLaYtCLVJgW0FJeNj3OzP3TFwW+rhceHixSarYmfHqCN5wTnOZAW7
T4F//eP9viPZ2sRnohjq110O2gCXE9ZZXdHA4qQMifOIAy0E8qmhm6gHB4UTlgg0
uzjBFYL57I3rDX0MJnnHpn+T/9H6uO/EBwqWHZO9zgEwzGMYJuPSq9a2M4MV0zbz
g1MEvk8LAgMBAAECggEAAQcXGR7nhhROdUytY7AS6NYTuyiIAWJ4N/UZr8FlXRhT
M4vkTE5+TQpUdKmXFmv5P8uMgoVqJ9CxbHSeDrMLkJz5rL+nZCchik0GWC9FvSd0
5n4Kh3EhX7MYKfrUoKmzeoPmA3mh7VRyLm3RxLO3/Jq5raL9MaM1rcjY1X18X/qr
ntOhVTLfOqnk63Qb34iGosUoKrirAiEWqjoBcs+jWldYwmldUCBIPHuDENhDC4Jc
7EFhKHBrAi+gOMgji6wFRCvgQxfMw1HjGH2bL1lmvFIOz1L8Tle586iOVswN/nlT
tDEVBIGCTjF0F1QnfnUvTyOGAZrNFIBDMp38nR5y8QKBgQDGPR+1a4CjcaQLwBeu
qMMghV+N4XpeEuycrKJmzGyPi27KztspAXbPuqF8ALJABQz2OC7LtYu3RtiLrkPV
scF63MeCYnNwI1EIFH+dncDbJaVphd19TquE1yGsjPLg6ej9ntZ3bjFv1CPqRvt9
K3nN122qaBch4+2z7GnSF9D/MQKBgQC/FmVHzx93sSoHPxB13jbyKk8udQe8oaJF
WmorlW3N8X6hE41+oGvC/kuxbEWfhASR+pSvWCmVuW5vNtB/pS0Xyed+nkNcNM1A
B9dM/DF0te3UaK1ZE2ubA+sYMgrnNQCXBVhjxLtommdID6Rg2LP3VZt0gWaERUuT
N+1pDnM6+wKBgFJejXFVZNME4hPb0jtJdiJqKKUMXkr+dAA5nxU1tZoDZpqwTtIA
AL0ZoAWlSGtfbd5Uw+Ty30XdExce5qLBRFJnsCJWA/9BPWctFUWJidvFDbEF5V0u
tgfxV9WZj0WzC5NuT1C6oaIEtJOgwNhmmyrTa4bVz17OlTMgdWvNZ5LRAoGAeP2d
M1KaAhdTHTN5IKiK8dqIOEoxk+Zj8LXG88GxvOxj2Wmf9cVtdhG9q6F6k/3rRuL6
seuIqRy4KAL1EV1sp9tXkHx0+jUUoK5WTJCCX/uxkwSUfgol4AkjGjbVYH/W18iy
prkyUJEzRBVjZ07O5JR30dT9LFMT/ysyT4quu3ECgYB0AC8DcFKume0xqR3itXB6
rqPrySE4JsZeXXIjsrD5r9ATBgdvIijVfdVXK/YRN1Jbw8fq78TcUT+G135xIxg9
7Z+JkGwHMgLN3s446kfv7VjqETHuuymPa0+vO0zNhKthw4fzNhwP8nCdEo3hn6sl
lHFMHP0T+WKtEVXB8Y3n/w==
-----END PRIVATE KEY-----
""";



private const string CARD_PNG_BASE64 =
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";

private string card_anchors_path;

private uint8[] card_png_bytes () {
    return GLib.Base64.decode (CARD_PNG_BASE64);
}

// Loopback HTTPS image server with a pause gate: /slow holds the response
// open until the test releases it, so replacement/cancellation can be timed.
private class CardImageServer : Object {
    internal Soup.Server server;
    internal string base_url;
    internal int total_hits = 0;
    private GLib.HashTable<string, int> hits;
    internal Soup.ServerMessage? paused_message = null;
    internal bool paused = false;

    internal CardImageServer () throws GLib.Error {
        var certificate = new GLib.TlsCertificate.from_pem (TEST_CERT_PEM + TEST_KEY_PEM, -1);
        server = new Soup.Server ("server-header", "Kitsune-Test", "tls-certificate", certificate);
        hits = new GLib.HashTable<string, int> (GLib.str_hash, GLib.str_equal);
        server.add_handler (null, handle_request);
        server.listen_local (0, Soup.ServerListenOptions.HTTPS);
        base_url = "https://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~CardImageServer () {
        server.disconnect ();
    }

    internal int hits_for (string path) {
        int? count = hits.get (path);
        return count ?? 0;
    }

    private static void respond (Soup.ServerMessage message, uint status, uint8[] data) {
        message.set_status (status, null);
        message.set_response ("image/png", Soup.MemoryUse.COPY, data);
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        total_hits++;
        hits.set (path, hits_for (path) + 1);
        if (path == "/slow") {
            paused = true;
            paused_message = message;
            return;
        }
        if (path == "/missing") {
            message.set_status (404, null);
            message.set_response ("text/plain", Soup.MemoryUse.COPY, "no".data);
            return;
        }
        respond (message, 200, card_png_bytes ());
    }

    internal void release () {
        if (paused_message != null) {
            var message = paused_message;
            paused_message = null;
            paused = false;
            respond (message, 200, card_png_bytes ());
        }
    }
}

private Soup.Session card_session () throws GLib.Error {
    var session = new Soup.Session ();
    session.tls_database = GLib.TlsFileDatabase.@new (card_anchors_path);
    return session;
}

private void pump (int64 milliseconds) {
    int64 deadline = GLib.get_monotonic_time () + milliseconds * 1000;
    var context = GLib.MainContext.default ();
    while (GLib.get_monotonic_time () < deadline) {
        context.iteration (false);
    }
}

private void pump_until (GLib.SourceFunc condition, int64 timeout_ms) {
    int64 deadline = GLib.get_monotonic_time () + timeout_ms * 1000;
    var context = GLib.MainContext.default ();
    while (!condition () && GLib.get_monotonic_time () < deadline) {
        context.iteration (true);
    }
}

private Kitsune.EpisodePreviewCard make_card (Kitsune.ImageLoader loader) {
    var card = new Kitsune.EpisodePreviewCard (loader);
    var window = new Gtk.Window ();
    window.set_child (card);
    window.show ();
    return card;
}

private bool has_class (string[] classes, string name) {
    foreach (var entry in classes) {
        if (entry == name) {
            return true;
        }
    }
    return false;
}

private bool card_has_blur (Gtk.Widget widget) {
    if (has_class (widget.get_css_classes (), "episode-blur")) {
        return true;
    }
    for (unowned Gtk.Widget child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (card_has_blur (child)) {
            return true;
        }
    }
    return false;
}

private bool card_non_picture_has_blur (Gtk.Widget card) {
    var picture = card_picture (card);
    for (unowned Gtk.Widget child = card_overlay (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        if (child != picture && card_has_blur (child)) {
            return true;
        }
    }
    return false;
}

private Gtk.Picture? card_picture (Gtk.Widget card) {
    var overlay = (Gtk.Overlay?) ((Gtk.Box) card).get_first_child ();
    return (Gtk.Picture?) overlay.get_child ();
}

private Gtk.Overlay card_overlay (Gtk.Widget card) {
    return (Gtk.Overlay) ((Gtk.Box) card).get_first_child ();
}

private bool card_has_fallback (Gtk.Widget card) {
    for (unowned Gtk.Widget child = card_overlay (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        var image = child as Gtk.Image ?? child.get_first_child () as Gtk.Image;
        if (image != null && image.get_icon_name () == "net.armatik.Kitsune.image-missing-symbolic") {
            return true;
        }
    }
    return false;
}

private bool card_check_visible (Gtk.Widget card) {
    for (unowned Gtk.Widget child = card_overlay (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        var image = child as Gtk.Image ?? child.get_first_child () as Gtk.Image;
        if (child.visible && image != null &&
            image.get_icon_name () == "net.armatik.Kitsune.object-select-symbolic" &&
            has_class (image.get_css_classes (), "episode-check")) {
            return true;
        }
    }
    return false;
}

private bool card_progress_visible (Gtk.Widget card) {
    for (unowned Gtk.Widget child = card_overlay (card).get_first_child ();
        child != null; child = child.get_next_sibling ()) {
        var box = child as Gtk.Box;
        if (box == null || !box.visible) {
            continue;
        }
        var separator = box.get_first_child () as Gtk.Box;
        if (separator != null &&
            has_class (separator.get_css_classes (), "episode-separator")) {
            return true;
        }
    }
    return false;
}

private void test_card_geometry_overlays_and_blur () {
    try {
        print ("start\n");
        var fixture = new CardImageServer ();
        print ("server made\n");
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-ep-card-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, card_session ());
        print ("loader made\n");
        var card = make_card (loader);
        print ("card made\n");

        assert (card.width_request == 240);
        assert (card.height_request == 135);

        var ep = episode ("Beginning", 1.0, 125);
        ep.preview = fixture.base_url + "/a.png";
        card.set_episode (ep, 0.0, true);
        print ("set_episode done\n");
        // Unwatched + blur setting: blur lands on the picture only.
        assert (card_has_blur (card_picture (card)));
        assert (!card_non_picture_has_blur (card));

        // Watched episode: check overlay, no progress, no blur.
        card.set_episode (ep, -1.0, true);
        assert (card_check_visible (card));
        assert (!card_progress_visible (card));
        assert (!card_has_blur (card_picture (card)));

        // Partial progress: progress overlay, no check, no blur.
        card.set_episode (ep, 62.0, true);
        assert (card_progress_visible (card));
        assert (!card_check_visible (card));
        assert (!card_has_blur (card_picture (card)));

        // Blur off: never applied.
        card.set_episode (ep, 0.0, false);
        assert (!card_has_blur (card_picture (card)));

        pump (300);
        assert (card_picture (card).get_paintable () != null);
        assert (fixture.hits_for ("/a.png") == 1);

        // Failure fallback: 404 installs the missing-image overlay once.
        ep.preview = fixture.base_url + "/missing";
        card.set_episode (ep, 0.0, false);
        pump (300);
        assert (card_has_fallback (card));

        // No preview URL: immediate fallback, no spinner, no request.
        int before = fixture.total_hits;
        ep.preview = null;
        card.set_episode (ep, 0.0, false);
        assert (card_has_fallback (card));
        assert (fixture.total_hits == before);

        remove_tree (root);
        fixture.server.disconnect ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_card_stale_replacement_and_cancellation () {
    try {
        var fixture = new CardImageServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-ep-card-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, card_session ());
        var card = make_card (loader);

        var first = episode ("A", 1.0, 125);
        first.preview = fixture.base_url + "/slow";
        var second = episode ("B", 2.0, 125);
        second.preview = fixture.base_url + "/b.png";

        // Pause response A, switch to episode B, release A.
        card.set_episode (first, 0.0, false);
        pump_until (() => fixture.paused, 2000);
        assert (fixture.paused);
        card.set_episode (second, 0.0, false);
        pump_until (() => fixture.hits_for ("/b.png") == 1, 2000);
        fixture.release ();
        pump (300);

        // Exactly one completion updated the card: B's texture is installed.
        assert (card_picture (card).get_paintable () != null);
        assert (!card_has_fallback (card));
        assert (fixture.hits_for ("/slow") == 1);
        assert (fixture.hits_for ("/b.png") == 1);

        // Disposal cancels the in-flight request and no stale completion lands.
        var third = episode ("C", 3.0, 125);
        third.preview = fixture.base_url + "/slow";
        card.set_episode (third, 0.0, false);
        pump_until (() => fixture.paused, 2000);
        card.unparent ();
        pump (100);
        fixture.release ();
        pump (200);
        assert (card_picture (card).get_paintable () == null);

        remove_tree (root);
        fixture.server.disconnect ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private void test_loader_cancellation () {
    try {
        var fixture = new CardImageServer ();
        var root = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-ep-card-XXXXXX"));
        var loader = new Kitsune.ImageLoader (root, card_session ());

        var cancellable = new GLib.Cancellable ();
        int completions = 0;
        Gdk.Texture? result = null;
        loader.load_with.begin (fixture.base_url + "/slow", cancellable, (source, task) => {
            try {
                result = loader.load_with.end (task);
            } catch (GLib.Error error) {
                result = null;
            }
            completions++;
        });
        pump_until (() => fixture.paused, 2000);
        cancellable.cancel ();
        pump_until (() => completions == 1, 2000);
        assert (completions == 1);
        assert (result == null);
        assert (!disk_path (root, fixture.base_url + "/slow", ".jpg").query_exists (null));

        // Pre-cancelled request completes without any server hit.
        int before = fixture.total_hits;
        var cancelled = new GLib.Cancellable ();
        cancelled.cancel ();
        int completions2 = 0;
        loader.load_with.begin (fixture.base_url + "/b.png", cancelled, (source, task) => {
            completions2++;
        });
        pump_until (() => completions2 == 1, 2000);
        assert (completions2 == 1);
        assert (fixture.total_hits == before);

        remove_tree (root);
        fixture.server.disconnect ();
    } catch (GLib.Error error) {
        GLib.error ("Unexpected test error: %s", error.message);
    }
}

private GLib.File disk_path (GLib.File root, string url, string ext) {
    var hash = GLib.Checksum.compute_for_string (GLib.ChecksumType.SHA256, url);
    return root.get_child (hash.substring (0, 16) + ext);
}

private void remove_tree (GLib.File file) {
    try {
        var enumerator = file.enumerate_children ("standard::name,standard::type",
            GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS, null);
        GLib.FileInfo? info;
        while ((info = enumerator.next_file (null)) != null) {
            var child = file.get_child (info.get_name ());
            if (info.get_file_type () == GLib.FileType.DIRECTORY) {
                remove_tree (child);
            } else {
                child.delete (null);
            }
        }
        file.delete (null);
    } catch (GLib.Error error) {
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    Adw.init ();

    try {
        var anchors_dir = GLib.DirUtils.make_tmp ("kitsune-ep-card-anchors-XXXXXX");
        card_anchors_path = GLib.Path.build_filename (anchors_dir, "cert.pem");
        GLib.FileUtils.set_contents (card_anchors_path, TEST_CERT_PEM);
    } catch (GLib.Error error) {
        GLib.error ("Could not prepare TLS anchors: %s", error.message);
    }
    Test.add_func ("/episode-flows/watch-before-text-and-casefold", test_filter_watch_before_text_and_casefold);
    Test.add_func ("/episode-flows/ordinal-and-name-search", test_filter_ordinal_and_name_search);
    Test.add_func ("/episode-flows/zero-and-unset-positions", test_filter_zero_and_unset_positions_are_unwatched);
    Test.add_func ("/episode-flows/newest-first-reversal", test_filter_newest_first_is_reversal_only);
    Test.add_func ("/episode-flows/title-formatting", test_title_formatting);
    Test.add_func ("/episode-flows/subtitle-formatting", test_subtitle_formatting);
    Test.add_func ("/episode-flows/ordinal-formatting-parity", test_ordinal_formatting_parity);
    Test.add_func ("/episode-flows/gettext-msgids", test_gettext_msgids);
    Test.add_func ("/episode-flows/card-geometry-overlays-blur", test_card_geometry_overlays_and_blur);
    Test.add_func ("/episode-flows/card-stale-replacement-cancellation", test_card_stale_replacement_and_cancellation);
    Test.add_func ("/episode-flows/loader-cancellation", test_loader_cancellation);
    int result = Test.run ();
    remove_tree (GLib.File.new_for_path (GLib.Path.get_dirname (card_anchors_path)));
    return result;
}