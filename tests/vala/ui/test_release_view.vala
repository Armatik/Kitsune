// SPDX-License-Identifier: GPL-3.0-or-later

private const string FULL_RELEASE_JSON = """
{
  "id": 42,
  "alias": "fixture-release",
  "name": {"main": "Fixture title", "english": "Fixture English"},
  "description": "Fixture description",
  "type": {"value": "TV"},
  "year": 2024,
  "season": {"value": "winter"},
  "age_rating": {"value": "R18_PLUS", "is_adult": true},
  "episodes_total": 2,
  "is_ongoing": true,
  "publish_day": {"description": "Monday"},
  "genres": [{"id": 1, "name": "Drama"}, {"id": 2, "name": "Comedy"}],
  "episodes": [
    {"id": "episode-1", "name": "Beginning", "ordinal": 1, "sort_order": 1, "duration": 1440},
    {"id": "episode-2", "ordinal": 2, "sort_order": 2, "duration": 1500}
  ],
  "members": [{"id": "member-1", "nickname": "Alice", "role": {"description": "Director"}}],
  "torrents": [{"id": 7, "size": 1073741824, "label": "Complete", "quality": {"value": "1080p"}, "description": "1-2", "seeders": 5}]
}
""";

private const string EMPTY_RELEASE_JSON = """
{"id": 43, "alias": "empty-release", "name": {"main": "Empty title"}, "episodes": [], "members": [], "torrents": []}
""";

private const string PNG_RED = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==";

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

private class PosterEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    private Soup.ServerMessage? delayed_old = null;

    internal PosterEndpoints () throws GLib.Error {
        var certificate = new GLib.TlsCertificate.from_pem (TEST_CERT_PEM + TEST_KEY_PEM, -1);
        server = new Soup.Server ("server-header", "Kitsune-Test", "tls-certificate", certificate);
        server.add_handler (null, handle_request);
        server.listen_local (0, Soup.ServerListenOptions.HTTPS);
        base_url = "https://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    internal void release_old_poster () {
        if (delayed_old != null) {
            delayed_old.set_status (200, null);
            delayed_old.set_response ("image/png", Soup.MemoryUse.COPY, GLib.Base64.decode (PNG_RED));
            delayed_old.unpause ();
            delayed_old = null;
        }
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        if (path == "/old.png") {
            delayed_old = message;
            message.pause ();
            return;
        }
        message.set_status (200, null);
        message.set_response ("image/png", Soup.MemoryUse.COPY, GLib.Base64.decode (PNG_RED));
    }
}

private class ReleaseEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal bool fail_release = false;
    internal bool fail_transport = false;
    internal bool with_franchise = false;
    internal bool delay_first_related = false;
    internal bool delay_related_poster = false;
    internal int release_requests = 0;
    internal int related_requests = 0;
    internal int related_poster_requests = 0;
    internal int own_rating_requests = 0;
    internal string release_json = FULL_RELEASE_JSON;
    internal int comments_count = 0;
    internal string comment_data = "[]";
    internal int comment_requests = 0;
    internal string? held_path;
    internal Soup.ServerMessage? held_message;
    private Soup.ServerMessage? delayed_related_message = null;
    private Soup.ServerMessage? delayed_related_poster_message = null;

    internal void finish_held_request () {
        var message = held_message;
        held_message = null;
        held_path = null;
        message.set_status (200, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, release_json.data);
        message.unpause ();
    }

    internal void release_related () {
        if (delayed_related_message != null) {
            respond_franchise (delayed_related_message);
            delayed_related_message.unpause ();
            delayed_related_message = null;
        }
    }

    internal void release_related_poster (bool success) {
        assert (delayed_related_poster_message != null);
        if (success) {
            delayed_related_poster_message.set_status (200, null);
            delayed_related_poster_message.set_response ("image/png", Soup.MemoryUse.COPY,
                GLib.Base64.decode (PNG_RED));
        } else {
            delayed_related_poster_message.set_status (404, null);
        }
        delayed_related_poster_message.unpause ();
        delayed_related_poster_message = null;
    }

    private void respond_franchise (Soup.ServerMessage message) {
        message.set_status (200, null);
        string poster_json = delay_related_poster
            ? ",\"poster\":{\"src\":\"%s/related.png\"}".printf (base_url)
            : "";
        string body = with_franchise
            ? "[{\"id\":\"franchise\",\"name\":\"Fixture franchise\",\"franchise_releases\":[{\"release\":{\"id\":42,\"name\":{\"main\":\"Fixture title\"}}},{\"release\":{\"id\":44,\"name\":{\"main\":\"Related title\"}%s}}]}]".printf (poster_json)
            : "[]";
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
    }

    internal ReleaseEndpoints () throws GLib.Error {
        server = new Soup.Server (null);
        server.add_handler ("/", handle_request);
        server.listen_local (0, 0);
        var uris = server.get_uris ();
        base_url = "http://127.0.0.1:%u".printf (uris.data.get_port ());
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        if (fail_transport) {
            try {
                message.get_socket ().close ();
            } catch (GLib.Error error) {
            }
            return;
        }
        if (path == held_path) {
            if (path.has_prefix ("/anime/releases/")) {
                release_requests++;
            }
            assert (held_message == null);
            held_message = message;
            message.pause ();
            return;
        }
        if (path == "/network-probe") {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, "{}".data);
            return;
        }
        if (path.has_suffix ("/comments")) {
            if (message.get_method () == "POST") {
                message.set_status (500, null);
                return;
            }
            comment_requests++;
            message.set_status (200, null);
            string body = """{"data":%s,"meta":{"next":null,"has_more":false,"comments_count":%d}}""".printf (
                comment_data, comments_count);
            message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
            return;
        }
        if (path.has_suffix ("/rating")) {
            own_rating_requests++;
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                "{\"release_id\":42,\"score\":null}".data);
            return;
        }
        if (path.has_prefix ("/anime/releases/")) {
            release_requests++;
            if (fail_release) {
                message.set_status (500, null);
                return;
            }
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, release_json.data);
            return;
        }
        if (path.has_prefix ("/anime/franchises/release/")) {
            related_requests++;
            if (delay_first_related && related_requests == 1) {
                delayed_related_message = message;
                message.pause ();
                return;
            }
            respond_franchise (message);
            return;
        }
        if (path == "/related.png") {
            related_poster_requests++;
            delayed_related_poster_message = message;
            message.pause ();
            return;
        }
        if (path == "/old.png" || path == "/new.png") {
            message.set_status (404, null);
            return;
        }
        message.set_status (404, null);
    }
}

private Gtk.Widget? find_descendant (Gtk.Widget root, GLib.Type type) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type) {
            return child;
        }
        var found = find_descendant (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? find_button (Gtk.Widget root, string label) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.get_label () == label) {
            return button;
        }
        var found = find_button (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private bool has_label (Gtk.Widget root, string text) {
    var label = root as Gtk.Label;
    if (label != null && label.get_label () == text) {
        return true;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (has_label (child, text)) {
            return true;
        }
    }
    return false;
}

private Gtk.ListBox? find_episodes_list (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var list = child as Gtk.ListBox;
        if (list != null && list.get_selection_mode () == Gtk.SelectionMode.NONE &&
            list.get_parent () is Gtk.Box) {
            return list;
        }
        var found = find_episodes_list (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Label? find_label (Gtk.Widget root, string text) {
    var label = root as Gtk.Label;
    if (label != null && label.get_label () == text) {
        return label;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_label (child, text);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private bool has_opacity (Gtk.Widget root, double expected) {
    if (GLib.Math.fabs (root.opacity - expected) < 0.001) {
        return true;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (has_opacity (child, expected)) {
            return true;
        }
    }
    return false;
}

private int count_list_rows (Gtk.Widget root, int expected_index = 0) {
    int index = 0;
    return count_list_rows_inner (root, ref index, expected_index);
}

private int count_list_rows_inner (Gtk.Widget root, ref int index, int expected_index) {
    var list = root as Gtk.ListBox;
    if (list != null && list.get_parent () is Gtk.Box) {
        if (index == expected_index) {
            int count = 0;
            for (var row = list.get_first_child (); row != null; row = row.get_next_sibling ()) {
                count++;
            }
            return count;
        }
        index++;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        int result = count_list_rows_inner (child, ref index, expected_index);
        if (result >= 0) {
            return result;
        }
    }
    return -1;
}

private Adw.ActionRow? find_action_row (Gtk.Widget root, string title) {
    var row = root as Adw.ActionRow;
    if (row != null && row.title == title) {
        return row;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_action_row (child, title);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Picture? find_poster (Gtk.Widget root) {
    var picture = root as Gtk.Picture;
    if (picture != null && ((Gtk.Buildable) picture).get_buildable_id () == "poster") {
        return picture;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_poster (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private bool spin_until (owned GLib.SourceFunc condition, int timeout_ms = 5000) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (!condition ()) {
        if (timer.elapsed () * 1000 > timeout_ms) {
            return false;
        }
        while (GLib.MainContext.default ().iteration (false)) {}
        GLib.Thread.usleep (2000);
    }
    return true;
}

private void spin_for (int milliseconds) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (timer.elapsed () * 1000 < milliseconds) {
        while (GLib.MainContext.default ().iteration (false)) {}
        GLib.Thread.usleep (2000);
    }
}

private void release_set_offline (ReleaseEndpoints endpoints, Kitsune.ApiTransport transport,
                                  bool offline) {
    endpoints.fail_transport = offline;
    bool completed = false;
    transport.request_json.begin ("GET", "/network-probe", null, null, (source, result) => {
        try {
            transport.request_json.end (result);
        } catch (Kitsune.ApiError error) {
        }
        completed = true;
    });
    assert (spin_until (() => completed));
    assert (transport.offline == offline);
}

private Kitsune.Release release_from_json (string source) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (source, -1);
        return new Kitsune.Release.from_json (parser.get_root ());
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private Kitsune.ImageLoader test_image_loader () {
    var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-view-XXXXXX"));
    return new Kitsune.ImageLoader (directory);
}

private Kitsune.ImageLoader poster_image_loader () {
    try {
        var directory = GLib.File.new_for_path (GLib.DirUtils.make_tmp ("kitsune-release-view-posters-XXXXXX"));
        var anchors = directory.get_child ("anchors.pem");
        GLib.FileUtils.set_contents (anchors.get_path (), TEST_CERT_PEM, -1);
        var session = new Soup.Session ();
        session.tls_database = GLib.TlsFileDatabase.@new (anchors.get_path ());
        return new Kitsune.ImageLoader (directory, session);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private Adw.ApplicationWindow show_view (Kitsune.ReleaseView view, int width = 900) {
    var window = new Adw.ApplicationWindow (null);
    var navigation = new Adw.NavigationView ();
    window.set_content (navigation);
    window.set_default_size (width, 700);
    navigation.push (view);
    window.present ();
    return window;
}

private void test_release_content_widths () {
    var endpoints = new ReleaseEndpoints () { with_franchise = true };
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader ());
    var window = show_view (view, 1680);
    var section = find_descendant (view, typeof (Kitsune.CommentsSection));
    var stack = section.get_ancestor (typeof (Gtk.Stack)) as Gtk.Stack;
    var tabs = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
    assert (spin_until (() => view.get_width () >= 1500 && tabs.n_toggles == 5));
    var hero = find_label (view, "Fixture English").get_ancestor (typeof (Adw.Clamp)) as Adw.Clamp;
    assert (hero != null && hero.maximum_size == 1250 + 2 * 24);
    assert (hero.child.get_width () > 1100 && hero.child.get_width () <= hero.maximum_size);
    foreach (string name in new string[] { "episodes", "related", "team", "torrents" }) {
        tabs.active_name = name;
        var page = stack.get_child_by_name (name);
        assert (spin_until (() => page.get_mapped () && page.get_width () > 0));
        assert (page.get_width () == hero.child.get_width () - 48);
        assert (page.get_width () <= 1250);
    }
    tabs.active_name = "comments";
    var comments = find_descendant (section, typeof (Adw.Clamp)) as Adw.Clamp;
    assert (comments.maximum_size == 760);
    assert (spin_until (() => comments.child.get_width () > 650 && comments.child.get_width () <= 760));
    window.destroy ();
}

private void test_poster_stays_fixed () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.held_path = "/anime/releases/fixture-release";
    endpoints.comment_data = """[{"id":"long","message":"%s","author":{"nickname":"Fox"}}]""".printf (string.nfill (90, 'x').replace ("x", "Text\\n"));
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader ());
    var settings = view.get_settings ();
    bool previous = settings.gtk_enable_animations;
    settings.gtk_enable_animations = true;
    var window = show_view (view, 1750);
    window.set_default_size (1750, 960);
    var poster = find_poster (view);
    var tabs = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
    assert (spin_until (() => endpoints.held_message != null && poster.get_height () > 0));
    int width = poster.get_width ();
    int height = poster.get_height ();
    assert (width == 250 && height == 350);
    var pixels = new Gdk.Pixbuf (Gdk.Colorspace.RGB, false, 8, 700, 1000);
    pixels.fill (0x667788ff);
    poster.paintable = Gdk.Texture.for_pixbuf (pixels);
    spin_for (100);
    assert (poster.get_width () == width && poster.get_height () == height);
    endpoints.finish_held_request ();
    spin_for (150);
    Graphene.Rect initial;
    assert (poster.compute_bounds (view, out initial));
    uint tick = view.add_tick_callback ((widget, clock) => {
        Graphene.Rect current;
        assert (poster.compute_bounds (view, out current));
        assert_cmpfloat (current.origin.x, CompareOperator.EQ, initial.origin.x);
        return Source.CONTINUE;
    });
    foreach (string tab in new string[] { "comments", "team", "episodes", "torrents" }) {
        tabs.active_name = tab;
        spin_for (260);
        assert (poster.get_width () == width && poster.get_height () == height);
    }
    view.remove_tick_callback (tick);
    settings.gtk_enable_animations = previous;
    window.destroy ();
}

private void test_scroll_and_short_tab (bool animated) {
    var endpoints = new ReleaseEndpoints ();
    endpoints.comment_data = """[{"id":"long","message":"%s","author":{"nickname":"Fox"}}]""".printf (string.nfill (170, 'x').replace ("x", "Text\\n"));
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader ());
    var settings = view.get_settings ();
    bool previous = settings.gtk_enable_animations;
    settings.gtk_enable_animations = animated;
    var window = show_view (view, 900);
    try {
        var tabs = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
        var section = find_descendant (view, typeof (Kitsune.CommentsSection));
        var viewport = section.get_ancestor (typeof (Gtk.Viewport)) as Gtk.Viewport;
        var stack = section.get_ancestor (typeof (Gtk.Stack)) as Gtk.Stack;
        assert (spin_until (() => tabs.get_mapped () && endpoints.comment_requests > 0));
        var adj = viewport.vadjustment;
        tabs.active_name = "comments";
        assert (spin_until (() => !stack.transition_running && adj.upper > 2500));
        Graphene.Rect bounds;
        assert (tabs.compute_bounds (viewport.child, out bounds));
        double edge = bounds.origin.y + bounds.size.height;
        var up = find_button_by_tooltip (view, "Scroll to top");
        assert (up != null);
        var reveal = up.get_ancestor (typeof (Gtk.Revealer)) as Gtk.Revealer;
        adj.value = edge - 5;
        spin_for (50);
        assert (!reveal.reveal_child);
        adj.value = edge + 5;
        assert (spin_until (() => reveal.reveal_child));
        if (!animated) {
            assert (spin_until (() => !reveal.reveal_child));
            adj.changed ();
            assert (!reveal.reveal_child);
            adj.value = edge + 25;
            assert (spin_until (() => reveal.reveal_child));
        }
        up.clicked ();
        assert (spin_until (() => adj.value < 1 && !reveal.reveal_child));
        // Switch with the tab bar still on screen. The short page should
        // adjust only as far as necessary, without an instant jump.
        double start = bounds.origin.y - 20;
        adj.value = start;
        spin_for (50);
        tabs.active_name = "episodes";
        if (animated) {
            assert (spin_until (() => adj.value < start - 1 && adj.value > 100));
        }
        assert (spin_until (() => !stack.transition_running && adj.value <= 100));
        assert (!reveal.reveal_child);
        tabs.active_name = "comments";
        assert (spin_until (() => !stack.transition_running && adj.upper > 2500));
        adj.value = adj.upper - adj.page_size;
        assert (spin_until (() => reveal.reveal_child));
        tabs.active_name = "team";
        assert (spin_until (() => !stack.transition_running && adj.value < 1 && !reveal.reveal_child));
    } finally {
        window.destroy ();
        settings.gtk_enable_animations = previous;
    }
}

private void test_fixture_population () {
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (FULL_RELEASE_JSON);
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());

    assert (view.title == "Fixture title");
    assert (has_label (view, "Fixture title"));
    assert (has_label (view, "Fixture English"));
    assert (has_label (view, "Drama"));
    assert (has_label (view, "Comedy"));
    assert (has_label (view, "Type:"));
    assert (has_label (view, "TV"));
    assert (has_label (view, "Year:"));
    assert (has_label (view, "2024"));
    assert (has_label (view, "Season:"));
    assert (has_label (view, "Winter"));
    assert (has_label (view, "Age rating:"));
    assert (has_label (view, "18+"));
    assert (has_label (view, "Episodes:"));
    assert (has_label (view, "2"));
    assert (has_label (view, "Status:"));
    assert (has_label (view, "Ongoing"));
    assert (has_label (view, "Release day:"));
    assert (has_label (view, "Monday"));
    var description = find_label (view, "Fixture description");
    assert (description != null && description.get_visible ());
    assert (has_label (view, "1. Beginning"));
    assert (has_label (view, "24 min"));
    assert (has_label (view, "Episode 2"));
    assert (has_label (view, "25 min"));
    assert (has_label (view, "Alice"));
    assert (has_label (view, "Director"));
    assert (has_label (view, "Episodes: 1-2"));
    assert (count_list_rows (view, 0) == 2);
    assert (count_list_rows (view, 2) == 1);
    assert (count_list_rows (view, 3) == 1);
}

private void test_episode_batches () {
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (FULL_RELEASE_JSON);
    Kitsune.Episode[] episodes = release.episodes;
    for (int i = 3; i <= 90; i++) {
        episodes += new Kitsune.Episode () { id = "ep-%d".printf (i), ordinal = i };
    }
    release.episodes = (owned) episodes;
    endpoints.held_path = "/anime/releases/fixture-release";
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());
    var list = find_episodes_list (view);
    assert (list.get_row_at_index (0) != null && list.get_row_at_index (89) == null);
    var search = (Gtk.SearchEntry) find_descendant (view, typeof (Gtk.SearchEntry));
    search.text = "Beginning";
    assert (list.get_row_at_index (1) == null);
    search.text = "";
    var window = show_view (view);
    assert (spin_until (() => list.get_row_at_index (89) != null && endpoints.held_message != null));
    assert (list.get_row_at_index (90) == null);
    endpoints.finish_held_request ();
    assert (spin_until (() => view.release.episodes.length == 2));
    assert (list.get_row_at_index (2) == null);
    window.destroy ();
}

private void test_episode_revalidation () {
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var cached = release_from_json (FULL_RELEASE_JSON);
    cached.episodes[0].hls_720 = "expired";
    var view = new Kitsune.ReleaseView (cached, client, test_image_loader ());
    var list = find_episodes_list (view);
    var first = list.get_row_at_index (0);
    var window = show_view (view);
    assert (spin_until (() => view.release != cached));
    assert (list.get_row_at_index (0) == first);
    Kitsune.Episode? activated = null;
    view.episode_activated.connect ((r, e) => { activated = e; });
    first.activate ();
    assert (activated == view.release.episodes[0] && activated.hls_720 == null);
    window.destroy ();
}

private void test_episode_activation () {
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader ());
    var window = show_view (view);
    Kitsune.Release? got_release = null;
    Kitsune.Episode? got_episode = null;
    view.episode_activated.connect ((r, e) => { got_release = r; got_episode = e; });
    var list = find_episodes_list (view);
    assert (list != null);
    var row = list.get_row_at_index (0);
    assert (row.activatable);
    row.activate ();
    assert (got_release != null && got_release.id == 42);
    assert (got_episode != null && got_episode.id == "episode-1");
    window.destroy ();
}

private void test_episode_row_play_button () {
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader ());
    var window = show_view (view);
    Kitsune.Release? got_release = null;
    Kitsune.Episode? got_episode = null;
    view.episode_activated.connect ((r, e) => { got_release = r; got_episode = e; });
    assert (spin_until (() => episode_row (view, "1. Beginning") != null));
    var row = episode_row (view, "1. Beginning");
    var play = row_play_button (row);
    assert (play != null);
    assert (play.tooltip_text == "Play episode");
    assert (play.has_css_class ("flat"));
    GLib.Signal.emit_by_name (play, "clicked");
    assert (got_release != null && got_release.id == 42);
    assert (got_episode != null && got_episode.id == "episode-1");
    // The button click fires the same episode_activated route exactly once.
    assert (got_episode != null && got_episode.id == "episode-1");
    window.destroy ();
}

private void test_refresh_error_then_retry () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (EMPTY_RELEASE_JSON.replace ("\"id\": 43", "\"id\": 42"));
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());
    var window = show_view (view);

    assert (spin_until (() => find_button (view, "Retry") != null));
    assert (endpoints.release_requests == 1);
    var empty = find_label (view, "Nothing here yet");
    assert (empty != null && !empty.visible);
    endpoints.fail_release = false;
    var retry = find_button (view, "Retry");
    GLib.Signal.emit_by_name (retry, "clicked");
    assert (spin_until (() => endpoints.release_requests == 2 && has_label (view, "1. Beginning")));
    assert (find_button (view, "Retry") == null);
    window.destroy ();
}

private void test_empty_episodes_after_loading () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.release_json = EMPTY_RELEASE_JSON;
    endpoints.held_path = "/anime/releases/empty-release";
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var settings = Gtk.Settings.get_default ();
    int old_dpi = settings.gtk_xft_dpi;
    settings.gtk_xft_dpi = 192 * 1024;
    var view = new Kitsune.ReleaseView (release_from_json (EMPTY_RELEASE_JSON), client, test_image_loader ());
    var window = show_view (view, 360);
    try {
        var empty = find_label (view, "Nothing here yet");
        assert (spin_until (() => endpoints.held_message != null && view.get_mapped ()));
        assert (empty != null && !empty.visible);
        endpoints.finish_held_request ();
        assert (spin_until (() => empty.get_mapped () && empty.get_height () > 0));
        assert (view.get_width () == 360);
        assert (empty.get_ancestor (typeof (Gtk.Viewport)).get_width () <= view.get_width ());
        assert (find_button (view, "Retry") == null);
    } finally {
        window.destroy ();
        settings.gtk_xft_dpi = old_dpi;
    }
}

private void test_prepopulated_refresh_error_then_retry () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (FULL_RELEASE_JSON);
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());
    var window = show_view (view);

    assert (spin_until (() => find_button (view, "Retry") != null));
    assert (endpoints.release_requests == 1);
    endpoints.fail_release = false;
    var retry = find_button (view, "Retry");
    GLib.Signal.emit_by_name (retry, "clicked");
    assert (spin_until (() => endpoints.release_requests == 2 && find_button (view, "Retry") == null));
    window.destroy ();
}

private void test_retry_restarts_delayed_related () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.with_franchise = true;
    endpoints.delay_first_related = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (FULL_RELEASE_JSON);
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());
    var window = show_view (view);

    assert (spin_until (() => endpoints.related_requests == 1 && endpoints.release_requests == 1));
    view.retry ();
    assert (spin_until (() => endpoints.related_requests == 2));
    assert (spin_until (() => find_action_row (view, "Related title") != null));
    endpoints.release_related ();
    window.destroy ();
}

private void test_empty_tabs_hidden () {
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (EMPTY_RELEASE_JSON);
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());
    var toggles = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
    assert (toggles != null);
    assert (toggles.toggles.get_n_items () == 2);
    var toggle = toggles.toggles.get_item (0) as Adw.Toggle;
    assert (toggle.name == "episodes");
    var comments = toggles.toggles.get_item (1) as Adw.Toggle;
    assert (comments.name == "comments");
    assert (comments.label == "Comments");
}

private void test_comments_tab_count_order_and_closed_state () {
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var json = EMPTY_RELEASE_JSON.replace ("\"id\": 43", "\"id\": 42")
        .replace ("\"episodes\": []", "\"comments_count\": 12, \"is_comments_closed\": true, \"episodes\": []");
    var view = new Kitsune.ReleaseView (release_from_json (json), client, test_image_loader ());
    var toggles = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
    var comments = toggles.toggles.get_item (1) as Adw.Toggle;
    assert (comments.name == "comments");
    assert (comments.label == "Comments (12)");
    var section = find_descendant (view, typeof (Kitsune.CommentsSection)) as Kitsune.CommentsSection;
    assert (section != null);
    assert (has_label (section, "Comments are closed"));
    var window = show_view (view, 400);
    assert (spin_until (() => section.has_css_class ("narrow")));
    window.destroy ();
}

private void test_guest_can_sign_in_from_comments () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader ());
    var window = show_view (view, 390);
    int requests = 0;
    view.login_requested.connect (() => { requests++; });
    var tabs = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
    tabs.active_name = "comments";
    var section = find_descendant (view, typeof (Kitsune.CommentsSection)) as Kitsune.CommentsSection;
    var label = find_label (section, "Sign in to comment");
    var button = label.get_ancestor (typeof (Gtk.Button)) as Gtk.Button;
    assert (spin_until (() => button.get_mapped () && button.sensitive));
    button.clicked ();
    assert (requests == 1);
    section.set_closed (true);
    assert (!button.visible);
    button.clicked ();
    assert (requests == 1);
    window.destroy ();
}

private bool fits_release_view (Gtk.Widget widget, Gtk.Widget view) {
    Graphene.Rect bounds;
    if (!widget.compute_bounds (view, out bounds)) {
        return false;
    }
    var toolbar = find_descendant (view, typeof (Adw.ToolbarView)) as Adw.ToolbarView;
    return widget.get_mapped () && bounds.size.height > 0 && bounds.origin.y >= toolbar.top_bar_height - 1 &&
        bounds.origin.y + bounds.size.height <= view.get_height () + 1;
}

private void test_reply_above_keyboard () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.comments_count = 1;
    endpoints.comment_data = """[{"id":"root","message":"Hello","author":{"nickname":"Fox"}}]""";
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url) { token = "fixture" });
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader ());
    var window = show_view (view, 390);
    var tabs = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
    tabs.active_name = "comments";
    var section = find_descendant (view, typeof (Kitsune.CommentsSection)) as Kitsune.CommentsSection;
    assert (spin_until (() => find_button (section, "Reply") != null && section.get_mapped ()));
    var row = find_descendant (section, typeof (Kitsune.CommentRow));
    find_button (row, "Reply").clicked ();
    var composer = find_descendant (row, typeof (Kitsune.CommentComposer));
    var editor = find_descendant (composer, typeof (Gtk.TextView)) as Gtk.TextView;
    assert (spin_until (() => window.get_focus () == editor && fits_release_view (composer, view)));
    // A mobile compositor can leave just the header and a short viewport.
    window.set_default_size (390, 210);
    assert (spin_until (() => view.get_height () <= 210 && fits_release_view (composer, view)));
    editor.buffer.text = string.nfill (600, 'x');
    Gtk.TextIter end;
    editor.buffer.get_end_iter (out end);
    editor.buffer.place_cursor (end);
    assert (spin_until (() => editor.get_height () > 42 && fits_release_view (composer, view)));
    assert (window.get_focus () == editor);
    var send = find_button (composer, "Send");
    assert (send.grab_focus ());
    send.clicked ();
    assert (spin_until (() => has_label (composer, "Failed to post comment") && send.sensitive));
    var status = find_label (composer, "Failed to post comment");
    assert (spin_until (() => fits_release_view (status, view) && fits_release_view (send, view) &&
        fits_release_view (editor, view)));
    assert (editor.buffer.get_char_count () == 600 && window.get_focus () == editor);
    var settings = Gtk.Settings.get_default ();
    int old_dpi = settings.gtk_xft_dpi;
    try {
        settings.gtk_xft_dpi = 192 * 1024;
        assert (spin_until (() => send.icon_name != null && fits_release_view (status, view) &&
            fits_release_view (send, view) && fits_release_view (editor, view)));
        assert (editor.buffer.get_char_count () == 600 && window.get_focus () == editor);
        window.set_default_size (390, 700);
        assert (spin_until (() => send.label == "Send" && editor.get_height () >= 150 &&
            fits_release_view (composer, view)));
    } finally {
        window.destroy ();
        settings.gtk_xft_dpi = old_dpi;
    }
}

private void test_large_text_comments_fit_phone () {
    var settings = Gtk.Settings.get_default ();
    int old_dpi = settings.gtk_xft_dpi;
    var endpoints = new ReleaseEndpoints ();
    endpoints.comments_count = 1;
    endpoints.comment_data = """[{"id":"root","message":"Spoiler","is_spoiler":true,"author":{"nickname":"Fox"}}]""";
    endpoints.release_json = FULL_RELEASE_JSON.replace ("Fixture title", "AnUnusuallyLongUnbrokenReleaseTitle")
        .replace ("Fixture description", "https://example.invalid/" + string.nfill (96, 'a'));
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url) { token = "fixture" });
    settings.gtk_xft_dpi = 192 * 1024;
    var view = new Kitsune.ReleaseView (release_from_json (endpoints.release_json), client, test_image_loader ());
    var window = show_view (view, 360);
    try {
        var tabs = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
        tabs.active_name = "comments";
        var section = find_descendant (view, typeof (Kitsune.CommentsSection)) as Kitsune.CommentsSection;
        assert (spin_until (() => find_button (section, "Reply") != null && section.get_mapped ()));
        var row = find_descendant (section, typeof (Kitsune.CommentRow));
        find_button (row, "Reply").clicked ();
        var composer = find_descendant (row, typeof (Kitsune.CommentComposer));
        assert (spin_until (() => composer.get_width () > 0 && fits_release_view (composer, view)));
        spin_for (100);
        assert (view.get_width () == 360 && section.get_width () <= view.get_width ());
        var send = find_button (composer, "Send");
        Graphene.Rect bounds;
        assert (send != null);
        assert (send.compute_bounds (view, out bounds));
        assert (bounds.origin.x >= 0 && bounds.origin.x + bounds.size.width <= view.get_width ());
    } finally {
        window.destroy ();
        settings.gtk_xft_dpi = old_dpi;
    }
}

private void test_comments_tab_refreshes_positive_and_zero_counts () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    endpoints.comments_count = 3;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var json = EMPTY_RELEASE_JSON.replace ("\"id\": 43", "\"id\": 42");
    var view = new Kitsune.ReleaseView (release_from_json (json), client, test_image_loader ());
    var toggles = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
    var section = find_descendant (view, typeof (Kitsune.CommentsSection)) as Kitsune.CommentsSection;
    assert (spin_until (() => {
        var comments = toggles.toggles.get_item (1) as Adw.Toggle;
        return comments.label == "Comments (3)";
    }));
    var window = show_view (view);
    assert (spin_until (() => endpoints.release_requests == 1));
    spin_for (40);
    assert (endpoints.comment_requests == 1);
    toggles.active_name = "comments";
    var before = toggles.get_toggle_by_name ("comments");
    endpoints.comments_count = 0;
    section.refresh ();
    assert (spin_until (() => {
        var comments = toggles.toggles.get_item (1) as Adw.Toggle;
        return comments.label == "Comments";
    }));
    assert (endpoints.comment_requests == 2);
    assert (toggles.active_name == "comments" && section.get_mapped ());
    assert (toggles.get_toggle_by_name ("comments") == before);
    window.destroy ();
}

private void test_comments_tab_survives_late_release_sections () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.with_franchise = true;
    endpoints.delay_first_related = true;
    endpoints.comments_count = 5;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader ());
    var tabs = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
    var comments = find_descendant (view, typeof (Kitsune.CommentsSection)) as Kitsune.CommentsSection;
    tabs.active_name = "comments";
    var window = show_view (view, 390);
    assert (spin_until (() => endpoints.related_requests == 1 && endpoints.comment_requests == 1));
    endpoints.release_related ();
    assert (spin_until (() => tabs.get_toggle_by_name ("related") != null));
    assert (tabs.active_name == "comments" && comments.get_mapped ());
    assert (spin_until (() => tabs.get_toggle_by_name ("comments").label == "Comments (5)"));
    endpoints.with_franchise = false;
    view.retry ();
    assert (spin_until (() => tabs.get_toggle_by_name ("related") == null));
    assert (tabs.active_name == "comments" && comments.get_mapped ());
    window.destroy ();
}

private void test_related_loads_and_activates () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.with_franchise = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (FULL_RELEASE_JSON);
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());
    var window = show_view (view);
    assert (spin_until (() => find_action_row (view, "Related title") != null));
    var toggles = find_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
    assert (toggles.toggles.get_n_items () == 5);
    Kitsune.Release? activated = null;
    view.related_activated.connect ((related) => { activated = related; });
    var row = find_action_row (view, "Related title");
    GLib.Signal.emit_by_name (row, "activated");
    assert (activated != null);
    assert (activated.id == 44);
    var spinner = find_descendant (row, typeof (Adw.Spinner)) as Adw.Spinner;
    assert (spinner == null || !spinner.visible);
    window.destroy ();
}

private void exercise_related_poster_spinner (bool success) {
    var endpoints = new ReleaseEndpoints ();
    endpoints.with_franchise = true;
    endpoints.delay_related_poster = true;
    GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", endpoints.base_url, true);
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader ());
    var window = show_view (view);

    assert (spin_until (() => endpoints.related_poster_requests == 1));
    var row = find_action_row (view, "Related title");
    assert (row != null);
    var spinner = find_descendant (row, typeof (Adw.Spinner)) as Adw.Spinner;
    assert (spinner != null);
    assert (spinner.visible);

    endpoints.release_related_poster (success);
    if (success) {
        var picture = find_descendant (row, typeof (Gtk.Picture)) as Gtk.Picture;
        assert (picture != null);
        assert (spin_until (() => picture.paintable != null));
    }
    assert (spin_until (() => !spinner.visible));
    window.destroy ();
}

private void test_related_poster_spinner_hidden_after_success () {
    exercise_related_poster_spinner (true);
}

private void test_related_poster_spinner_hidden_after_failure () {
    exercise_related_poster_spinner (false);
}

private void test_background_poster_becomes_visible () {
    var endpoints = new ReleaseEndpoints ();
    var posters = new PosterEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    string json = "{\"id\":42,\"name\":{\"main\":\"Poster\"},\"poster\":{\"src\":\"%s/new.png\"}}".printf (posters.base_url);
    var release = release_from_json (json);
    assert (release.poster == posters.base_url + "/new.png");
    var view = new Kitsune.ReleaseView (release, client, poster_image_loader ());
    Gdk.Texture? loaded = null;
    view.image_loader.load.begin (release.poster, (source, result) => {
        loaded = view.image_loader.load.end (result);
    });
    assert (spin_until (() => loaded != null));
    assert (spin_until (() => find_poster (view).paintable != null));
    // Upstream 1.0.0 never touches bg_wrapper.opacity in code: the <=550px
    // breakpoint in release_view.blp owns the fade, so a wide window keeps the
    // wrapper fully transparent and shows the accent gradient instead.
    assert (!has_opacity (view, 0.15));
    assert (!find_button_by_tooltip (view, "Home").visible);
}

// The accent gradient is baked into CSS, so its numbers must never go through
// a locale-aware printf: under ru_RU a decimal comma breaks the CSS parser.
private void test_gradient_css_parses_under_ru_locale () {
    var colors = new Kitsune.RgbPoint[2];
    colors[0] = Kitsune.AccentColorExtractor.fallback_point ();
    colors[1].r = 200;
    colors[1].g = 20;
    colors[1].b = 30;
    assert (parses_gradient_css (Kitsune.AccentColorExtractor.gradient_css (colors, 2, true)));
    assert (parses_gradient_css (Kitsune.AccentColorExtractor.gradient_css (colors, 2, false)));
}

private bool parses_gradient_css (string css) {
    assert (css.contains ("radial-gradient"));
    var provider = new Gtk.CssProvider ();
    bool valid = true;
    provider.parsing_error.connect ((section, error) => {
        GLib.Test.message ("gradient CSS rejected: %s", error.message);
        valid = false;
    });
    provider.load_from_string ("picture { %s }".printf (css));
    return valid;
}

private void test_gradient_css_matches_python_stops_and_noise_order () {
    var colors = new Kitsune.RgbPoint[1];
    colors[0] = Kitsune.AccentColorExtractor.fallback_point ();
    string plain = Kitsune.AccentColorExtractor.gradient_css (colors, 4, false);
    string expected = "background-image: radial-gradient(circle at 74.41% 14.23%, rgba(80,80,120,0.924) 0%, rgba(80,80,120,0) 41.98%);";
    GLib.Test.message ("plain gradient: %s", plain);
    assert (plain == expected);

    string glass = Kitsune.AccentColorExtractor.gradient_css (colors, 4, true);
    int radial = glass.index_of ("radial-gradient");
    int noise = glass.index_of ("url(\"data:image/png;base64,");
    assert (radial >= 0 && noise > radial);
    assert (glass.contains ("background-blend-mode: normal, normal;"));
    assert (glass.contains ("background-size: cover, 64px 64px;"));
    assert (!glass.contains ("overlay"));
}

private Gtk.Picture find_gradient (Gtk.Widget root) {
    var picture = root as Gtk.Picture;
    if (picture != null && picture.opacity == 0 && picture.content_fit == Gtk.ContentFit.COVER) {
        int width;
        int height;
        picture.get_size_request (out width, out height);
        if (width == -1 && height == -1) {
            return picture;
        }
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_gradient (child);
        if (found != null) {
            return found;
        }
    }
    assert_not_reached ();
}

private void test_concurrent_poster_loads_fade_accent_once () {
    var endpoints = new ReleaseEndpoints ();
    var posters = new PosterEndpoints ();
    string poster_url = posters.base_url + "/new.png";
    endpoints.release_json = "{\"id\":42,\"alias\":\"fixture-release\",\"name\":{\"main\":\"Poster\"},\"poster\":{\"src\":\"%s\"}}".printf (poster_url);
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
    settings.set_string ("release-page-style", "accent");
    settings.set_boolean ("accent-mobile-enabled", true);
    settings.set_int ("accent-fade-duration", 3000);
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (endpoints.release_json, -1);
        library.search_index.index_release (42, parser.get_root ());
        var indexed = new GLib.GenericArray<Kitsune.IndexedColor> ();
        var color = new Kitsune.IndexedColor ();
        color.channels = { 200, 20, 30 };
        indexed.add (color);
        library.search_index.update_colors (42, indexed);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
    var view = new Kitsune.ReleaseView (release_from_json (endpoints.release_json), client,
        poster_image_loader (), library, settings);
    var gradient = find_gradient (view);
    double previous_opacity = 0;
    int visible_activations = 0;
    gradient.notify["opacity"].connect (() => {
        if (previous_opacity > 0.0 && gradient.opacity <= 0.001) {
            visible_activations++;
        }
        previous_opacity = gradient.opacity;
    });
    var window = show_view (view);
    assert (spin_until (() => gradient.opacity > 0));
    view.refresh ();
    spin_for (500);
    assert (gradient.opacity > 0);
    assert (visible_activations == 0);
    settings.set_int ("accent-fade-duration", 100);
    settings.set_string ("release-page-style", "classic");
    settings.set_string ("release-page-style", "accent");
    assert (spin_until (() => gradient.opacity >= 0.29));
    spin_for (200);
    // GTK quantizes the animated opacity to 77/255 for Python's 0.3 target.
    assert (GLib.Math.round (gradient.opacity * 255.0) == 77.0);
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_stale_poster_result_is_ignored () {
    var endpoints = new ReleaseEndpoints ();
    var posters = new PosterEndpoints ();
    endpoints.release_json = "{\"id\":42,\"alias\":\"fixture-release\",\"name\":{\"main\":\"New title\"},\"poster\":{\"src\":\"%s/new.png\"}}".printf (posters.base_url);
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    string json = "{\"id\":42,\"alias\":\"fixture-release\",\"name\":{\"main\":\"Old title\"},\"poster\":{\"src\":\"%s/old.png\"}}".printf (posters.base_url);
    var view = new Kitsune.ReleaseView (release_from_json (json), client, poster_image_loader ());
    var window = show_view (view);
    assert (spin_until (() => find_poster (view).paintable != null));
    Gdk.Texture? refreshed = null;
    view.image_loader.load.begin (posters.base_url + "/new.png", (source, result) => {
        refreshed = view.image_loader.load.end (result);
    });
    assert (spin_until (() => refreshed != null && find_poster (view).paintable == refreshed));
    posters.release_old_poster ();
    spin_for (150);
    assert (find_poster (view).paintable == refreshed);
    window.destroy ();
}

private void test_narrow_breakpoint () {
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (FULL_RELEASE_JSON);
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());
    var window = show_view (view, 400);
    var toolbar = find_descendant (view, typeof (Adw.ToolbarView)) as Adw.ToolbarView;
    var poster = find_poster (view);
    assert (toolbar != null);
    assert (poster != null);
    assert (spin_until (() => !poster.get_visible ()));
    assert (toolbar.extend_content_to_top_edge);
    var viewport = toolbar.content as Gtk.ScrolledWindow;
    var hero = view.get_template_child (typeof (Kitsune.ReleaseView), "hero") as Gtk.Widget;
    (view.get_template_child (typeof (Kitsune.ReleaseView), "page_clamp") as Gtk.Widget).set_size_request (-1, 2400);
    var adjustment = viewport.vadjustment;
    assert (spin_until (() => hero.get_height () > 0 && adjustment.upper >= 2400));
    int height = viewport.get_height ();
    for (int i = 0; i < 2; i++) {
        adjustment.value = hero.get_height () + 1;
        spin_for (100);
        assert (toolbar.top_bar_style == Adw.ToolbarStyle.RAISED);
        assert (toolbar.extend_content_to_top_edge && viewport.get_height () == height);
        adjustment.value = hero.get_height () - 1;
        spin_for (100);
        assert (toolbar.top_bar_style == Adw.ToolbarStyle.FLAT);
        assert (toolbar.extend_content_to_top_edge && viewport.get_height () == height);
    }
    window.set_default_size (900, 700);
    window.set_size_request (900, 700);
    assert (spin_until (() => poster.get_visible ()));
    assert (!toolbar.extend_content_to_top_edge);
    window.destroy ();
}

private void test_rating_editor_follows_narrow_window () {
    var settings = Gtk.Settings.get_default ();
    int original_dpi = settings.gtk_xft_dpi;
    try {
        var endpoints = new ReleaseEndpoints ();
        var transport = new Kitsune.ApiTransport (endpoints.base_url) { token = "fixture-token" };
        var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON),
            new Kitsune.ApiClient (transport), test_image_loader ());
        var window = show_view (view, 1000);
        assert (spin_until (() => endpoints.own_rating_requests == 1 && window.get_width () > 0));
        var control = find_descendant (view, typeof (Kitsune.OwnRatingControl));
        var summary = find_button_by_tooltip (control, "Your rating");
        assert (summary != null);
        summary.clicked ();
        assert (spin_until (() => window.visible_dialog != null && window.visible_dialog.get_mapped ()));
        var dialog = window.visible_dialog;
        assert (dialog.child is Kitsune.DesktopRatingEditor);
        var eight = find_button_by_tooltip (dialog, "Rate 8");
        assert (eight != null);
        eight.clicked ();

        // The main navigation switches to its phone layout before the
        // release page needs to move its own poster and episode controls.
        foreach (int width in new int[] { 600, 390, 600 }) {
            window.set_default_size (width, 700);
            assert (spin_until (() => window.get_width () == width && dialog.child is Kitsune.MobileRatingEditor));
            assert (window.visible_dialog == dialog);
            assert (find_poster (view).visible == (width == 600));
            assert (dialog.presentation_mode == Adw.DialogPresentationMode.BOTTOM_SHEET);
            assert (find_button_by_tooltip (dialog, "Do not rate") != null);
            assert (!has_label (dialog, "With the same rating"));
            assert (find_descendant (dialog, typeof (Adw.NavigationSplitView)) == null);
            var carousel = find_descendant (dialog, typeof (Adw.Carousel)) as Adw.Carousel;
            assert (carousel != null && spin_until (() => Math.fabs (carousel.position - 8) < 0.01));
        }
        settings.gtk_xft_dpi = 120 * 1024;
        window.set_default_size (551, 700);
        assert (spin_until (() => window.get_width () == 551 && !find_poster (view).visible));
        assert (dialog.child is Kitsune.MobileRatingEditor);
        settings.gtk_xft_dpi = original_dpi;
        var six = find_button_by_tooltip (dialog, "Rate 6");
        assert (six != null);
        six.clicked ();
        window.set_default_size (1000, 700);
        assert (spin_until (() => dialog.child is Kitsune.DesktopRatingEditor));
        assert (has_label (dialog, "With the same rating"));
        assert (spin_until (() => dialog.get_focus () == find_button_by_tooltip (dialog, "Rate 6")));
        assert (endpoints.own_rating_requests == 1);
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    } finally {
        settings.gtk_xft_dpi = original_dpi;
    }
}

private Kitsune.Library make_library (string directory) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-test");
        paths.data_dir.make_directory_with_parents ();
        if (!paths.cache_dir.query_exists ()) {
            paths.cache_dir.make_directory_with_parents ();
        }
        return new Kitsune.Library (paths);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private Gtk.Button? find_tag_pill (Gtk.Widget root, string name) {
    var button = root as Gtk.Button;
    if (button != null && (button.has_css_class ("release-chip")
        || button.has_css_class ("release-chip-compact")) && has_label (button, name)) {
        return button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_tag_pill (child, name);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? find_button_by_tooltip (Gtk.Widget root, string tooltip) {
    var button = root as Gtk.Button;
    if (button != null && button.tooltip_text == tooltip) {
        return button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_button_by_tooltip (child, tooltip);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.CheckButton? release_collection_check (Kitsune.ReleaseView view, string title) {
    var split = find_descendant (view, typeof (Adw.SplitButton)) as Adw.SplitButton;
    var row = find_action_row (split.popover, title);
    return row == null ? null : find_descendant (row, typeof (Gtk.CheckButton)) as Gtk.CheckButton;
}

private Adw.ActionRow? episode_row (Kitsune.ReleaseView view, string title) {
    return find_action_row (view, title);
}

private Gtk.Button? row_play_button (Adw.ActionRow row) {
    var child = row.get_first_child ();
    if (child is Gtk.Box) {
        var box = child as Gtk.Box;
        for (var inner = box.get_first_child (); inner != null; inner = inner.get_next_sibling ()) {
            if (inner is Gtk.Box) {
                for (var leaf = inner.get_first_child (); leaf != null; leaf = leaf.get_next_sibling ()) {
                    if (leaf is Gtk.Button) {
                        return leaf as Gtk.Button;
                    }
                }
            }
        }
    }
    return null;
}

private Adw.ToggleGroup? find_filter_toggle (Gtk.Widget root) {
    var group = root as Adw.ToggleGroup;
    if (group != null) {
        var toggles = group.get_toggles ();
        for (uint index = 0; index < toggles.get_n_items (); index++) {
            var toggle = toggles.get_item (index) as Adw.Toggle;
            if (toggle != null && toggle.name == "unwatched") {
                return group;
            }
        }
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_filter_toggle (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Adw.AlertDialog? find_alert_dialog_in (Gtk.Widget root) {
    var dialog = root as Adw.AlertDialog;
    if (dialog != null) {
        return dialog;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_alert_dialog_in (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Adw.AlertDialog? find_alert_dialog (Gtk.Widget host) {
    var found = find_alert_dialog_in (host);
    if (found != null) {
        return found;
    }
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        found = find_alert_dialog_in (toplevel);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void seed_position (Kitsune.Library library, double ordinal, double pos, string episode_id) {
    // Seed through the emitting Library API so views observe the write via
    // positions_changed; the raw WatchPositions methods do not emit.
    bool ok = pos == -1.0
        ? library.mark_completed (42, ordinal, episode_id)
        : library.save_position (42, ordinal, pos, episode_id);
    if (!ok) {
        GLib.Test.fail_printf ("seed_position (%f, %f) failed", ordinal, pos);
    }
}

private void test_favorite_toggle_and_pills () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader (), library);
    var window = show_view (view);
    var split = find_descendant (view, typeof (Adw.SplitButton)) as Adw.SplitButton;
    assert (split != null && split.visible);
    assert (!split.has_css_class ("favorite-active"));
    assert (!library.is_favorited (42));
    GLib.Signal.emit_by_name (split, "clicked");
    assert (spin_until (() => library.is_favorited (42)));
    assert (split.has_css_class ("favorite-active"));
    assert (split.icon_name == "net.armatik.Kitsune.starred-symbolic");
    var pill = find_tag_pill (view, "Favorites");
    assert (pill != null);
    Kitsune.Tag? activated_tag = null;
    view.tag_pill_clicked.connect ((tag) => { activated_tag = tag; });
    pill.clicked ();
    assert (activated_tag != null && activated_tag.id == "favorites");
    GLib.Signal.emit_by_name (split, "clicked");
    assert (spin_until (() => !library.is_favorited (42)));
    assert (!split.has_css_class ("favorite-active"));
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_episode_watch_state_and_filter () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    seed_position (library, 1.0, -1.0, "episode-1");
    seed_position (library, 2.0, 600.0, "episode-2");
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader (), library);
    var window = show_view (view);
    assert (spin_until (() => episode_row (view, "1. Beginning") != null));
    var watched_row = episode_row (view, "1. Beginning");
    assert (watched_row.subtitle == "Watched (24 min)");
    assert (find_descendant (watched_row, typeof (Gtk.Image)) != null);
    var partial_row = episode_row (view, "Episode 2");
    assert (partial_row.subtitle == "Remaining: 15 min of 25 min");
    var progress = find_descendant (partial_row, typeof (Gtk.ProgressBar)) as Gtk.ProgressBar;
    assert (progress != null);
    assert (GLib.Math.fabs (progress.fraction - 0.4) < 0.001);

    var filter = find_filter_toggle (view);
    assert (filter != null);
    assert (library.save_position (42, 2.0, 0.0, "episode-2"));
    assert (spin_until (() => {
        var row = episode_row (view, "Episode 2");
        return row != null && find_descendant (row, typeof (Gtk.ProgressBar)) == null;
    }));
    filter.active_name = "watched";
    assert (spin_until (() => episode_row (view, "Episode 2") == null));
    assert (episode_row (view, "1. Beginning") != null);
    filter.active_name = "unwatched";
    assert (spin_until (() => episode_row (view, "1. Beginning") == null));
    assert (episode_row (view, "Episode 2") != null);
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_mark_all_auto_moves_and_unmark_all () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    assert (library.set_membership ("watching", 42, true));
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader (), library);
    var window = show_view (view);
    assert (spin_until (() => episode_row (view, "1. Beginning") != null));

    var mark = find_button_by_tooltip (view, "Mark all as watched");
    assert (mark != null);
    mark.clicked ();
    assert (spin_until (() => library.positions.get_position (42, 1.0) == -1.0
        && library.positions.get_position (42, 2.0) == -1.0));
    assert (spin_until (() => library.tags_snapshot ().release_ids_for_tag ("watched").length == 1));
    assert (library.tags_snapshot ().release_ids_for_tag ("watching").length == 0);
    assert (episode_row (view, "1. Beginning").subtitle == "Watched (24 min)");

    Adw.Toast? offered = null;
    view.toast_requested.connect ((toast) => { offered = toast; });
    var unmark = find_button_by_tooltip (view, "Unmark all");
    assert (unmark != null);
    unmark.clicked ();
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    assert (spin_until (() => library.positions.get_position (42, 1.0) == 0.0
        && library.positions.get_position (42, 2.0) == 0.0));
    assert (spin_until (() => offered != null));
    assert (offered.button_label == "Remove");
    GLib.Signal.emit_by_name (offered, "button-clicked");
    assert (spin_until (() => library.tags_snapshot ().release_ids_for_tag ("watched").length == 0));
    dialog.close ();
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void exercise_pending_unmark (bool switch_account) {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    assert (library.set_membership ("watched", 42, true));
    seed_position (library, 1, -1, "episode-1");
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    Kitsune.ReleaseView? view = new Kitsune.ReleaseView (
        release_from_json (FULL_RELEASE_JSON), client, test_image_loader (), library);
    var window = show_view (view);
    Adw.Toast? offered = null;
    view.toast_requested.connect ((toast) => { offered = toast; });
    find_button_by_tooltip (view, "Unmark all").clicked ();
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    if (switch_account) {
        client.transport.token = "next-fixture-session";
    }
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    dialog.close ();
    if (switch_account) {
        assert (library.positions.get_position (42, 1) == -1 && offered == null);
    } else {
        assert (library.positions.get_position (42, 1) == 0 && offered != null);
    }
    var reference = WeakRef (view);
    view = null;
    window.destroy ();
    window = null;
    assert (spin_until (() => reference.get () == null, 1000));
    if (offered != null) {
        GLib.Signal.emit_by_name (offered, "button-clicked");
        assert (library.tags_snapshot ().release_ids_for_tag ("watched").length == 1);
    }
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void test_failed_unmark_all_keeps_watched_without_suggestion () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    assert (library.set_membership ("watched", 42, true));
    seed_position (library, 1.0, -1.0, "episode-1");
    seed_position (library, 2.0, -1.0, "episode-2");
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader (), library);
    var window = show_view (view);
    Adw.Toast? offered = null;
    string? warning = null;
    view.toast_requested.connect ((toast) => { offered = toast; });
    library.storage_warning.connect ((message) => { warning = message; });
    assert (GLib.FileUtils.chmod (library.paths.data_dir.get_path (), 0555) == 0);

    var unmark = find_button_by_tooltip (view, "Unmark all");
    unmark.clicked ();
    var dialog = find_alert_dialog (window);
    assert (dialog != null);
    GLib.Signal.emit_by_name (dialog, "response", "confirm");
    spin_for (50);

    assert (warning != null);
    assert (offered == null);
    assert (library.positions.get_position (42, 1.0) == -1.0);
    assert (library.positions.get_position (42, 2.0) == -1.0);
    assert (library.tags_snapshot ().release_ids_for_tag ("watched").length == 1);
    assert (GLib.FileUtils.chmod (library.paths.data_dir.get_path (), 0755) == 0);
    dialog.close ();
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_failed_mark_all_keeps_watch_state () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    assert (library.set_membership ("watching", 42, true));
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader (), library);
    var window = show_view (view);
    string? warning = null;
    library.storage_warning.connect ((message) => { warning = message; });
    assert (GLib.FileUtils.chmod (library.paths.data_dir.get_path (), 0555) == 0);

    var mark = find_button_by_tooltip (view, "Mark all as watched");
    mark.clicked ();
    spin_for (50);

    assert (warning != null);
    assert (library.positions.get_position (42, 1.0) == 0.0);
    assert (library.positions.get_position (42, 2.0) == 0.0);
    assert (library.tags_snapshot ().release_ids_for_tag ("watching").length == 1);
    assert (library.tags_snapshot ().release_ids_for_tag ("watched").length == 0);
    assert (GLib.FileUtils.chmod (library.paths.data_dir.get_path (), 0755) == 0);
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_authenticated_offline_disables_synced_actions_but_not_custom_tags () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    assert (library.set_membership ("watching", 42, true));
    var custom = library.create_tag ("Local tag", "emoji", "🦊");
    assert (custom != null);
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var transport = new Kitsune.ApiTransport (endpoints.base_url);
    transport.token = "fixture-token";
    var client = new Kitsune.ApiClient (transport);
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client,
        test_image_loader (), library);
    var window = show_view (view);
    assert (spin_until (() => episode_row (view, "1. Beginning") != null));
    var split = find_descendant (view, typeof (Adw.SplitButton)) as Adw.SplitButton;
    var favorite = find_descendant (split, typeof (Gtk.Button)) as Gtk.Button;
    var mark = find_button_by_tooltip (view, "Mark all as watched");
    var unmark = find_button_by_tooltip (view, "Unmark all");
    assert (favorite != null && favorite.sensitive);
    assert (mark.sensitive && unmark.sensitive);

    release_set_offline (endpoints, transport, true);
    assert (split.sensitive);
    assert (!favorite.sensitive && !mark.sensitive && !unmark.sensitive);
    var favorites = release_collection_check (view, "Favorites");
    var watched = release_collection_check (view, "Watched");
    var local = release_collection_check (view, "Local tag");
    assert (!favorites.sensitive && !watched.sensitive);
    assert (local.sensitive);
    GLib.Signal.emit_by_name (split, "clicked");
    watched.active = true;
    mark.clicked ();
    unmark.clicked ();
    local.active = true;
    spin_for (30);
    assert (!library.is_favorited (42));
    assert (library.tags_snapshot ().release_ids_for_tag ("watching").length == 1);
    assert (library.tags_snapshot ().release_ids_for_tag ("watched").length == 0);
    assert (library.positions.get_position (42, 1.0) == 0.0);
    assert (library.tags_snapshot ().release_ids_for_tag (custom.id).length == 1);

    release_set_offline (endpoints, transport, false);
    assert (favorite.sensitive && mark.sensitive && unmark.sensitive);
    assert (release_collection_check (view, "Favorites").sensitive);
    assert (release_collection_check (view, "Watched").sensitive);
    assert (release_collection_check (view, "Local tag").sensitive);
    release_set_offline (endpoints, transport, true);
    assert (!favorite.sensitive);
    transport.token = null;
    assert (favorite.sensitive && mark.sensitive && unmark.sensitive);
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_guest_offline_keeps_library_actions_local () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var transport = new Kitsune.ApiTransport (endpoints.base_url);
    var client = new Kitsune.ApiClient (transport);
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client,
        test_image_loader (), library);
    var window = show_view (view);
    assert (spin_until (() => episode_row (view, "1. Beginning") != null));
    release_set_offline (endpoints, transport, true);
    var split = find_descendant (view, typeof (Adw.SplitButton)) as Adw.SplitButton;
    var favorite = find_descendant (split, typeof (Gtk.Button)) as Gtk.Button;
    var mark = find_button_by_tooltip (view, "Mark all as watched");
    assert (favorite.sensitive && mark.sensitive);
    assert (release_collection_check (view, "Favorites").sensitive);
    assert (release_collection_check (view, "Watched").sensitive);
    GLib.Signal.emit_by_name (split, "clicked");
    mark.clicked ();
    assert (spin_until (() => library.is_favorited (42)
        && library.positions.get_position (42, 1.0) == -1.0
        && library.positions.get_position (42, 2.0) == -1.0));
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_window_destroy_releases_view () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    Kitsune.ReleaseView? view = new Kitsune.ReleaseView (
        release_from_json (FULL_RELEASE_JSON), client, test_image_loader (), library);
    var window = show_view (view);
    assert (spin_until (() => endpoints.release_requests == 1 && endpoints.related_requests == 1));
    spin_for (50);
    var weak_ref = GLib.WeakRef (view);
    view = null;
    window.destroy ();
    window = null;
    spin_for (50);
    assert (weak_ref.get () == null);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void exercise_close_while_loading (string path, bool shared = false) {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var images = new Kitsune.ImageLoader (File.new_build_filename (directory, "images"));
    bool raw = path == "/anime/releases/fixture-release";
    endpoints.fail_release = !raw;
    endpoints.held_path = path;
    var release = release_from_json (FULL_RELEASE_JSON);
    string? previous = Environment.get_variable ("KITSUNE_MEDIA_BASE_URL");
    Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", endpoints.base_url, true);
    var settings = new Settings (Kitsune.ApplicationProfile.ID);
    string mode = settings.get_string ("episodes-view");
    if (path == "/preview.png") {
        release.episodes[0].preview = endpoints.base_url + path;
        settings.set_string ("episodes-view", "grid");
    } else if (path == "/poster.png") {
        release.poster = endpoints.base_url + path;
    } else if (path == "/avatar.png") {
        release.members[0].avatar = endpoints.base_url + path;
    } else if (path == "/related.png") {
        endpoints.delay_related_poster = true;
        endpoints.with_franchise = true;
    }
    Kitsune.ReleaseView? view = new Kitsune.ReleaseView (release, client, images, library, settings);
    var window = show_view (view);
    assert (spin_until (() => endpoints.held_message != null));
    var preview = WeakRef (find_descendant (view, typeof (Kitsune.EpisodePreviewCard)));
    if (path == "/preview.png") {
        assert (preview.get () != null && images.active == 1);
    }
    bool completed = false;
    if (shared) {
        uint64 before = client.transport.scheduler.shared;
        client.get_release_raw.begin ("fixture-release", null, (source, result) => {
            try {
                var response = client.get_release_raw.end (result);
                completed = response.get_object ().get_int_member ("id") == 42;
            } catch (Kitsune.ApiError error) {
                assert_not_reached ();
            }
        });
        assert (client.transport.scheduler.shared == before + 1);
    }
    var reference = WeakRef (view);
    view = null;
    window.destroy ();
    window = null;
    assert (spin_until (() => reference.get () == null && preview.get () == null &&
        images.active == 0 && client.transport.scheduler.active == (shared ? 1 : 0), 1000));
    settings.set_string ("episodes-view", mode);
    endpoints.finish_held_request ();
    if (shared) {
        assert (spin_until (() => completed));
    }
    spin_for (50);
    assert (library.release_cache.get (42) == null);
    assert (!client.transport.offline && client.transport.scheduler.active == 0);
    if (previous == null) {
        Environment.unset_variable ("KITSUNE_MEDIA_BASE_URL");
    } else {
        Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", previous, true);
    }
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void exercise_refresh_while_open (bool switch_account) {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var endpoints = new ReleaseEndpoints ();
    endpoints.held_path = "/anime/releases/fixture-release";
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (FULL_RELEASE_JSON);
    release.name.main = "Original";
    var view = new Kitsune.ReleaseView (release, client, test_image_loader (), library);
    var window = show_view (view);
    var navigation = window.content as Adw.NavigationView;
    assert (spin_until (() => endpoints.held_message != null));
    if (switch_account) {
        client.transport.token = "next-fixture-session";
    } else {
        // A temporary navigation push leaves the release in the back stack.
        var other = new Adw.NavigationPage (new Gtk.Label ("Other"), "Other");
        navigation.push (other);
        assert (spin_until (() => !view.get_mapped ()));
    }
    endpoints.finish_held_request ();
    if (switch_account) {
        assert (spin_until (() => find_button (view, "Retry") != null, 1000));
        assert (view.title == "Original" && library.release_cache.get (42) == null);
        find_button (view, "Retry").clicked ();
    }
    assert (spin_until (() => view.title == "Fixture title" && library.release_cache.get (42) != null));
    if (!switch_account) {
        assert (navigation.pop ());
        assert (spin_until (() => view.get_mapped ()));
    }
    assert (endpoints.release_requests == (switch_account ? 2 : 1));
    window.destroy ();
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void test_close_after_success () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    assert (library.set_membership ("favorites", 42, true));
    var endpoints = new ReleaseEndpoints ();
    endpoints.with_franchise = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var settings = new Settings (Kitsune.ApplicationProfile.ID);
    string mode = settings.get_string ("episodes-view");
    settings.set_string ("episodes-view", "grid");
    Kitsune.ReleaseView? view = new Kitsune.ReleaseView (
        release_from_json (FULL_RELEASE_JSON), client, test_image_loader (), library, settings);
    var window = show_view (view);
    assert (spin_until (() => library.release_cache.get (42) != null &&
        find_action_row (view, "Related title") != null));
    var reference = WeakRef (view);
    view = null;
    window.destroy ();
    window = null;
    assert (spin_until (() => reference.get () == null, 1000));
    settings.set_string ("episodes-view", mode);
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void test_unchanged_response_keeps_widgets () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var endpoints = new ReleaseEndpoints ();
    endpoints.held_path = "/anime/releases/fixture-release";
    endpoints.release_json = FULL_RELEASE_JSON.replace ("episode-1", "00000000-0000-0000-0000-000000000001");
    try {
        var folder = library.paths.cache_dir.get_child ("releases");
        if (!folder.query_exists ()) {
            folder.make_directory_with_parents ();
        }
        folder.get_child ("42.json").replace_contents (endpoints.release_json.data, null,
            false, FileCreateFlags.NONE, null);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var bare = release_from_json ("""{"id":42,"alias":"fixture-release","name":{"main":"Bare"}}""");
    var view = new Kitsune.ReleaseView (bare, client, test_image_loader (), library);
    var window = show_view (view);
    assert (spin_until (() => endpoints.held_message != null && view.release.episodes.length == 2));
    var title = find_label (view, "Fixture English");
    assert (title != null && view.watching_release_id == 0);
    endpoints.finish_held_request ();
    assert (spin_until (() => view.watching_release_id == 42));
    assert (find_label (view, "Fixture English") == title);
    window.destroy ();
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void test_cache_read_on_construct_and_save_on_refresh () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (
            "{\"id\":42,\"name\":{\"main\":\"Stale cached title\"},\"episodes\":[],\"members\":[],\"torrents\":[]}", -1);
        library.release_cache.save (42, parser.get_root ());
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    var endpoints = new ReleaseEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var bare = release_from_json ("{\"id\":42,\"name\":{\"main\":\"Bare\"},\"episodes\":[],\"members\":[],\"torrents\":[]}");
    var view = new Kitsune.ReleaseView (bare, client, test_image_loader (), library);
    assert (view.release.episodes.length == 0);
    assert (view.title == "Stale cached title");
    var window = show_view (view);
    assert (spin_until (() => view.release.episodes.length == 2 && view.title == "Fixture title"));
    assert (spin_until (() => {
        var cached = library.release_cache.get (42);
        if (cached == null) {
            return false;
        }
        try {
            return new Kitsune.Release.from_json (cached).name.main == "Fixture title";
        } catch (Kitsune.CoreError error) {
            return false;
        }
    }));
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_collection_move_toast () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    assert (library.set_membership ("watching", 42, true));
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader (), library);
    var window = show_view (view);
    Adw.Toast? toast = null;
    view.toast_requested.connect ((t) => { toast = t; });
    var split = find_descendant (view, typeof (Adw.SplitButton)) as Adw.SplitButton;
    var popover = split.popover as Kitsune.TagPopover;
    assert (popover != null);
    var list = find_descendant (popover, typeof (Gtk.ListBox)) as Gtk.ListBox;
    Gtk.CheckButton? watched_check = null;
    for (var row = list.get_first_child (); row != null; row = row.get_next_sibling ()) {
        var action_row = row as Adw.ActionRow;
        if (action_row != null && action_row.title == "Watched") {
            watched_check = find_descendant (action_row, typeof (Gtk.CheckButton)) as Gtk.CheckButton;
        }
    }
    assert (watched_check != null);
    watched_check.active = true;
    assert (spin_until (() => toast != null));
    assert (toast.title == "Moved to \"Watched\" (removed from \"Watching\")");
    assert (library.tags_snapshot ().release_ids_for_tag ("watching").length == 0);
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_zero_id_positions_refreshes_progress_and_blur () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
    settings.set_boolean ("adult-warning-disabled", false);
    var parent = new Gtk.Window ();
    var policy = new Kitsune.AdultContentPolicy (parent, settings);
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client,
        test_image_loader (), library, settings, null, parent, null, null, policy);
    var poster = find_poster (view);
    assert (poster != null && poster.has_css_class ("adult-blur"));
    library.positions.mark_completed (42, 1.0, "episode-1");

    GLib.Signal.emit_by_name (library, "positions-changed", 99);
    assert (episode_row (view, "1. Beginning").subtitle == "24 min");
    GLib.Signal.emit_by_name (library, "positions-changed", 0);
    assert (episode_row (view, "1. Beginning").subtitle == "Watched (24 min)");
    settings.set_boolean ("adult-warning-disabled", true);
    GLib.Signal.emit_by_name (library, "positions-changed", 0);
    assert (!poster.has_css_class ("adult-blur"));
    parent.destroy ();
    policy.close ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_zero_id_tags_refreshes_favorite_and_pills () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    assert (library.set_membership ("favorites", 42, true));
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client,
        test_image_loader (), library);
    var split = find_descendant (view, typeof (Adw.SplitButton)) as Adw.SplitButton;
    assert (split.has_css_class ("favorite-active"));
    assert (find_tag_pill (view, "Favorites") != null);
    library.tags_store.save (new Kitsune.TagsSnapshot ({}));

    GLib.Signal.emit_by_name (library, "tags-changed", 99);
    assert (split.has_css_class ("favorite-active"));
    assert (find_tag_pill (view, "Favorites") != null);
    GLib.Signal.emit_by_name (library, "tags-changed", 0);
    assert (!split.has_css_class ("favorite-active"));
    assert (find_tag_pill (view, "Favorites") == null);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_compact_rating_summary_row () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var release = release_from_json (FULL_RELEASE_JSON);
    release.rating = new Kitsune.ReleaseRating ();
    release.rating.average = 8.5;
    release.rating.votes = 6;
    var view = new Kitsune.ReleaseView (release, client, test_image_loader ());
    var window = show_view (view);
    var aggregate = find_descendant (view, typeof (Kitsune.ReleaseRatingSection)) as Kitsune.ReleaseRatingSection;
    var own = find_descendant (view, typeof (Kitsune.OwnRatingControl)) as Kitsune.OwnRatingControl;
    assert (aggregate != null && own != null);
    assert (aggregate.visible && own.visible);
    var summary = aggregate.get_parent () as Gtk.Box;
    assert (summary != null && summary == own.get_parent ());
    assert (summary.orientation == Gtk.Orientation.HORIZONTAL);
    assert (summary.halign == Gtk.Align.START);
    assert (summary.spacing == 8);
    assert (summary.margin_top == 0 && summary.margin_bottom == 0);
    assert (!summary.has_css_class ("card"));
    assert (!summary.has_css_class ("rating-summary-bar"));
    endpoints.fail_release = false;
    int requests_before_refresh = endpoints.release_requests;
    view.refresh ();
    assert (spin_until (() => endpoints.release_requests > requests_before_refresh));
    assert (summary.get_parent () != null);
    assert (aggregate.get_parent () == summary && own.get_parent () == summary);
    window.destroy ();
}

private void test_anonymous_rating_toast_forwards_login () {
    var endpoints = new ReleaseEndpoints ();
    endpoints.fail_release = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var view = new Kitsune.ReleaseView (release_from_json (FULL_RELEASE_JSON), client, test_image_loader ());
    var window = show_view (view);
    Adw.Toast? toast = null;
    int login_requests = 0;
    view.toast_requested.connect ((value) => { toast = value; });
    view.login_requested.connect (() => { login_requests++; });
    var own = find_descendant (view, typeof (Kitsune.OwnRatingControl)) as Kitsune.OwnRatingControl;
    var summary = find_button_by_tooltip (own, "Your rating");
    assert (summary != null && summary.sensitive);
    summary.clicked ();
    assert (toast != null);
    assert (toast.title == "Sign in to rate releases");
    assert (toast.button_label == "Sign in");
    GLib.Signal.emit_by_name (toast, "button-clicked");
    assert (login_requests == 1);
    spin_for (50);
    assert (endpoints.own_rating_requests == 0);
    window.destroy ();
}

public int main (string[] args) {
    GLib.Environment.set_variable ("GSETTINGS_BACKEND", "memory", true);
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/release-view/scroll-tabs", () => { test_scroll_and_short_tab (true); });
    Test.add_func ("/release-view/scroll-tabs-no-motion", () => { test_scroll_and_short_tab (false); });
    Test.add_func ("/release-view/fixed-poster", test_poster_stays_fixed);
    Test.add_func ("/release-view/content-widths", test_release_content_widths);
    Test.add_func ("/release-view/fixture-population", test_fixture_population);
    Test.add_func ("/release-view/compact-rating-summary", test_compact_rating_summary_row);
    Test.add_func ("/release-view/anonymous-rating-login", test_anonymous_rating_toast_forwards_login);
    Test.add_func ("/release-view/episode-batches", test_episode_batches);
    Test.add_func ("/release-view/episode-revalidation", test_episode_revalidation);
    Test.add_func ("/release-view/episode-activation", test_episode_activation);
    Test.add_func ("/release-view/episode-row-play-button", test_episode_row_play_button);
    Test.add_func ("/release-view/refresh-error-retry", test_refresh_error_then_retry);
    Test.add_func ("/release-view/empty-episodes-after-loading", test_empty_episodes_after_loading);
    Test.add_func ("/release-view/prepopulated-refresh-error-retry", test_prepopulated_refresh_error_then_retry);
    Test.add_func ("/release-view/retry-restarts-related", test_retry_restarts_delayed_related);
    Test.add_func ("/release-view/empty-tabs", test_empty_tabs_hidden);
    Test.add_func ("/release-view/comments-tab", test_comments_tab_count_order_and_closed_state);
    Test.add_func ("/release-view/guest-comment-login", test_guest_can_sign_in_from_comments);
    Test.add_func ("/release-view/reply-above-keyboard", test_reply_above_keyboard);
    Test.add_func ("/release-view/large-text-comments", test_large_text_comments_fit_phone);
    Test.add_func ("/release-view/comments-tab-refresh-count", test_comments_tab_refreshes_positive_and_zero_counts);
    Test.add_func ("/release-view/comments-tab-preserve", test_comments_tab_survives_late_release_sections);
    Test.add_func ("/release-view/related-activation", test_related_loads_and_activates);
    Test.add_func ("/release-view/related-poster-spinner-success", test_related_poster_spinner_hidden_after_success);
    Test.add_func ("/release-view/related-poster-spinner-failure", test_related_poster_spinner_hidden_after_failure);
    Test.add_func ("/release-view/background-poster", test_background_poster_becomes_visible);
    Test.add_func ("/release-view/stale-poster", test_stale_poster_result_is_ignored);
    Test.add_func ("/release-view/narrow-breakpoint", test_narrow_breakpoint);
    Test.add_func ("/release-view/own-rating-adaptive", test_rating_editor_follows_narrow_window);
    Test.add_func ("/release-view/favorite-pills", test_favorite_toggle_and_pills);
    Test.add_func ("/release-view/episode-watch-state", test_episode_watch_state_and_filter);
    Test.add_func ("/release-view/mark-unmark-all", test_mark_all_auto_moves_and_unmark_all);
    Test.add_func ("/release-view/close-pending-unmark", () => { exercise_pending_unmark (false); });
    Test.add_func ("/release-view/close-unmark-after-switch", () => { exercise_pending_unmark (true); });
    Test.add_func ("/release-view/failed-unmark-all", test_failed_unmark_all_keeps_watched_without_suggestion);
    Test.add_func ("/release-view/failed-mark-all", test_failed_mark_all_keeps_watch_state);
    Test.add_func ("/release-view/authenticated-offline-actions", test_authenticated_offline_disables_synced_actions_but_not_custom_tags);
    Test.add_func ("/release-view/guest-offline-local-actions", test_guest_offline_keeps_library_actions_local);
    Test.add_func ("/release-view/window-destroy-lifecycle", test_window_destroy_releases_view);
    Test.add_func ("/release-view/close-pending-release", () => {
        exercise_close_while_loading ("/anime/releases/fixture-release");
    });
    Test.add_func ("/release-view/close-shared-release", () => {
        exercise_close_while_loading ("/anime/releases/fixture-release", true);
    });
    Test.add_func ("/release-view/close-pending-related", () => {
        exercise_close_while_loading ("/anime/franchises/release/42");
    });
    Test.add_func ("/release-view/close-pending-poster", () => {
        exercise_close_while_loading ("/poster.png");
    });
    Test.add_func ("/release-view/close-pending-preview", () => {
        exercise_close_while_loading ("/preview.png");
    });
    Test.add_func ("/release-view/close-pending-avatar", () => {
        exercise_close_while_loading ("/avatar.png");
    });
    Test.add_func ("/release-view/close-pending-related-poster", () => {
        exercise_close_while_loading ("/related.png");
    });
    Test.add_func ("/release-view/hidden-refresh", () => { exercise_refresh_while_open (false); });
    Test.add_func ("/release-view/refresh-after-switch", () => { exercise_refresh_while_open (true); });
    Test.add_func ("/release-view/close-after-success", test_close_after_success);
    Test.add_func ("/release-view/cache-unchanged", test_unchanged_response_keeps_widgets);
    Test.add_func ("/release-view/cache", test_cache_read_on_construct_and_save_on_refresh);
    Test.add_func ("/release-view/collection-move-toast", test_collection_move_toast);
    Test.add_func ("/release-view/zero-id-positions-refresh", test_zero_id_positions_refreshes_progress_and_blur);
    Test.add_func ("/release-view/zero-id-tags-refresh", test_zero_id_tags_refreshes_favorite_and_pills);
    Test.add_func ("/release-view/gradient-css-locale-safe", test_gradient_css_parses_under_ru_locale);
    Test.add_func ("/release-view/gradient-css-python-parity", test_gradient_css_matches_python_stops_and_noise_order);
    Test.add_func ("/release-view/concurrent-accent-fade", test_concurrent_poster_loads_fade_accent_once);
    return Test.run ();
}
