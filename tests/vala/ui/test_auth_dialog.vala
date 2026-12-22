// SPDX-License-Identifier: GPL-3.0-or-later

// GMemorySettingsBackend is not bound in the glib-2.0 vapi; bind the public
// GIO constructor directly. The harness must pass -X -DG_SETTINGS_ENABLE_BACKEND
// for the gsettingsbackend.h declaration.
[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

private const string AUTH_HERO_URL = "https://cdn.anilibria.top/static/login.BNUp9-nA.webp";

private class FakeTokenStore : Object, Kitsune.TokenStore {
    public string? value = null;
    public int save_count = 0;
    public bool fail_save = false;

    public async string? load () throws Kitsune.TokenStoreError {
        return value;
    }

    public async void save (string token) throws Kitsune.TokenStoreError {
        if (fail_save) {
            throw new Kitsune.TokenStoreError.BACKEND ("injected secret save failure");
        }
        save_count++;
        value = token;
    }

    public async void clear () throws Kitsune.TokenStoreError {
        value = null;
    }
}

// Loopback stand-in for the account API. Held (paused) messages record a
// `disconnected` flag so tests can prove the dialog cancelled the in-flight
// request: a paused message whose client goes away emits `disconnected`,
// while a released-and-completed message does not.
private class AuthTestServer : Object {
    internal Soup.Server server;
    internal string base_url;
    internal string[] requests = {};
    internal string otp_response = "{\"otp\":{\"code\":\"058701\"},\"remaining_time\":120}";
    internal string profile_response = "{\"id\":7,\"login\":\"u\",\"nickname\":\"Fox\"}";
    internal uint login_status = 200;
    internal uint otp_get_status = 200;
    internal uint otp_login_status = 200;
    internal uint profile_status = 200;
    internal int otp_login_requests = 0;
    internal bool hold_login = false;
    internal bool login_arrived = false;
    internal bool login_disconnected = false;
    internal bool hold_otp = false;
    internal bool otp_arrived = false;
    internal bool otp_disconnected = false;
    internal bool hold_otp_login = false;
    internal bool otp_login_arrived = false;
    internal bool otp_login_disconnected = false;
    internal string last_login_body = "";
    internal string last_otp_device = "";
    internal string last_otp_code = "";
    internal int otp_get_requests = 0;

    private Soup.ServerMessage? delayed_login;
    private Soup.ServerMessage? delayed_otp;
    private Soup.ServerMessage? delayed_otp_login;

    internal AuthTestServer () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Auth-Dialog-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        var uri = server.get_uris ().data;
        base_url = "http://127.0.0.1:%u".printf (uri.get_port ());
    }

    ~AuthTestServer () {
        release_login ();
        release_otp ();
        release_otp_login ();
        server.disconnect ();
    }

    internal void release_login () {
        if (delayed_login != null) {
            var message = delayed_login;
            delayed_login = null;
            if (login_status == 200) {
                respond_json (message, 200, "{\"token\":\"fixture-token\"}");
            } else {
                message.set_status (login_status, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
            }
            message.unpause ();
        }
    }

    internal void release_otp () {
        if (delayed_otp != null) {
            var message = delayed_otp;
            delayed_otp = null;
            respond_json (message, 200, otp_response);
            message.unpause ();
        }
    }

    internal void release_otp_login () {
        if (delayed_otp_login != null) {
            var message = delayed_otp_login;
            delayed_otp_login = null;
            if (otp_login_status == 200) {
                respond_json (message, 200, "{\"token\":\"fixture-token\"}");
            } else {
                message.set_status (otp_login_status, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
            }
            message.unpause ();
        }
    }

    private static void respond_json (Soup.ServerMessage message, uint status, string body) {
        message.set_status (status, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
    }

    private static Json.Object? body_object (Soup.ServerMessage message) {
        var data = message.get_request_body ().flatten ().get_data ();
        if (data.length == 0) {
            return null;
        }
        var parser = new Json.Parser ();
        try {
            parser.load_from_data ((string) data, data.length);
        } catch (GLib.Error error) {
            return null;
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
            return null;
        }
        return root.get_object ();
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        var method = message.get_method ();
        requests += "%s %s".printf (method, path);

        if (path == "/accounts/users/auth/login") {
            last_login_body = (string) message.get_request_body ().flatten ().get_data ();
            if (hold_login) {
                login_arrived = true;
                delayed_login = message;
                message.disconnected.connect (() => { login_disconnected = true; });
                message.pause ();
                return;
            }
            if (login_status == 200) {
                respond_json (message, 200, "{\"token\":\"fixture-token\"}");
            } else {
                message.set_status (login_status, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
            }
            return;
        }
        if (path == "/accounts/otp/get") {
            otp_get_requests++;
            var object = body_object (message);
            if (object != null) {
                last_otp_device = object.get_string_member ("device_id");
            }
            if (otp_get_status != 200) {
                message.set_status (otp_get_status, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
                return;
            }
            if (hold_otp) {
                otp_arrived = true;
                delayed_otp = message;
                message.disconnected.connect (() => { otp_disconnected = true; });
                message.pause ();
                return;
            }
            respond_json (message, 200, otp_response);
            return;
        }
        if (path == "/accounts/otp/login") {
            otp_login_requests++;
            otp_login_arrived = true;
            var object = body_object (message);
            if (object != null) {
                last_otp_code = object.get_string_member ("code");
                last_otp_device = object.get_string_member ("device_id");
            }
            if (hold_otp_login) {
                otp_login_arrived = true;
                delayed_otp_login = message;
                message.disconnected.connect (() => { otp_login_disconnected = true; });
                message.pause ();
                return;
            }
            if (otp_login_status == 200) {
                respond_json (message, 200, "{\"token\":\"fixture-token\"}");
            } else {
                message.set_status (otp_login_status, null);
                message.set_response (null, Soup.MemoryUse.COPY, null);
            }
            return;
        }
        if (path == "/accounts/users/me/profile") {
            respond_json (message, profile_status, profile_response);
            return;
        }
        respond_json (message, 200, "{\"ok\":true}");
    }
}

private class AuthFixture : Object {
    public string directory;
    public AuthTestServer server;
    public Kitsune.ApiTransport transport;
    public Kitsune.ApiClient client;
    public FakeTokenStore store;
    public GLib.Settings settings;
    public Kitsune.SessionManager session;

    public AuthFixture (Kitsune.TokenStore? store_override = null) throws GLib.Error {
        directory = GLib.DirUtils.make_tmp ("kitsune-auth-dialog-XXXXXX");
        server = new AuthTestServer ();
        transport = new Kitsune.ApiTransport (server.base_url, "test");
        client = new Kitsune.ApiClient (transport);
        store = store_override as FakeTokenStore;
        if (store == null) {
            store = new FakeTokenStore ();
        }
        settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
            new_memory_settings_backend ());
        var device_path = GLib.File.new_for_path (directory).get_child ("device_id");
        session = new Kitsune.SessionManager (client, store_override ?? store,
            device_path, settings);
        session.initialize.begin ();
        assert (spin_until (() => session.device_id != ""));
    }

    ~AuthFixture () {
        session.close ();
        remove_tree (GLib.File.new_for_path (directory));
    }

    public bool request_count_is (int count) {
        return server.requests.length == count;
    }
}

private delegate bool ConditionFunc ();

private bool spin_until (owned ConditionFunc condition, int timeout_ms = 5000) {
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

private void spin_for (int ms) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (timer.elapsed () * 1000 < ms) {
        while (GLib.MainContext.default ().iteration (false)) {}
        GLib.Thread.usleep (2000);
    }
}

private Kitsune.ImageLoader auth_hero_loader (string directory) {
    var session = new Soup.Session ();
    session.proxy_resolver = new GLib.SimpleProxyResolver ("http://127.0.0.1:9", null);
    return new Kitsune.ImageLoader (GLib.File.new_build_filename (directory, "hero-cache"), session);
}

private void seed_auth_hero_cache (Kitsune.ImageLoader loader) {
    try {
        loader.cache_root.make_directory_with_parents ();
        string hash = GLib.Checksum.compute_for_string (GLib.ChecksumType.SHA256, AUTH_HERO_URL);
        var cached = loader.cache_root.get_child (hash.substring (0, 16) + ".webp");
        var png = GLib.Base64.decode ("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==");
        cached.replace_contents (png, null, false, GLib.FileCreateFlags.REPLACE_DESTINATION, null, null);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("hero cache fixture failed: %s", error.message);
    }
}

private Gtk.Widget? find_css_widget (Gtk.Widget root, string css_class) {
    if (root.has_css_class (css_class)) {
        return root;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_css_widget (child, css_class);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gsk.LinearGradientNode? find_linear_gradient (Gsk.RenderNode? node) {
    if (node == null) {
        return null;
    }
    if (node is Gsk.LinearGradientNode) {
        return node as Gsk.LinearGradientNode;
    }
    if (node is Gsk.ContainerNode) {
        var container = node as Gsk.ContainerNode;
        for (uint i = 0; i < container.get_n_children (); i++) {
            var gradient = find_linear_gradient (container.get_child (i));
            if (gradient != null) {
                return gradient;
            }
        }
        return null;
    }
    Gsk.RenderNode? child = null;
    if (node is Gsk.TransformNode) {
        child = (node as Gsk.TransformNode).get_child ();
    } else if (node is Gsk.ClipNode) {
        child = (node as Gsk.ClipNode).get_child ();
    } else if (node is Gsk.OpacityNode) {
        child = (node as Gsk.OpacityNode).get_child ();
    } else if (node is Gsk.DebugNode) {
        child = (node as Gsk.DebugNode).get_child ();
    } else if (node is Gsk.RoundedClipNode) {
        child = (node as Gsk.RoundedClipNode).get_child ();
    } else if (node is Gsk.RepeatNode) {
        child = (node as Gsk.RepeatNode).get_child ();
    }
    return find_linear_gradient (child);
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

private Gtk.Label? find_label (Gtk.Widget root, string text) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var label = child as Gtk.Label;
        if (label != null && label.get_label () == text) {
            return label;
        }
        var found = find_label (child, text);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Label? find_label_containing (Gtk.Widget root, string needle) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var label = child as Gtk.Label;
        if (label != null && label.get_label ().contains (needle)) {
            return label;
        }
        var found = find_label_containing (child, needle);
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

private void remove_tree (GLib.File file) {
    try {
        if (!file.query_exists ()) {
            return;
        }
        var enumerator = file.enumerate_children (
            GLib.FileAttribute.STANDARD_NAME + "," + GLib.FileAttribute.STANDARD_TYPE,
            GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        GLib.FileInfo info;
        while ((info = enumerator.next_file ()) != null) {
            var child = file.get_child (info.get_name ());
            if (info.get_file_type () == GLib.FileType.DIRECTORY) {
                remove_tree (child);
            } else {
                child.delete ();
            }
        }
        file.delete ();
    } catch (GLib.Error error) {
        GLib.warning ("Test cleanup failed: %s", error.message);
    }
}

private AuthFixture make_fixture () {
    try {
        return new AuthFixture ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private AuthFixture make_fixture_with_store (Kitsune.TokenStore store) {
    try {
        return new AuthFixture (store);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

// A token store whose async load stays suspended until released, mirroring a
// slow libsecret backend during first-run session initialization.
private class GatedTokenStore : Object, Kitsune.TokenStore {
    public string? value = null;
    public bool load_started = false;
    public bool release_load = false;

    public async string? load () throws Kitsune.TokenStoreError {
        load_started = true;
        while (!release_load) {
            GLib.Timeout.add (2, () => {
                load.callback ();
                return GLib.Source.REMOVE;
            });
            yield;
        }
        return value;
    }

    public async void save (string token) throws Kitsune.TokenStoreError {
        value = token;
    }

    public async void clear () throws Kitsune.TokenStoreError {
        value = null;
    }
}

private Gtk.Window present_dialog (Kitsune.AuthDialog dialog, int width) {
    var window = new Gtk.Window ();
    window.set_default_size (width, 720);
    window.present ();
    dialog.present (window);
    assert (spin_until (() => dialog.get_mapped ()));
    return window;
}

private void fill_credentials (Kitsune.AuthDialog dialog, string login, string password) {
    var login_entry = find_descendant (dialog, typeof (Gtk.Entry)) as Gtk.Entry;
    var password_entry =
        find_descendant (dialog, typeof (Gtk.PasswordEntry)) as Gtk.PasswordEntry;
    assert (login_entry != null && password_entry != null);
    login_entry.set_text (login);
    password_entry.set_text (password);
}

private void test_template_children () {
    var f = make_fixture ();
    var dialog = new Kitsune.AuthDialog (f.session);
    // Adw.Dialog assembles its widget tree when presented.
    var window = present_dialog (dialog, 480);
    assert (dialog.cancellable != null);
    assert (!dialog.cancellable.is_cancelled ());
    assert (find_descendant (dialog, typeof (Adw.ToastOverlay)) != null);
    assert (find_descendant (dialog, typeof (Adw.ToolbarView)) != null);
    assert (find_descendant (dialog, typeof (Gtk.Entry)) != null);
    assert (find_descendant (dialog, typeof (Gtk.PasswordEntry)) != null);
    var hero = find_descendant (dialog, typeof (Gtk.Picture)) as Gtk.Picture;
    assert (hero != null);
    assert (hero.height_request == 500);
    assert (hero.content_fit == Gtk.ContentFit.COVER);
    assert (hero.opacity == 1.0);
    assert (find_label (dialog, "AniLiberty") == null);
    assert (find_descendant (dialog, typeof (Gtk.Stack)) != null);
    assert (find_descendant (dialog, typeof (Gtk.LinkButton)) != null);
    assert (find_button (dialog, "Sign in") != null);
    // Social login was removed entirely.
    string[] removed_labels = { "VK", "Google", "Discord", "Patreon" };
    foreach (var label in removed_labels) {
        assert (find_button (dialog, label) == null);
    }
    spin_for (100);
    assert (f.request_count_is (0));
    dialog.close ();
    window.destroy ();
}

private void test_remote_hero_loads_through_injected_image_loader () {
    var f = make_fixture ();
    var loader = auth_hero_loader (f.directory);
    seed_auth_hero_cache (loader);
    var dialog = new Kitsune.AuthDialog (f.session, loader);
    var window = present_dialog (dialog, 480);
    var hero = find_descendant (dialog, typeof (Gtk.Picture)) as Gtk.Picture;
    assert (spin_until (() => hero.get_paintable () != null));
    assert (hero.opacity == 1.0);
    assert (hero.content_fit == Gtk.ContentFit.COVER);
    assert (find_css_widget (dialog, "auth-hero-gradient") != null);
    assert (find_label (dialog, "AniLiberty") == null);
    assert (f.request_count_is (0));
    dialog.close ();
    window.destroy ();
}

private void test_gradient_fades_from_login_to_sign_in () {
    var f = make_fixture ();
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    var gradient_widget = find_css_widget (dialog, "auth-hero-gradient");
    assert (gradient_widget != null);
    spin_for (100);

    var paintable = new Gtk.WidgetPaintable (gradient_widget);
    var snapshot = new Gtk.Snapshot ();
    paintable.snapshot (snapshot, gradient_widget.get_width (), gradient_widget.get_height ());
    var gradient = find_linear_gradient (snapshot.free_to_node ());
    assert (gradient != null);
    var stops = gradient.get_color_stops ();
    assert (stops.length == 2);

    Gdk.RGBA window_background;
    assert (gradient_widget.get_style_context ().lookup_color ("window_bg_color", out window_background));
    assert (Math.fabsf (stops[0].offset - 0.6f) < 0.0001f);
    assert (stops[0].color.red == window_background.red);
    assert (stops[0].color.green == window_background.green);
    assert (stops[0].color.blue == window_background.blue);
    assert (stops[0].color.alpha == 0.0f);
    assert (Math.fabsf (stops[1].offset - 0.85f) < 0.0001f);
    assert (stops[1].color.equal (window_background));

    dialog.close ();
    window.destroy ();
}

private void test_remote_hero_failure_keeps_gradient () {
    var f = make_fixture ();
    var loader = auth_hero_loader (f.directory);
    var dialog = new Kitsune.AuthDialog (f.session, loader);
    var window = present_dialog (dialog, 480);
    spin_for (200);
    var hero = find_descendant (dialog, typeof (Gtk.Picture)) as Gtk.Picture;
    assert (hero.get_paintable () == null);
    assert (hero.opacity == 1.0);
    assert (find_css_widget (dialog, "auth-hero-gradient") != null);
    assert (f.request_count_is (0));
    dialog.close ();
    window.destroy ();
}

private void test_close_cancels_remote_hero_completion () {
    var f = make_fixture ();
    var loader = auth_hero_loader (f.directory);
    seed_auth_hero_cache (loader);
    var dialog = new Kitsune.AuthDialog (f.session, loader);
    var dialog_ref = GLib.WeakRef (dialog);
    var request_cancellable = dialog.cancellable;
    var window = new Gtk.Window ();
    window.present ();
    dialog.present (window);
    dialog.close ();
    window.destroy ();
    dialog = null;
    spin_for (200);
    assert (request_cancellable.is_cancelled ());
    assert (dialog_ref.get () == null);
}

private void test_empty_fields_show_toast_and_no_http () {
    var f = make_fixture ();
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    var login_button = find_button (dialog, "Sign in");
    login_button.activate ();
    assert (spin_until (() => find_label (dialog, "Fill in all fields") != null));
    assert (f.request_count_is (0));
    var login_entry = find_descendant (dialog, typeof (Gtk.Entry)) as Gtk.Entry;
    var password_entry =
        find_descendant (dialog, typeof (Gtk.PasswordEntry)) as Gtk.PasswordEntry;
    assert (login_entry.has_css_class ("auth-error-field"));
    assert (password_entry.has_css_class ("auth-error-field"));
    assert (login_button.get_sensitive ());
    dialog.close ();
    window.destroy ();
}

private void test_wrong_credentials_reenable_and_error () {
    var f = make_fixture ();
    f.server.hold_login = true;
    f.server.login_status = 401;
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    fill_credentials (dialog, "fox", "wrong");
    int authenticated_count = 0;
    dialog.authenticated.connect (() => { authenticated_count++; });
    var login_button = find_button (dialog, "Sign in");
    login_button.activate ();
    assert (spin_until (() => f.server.login_arrived));
    assert (!login_button.get_sensitive ());
    f.server.hold_login = false;
    f.server.release_login ();
    assert (spin_until (() => login_button.get_sensitive ()));
    assert (spin_until (() => find_label (dialog, "Wrong login or password") != null));
    var login_entry = find_descendant (dialog, typeof (Gtk.Entry)) as Gtk.Entry;
    var password_entry =
        find_descendant (dialog, typeof (Gtk.PasswordEntry)) as Gtk.PasswordEntry;
    assert (login_entry.has_css_class ("auth-error-field"));
    assert (password_entry.has_css_class ("auth-error-field"));
    assert (authenticated_count == 0);
    assert (!f.session.is_expired);
    assert (dialog.get_mapped ());
    dialog.close ();
    window.destroy ();
}

private void test_login_success_preserves_password_spaces () {
    var f = make_fixture ();
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    fill_credentials (dialog, "  fox  ", " pw with spaces ");
    Kitsune.User? authenticated_user = null;
    int authenticated_count = 0;
    int closed_count = 0;
    dialog.authenticated.connect ((user) => { authenticated_user = user; authenticated_count++; });
    dialog.closed.connect (() => { closed_count++; });
    var login_button = find_button (dialog, "Sign in");
    login_button.activate ();
    assert (spin_until (() => authenticated_count == 1));
    assert (authenticated_user != null && authenticated_user.id == 7);
    assert (spin_until (() => closed_count == 1));
    assert (spin_until (() => !dialog.get_mapped ()));
    assert (f.session.is_logged_in);
    assert (f.store.save_count == 1);
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (f.server.last_login_body);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    var body = parser.get_root ().get_object ();
    assert (body.get_string_member ("login") == "fox");
    assert (body.get_string_member ("password") == " pw with spaces ");
    window.destroy ();
}

private void test_enter_triggers_login_and_focus_transfer () {
    var f = make_fixture ();
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    fill_credentials (dialog, "fox", "pw");
    var login_entry = find_descendant (dialog, typeof (Gtk.Entry)) as Gtk.Entry;
    var password_entry =
        find_descendant (dialog, typeof (Gtk.PasswordEntry)) as Gtk.PasswordEntry;
    // Enter in the password field submits. The login-entry focus transfer
    // mirrors Python but cannot be asserted here: without a window manager
    // the Xwayland window never becomes active, so grab_focus has no
    // observable effect.
    password_entry.activate ();
    assert (spin_until (() => f.server.requests.length >= 1));
    assert (f.server.requests[0] == "POST /accounts/users/auth/login");
    assert (spin_until (() => f.session.is_logged_in));
    window.destroy ();
}

// B12/A18: the dialog presents while the async token load is still suspended;
// the OTP request must carry the synchronous, stable device ID exactly once.
private void test_otp_before_token_load_completes () {
    var gated = new GatedTokenStore ();
    var f = make_fixture_with_store (gated);
    f.server.hold_otp = true;
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    assert (gated.load_started);
    var otp_stack = find_descendant (dialog, typeof (Gtk.Stack)) as Gtk.Stack;
    var otp_button = otp_stack.get_parent () as Gtk.Button;
    otp_button.activate ();
    assert (spin_until (() => f.server.otp_arrived));
    assert (f.server.otp_get_requests == 1);
    assert (f.server.last_otp_device.length == 36);
    assert (f.server.last_otp_device == f.session.device_id);
    f.server.hold_otp = false;
    f.server.release_otp ();
    assert (spin_until (() => otp_stack.get_visible_child_name () == "code"));
    gated.release_load = true;
    spin_for (100);
    assert (f.server.otp_get_requests == 1);
    dialog.close ();
    window.destroy ();
}

private void test_otp_display_countdown_poll_and_success () {
    var f = make_fixture ();
    f.server.hold_otp = true;
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    var otp_stack = find_descendant (dialog, typeof (Gtk.Stack)) as Gtk.Stack;
    var otp_button = otp_stack.get_parent () as Gtk.Button;
    assert (otp_stack.get_visible_child_name () == "idle");
    int authenticated_count = 0;
    int closed_count = 0;
    dialog.authenticated.connect (() => { authenticated_count++; });
    dialog.closed.connect (() => { closed_count++; });
    otp_button.activate ();
    assert (spin_until (() => f.server.otp_arrived));
    assert (otp_stack.get_visible_child_name () == "loading");
    f.server.hold_otp = false;
    f.server.release_otp ();
    assert (spin_until (() => otp_stack.get_visible_child_name () == "code"));
    assert (find_label (dialog, "058 701") != null);
    assert (f.server.last_otp_device == f.session.device_id);
    var timer_label = find_label_containing (dialog, "Remaining:");
    assert (timer_label != null && timer_label.get_label ().contains ("2:00"));
    // Countdown ticks once per second from remaining_time.
    assert (spin_until (() => timer_label.get_label ().contains ("1:59"), 2500));
    // Polling fires every 3 seconds with the raw code and the stable device ID.
    assert (spin_until (() => f.server.otp_login_arrived, 6000));
    assert (f.server.last_otp_code == "058701");
    assert (f.server.last_otp_device == f.session.device_id);
    assert (spin_until (() => authenticated_count == 1));
    assert (spin_until (() => closed_count == 1));
    assert (f.session.is_logged_in);
    window.destroy ();
}

private void test_otp_countdown_expiry_resets_idle () {
    var f = make_fixture ();
    f.server.otp_response = "{\"otp\":{\"code\":\"058701\"},\"remaining_time\":2}";
    f.server.otp_login_status = 401;
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    var otp_stack = find_descendant (dialog, typeof (Gtk.Stack)) as Gtk.Stack;
    var otp_button = otp_stack.get_parent () as Gtk.Button;
    otp_button.activate ();
    assert (spin_until (() => otp_stack.get_visible_child_name () == "code"));
    var timer_label = find_label_containing (dialog, "Remaining:");
    assert (timer_label != null && timer_label.get_label ().contains ("0:02"));
    assert (spin_until (() => otp_stack.get_visible_child_name () == "idle", 4000));
    assert (find_label (dialog, "------") != null);
    assert (!f.session.is_logged_in);
    dialog.close ();
    window.destroy ();
}

private void test_secret_save_failure_is_not_reported_as_network_error () {
    var f = make_fixture ();
    f.store.fail_save = true;
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    var login_entry = find_descendant (dialog, typeof (Gtk.Entry)) as Gtk.Entry;
    login_entry.get_buffer ().set_text ("fox".data);
    var password_entry = find_descendant (dialog, typeof (Gtk.PasswordEntry)) as Gtk.PasswordEntry;
    password_entry.set_text ("pw");
    find_button (dialog, "Sign in").activate ();
    assert (spin_until (() => find_label (dialog, "Could not save session securely") != null));
    assert (find_label (dialog, "No connection to server") == null);
    assert (!f.session.is_logged_in);
    dialog.close ();
    window.destroy ();
}

private class OtpScenario : Object {
    public AuthFixture fixture;
    public Kitsune.AuthDialog dialog;
    public Gtk.Window window;
    public Gtk.Stack stack;
    public int authenticated = 0;

    public OtpScenario () {
        fixture = make_fixture ();
        dialog = new Kitsune.AuthDialog (fixture.session);
        window = present_dialog (dialog, 480);
        stack = find_descendant (dialog, typeof (Gtk.Stack)) as Gtk.Stack;
        dialog.authenticated.connect (on_authenticated);
    }

    private void on_authenticated () {
        authenticated++;
    }

    public void start () {
        var button = stack.get_parent () as Gtk.Button;
        assert (button != null);
        button.activate ();
        assert (spin_until (() => fixture.server.otp_login_arrived, 5000));
    }

    public void expect_failure (string text) {
        start ();
        assert (spin_until (() => stack.get_visible_child_name () == "idle" &&
            find_label (dialog, text) != null, 1500));
        assert (!fixture.session.is_logged_in && !fixture.session.is_expired);
        assert (!fixture.transport.offline && !dialog.cancellable.is_cancelled ());
        assert (authenticated == 0 && fixture.server.otp_login_requests == 1);
        assert (find_label_containing (dialog, "HTTP ") == null);
        dialog.close ();
        window.destroy ();
    }
}

private void test_otp_poll_single () {
    var scenario = new OtpScenario ();
    var f = scenario.fixture;
    f.server.hold_otp_login = true;
    scenario.start ();
    // Keep a single POST outstanding for longer than the poll interval.
    spin_for (3300);
    assert (f.server.otp_login_requests == 1 && !f.server.otp_login_disconnected);
    f.server.release_otp_login ();
    assert (spin_until (() => scenario.authenticated == 1));
    assert (f.session.is_logged_in && f.store.save_count == 1);
    scenario.window.destroy ();
}

private void test_otp_poll_expired () {
    var scenario = new OtpScenario ();
    var f = scenario.fixture;
    f.server.otp_response = """{"otp":{"code":"058701"},"remaining_time":4}""";
    f.server.hold_otp_login = true;
    scenario.start ();
    assert (spin_until (() => scenario.stack.get_visible_child_name () == "idle", 2500));
    f.server.release_otp_login ();
    assert (spin_until (() => f.transport.scheduler.active == 0 && f.server.otp_login_disconnected, 1500));
    spin_for (100);
    assert (scenario.authenticated == 0 && !f.session.is_logged_in && f.store.save_count == 0);
    assert (!scenario.dialog.cancellable.is_cancelled ());
    fill_credentials (scenario.dialog, "fox", "pw");
    find_button (scenario.dialog, "Sign in").activate ();
    assert (spin_until (() => scenario.authenticated == 1));
    scenario.window.destroy ();
}

private void test_otp_poll_pending () {
    var scenario = new OtpScenario ();
    var f = scenario.fixture;
    // The login endpoint returns 401 until the user links the code.
    f.server.otp_login_status = 401;
    scenario.start ();
    assert (spin_until (() => f.transport.scheduler.active == 0));
    assert (scenario.stack.get_visible_child_name () == "code");
    assert (!f.session.is_expired && !f.session.is_logged_in);
    f.server.otp_login_status = 200;
    assert (spin_until (() => scenario.authenticated == 1, 5000));
    assert (f.server.otp_login_requests == 2 && f.store.save_count == 1);
    scenario.window.destroy ();
}

private void test_otp_poll_backend () {
    var scenario = new OtpScenario ();
    scenario.fixture.store.fail_save = true;
    scenario.expect_failure ("Could not save session securely");
}

private void test_otp_poll_rate_limit () {
    var scenario = new OtpScenario ();
    scenario.fixture.server.otp_login_status = 429;
    scenario.expect_failure ("Too many requests. Try again later.");
}

private void test_otp_poll_not_found () {
    var scenario = new OtpScenario ();
    scenario.fixture.server.otp_login_status = 404;
    scenario.expect_failure ("The sign-in code has expired. Request a new one.");
}

private void test_otp_profile_rejected () {
    var scenario = new OtpScenario ();
    scenario.fixture.server.profile_status = 401;
    scenario.expect_failure ("Could not sign in. Please try again.");
    assert (scenario.fixture.store.value == null);
}

private void test_login_rate_limit () {
    var f = make_fixture ();
    f.server.login_status = 429;
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 360);
    fill_credentials (dialog, "fox", "pw");
    var button = find_button (dialog, "Sign in");
    button.activate ();
    assert (spin_until (() => find_label (dialog, "Too many requests. Try again later.") != null, 2000));
    assert (button.get_sensitive () && !f.transport.offline && !f.session.is_logged_in);
    assert (find_label_containing (dialog, "HTTP ") == null);
    dialog.close ();
    window.destroy ();
}

private void test_otp_start_error_returns_idle () {
    var f = make_fixture ();
    f.server.otp_get_status = 500;
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    var otp_stack = find_descendant (dialog, typeof (Gtk.Stack)) as Gtk.Stack;
    var otp_button = otp_stack.get_parent () as Gtk.Button;
    otp_button.activate ();
    assert (spin_until (() => otp_stack.get_visible_child_name () == "idle"
        && find_label (dialog, "The server is temporarily unavailable") != null, 2000));
    assert (find_label (dialog, "HTTP 500") == null);
    assert (find_label (dialog, "No connection to server") == null);
    assert (!f.session.is_logged_in);
    dialog.close ();
    window.destroy ();
}

private void test_close_cancels_pending_login_and_session_stays_usable () {
    var f = make_fixture ();
    f.server.hold_login = true;
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    fill_credentials (dialog, "fox", "pw");
    int authenticated_count = 0;
    dialog.authenticated.connect (() => { authenticated_count++; });
    var cancellable = dialog.cancellable;
    int cancelled_count = 0;
    cancellable.cancelled.connect (() => { cancelled_count++; });
    var login_button = find_button (dialog, "Sign in");
    login_button.activate ();
    assert (spin_until (() => f.server.login_arrived));
    assert (!login_button.get_sensitive ());
    dialog.close ();
    assert (spin_until (() => cancellable.is_cancelled ()));
    assert (cancelled_count == 1);
    f.server.hold_login = false;
    f.server.release_login ();
    // A paused message reports the dead client once unpause resumes I/O.
    assert (spin_until (() => f.server.login_disconnected));
    spin_for (200);
    assert (authenticated_count == 0);
    assert (!f.session.is_logged_in);
    // The global session was never closed: a fresh login still works.
    Kitsune.User? user = null;
    GLib.Error? login_error = null;
    f.session.login_with_credentials.begin ("fox", "pw", null, (obj, res) => {
        try {
            user = f.session.login_with_credentials.end (res);
        } catch (GLib.Error error) {
            login_error = error;
        }
    });
    assert (spin_until (() => user != null || login_error != null));
    assert (login_error == null && user != null && user.id == 7);
    window.destroy ();
}

private void test_close_cancels_pending_otp_start () {
    var f = make_fixture ();
    f.server.hold_otp = true;
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    var otp_stack = find_descendant (dialog, typeof (Gtk.Stack)) as Gtk.Stack;
    var otp_button = otp_stack.get_parent () as Gtk.Button;
    int authenticated_count = 0;
    dialog.authenticated.connect (() => { authenticated_count++; });
    otp_button.activate ();
    assert (spin_until (() => f.server.otp_arrived));
    var cancellable = dialog.cancellable;
    dialog.close ();
    assert (spin_until (() => cancellable.is_cancelled ()));
    f.server.hold_otp = false;
    f.server.release_otp ();
    assert (spin_until (() => f.server.otp_disconnected));
    spin_for (200);
    assert (authenticated_count == 0);
    assert (!f.session.is_logged_in);
    Kitsune.OtpChallenge? challenge = null;
    f.session.start_otp.begin (null, (obj, res) => {
        try {
            challenge = f.session.start_otp.end (res);
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("%s", error.message);
        }
    });
    assert (spin_until (() => challenge != null));
    assert (challenge.code == "058701");
    window.destroy ();
}

private void test_close_cancels_both_flows_with_one_cancellable () {
    var f = make_fixture ();
    f.server.hold_login = true;
    f.server.hold_otp = true;
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    fill_credentials (dialog, "fox", "pw");
    int authenticated_count = 0;
    dialog.authenticated.connect (() => { authenticated_count++; });
    var login_button = find_button (dialog, "Sign in");
    var otp_stack = find_descendant (dialog, typeof (Gtk.Stack)) as Gtk.Stack;
    var otp_button = otp_stack.get_parent () as Gtk.Button;
    login_button.activate ();
    assert (spin_until (() => f.server.login_arrived));
    otp_button.activate ();
    assert (spin_until (() => f.server.otp_arrived));
    // One dialog-owned cancellable backs both in-flight session calls.
    dialog.close ();
    f.server.hold_login = false;
    f.server.hold_otp = false;
    f.server.release_login ();
    f.server.release_otp ();
    assert (spin_until (() => f.server.login_disconnected && f.server.otp_disconnected));
    spin_for (200);
    assert (authenticated_count == 0);
    assert (!f.session.is_logged_in);
    window.destroy ();
}

private void test_close_stops_otp_poll_and_countdown_timers () {
    var f = make_fixture ();
    f.server.hold_otp_login = true;
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 480);
    var otp_stack = find_descendant (dialog, typeof (Gtk.Stack)) as Gtk.Stack;
    var otp_button = otp_stack.get_parent () as Gtk.Button;
    int authenticated_count = 0;
    dialog.authenticated.connect (() => { authenticated_count++; });
    otp_button.activate ();
    assert (spin_until (() => otp_stack.get_visible_child_name () == "code"));
    assert (spin_until (() => f.server.otp_login_arrived, 6000));
    var timer_label = find_label_containing (dialog, "Remaining:");
    var frozen_label = timer_label.get_label ();
    var requests_before = f.server.requests.length;
    dialog.close ();
    f.server.hold_otp_login = false;
    f.server.release_otp_login ();
    assert (spin_until (() => f.server.otp_login_disconnected));
    // Longer than both the 3s poll and the 1s countdown: neither may fire again.
    spin_for (3600);
    assert (f.server.requests.length == requests_before);
    assert (timer_label.get_label () == frozen_label);
    assert (authenticated_count == 0);
    assert (!f.session.is_logged_in);
    window.destroy ();
}

private void test_dispose_without_closed_cancels_cancellable () {
    var f = make_fixture ();
    var cancellable_holder = new GLib.Cancellable ();
    {
        var dialog = new Kitsune.AuthDialog (f.session);
        cancellable_holder = dialog.cancellable;
        assert (!cancellable_holder.is_cancelled ());
        dialog = null;
    }
    assert (spin_until (() => cancellable_holder.is_cancelled ()));
    assert (f.request_count_is (0));
}

private void test_dispose_after_held_login_does_not_authenticate () {
    var f = make_fixture ();
    f.server.hold_login = true;
    var cancellable_holder = new GLib.Cancellable ();
    int authenticated_count = 0;
    {
        var dialog = new Kitsune.AuthDialog (f.session);
        var window = present_dialog (dialog, 480);
        cancellable_holder = dialog.cancellable;
        dialog.authenticated.connect (() => { authenticated_count++; });
        fill_credentials (dialog, "fox", "pw");
        var login_button = find_button (dialog, "Sign in");
        login_button.activate ();
        assert (spin_until (() => f.server.login_arrived));
        // Destroy the host without closing the dialog, then drop the last
        // external references. The pending login must not retain the dialog.
        var root = dialog.get_root () as Gtk.Window;
        root.destroy ();
        window.destroy ();
        login_button = null;
        dialog = null;
    }
    assert (spin_until (() => cancellable_holder.is_cancelled (), 1000));
    f.server.hold_login = false;
    f.server.release_login ();
    spin_for (200);
    assert (authenticated_count == 0);
    assert (!f.session.is_logged_in);
    assert (!f.session.is_expired);
}

// Links must stay on one horizontal line at every dialog width now that the
// social grid (and its breakpoint) is gone.
private void test_links_horizontal_at_dialog_width () {
    var f = make_fixture ();
    var dialog = new Kitsune.AuthDialog (f.session);
    var window = present_dialog (dialog, 400);
    assert (spin_until (() => dialog.get_mapped ()));
    var register_link =
        find_descendant (dialog, typeof (Gtk.LinkButton)) as Gtk.LinkButton;
    var links_box = register_link.get_parent () as Gtk.Box;
    assert (links_box.get_orientation () == Gtk.Orientation.HORIZONTAL);
    dialog.close ();
    window.destroy ();
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();
    Test.add_func ("/auth-dialog/template-children", test_template_children);
    Test.add_func ("/auth-dialog/remote-hero-loads", test_remote_hero_loads_through_injected_image_loader);
    Test.add_func ("/auth-dialog/gradient-login-to-sign-in", test_gradient_fades_from_login_to_sign_in);
    Test.add_func ("/auth-dialog/remote-hero-failure", test_remote_hero_failure_keeps_gradient);
    Test.add_func ("/auth-dialog/close-cancels-hero", test_close_cancels_remote_hero_completion);
    Test.add_func ("/auth-dialog/empty-fields-toast-no-http", test_empty_fields_show_toast_and_no_http);
    Test.add_func ("/auth-dialog/wrong-credentials", test_wrong_credentials_reenable_and_error);
    Test.add_func ("/auth-dialog/login-success-password-spaces", test_login_success_preserves_password_spaces);
    Test.add_func ("/auth-dialog/enter-behavior", test_enter_triggers_login_and_focus_transfer);
    Test.add_func ("/auth-dialog/otp-before-token-load-completes", test_otp_before_token_load_completes);
    Test.add_func ("/auth-dialog/otp-display-countdown-poll-success", test_otp_display_countdown_poll_and_success);
    Test.add_func ("/auth-dialog/otp-countdown-expiry", test_otp_countdown_expiry_resets_idle);
    Test.add_func ("/auth-dialog/secret-save-not-network", test_secret_save_failure_is_not_reported_as_network_error);
    Test.add_func ("/auth-dialog/otp-start-error", test_otp_start_error_returns_idle);
    Test.add_func ("/auth-dialog/close-cancels-login", test_close_cancels_pending_login_and_session_stays_usable);
    Test.add_func ("/auth-dialog/close-cancels-otp-start", test_close_cancels_pending_otp_start);
    Test.add_func ("/auth-dialog/close-cancels-both-flows", test_close_cancels_both_flows_with_one_cancellable);
    Test.add_func ("/auth-dialog/close-stops-otp-timers", test_close_stops_otp_poll_and_countdown_timers);
    Test.add_func ("/auth-dialog/dispose-cancels", test_dispose_without_closed_cancels_cancellable);
    Test.add_func ("/auth-dialog/dispose-after-held-login", test_dispose_after_held_login_does_not_authenticate);
    Test.add_func ("/auth-dialog/links-horizontal-at-width", test_links_horizontal_at_dialog_width);
    Test.add_func ("/auth-dialog/otp-poll-single", test_otp_poll_single);
    Test.add_func ("/auth-dialog/otp-poll-expired", test_otp_poll_expired);
    Test.add_func ("/auth-dialog/otp-poll-pending", test_otp_poll_pending);
    Test.add_func ("/auth-dialog/otp-poll-backend", test_otp_poll_backend);
    Test.add_func ("/auth-dialog/otp-poll-rate-limit", test_otp_poll_rate_limit);
    Test.add_func ("/auth-dialog/otp-poll-not-found", test_otp_poll_not_found);
    Test.add_func ("/auth-dialog/otp-profile-rejected", test_otp_profile_rejected);
    Test.add_func ("/auth-dialog/login-rate-limit", test_login_rate_limit);
    return Test.run ();
}