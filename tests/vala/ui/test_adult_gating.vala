// SPDX-License-Identifier: GPL-3.0-or-later

[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

private GLib.Settings memory_settings () {
    return new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
        new_memory_settings_backend ());
}

private Kitsune.Release make_release (int id, bool adult) {
    var release = new Kitsune.Release ();
    release.id = id;
    release.name = new Kitsune.ReleaseName ();
    release.name.main = "Release %d".printf (id);
    release.is_adult = adult;
    return release;
}

private Gtk.Window make_window () {
    var window = new Gtk.Window ();
    window.set_default_size (640, 480);
    window.present ();
    return window;
}

// Test-side dialog helpers use public GTK API only. Every root and widget is
// visited once so a dialog reachable through both lists is counted only once.
private bool contains_widget (GLib.GenericArray<Gtk.Widget> widgets,
    Gtk.Widget widget) {
    for (int i = 0; i < widgets.length; i++) {
        if (widgets.get (i) == widget) {
            return true;
        }
    }
    return false;
}

private void collect_dialogs_from (Gtk.Widget root,
    GLib.GenericArray<Adw.AlertDialog> dialogs,
    GLib.GenericArray<Gtk.Widget> visited) {
    if (contains_widget (visited, root)) {
        return;
    }
    visited.add (root);
    var dialog = root as Adw.AlertDialog;
    if (dialog != null && dialog.get_visible ()) {
        dialogs.add (dialog);
    }
    for (var child = root.get_first_child (); child != null;
        child = child.get_next_sibling ()) {
        collect_dialogs_from (child, dialogs, visited);
    }
}

private GLib.GenericArray<Adw.AlertDialog> find_dialogs (Gtk.Window window) {
    var dialogs = new GLib.GenericArray<Adw.AlertDialog> ();
    var visited = new GLib.GenericArray<Gtk.Widget> ();
    collect_dialogs_from (window, dialogs, visited);
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        collect_dialogs_from (toplevel, dialogs, visited);
    }
    return dialogs;
}

private Adw.AlertDialog? find_dialog (Gtk.Window window) {
    var dialogs = find_dialogs (window);
    return dialogs.length == 1 ? dialogs.get (0) : null;
}

private void answer_dialog (Adw.AlertDialog dialog, string response,
    bool check_active = false) {
    var check = dialog.get_extra_child () as Gtk.CheckButton;
    if (check != null && check_active) {
        check.active = true;
    }
    GLib.Signal.emit_by_name (dialog, "response", response);
}

private int spin_until_dialog (Gtk.Window window, int timeout_ms = 2000) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (find_dialog (window) == null) {
        if (timer.elapsed () * 1000 > timeout_ms) {
            return -1;
        }
        while (GLib.MainContext.default ().iteration (false)) {}
        GLib.Thread.usleep (2000);
    }
    return 0;
}

private Gtk.Picture make_picture () {
    return new Gtk.Picture ();
}

private bool has_class (Gtk.Widget widget, string name) {
    var classes = widget.get_css_classes ();
    foreach (var class_name in classes) {
        if (class_name == name) {
            return true;
        }
    }
    return false;
}

private class AccessCallbackState : GLib.Object {
    public static int finalized = 0;
    public static int calls = 0;
    public static int calls_at_finalize = -1;

    ~AccessCallbackState () {
        calls_at_finalize = calls;
        finalized++;
    }

    public void record_call () {
        calls++;
    }
}

private void register_owned_callback (
    Kitsune.AdultContentPolicy policy, Kitsune.Release release) {
    var state = new AccessCallbackState ();
    policy.with_release_access (release, () => state.record_call ());
}

private void test_non_adult_bypasses () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var release = make_release (1, false);

    assert (!policy.should_blur (release));
    assert (!policy.is_accepted (release.id));

    int calls = 0;
    Kitsune.Release? seen = null;
    policy.with_release_access (release, () => {
        calls++;
        seen = release;
    });
    assert (calls == 1);
    assert (seen == release);
    assert (find_dialog (window) == null);
    policy.dispose ();
    window.destroy ();
}

private void test_warning_disabled_bypasses () {
    var settings = memory_settings ();
    settings.set_boolean ("adult-warning-disabled", true);
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var release = make_release (2, true);

    assert (!policy.should_blur (release));
    int calls = 0;
    policy.with_release_access (release, () => calls++);
    assert (calls == 1);
    assert (find_dialog (window) == null);
    policy.dispose ();
    window.destroy ();
}

private void test_cancel_invokes_no_callbacks () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var release = make_release (3, true);

    int calls = 0;
    policy.with_release_access (release, () => calls++);
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    answer_dialog (dialog, "cancel");

    assert (calls == 0);
    assert (!policy.is_accepted (release.id));
    assert (policy.should_blur (release));
    policy.dispose ();
    window.destroy ();
}

private void test_accept_runs_callback_once_and_remembers () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var release = make_release (4, true);

    int calls = 0;
    Kitsune.Release? seen = null;
    int changed = 0;
    policy.changed.connect (() => changed++);
    policy.with_release_access (release, () => {
        calls++;
        seen = release;
    });
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    answer_dialog (dialog, "continue");

    assert (calls == 1);
    assert (seen == release);
    assert (policy.is_accepted (release.id));
    assert (policy.should_blur (release));
    assert (changed == 1);

    // Back/re-entry must not reprompt.
    assert (find_dialogs (window).length == 0);
    policy.with_release_access (release, () => calls++);
    assert (calls == 2);
    assert (find_dialogs (window).length == 0);
    policy.dispose ();
    window.destroy ();
}

private void test_coalescing_single_dialog () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var first = make_release (5, true);
    var second = make_release (6, true);

    int first_calls = 0;
    int second_calls = 0;
    policy.with_release_access (first, () => first_calls++);
    policy.with_release_access (second, () => second_calls++);
    assert (spin_until_dialog (window) == 0);
    var dialogs = find_dialogs (window);
    assert (dialogs.length == 1);
    answer_dialog (dialogs.get (0), "continue");
    assert (first_calls == 1);
    assert (second_calls == 1);
    assert (policy.is_accepted (first.id));
    assert (policy.is_accepted (second.id));
    policy.dispose ();
    window.destroy ();
}

private void test_checkbox_persists_and_blur_clears () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var release = make_release (7, true);
    var picture = make_picture ();

    int changed = 0;
    int calls = 0;
    policy.changed.connect (() => changed++);
    policy.apply_poster (picture, release);
    assert (has_class (picture, "adult-blur"));

    policy.with_release_access (release, () => {
        calls++;
        assert (settings.get_boolean ("adult-warning-disabled"));
        assert (changed == 1);
    });
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    var check = dialog.get_extra_child () as Gtk.CheckButton;
    assert_nonnull (check);
    check.active = true;

    assert (settings.get_boolean ("adult-warning-disabled"));
    assert (changed == 1);
    assert (calls == 0);
    assert (!policy.should_blur (release));
    answer_dialog (dialog, "continue");

    assert (calls == 1);
    assert (changed == 2);

    var other = make_picture ();
    policy.apply_poster (other, release);
    assert (!has_class (other, "adult-blur"));
    policy.dispose ();
    window.destroy ();
}

private void test_cancel_restores_setting_and_blur () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var release = make_release (13, true);
    var picture = make_picture ();
    policy.apply_poster (picture, release);

    int changed = 0;
    int calls = 0;
    policy.changed.connect (() => changed++);
    policy.with_release_access (release, () => calls++);
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    var check = dialog.get_extra_child () as Gtk.CheckButton;
    assert_nonnull (check);
    check.active = true;
    assert (settings.get_boolean ("adult-warning-disabled"));
    assert (changed == 1);
    assert (!policy.should_blur (release));

    answer_dialog (dialog, "cancel");

    assert (calls == 0);
    assert (!policy.is_accepted (release.id));
    assert (!settings.get_boolean ("adult-warning-disabled"));
    assert (changed == 2);
    assert (policy.should_blur (release));
    policy.apply_poster (picture, release);
    assert (has_class (picture, "adult-blur"));

    // A second dialog can still persist the checkbox on Continue.
    policy.with_release_access (release, () => calls++);
    assert (spin_until_dialog (window) == 0);
    dialog = find_dialog (window);
    assert_nonnull (dialog);
    check = dialog.get_extra_child () as Gtk.CheckButton;
    assert_nonnull (check);
    check.active = true;
    answer_dialog (dialog, "continue");
    assert (calls == 1);
    assert (settings.get_boolean ("adult-warning-disabled"));
    assert (policy.is_accepted (release.id));

    policy.dispose ();
    window.destroy ();
}

private void test_continue_persists_setting_after_dispose () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var release = make_release (15, true);

    policy.with_release_access (release, () => {});
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    answer_dialog (dialog, "continue", true);
    assert (settings.get_boolean ("adult-warning-disabled"));

    policy.dispose ();
    assert (settings.get_boolean ("adult-warning-disabled"));
    window.destroy ();
}

private void test_external_setting_last_writer_wins_on_cancel () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var release = make_release (16, true);

    policy.with_release_access (release, () => {});
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    var check = dialog.get_extra_child () as Gtk.CheckButton;
    assert_nonnull (check);
    check.active = true;
    assert (settings.get_boolean ("adult-warning-disabled"));

    settings.set_boolean ("adult-warning-disabled", false);
    settings.set_boolean ("adult-warning-disabled", true);
    answer_dialog (dialog, "cancel");

    assert (settings.get_boolean ("adult-warning-disabled"));
    policy.dispose ();
    window.destroy ();
}

private void test_dispose_reverts_pending_checkbox () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var release = make_release (14, true);

    int changed = 0;
    int calls = 0;
    policy.changed.connect (() => changed++);
    policy.with_release_access (release, () => calls++);
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    var check = dialog.get_extra_child () as Gtk.CheckButton;
    assert_nonnull (check);
    check.active = true;
    assert (settings.get_boolean ("adult-warning-disabled"));
    assert (changed == 1);

    policy.dispose ();

    assert (!settings.get_boolean ("adult-warning-disabled"));
    assert (changed == 2);
    assert (calls == 0);
    assert (!policy.is_accepted (release.id));
    window.destroy ();
}

private void test_picture_only_css () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var release = make_release (8, true);

    var picture = make_picture ();
    var label = new Gtk.Label ("Adult title");
    var overlay = new Gtk.Overlay ();
    var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
    content.append (picture);
    content.append (label);
    content.append (overlay);
    window.set_child (content);
    policy.apply_poster (picture, release);
    policy.apply_poster (picture, release);

    assert (has_class (picture, "adult-blur"));
    assert (!has_class (label, "adult-blur"));
    assert (!has_class (overlay, "adult-blur"));

    // Non-adult releases never blur.
    var plain = make_release (9, false);
    var plain_picture = make_picture ();
    content.append (plain_picture);
    policy.apply_poster (plain_picture, plain);
    assert (!has_class (plain_picture, "adult-blur"));

    // Removing blur again when policy state flips.
    settings.set_boolean ("adult-warning-disabled", true);
    policy.apply_poster (picture, release);
    assert (!has_class (picture, "adult-blur"));
    assert (!has_class (label, "adult-blur"));
    assert (!has_class (overlay, "adult-blur"));
    policy.dispose ();
    window.destroy ();
}

private void test_callback_closure_is_owned_until_completion () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var release = make_release (10, true);
    AccessCallbackState.finalized = 0;
    AccessCallbackState.calls = 0;
    AccessCallbackState.calls_at_finalize = -1;
    register_owned_callback (policy, release);

    assert (AccessCallbackState.finalized == 0);
    assert (AccessCallbackState.calls == 0);
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    answer_dialog (dialog, "continue");

    assert (AccessCallbackState.calls == 1);
    assert (AccessCallbackState.finalized == 1);
    assert (AccessCallbackState.calls_at_finalize == 1);
    policy.dispose ();
    window.destroy ();
}

private void test_dispose_in_callback_stops_remaining_callbacks_and_changed () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var first = make_release (11, true);
    var second = make_release (12, true);
    int first_calls = 0;
    int second_calls = 0;
    int changed = 0;
    policy.changed.connect (() => changed++);

    policy.with_release_access (first, () => {
        first_calls++;
        policy.dispose ();
    });
    policy.with_release_access (second, () => second_calls++);
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    answer_dialog (dialog, "continue");

    assert (first_calls == 1);
    assert (second_calls == 0);
    assert (changed == 0);
    assert (!policy.is_accepted (second.id));
    window.destroy ();
}

private void test_close_preserves_view_subscriptions () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    int changes = 0;
    ulong handler = policy.changed.connect (() => changes++);
    policy.close ();
    policy.close ();
    settings.set_boolean ("adult-warning-disabled", true);
    assert (changes == 0);
    // A view destroyed after the window can still release its handler.
    assert (SignalHandler.is_connected (policy, handler));
    policy.disconnect (handler);
    window.destroy ();
}

private void test_disposal_clears_pending_and_dialog () {
    var settings = memory_settings ();
    var window = make_window ();
    var policy = new Kitsune.AdultContentPolicy (window, settings);
    var release = make_release (10, true);

    int calls = 0;
    policy.with_release_access (release, () => calls++);
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    policy.dispose ();

    var after = find_dialog (window);
    assert (after == null || !after.get_visible ());
    assert (calls == 0);
    GLib.Signal.emit_by_name (dialog, "response", "continue");
    assert (calls == 0);
    assert (!policy.is_accepted (release.id));

    // Requests after disposal are ignored, not queued forever.
    policy.with_release_access (release, () => calls++);
    assert (calls == 0);
    assert (find_dialog (window) == null || !find_dialog (window).get_visible ());
    policy.dispose ();
    window.destroy ();
}

private class AdultIntegrationEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;

    internal AdultIntegrationEndpoints () throws GLib.Error {
        server = new Soup.Server (null);
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~AdultIntegrationEndpoints () {
        server.disconnect ();
    }

    private void respond (Soup.ServerMessage message, string body) {
        message.set_status (200, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
        string path, GLib.HashTable? query) {
        if (path == "/anime/catalog/releases") {
            respond (message, "{\"data\":[{\"id\":42,\"alias\":\"adult\",\"name\":{\"main\":\"Adult title\"},\"age_rating\":{\"value\":\"R18_PLUS\",\"is_adult\":true}}],\"meta\":{\"pagination\":{\"current_page\":1,\"total_pages\":1,\"total\":1}}}");
        } else if (path == "/anime/releases/42" || path == "/anime/releases/adult") {
            respond (message, "{\"id\":42,\"alias\":\"adult\",\"name\":{\"main\":\"Adult title\"},\"age_rating\":{\"value\":\"R18_PLUS\",\"is_adult\":true},\"episodes\":[{\"id\":\"ep1\",\"ordinal\":1,\"duration\":100}],\"members\":[],\"torrents\":[]}");
        } else if (path == "/anime/releases/43") {
            respond (message, "{\"id\":43,\"alias\":\"related\",\"name\":{\"main\":\"Related adult\"},\"age_rating\":{\"value\":\"R18_PLUS\",\"is_adult\":true},\"episodes\":[],\"members\":[],\"torrents\":[]}");
        } else if (path == "/anime/franchises/release/42") {
            respond (message, "[{\"id\":\"franchise\",\"name\":\"Adult franchise\",\"franchise_releases\":[{\"release\":{\"id\":42,\"name\":{\"main\":\"Adult title\"},\"age_rating\":{\"value\":\"R18_PLUS\",\"is_adult\":true}}},{\"release\":{\"id\":43,\"name\":{\"main\":\"Related adult\"},\"age_rating\":{\"value\":\"R18_PLUS\",\"is_adult\":true}}}]}]");
        } else if (path == "/app/search/releases") {
            respond (message, "[{\"id\":42,\"alias\":\"adult\",\"name\":{\"main\":\"Adult title\"},\"poster\":{\"preview\":\"/poster.jpg\"},\"age_rating\":{\"value\":\"R18_PLUS\",\"is_adult\":true},\"genres\":[]}]");
        } else {
            respond (message, "[]");
        }
    }
}

private Kitsune.Release integration_release () {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data ("{\"id\":42,\"alias\":\"adult\",\"name\":{\"main\":\"Adult title\"},\"age_rating\":{\"value\":\"R18_PLUS\",\"is_adult\":true},\"episodes\":[{\"id\":\"ep1\",\"ordinal\":1,\"duration\":100}],\"members\":[],\"torrents\":[]}", -1);
        return new Kitsune.Release.from_json (parser.get_root ());
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
}

private void integration_collect (Gtk.Widget root, GLib.Type type,
    GLib.GenericArray<Gtk.Widget> found) {
    if (root.get_type () == type) {
        found.add (root);
    }
    for (var child = root.get_first_child (); child != null;
        child = child.get_next_sibling ()) {
        integration_collect (child, type, found);
    }
}

private Gtk.Widget? integration_find (Gtk.Widget root, GLib.Type type) {
    var found = new GLib.GenericArray<Gtk.Widget> ();
    integration_collect (root, type, found);
    return found.length > 0 ? found.get (0) : null;
}

private bool integration_spin (owned GLib.SourceFunc condition, int timeout_ms = 3000) {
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

private void integration_drain (int timeout_ms = 100) {
    var context = GLib.MainContext.default ();
    var timer = new GLib.Timer ();
    timer.start ();
    while (timer.elapsed () * 1000 <= timeout_ms) {
        for (int pending = 0; pending < 1000 && context.iteration (false); pending++) {}
        GLib.Thread.usleep (2000);
    }
}

private Kitsune.ImageLoader integration_images () {
    return new Kitsune.ImageLoader (GLib.File.new_for_path (
        GLib.DirUtils.make_tmp ("kitsune-adult-integration-XXXXXX")));
}

private Adw.NavigationView integration_navigation (Kitsune.Window window) {
    var nav = integration_find (window, typeof (Adw.NavigationView)) as Adw.NavigationView;
    assert (nav != null);
    return nav;
}

private bool integration_visible_release (Adw.NavigationView nav, int release_id) {
    var view = nav.visible_page as Kitsune.ReleaseView;
    return view != null && view.release.id == release_id;
}

private int integration_release_route_count (Adw.NavigationView nav, int release_id) {
    int count = 0;
    var pages = nav.navigation_stack;
    for (uint index = 0; index < pages.get_n_items (); index++) {
        var view = pages.get_item (index) as Kitsune.ReleaseView;
        if (view != null && view.release.id == release_id) {
            count++;
        }
    }
    return count;
}

private void integration_activate_catalog_card (Kitsune.ReleaseCard card) {
    var flowbox = card.get_parent () as Gtk.FlowBox;
    assert (flowbox != null);
    GLib.Signal.emit_by_name (flowbox, "child-activated", card);
}

private void test_window_adult_cancel_retry_routes_once () {
    var endpoints = new AdultIntegrationEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var settings = memory_settings ();
    var window = new Kitsune.Window (client, integration_images (), null, settings);
    window.present ();
    var nav = integration_navigation (window);
    assert (integration_spin (() => integration_find (window, typeof (Kitsune.ReleaseCard)) != null));
    var card = integration_find (window, typeof (Kitsune.ReleaseCard)) as Kitsune.ReleaseCard;
    assert (card != null && card.release.id == 42);

    integration_activate_catalog_card (card);
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    answer_dialog (dialog, "cancel");

    assert (nav.visible_page.tag == "main");
    assert (integration_release_route_count (nav, 42) == 0);
    assert (find_dialogs (window).length == 0);

    window.show_release (integration_release ());
    assert (spin_until_dialog (window) == 0);
    dialog = find_dialog (window);
    assert_nonnull (dialog);
    answer_dialog (dialog, "continue");

    assert (integration_spin (() => integration_visible_release (nav, 42)));
    assert (integration_release_route_count (nav, 42) == 1);
    assert (find_dialogs (window).length == 0);
    window.destroy ();
    integration_drain ();
}

private void test_window_related_activation_bypasses_second_dialog () {
    var endpoints = new AdultIntegrationEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var settings = memory_settings ();
    var window = new Kitsune.Window (client, integration_images (), null, settings);
    window.present ();
    var nav = integration_navigation (window);
    window.show_release (integration_release ());
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    answer_dialog (dialog, "continue");
    assert (integration_spin (() => integration_visible_release (nav, 42)));
    var accepted_view = nav.visible_page as Kitsune.ReleaseView;
    assert (accepted_view != null);

    GLib.Signal.emit_by_name (accepted_view, "related_activated", make_release (43, false));

    assert (integration_spin (() => integration_visible_release (nav, 43)));
    assert (integration_release_route_count (nav, 42) == 1);
    assert (integration_release_route_count (nav, 43) == 1);
    assert (find_dialogs (window).length == 0);
    window.destroy ();
    integration_drain ();
}

private void test_window_accepted_release_reentry_bypasses_dialog () {
    var endpoints = new AdultIntegrationEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var settings = memory_settings ();
    var window = new Kitsune.Window (client, integration_images (), null, settings);
    window.present ();
    var nav = integration_navigation (window);
    var release = integration_release ();
    window.show_release (release);
    assert (spin_until_dialog (window) == 0);
    var dialog = find_dialog (window);
    assert_nonnull (dialog);
    answer_dialog (dialog, "continue");
    assert (integration_spin (() => integration_visible_release (nav, 42)));

    window.show_release (release);

    assert (integration_visible_release (nav, 42));
    assert (integration_release_route_count (nav, 42) == 2);
    assert (find_dialogs (window).length == 0);
    window.destroy ();
    integration_drain ();
}

private void test_window_non_adult_bypasses_dialog () {
    var endpoints = new AdultIntegrationEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var settings = memory_settings ();
    var window = new Kitsune.Window (client, integration_images (), null, settings);
    window.present ();
    var nav = integration_navigation (window);

    window.show_release (make_release (42, false));

    assert (integration_visible_release (nav, 42));
    assert (integration_release_route_count (nav, 42) == 1);
    assert (find_dialogs (window).length == 0);
    window.destroy ();
    integration_drain ();
}

private void test_window_posters_and_external_setting_refresh () {
    var endpoints = new AdultIntegrationEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var settings = memory_settings ();
    var window = new Kitsune.Window (client, integration_images (), null, settings);
    window.present ();
    var nav = integration_find (window, typeof (Adw.NavigationView)) as Adw.NavigationView;
    assert (nav != null);
    assert (integration_spin (() => integration_find (window, typeof (Kitsune.ReleaseCard)) != null));
    var card = integration_find (window, typeof (Kitsune.ReleaseCard));
    var pictures = new GLib.GenericArray<Gtk.Widget> ();
    integration_collect (card, typeof (Gtk.Picture), pictures);
    assert (pictures.length == 2);
    assert (has_class (pictures.get (0), "adult-blur"));
    assert (has_class (pictures.get (1), "adult-blur"));

    settings.set_boolean ("adult-warning-disabled", true);
    assert (integration_spin (() => !has_class (pictures.get (0), "adult-blur") &&
        !has_class (pictures.get (1), "adult-blur")));
    settings.set_boolean ("adult-warning-disabled", false);
    assert (integration_spin (() => has_class (pictures.get (0), "adult-blur") &&
        has_class (pictures.get (1), "adult-blur")));

    window.destroy ();
    integration_drain ();
}

private void test_injected_posters_refresh_without_rebuild () {
    var endpoints = new AdultIntegrationEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var settings = memory_settings ();
    var parent = make_window ();
    var policy = new Kitsune.AdultContentPolicy (parent, settings);
    var release = integration_release ();

    var card = new Kitsune.ReleaseCard (release, integration_images (), policy);
    parent.set_child (card);
    var card_pictures = new GLib.GenericArray<Gtk.Widget> ();
    integration_collect (card, typeof (Gtk.Picture), card_pictures);
    assert (card_pictures.length == 2);
    assert (has_class (card_pictures.get (0), "adult-blur"));
    assert (has_class (card_pictures.get (1), "adult-blur"));

    var view = new Kitsune.ReleaseView (release, client, integration_images (), null,
        settings, null, parent, null, null, policy);
    var nav = new Adw.NavigationView ();
    parent.set_child (nav);
    nav.push (view);
    assert (integration_spin (() => {
        var labels = new GLib.GenericArray<Gtk.Widget> ();
        integration_collect (view, typeof (Gtk.Label), labels);
        for (uint i = 0; i < labels.length; i++) {
            if (((Gtk.Label) labels.get (i)).label == "Related adult") {
                return true;
            }
        }
        return false;
    }));
    var all_pictures = new GLib.GenericArray<Gtk.Widget> ();
    integration_collect (view, typeof (Gtk.Picture), all_pictures);
    var posters = new GLib.GenericArray<Gtk.Widget> ();
    for (uint i = 0; i < all_pictures.length; i++) {
        if (all_pictures.get (i).opacity > 0) {
            posters.add (all_pictures.get (i));
        }
    }
    assert (posters.length == 4);
    for (uint i = 0; i < posters.length; i++) {
        assert (has_class (posters.get (i), "adult-blur"));
    }
    settings.set_boolean ("adult-warning-disabled", true);
    policy.changed ();
    assert (nav.visible_page == view);
    for (uint i = 0; i < posters.length; i++) {
        assert (!has_class (posters.get (i), "adult-blur"));
    }
    for (uint i = 0; i < card_pictures.length; i++) {
        assert (!has_class (card_pictures.get (i), "adult-blur"));
    }
    parent.destroy ();
    policy.close ();
}

private void test_search_thumbnails_follow_injected_policy () {
    var endpoints = new AdultIntegrationEndpoints ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var settings = memory_settings ();
    var host = make_window ();
    var policy = new Kitsune.AdultContentPolicy (host, settings);
    var dialog = new Kitsune.SearchDialog (client, integration_images (), null, settings, policy);
    dialog.prepare_for_present ();
    dialog.present (host);
    dialog.set_query ("adult");
    assert (integration_spin (() => integration_find (dialog, typeof (Gtk.Picture)) != null));
    var picture = integration_find (dialog, typeof (Gtk.Picture));
    assert (has_class (picture, "adult-blur"));
    var labels = new GLib.GenericArray<Gtk.Widget> ();
    integration_collect (dialog, typeof (Gtk.Label), labels);
    for (uint i = 0; i < labels.length; i++) {
        assert (!has_class (labels.get (i), "adult-blur"));
    }
    settings.set_boolean ("adult-warning-disabled", true);
    policy.changed ();
    assert (!has_class (picture, "adult-blur"));
    dialog.close ();
    host.destroy ();
    policy.close ();
}

public int main (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/adult-gating/non-adult-bypass", test_non_adult_bypasses);
    Test.add_func ("/adult-gating/warning-disabled-bypass", test_warning_disabled_bypasses);
    Test.add_func ("/adult-gating/cancel-no-callbacks", test_cancel_invokes_no_callbacks);
    Test.add_func ("/adult-gating/accept-once-and-remember", test_accept_runs_callback_once_and_remembers);
    Test.add_func ("/adult-gating/coalescing", test_coalescing_single_dialog);
    Test.add_func ("/adult-gating/checkbox-persistence", test_checkbox_persists_and_blur_clears);
    Test.add_func ("/adult-gating/cancel-restores-setting", test_cancel_restores_setting_and_blur);
    Test.add_func ("/adult-gating/continue-persists-after-dispose", test_continue_persists_setting_after_dispose);
    Test.add_func ("/adult-gating/external-last-writer", test_external_setting_last_writer_wins_on_cancel);
    Test.add_func ("/adult-gating/dispose-reverts-checkbox", test_dispose_reverts_pending_checkbox);
    Test.add_func ("/adult-gating/picture-only-css", test_picture_only_css);
    Test.add_func ("/adult-gating/callback-closure-ownership", test_callback_closure_is_owned_until_completion);
    Test.add_func ("/adult-gating/close-preserves-subscriptions", test_close_preserves_view_subscriptions);
    Test.add_func ("/adult-gating/dispose-in-callback", test_dispose_in_callback_stops_remaining_callbacks_and_changed);
    Test.add_func ("/adult-gating/disposal", test_disposal_clears_pending_and_dialog);
    Test.add_func ("/adult-gating/window-adult-cancel-retry-route", test_window_adult_cancel_retry_routes_once);
    Test.add_func ("/adult-gating/window-related-route-no-second-dialog", test_window_related_activation_bypasses_second_dialog);
    Test.add_func ("/adult-gating/window-accepted-reentry-bypass", test_window_accepted_release_reentry_bypasses_dialog);
    Test.add_func ("/adult-gating/window-non-adult-route-bypass", test_window_non_adult_bypasses_dialog);
    Test.add_func ("/adult-gating/window-posters-external-settings", test_window_posters_and_external_setting_refresh);
    Test.add_func ("/adult-gating/injected-posters-live-refresh", test_injected_posters_refresh_without_rebuild);
    Test.add_func ("/adult-gating/search-thumbnails-live-refresh", test_search_thumbnails_follow_injected_policy);
    return Test.run ();
}
