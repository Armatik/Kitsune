// SPDX-License-Identifier: GPL-3.0-or-later

[CCode (cname = "g_memory_settings_backend_new", cheader = "#define G_SETTINGS_ENABLE_BACKEND\n#include <gio/gsettingsbackend.h>\n#undef G_SETTINGS_ENABLE_BACKEND")]
private extern GLib.SettingsBackend player_memory_settings_backend ();

private class FakeBackend : Object, Kitsune.PlayerBackend {
    public string[] calls = {};
    public double position = 0.0;
    public double duration = 0.0;
    public double volume = 1.0;
    public double rate = 1.0;
    public bool playing = false;
    public Gdk.Paintable? paintable { get { return null; } }
    public bool is_playing { get { return playing; } }
    public void play_uri (string uri) { calls += "play_uri:" + uri; playing = true; }
    public void play () { calls += "play"; playing = true; }
    public void pause () { calls += "pause"; playing = false; }
    public void stop () { calls += "stop"; playing = false; }
    public void toggle_play_pause () { calls += "toggle"; playing = !playing; }
    public void seek (double pos) { calls += "seek:%.1f".printf (pos); position = pos; }
    public double get_position () { return position; }
    public double get_duration () { return duration; }
    public double get_buffered_end () { return -1.0; }
    public double get_volume () { return volume; }
    public void set_volume (double v) { volume = v; calls += "volume:%.2f".printf (v); }
    public void set_rate (double r) { rate = r; calls += "rate:%.2f".printf (r); }
    public void reset_pipeline () { calls += "reset"; }
    public void cleanup () { calls += "cleanup"; }
    public void emit_state (string s) { playing = (s == "playing"); state_changed (s); }
    public void emit_position (int p, int d) { position_updated (p, d); }
    public void emit_eos () { eos (); }
    public void emit_error (string m) { error (m); }
    public void emit_buffering (int p) { buffering (p); }
}

private class PositionedBackend : FakeBackend, Kitsune.PositionedPlayback {
    public string? opened_uri;
    public void open_at (string uri, double seconds, bool paused) {
        opened_uri = uri;
        position = seconds;
        playing = !paused;
    }
}

private const string RELEASE_JSON = """
{"id": 42, "alias": "player-fixture", "name": {"main": "Fixture title"},
 "episodes_total": 2, "is_ongoing": false,
 "episodes": [
   {"id": "e1", "name": "One", "ordinal": 1, "sort_order": 1, "duration": 1440,
    "hls_480": "https://cdn.example/480.m3u8", "hls_720": "https://cdn.example/720.m3u8",
    "opening": {"start": 10, "stop": 20}, "ending": {"start": 1400, "stop": 1430}},
   {"id": "e2", "ordinal": 2, "sort_order": 2, "duration": 1500,
    "hls_720": "https://cdn.example/720b.m3u8"}
 ]}
""";

private static Kitsune.Release make_release () throws Kitsune.CoreError {
    var parser = new Json.Parser ();
    parser.load_from_data (RELEASE_JSON);
    return new Kitsune.Release.from_json (parser.get_root ());
}

private static T? find_child<T> (Gtk.Widget root) {
    if (root is T) { return (T) root; }
    for (var c = root.get_first_child (); c != null; c = c.get_next_sibling ()) {
        var found = find_child<T> (c);
        if (found != null) { return found; }
    }
    return null;
}

private static Gtk.Button? find_button_by_icon (Gtk.Widget root, string icon) {
    if (root is Gtk.Button && ((Gtk.Button) root).icon_name == icon) {
        return (Gtk.Button) root;
    }
    for (var c = root.get_first_child (); c != null; c = c.get_next_sibling ()) {
        var found = find_button_by_icon (c, icon);
        if (found != null) { return found; }
    }
    return null;
}

private static Gtk.Button? find_button_by_tooltip (Gtk.Widget root, string tooltip) {
    if (root is Gtk.Button && ((Gtk.Button) root).tooltip_text == tooltip) {
        return (Gtk.Button) root;
    }
    for (var c = root.get_first_child (); c != null; c = c.get_next_sibling ()) {
        var found = find_button_by_tooltip (c, tooltip);
        if (found != null) { return found; }
    }
    return null;
}

private static int count_calls (FakeBackend backend, string expected) {
    int count = 0;
    foreach (var call in backend.calls) {
        if (call == expected || call.has_prefix (expected + ":")) {
            count++;
        }
    }
    return count;
}

private static Gtk.Overlay? find_overlay_nth (Gtk.Widget root, int n) {
    int seen = 0;
    for (var c = root; c != null; c = c.get_next_sibling ()) {
        var stack = new GLib.Queue<Gtk.Widget> ();
        stack.push_head (c);
        while (!stack.is_empty ()) {
            var w = stack.pop_head ();
            if (w is Gtk.Overlay) {
                if (seen == n) { return (Gtk.Overlay) w; }
                seen++;
            }
            for (var child = w.get_last_child (); child != null; child = child.get_prev_sibling ()) {
                stack.push_head (child);
            }
        }
    }
    return null;
}

private static Gtk.DropDown? find_dropdown_nth (Gtk.Widget root, int n) {
    int seen = 0;
    var stack = new GLib.Queue<Gtk.Widget> ();
    stack.push_head (root);
    while (!stack.is_empty ()) {
        var w = stack.pop_head ();
        if (w is Gtk.DropDown) {
            if (seen == n) { return (Gtk.DropDown) w; }
            seen++;
        }
        for (var c = w.get_last_child (); c != null; c = c.get_prev_sibling ()) {
            stack.push_head (c);
        }
    }
    return null;
}

private static Gtk.EventControllerKey? find_key_controller (Gtk.Widget root) {
    var controllers = root.observe_controllers ();
    for (uint i = 0; i < controllers.get_n_items (); i++) {
        var controller = controllers.get_item (i) as Gtk.EventControllerKey;
        if (controller != null) { return controller; }
    }
    return null;
}

private static Gtk.GestureClick? find_click_gesture (Gtk.Widget root) {
    var controllers = root.observe_controllers ();
    for (uint i = 0; i < controllers.get_n_items (); i++) {
        var gesture = controllers.get_item (i) as Gtk.GestureClick;
        if (gesture != null) { return gesture; }
    }
    return null;
}

private static Gtk.Scale? find_scale_nth (Gtk.Widget root, int n) {
    int seen = 0;
    var stack = new GLib.Queue<Gtk.Widget> ();
    stack.push_head (root);
    while (!stack.is_empty ()) {
        var w = stack.pop_head ();
        if (w is Gtk.Scale) {
            if (seen == n) { return (Gtk.Scale) w; }
            seen++;
        }
        for (var c = w.get_last_child (); c != null; c = c.get_prev_sibling ()) {
            stack.push_head (c);
        }
    }
    return null;
}

private static Gtk.Button? find_button_by_label (Gtk.Widget root, string label) {
    if (root is Gtk.Button && ((Gtk.Button) root).label == label) {
        return (Gtk.Button) root;
    }
    for (var c = root.get_first_child (); c != null; c = c.get_next_sibling ()) {
        var found = find_button_by_label (c, label);
        if (found != null) { return found; }
    }
    return null;
}

private const string PLAYER_MOCK_DISPLAY_XML = """
<node>
  <interface name='org.gnome.Mutter.DisplayConfig'>
    <method name='GetCurrentState'>
      <arg type='(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssa{sv})a{sv})a{sv})' direction='out'/>
    </method>
  </interface>
</node>
""";

[DBus (name = "org.gnome.Mutter.DisplayConfig")]
private class PlayerMockDisplayConfig : GLib.Object {
    public int state_requests = 0;

    [DBus (signature = "(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssa{sv})a{sv})a{sv})")]
    public GLib.Variant get_current_state () throws GLib.Error {
        state_requests++;
        var monitors = new GLib.VariantBuilder (new GLib.VariantType (
            "a((ssss)a(siiddada{sv})a{sv})"));
        var logicals = new GLib.VariantBuilder (new GLib.VariantType (
            "a(iiduba(ssa{sv})a{sv})"));
        var props = new GLib.VariantBuilder (new GLib.VariantType ("a{sv}"));
        var state = new GLib.VariantBuilder (new GLib.VariantType (
            "(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssa{sv})a{sv})a{sv})"));
        state.add_value (new GLib.Variant.uint32 (1));
        state.add_value (monitors.end ());
        state.add_value (logicals.end ());
        state.add_value (props.end ());
        return state.end ();
    }
}

int main (string[] args) {
    Test.init (ref args);
    string? display = GLib.Environment.get_variable ("DISPLAY");
    var dbus = new GLib.TestDBus (GLib.TestDBusFlags.NONE);
    dbus.up ();
    if (display != null) {
        GLib.Environment.set_variable ("DISPLAY", display, true);
    }
    GLib.Environment.set_variable ("GTK_A11Y", "none", true);
    Gtk.init ();
    GLib.Intl.setlocale (GLib.LocaleCategory.ALL, "C");
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/player-view/core", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            backend.duration = 1440.0;
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            assert (view.title == "Fixture title");
            assert (backend.calls.length == 0);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (backend.calls.length > 0);
            assert (backend.calls[0] == "play_uri:https://cdn.example/720.m3u8");
            backend.position = 240.25;
            backend.emit_position (240, 1440);
            backend.emit_state ("paused");
            assert (library.positions.get_position (42, 1.0) == 240.2);
            view.save_position_now ();
            var back_btn = find_button_by_icon (view, "net.armatik.Kitsune.go-previous-symbolic");
            back_btn.clicked ();
            bool cleaned_up = false;
            foreach (var call in backend.calls) {
                if (call == "cleanup") {
                    cleaned_up = true;
                }
            }
            assert (cleaned_up);
            window.destroy ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/no-stream", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var parser = new Json.Parser ();
            parser.load_from_data ("""{"id": 7, "name": {"main": "Blocked"},
                "episodes": [{"id": "x", "ordinal": 1, "sort_order": 1}]}""");
            var release = new Kitsune.Release.from_json (parser.get_root ());
            var backend = new FakeBackend ();
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            string? toast_title = null;
            view.toast_requested.connect ((t) => { toast_title = t.title; });
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (toast_title == "Playback error: No playable stream for this episode");
            assert (backend.calls.length == 0);
            window.destroy ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/live-preferences", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
                player_memory_settings_backend ());
            settings.set_boolean ("player-show-close-button", false);
            settings.set_string ("preferred-quality", "720");
            settings.set_double ("volume", 0.8);
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            var close = find_button_by_icon (view, "net.armatik.Kitsune.window-close-symbolic");
            assert (!close.visible);
            settings.set_boolean ("player-show-close-button", true);
            assert (close.visible);
            settings.set_boolean ("player-show-close-button", false);
            assert (!close.visible);

            var quality = find_dropdown_nth (view, 1);
            assert (quality.selected == 0);
            settings.set_string ("preferred-quality", "480");
            assert (quality.selected == 1);
            assert (count_calls (backend, "play_uri:https://cdn.example/480.m3u8") == 1);
            settings.set_double ("volume", 0.35);
            assert (backend.volume == 0.35);
            assert (find_scale_nth (view, 1).get_value () == 0.35);
            view.dispose ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("live preferences fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/live-rotate-visibility", () => {
        try {
            var connection = GLib.Bus.get_sync (GLib.BusType.SESSION, null);
            var mock = new PlayerMockDisplayConfig ();
            uint registration = connection.register_object (
                "/org/gnome/Mutter/DisplayConfig", mock);
            bool acquired = false;
            uint owner = GLib.Bus.own_name (GLib.BusType.SESSION,
                "org.gnome.Mutter.DisplayConfig", GLib.BusNameOwnerFlags.NONE,
                null, () => { acquired = true; }, null);
            while (!acquired) {
                GLib.MainContext.default ().iteration (true);
            }
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
                player_memory_settings_backend ());
            settings.set_boolean ("player-show-rotate-button", false);
            var release = make_release ();
            var backend = new FakeBackend ();
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                null, null, settings, backend);
            var rotate = find_button_by_tooltip (view, "Rotate screen");
            assert (!rotate.visible);
            settings.set_boolean ("player-show-rotate-button", true);
            int64 deadline = GLib.get_monotonic_time () + 3000000;
            while (!rotate.visible && GLib.get_monotonic_time () < deadline) {
                GLib.MainContext.default ().iteration (false);
                GLib.Thread.usleep (2000);
            }
            assert (rotate.visible);
            settings.set_boolean ("player-show-rotate-button", false);
            assert (!rotate.visible);
            deadline = GLib.get_monotonic_time () + 3000000;
            while (mock.state_requests == 0 && GLib.get_monotonic_time () < deadline) {
                GLib.MainContext.default ().iteration (false);
                GLib.Thread.usleep (2000);
            }
            assert (mock.state_requests == 1);
            view.dispose ();
            GLib.Bus.unown_name (owner);
            connection.unregister_object (registration);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("live rotation fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/auto-hide-and-close-setting", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            settings.set_boolean ("player-show-close-button", true);
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            assert (find_button_by_icon (view, "net.armatik.Kitsune.window-close-symbolic").visible);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            var controls = find_overlay_nth (view, 1);
            backend.emit_state ("playing");
            // The hide timer is re-armed by any motion event that reveals the
            // controls, so wait for the condition instead of a fixed sleep.
            int64 deadline = GLib.get_monotonic_time () + 5 * 1000000;
            GLib.Timeout.add (50, () => {
                if (!controls.can_target) { loop.quit (); return GLib.Source.REMOVE; }
                if (GLib.get_monotonic_time () > deadline) {
                    GLib.Test.fail_printf ("%s", "controls did not hide within 5s");
                    loop.quit ();
                    return GLib.Source.REMOVE;
                }
                return GLib.Source.CONTINUE;
            });
            loop.run ();
            assert (!controls.can_target);
            backend.emit_state ("paused");
            deadline = GLib.get_monotonic_time () + 5 * 1000000;
            GLib.Timeout.add (50, () => {
                if (controls.can_target) { loop.quit (); return GLib.Source.REMOVE; }
                if (GLib.get_monotonic_time () > deadline) {
                    GLib.Test.fail_printf ("%s", "controls did not reappear within 5s");
                    loop.quit ();
                    return GLib.Source.REMOVE;
                }
                return GLib.Source.CONTINUE;
            });
            loop.run ();
            assert (controls.can_target);
            window.destroy ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("auto-hide fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/remap-preserves-backend", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            Kitsune.PlayerView? view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            Gtk.Window? window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (count_calls (backend, "play_uri") == 1);
            window.hide ();
            window.present ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (count_calls (backend, "play_uri") == 1);
            assert (count_calls (backend, "cleanup") == 0);
            backend.emit_eos ();
            assert (library.positions.get_position (42, 1.0) == -1.0);
            assert (count_calls (backend, "play_uri:https://cdn.example/720b.m3u8") == 1);
            window.destroy ();
            view = null;
            window = null;
            assert (count_calls (backend, "cleanup") == 1);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("remap fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/error-clears-spinner", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            backend.emit_error ("boom");
            var play_button = find_button_by_tooltip (view, "Play / Pause");
            assert (!play_button.sensitive);
            assert (play_button.icon_name == "net.armatik.Kitsune.media-playback-start-symbolic");
            window.destroy ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("error fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/close-cleans-up", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            settings.set_boolean ("player-show-close-button", true);
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            find_button_by_icon (view, "net.armatik.Kitsune.window-close-symbolic").clicked ();
            GLib.Timeout.add (100, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (count_calls (backend, "cleanup") == 1);
            window.destroy ();
            assert (count_calls (backend, "cleanup") == 1);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("close fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/controls", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            backend.duration = 1440.0;
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();

            var speed = find_dropdown_nth (view, 0);
            string[] expected_speed_labels = { "0.5x", "0.75x", "1.0x", "1.25x", "1.5x",
                                               "1.75x", "2.0x", "2.25x", "2.5x" };
            assert (speed.model.get_n_items () == expected_speed_labels.length);
            for (uint i = 0; i < expected_speed_labels.length; i++) {
                assert (((Gtk.StringObject) speed.model.get_item (i)).string == expected_speed_labels[i]);
            }
            assert (speed.selected == 2);
            speed.selected = 4;
            assert (backend.rate == 1.5);

            var quality = find_dropdown_nth (view, 1);
            assert (quality.visible);
            assert (quality.model.get_n_items () == 2);
            backend.position = 123.4;
            quality.selected = 1;
            assert (settings.get_string ("preferred-quality") == "480");
            assert (count_calls (backend, "play_uri:https://cdn.example/480.m3u8") > 0);
            backend.emit_position (123, 1440);
            assert (count_calls (backend, "seek:123.4") > 0);

            var volume_btn = find_button_by_icon (view, "net.armatik.Kitsune.audio-volume-high-symbolic");
            var volume_scale = find_scale_nth (view, 1);
            bool change_handled = false;
            GLib.Signal.emit_by_name (volume_scale, "change-value",
                Gtk.ScrollType.NONE, 0.4, out change_handled);
            assert (backend.volume == 0.4);
            assert (settings.get_double ("volume") == 0.4);

            volume_btn.clicked ();
            assert (backend.volume == 0.0);
            volume_btn.clicked ();
            assert (backend.volume == 0.4);

            backend.emit_position (100, 1440);
            find_button_by_icon (view, "net.armatik.Kitsune.seek-backward-10-symbolic").clicked ();
            find_button_by_icon (view, "net.armatik.Kitsune.seek-forward-10-symbolic").clicked ();
            GLib.Timeout.add (700, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (count_calls (backend, "seek:100.0") > 0);

            backend.emit_position (15, 1440);
            var skip = find_button_by_label (view, "Skip Intro");
            assert (skip.visible);
            skip.clicked ();
            assert (count_calls (backend, "seek:20.0") > 0);
            backend.emit_position (1410, 1440);
            skip = find_button_by_label (view, "Skip Outro");
            assert (skip.visible);
            skip.clicked ();
            assert (count_calls (backend, "seek:1430.0") > 0);
            window.destroy ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/fullscreen-and-keyboard", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            var keys = find_key_controller (find_overlay_nth (view, 0));
            var fullscreen_button = find_button_by_icon (view,
                "net.armatik.Kitsune.view-fullscreen-symbolic");
            bool handled = false;
            GLib.Signal.emit_by_name (keys, "key-pressed", Gdk.Key.F11, 0,
                (Gdk.ModifierType) 0, out handled);
            assert (handled && fullscreen_button.icon_name == "view-restore-symbolic");
            GLib.Signal.emit_by_name (keys, "key-pressed", Gdk.Key.Escape, 0,
                (Gdk.ModifierType) 0, out handled);
            assert (handled && fullscreen_button.icon_name == "net.armatik.Kitsune.view-fullscreen-symbolic");
            GLib.Signal.emit_by_name (keys, "key-pressed", Gdk.Key.f, 0,
                (Gdk.ModifierType) 0, out handled);
            assert (handled && fullscreen_button.icon_name == "view-restore-symbolic");
            GLib.Signal.emit_by_name (keys, "key-pressed", Gdk.Key.Escape, 0,
                (Gdk.ModifierType) 0, out handled);
            var picture = find_child<Gtk.Picture> (view);
            var click = find_click_gesture (picture);
            GLib.Signal.emit_by_name (click, "released", 2, 10.0, 10.0);
            assert (fullscreen_button.icon_name == "view-restore-symbolic");
            GLib.Signal.emit_by_name (keys, "key-pressed", Gdk.Key.Escape, 0,
                (Gdk.ModifierType) 0, out handled);

            GLib.Signal.emit_by_name (keys, "key-pressed", Gdk.Key.bracketright, 0,
                (Gdk.ModifierType) 0, out handled);
            assert (handled && backend.rate == 1.25);
            GLib.Signal.emit_by_name (keys, "key-pressed", Gdk.Key.bracketleft, 0,
                (Gdk.ModifierType) 0, out handled);
            assert (handled && backend.rate == 1.0);
            backend.set_volume (0.4);
            GLib.Signal.emit_by_name (keys, "key-pressed", Gdk.Key.Up, 0,
                (Gdk.ModifierType) 0, out handled);
            assert (handled && backend.volume == 0.45);
            assert (settings.get_double ("volume") == 0.45);
            GLib.Signal.emit_by_name (keys, "key-pressed", Gdk.Key.Down, 0,
                (Gdk.ModifierType) 0, out handled);
            assert (handled && backend.volume == 0.4);
            GLib.Signal.emit_by_name (keys, "key-pressed", Gdk.Key.m, 0,
                (Gdk.ModifierType) 0, out handled);
            assert (handled && backend.volume == 0.0);
            GLib.Signal.emit_by_name (keys, "key-pressed", Gdk.Key.m, 0,
                (Gdk.ModifierType) 0, out handled);
            assert (handled && backend.volume == 0.4);
            window.destroy ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("keyboard fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/late-account-progress", () => {
        var directory = StoreTest.make_directory ();
        try {
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var client = new Kitsune.ApiClient (new Kitsune.ApiTransport ("http://127.0.0.1:9"));
            var queue = new Kitsune.PendingQueue (library.paths.data_dir.get_child ("pending_ops.json"));
            var engine = new Kitsune.SyncEngine (client, library, queue);
            library.writer = engine;
            engine.set_user_id (7);
            var release = make_release ();
            var backend = new FakeBackend ();
            backend.duration = 1440;
            var view = new Kitsune.PlayerView (release, release.episodes[0], library, engine, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (200, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (backend.playing);
            backend.position = 40;
            backend.emit_position (40, 1440);
            view.save_position_now ();
            assert (library.positions.get_position (42, 1) == 40);

            // Logout wipes the old account before the player finishes.
            assert (engine.clear_account (7));
            engine.set_user_id (0);
            backend.position = 60;
            backend.emit_state ("paused");
            view.save_position_now ();
            assert (library.positions.get_position (42, 1) == 0);

            // Returning to the original UID does not revive its old epoch.
            engine.set_user_id (7);
            view.save_position_now ();
            assert (library.positions.get_position (42, 1) == 0);

            // Late EOS must not mark a new user's episode as watched.
            engine.set_user_id (8);
            backend.emit_eos ();
            window.destroy ();
            assert (library.positions.get_position (42, 1) == 0);
            assert (library.positions.get_position (42, 2) == 0);
            engine.close ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("account switch fixture error: %s", e.message);
        } finally {
            StoreTest.remove_tree (GLib.File.new_for_path (directory));
        }
    });

    Test.add_func ("/player-view/concurrent-progress", () => {
        var directory = StoreTest.make_directory ();
        try {
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            backend.duration = 1440;
            var view = new Kitsune.PlayerView (release, release.episodes[0], library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (200, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (backend.playing);
            backend.position = 40;
            backend.emit_position (40, 1440);
            view.save_position_now ();
            assert (library.positions.get_position (42, 1) == 40);

            // A pull advanced the library while this player kept playing.
            library.positions.save_position (42, 1, 70, "e1");
            backend.position = 50;
            for (int i = 0; i < 60; i++) { backend.emit_position (50, 1440); }
            backend.emit_state ("paused");
            assert (library.positions.get_position (42, 1) == 70);
            // Deliberate rewind must still work, even from a lagging player.
            find_button_by_icon (view, "net.armatik.Kitsune.seek-backward-10-symbolic").clicked ();
            GLib.Timeout.add (650, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (backend.position == 40);
            // A flushing seek can still report the old position on pause.
            backend.position = 50;
            backend.emit_state ("paused");
            assert (library.positions.get_position (42, 1) == 70);
            backend.position = 40;
            view.save_position_now ();
            assert (library.positions.get_position (42, 1) == 40);

            // A remote completion outlives the open player. Starting the
            // episode again afterwards is a deliberate rewatch.
            library.positions.mark_completed (42, 1, "e1");
            backend.position = 60;
            backend.emit_position (60, 1440);
            view.save_position_now ();
            assert (library.positions.get_position (42, 1) == -1);
            window.destroy ();
            assert (library.positions.get_position (42, 1) == -1);
            backend = new FakeBackend ();
            backend.duration = 1440;
            view = new Kitsune.PlayerView (release, release.episodes[0], library, null, settings, backend);
            window = new Gtk.Window ();
            window.child = view;
            window.present ();
            GLib.Timeout.add (200, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (backend.playing);
            backend.position = 21;
            view.save_position_now ();
            assert (library.positions.get_position (42, 1) == 21);
            window.destroy ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("concurrent playback fixture error: %s", e.message);
        } finally {
            StoreTest.remove_tree (GLib.File.new_for_path (directory));
        }
    });

    Test.add_func ("/player-view/viewers", () => {
        try {
            var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
                player_memory_settings_backend ());
            var release = make_release ();
            release.episodes[0].id = "436d35b1-7163-42b9-b20c-4dbccec62e51";
            release.episodes[1].id = "b9e8fd69-18ff-44a4-966a-62f26a46a913";
            var backend = new FakeBackend ();
            var view = new Kitsune.PlayerView (release, release.episodes[0], null, null, settings, backend);
            var badge = find_child<Kitsune.WatchingIndicator> (view);
            assert (badge != null && !badge.visible);
            var caption = badge.get_prev_sibling () as Gtk.Label;
            assert (caption != null && caption.label == "Watching now:");
            assert (caption.get_prev_sibling ().has_css_class ("viewers-dot"));
            var parser = new Json.Parser ();
            parser.load_from_data ("""{"page":304,"watching":52,"episodes":{"%s":15,"%s":37}}"""
                .printf (release.episodes[0].id, release.episodes[1].id));
            view.set_watching_counts (new Kitsune.WatchingCounts.from_json (parser.get_root ()));
            var window = new Gtk.Window () { child = view, decorated = false };
            window.set_default_size (320, 720);
            window.present ();
            var loop = new MainLoop ();
            Timeout.add (150, () => { loop.quit (); return Source.REMOVE; });
            loop.run ();
            assert (badge.viewer_count == 15 && badge.get_mapped ());
            Graphene.Rect counter;
            assert (badge.compute_bounds (view, out counter));
            assert (counter.origin.y > view.get_height () / 2);
            double right = 0;
            foreach (var tip in new string[] {"Previous episode", "Rewind 10 seconds", "Play / Pause",
                                               "Forward 10 seconds", "Next episode"}) {
                var button = find_button_by_tooltip (view, tip);
                Graphene.Rect bounds;
                assert (button != null);
                assert (button.compute_bounds (view, out bounds));
                assert (bounds.origin.x >= right);
                right = bounds.origin.x + bounds.size.width;
            }
            assert (right <= view.get_width ());
            find_button_by_tooltip (view, "Next episode").clicked ();
            assert (badge.viewer_count == 37);
            find_button_by_tooltip (view, "Previous episode").clicked ();
            assert (badge.viewer_count == 15);
            backend.emit_eos ();
            assert (badge.viewer_count == 37);
            view.set_watching_counts (null);
            assert (!badge.visible && !badge.get_parent ().visible);
            window.destroy ();
        } catch (GLib.Error error) {
            Test.fail_printf ("%s", error.message);
        }
    });

    Test.add_func ("/player-view/viewers-large-text", () => {
        var gtk_settings = Gtk.Settings.get_default ();
        int original_dpi = gtk_settings.gtk_xft_dpi;
        var window = new Gtk.Window () { decorated = false, default_width = 320, default_height = 720 };
        try {
            gtk_settings.gtk_xft_dpi = 192 * 1024;
            var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
                player_memory_settings_backend ());
            var release = make_release ();
            release.episodes[0].id = "436d35b1-7163-42b9-b20c-4dbccec62e51";
            var backend = new FakeBackend ();
            var view = new Kitsune.PlayerView (release, release.episodes[0], null, null, settings, backend);
            window.child = view;
            window.present ();
            backend.emit_position (3600, 4354);
            var parser = new Json.Parser ();
            parser.load_from_data ("""{"page":304,"watching":152,"episodes":{"%s":152}}"""
                .printf (release.episodes[0].id), -1);
            view.set_watching_counts (new Kitsune.WatchingCounts.from_json (parser.get_root ()));

            // Let the compact layout and the new counter settle.
            int frames = 0;
            view.add_tick_callback ((widget, clock) => {
                return widget.get_width () == 0 || ++frames < 2;
            });
            var deadline = get_monotonic_time () + 3 * TimeSpan.SECOND;
            while (frames < 2 && get_monotonic_time () < deadline) {
                MainContext.default ().iteration (false);
                Thread.usleep (1000);
            }
            assert (frames == 2 && view.get_width () <= 320);
            var type = typeof (Kitsune.PlayerView);
            var position = view.get_template_child (type, "position_label") as Gtk.Label;
            var duration = view.get_template_child (type, "duration_label") as Gtk.Label;
            var title = view.get_template_child (type, "title_label") as Gtk.Label;
            var volume = view.get_template_child (type, "volume_scale") as Gtk.Scale;
            var badge = find_child<Kitsune.WatchingIndicator> (view);
            assert (title.label.has_prefix ("Episode 1"));
            assert (position.label == "1:00:00" && duration.label == "1:12:34");
            assert (badge.viewer_count == 152);
            foreach (var control in new Gtk.Widget[] { title, position, badge, volume, duration }) {
                Graphene.Rect bounds;
                assert (control.get_mapped ());
                assert (control.compute_bounds (view, out bounds));
                assert (bounds.origin.x >= 0 && bounds.origin.x + bounds.size.width <= view.get_width ());
            }
        } catch (GLib.Error error) {
            Test.fail_printf ("%s", error.message);
        } finally {
            window.destroy ();
            gtk_settings.gtk_xft_dpi = original_dpi;
        }
    });

    Test.add_func ("/player-view/episodes-and-cadence", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            settings.set_string ("preferred-quality", "720");
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            library.save_position (42, 1.0, 300.05, "e1", null);
            assert (library.positions.get_position (42, 1.0) == 300.1);
            var backend = new FakeBackend ();
            backend.duration = 1440.0;
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            backend.emit_position (0, 1440);
            assert (count_calls (backend, "seek:300.1") > 0);
            backend.position = 500.0;
            for (int i = 0; i < 60; i++) { backend.emit_position (500, 1440); }
            assert (library.positions.get_position (42, 1.0) == 500.0);
            var next = find_button_by_icon (view, "net.armatik.Kitsune.media-skip-forward-symbolic");
            next.clicked ();
            assert (count_calls (backend, "reset") > 0);
            assert (count_calls (backend, "play_uri:https://cdn.example/720b.m3u8") > 0);
            assert (library.positions.get_position (42, 1.0) == 500.0);
            var previous = find_button_by_icon (view, "net.armatik.Kitsune.media-skip-backward-symbolic");
            assert (previous.sensitive);
            previous.clicked ();
            assert (count_calls (backend, "play_uri:https://cdn.example/720.m3u8") > 0);
            assert (!previous.sensitive);
            next.clicked ();
            assert (count_calls (backend, "play_uri:https://cdn.example/720b.m3u8") > 0);
            backend.position = 1500.0;
            backend.duration = 1500.0;
            backend.emit_eos ();
            assert (library.positions.get_position (42, 2.0) == -1.0);
            window.destroy ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/positioned-resume-and-paused-quality-change", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
                player_memory_settings_backend ());
            settings.set_string ("preferred-quality", "720");
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            library.save_position (42, 1.0, 300.0, "e1", null);
            var release = make_release ();
            var backend = new PositionedBackend ();
            backend.duration = 1440;
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            int64 deadline = GLib.get_monotonic_time () + 3000000;
            while (backend.opened_uri == null && GLib.get_monotonic_time () < deadline) {
                GLib.MainContext.default ().iteration (false);
                GLib.Thread.usleep (1000);
            }
            assert (backend.opened_uri == "https://cdn.example/720.m3u8");
            assert (backend.playing && backend.position == 300);
            backend.emit_state ("playing");
            backend.emit_position (300, 1440);
            backend.position = 342.5;
            backend.emit_state ("paused");
            find_dropdown_nth (view, 1).selected = 1;
            assert (backend.opened_uri == "https://cdn.example/480.m3u8");
            assert (!backend.playing && backend.position == 342.5);
            backend.emit_position (342, 1440);
            assert (count_calls (backend, "seek") == 0);
            assert (find_scale_nth (view, 0).get_value () == 342);
            // Paused decoders may not deliver another position tick after a skip.
            backend.emit_position (15, 1440);
            find_button_by_label (view, "Skip Intro").clicked ();
            assert (find_scale_nth (view, 0).get_value () == 20);
            window.destroy ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("Positioned playback fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/switch-cancels-restore", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            settings.set_string ("preferred-quality", "720");
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            library.save_position (42, 1.0, 300.05, "e1", null);
            var release = make_release ();
            var backend = new FakeBackend ();
            backend.duration = 1440.0;
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            find_button_by_icon (view, "net.armatik.Kitsune.media-skip-forward-symbolic").clicked ();
            backend.emit_position (100, 1500);
            assert (count_calls (backend, "seek") == 0);
            assert (find_scale_nth (view, 0).get_value () == 100.0);
            window.destroy ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("switch restore fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/switch-cancels-seek-state", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            settings.set_string ("preferred-quality", "720");
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            backend.duration = 1440.0;
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            backend.position = 100.0;
            backend.emit_position (100, 1440);
            find_button_by_icon (view, "net.armatik.Kitsune.seek-forward-10-symbolic").clicked ();
            var progress = find_scale_nth (view, 0);
            bool change_handled = false;
            GLib.Signal.emit_by_name (progress, "change-value",
                Gtk.ScrollType.NONE, 120.0, out change_handled);
            find_button_by_icon (view, "net.armatik.Kitsune.media-skip-forward-symbolic").clicked ();
            int seek_calls = count_calls (backend, "seek");
            GLib.Timeout.add (700, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (count_calls (backend, "seek") == seek_calls);
            backend.emit_position (40, 1500);
            assert (progress.get_value () == 40.0);
            window.destroy ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("switch seek fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/eos-is-one-shot", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            settings.set_string ("preferred-quality", "720");
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            backend.duration = 1440.0;
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            backend.position = 1440.0;
            backend.emit_eos ();
            assert (library.positions.get_position (42, 1.0) == -1.0);
            backend.emit_eos ();
            assert (library.positions.get_position (42, 2.0) != -1.0);
            assert (count_calls (backend, "cleanup") == 0);
            backend.emit_position (0, 1500);
            backend.position = 1500.0;
            backend.duration = 1500.0;
            backend.emit_eos ();
            assert (library.positions.get_position (42, 2.0) == -1.0);
            assert (count_calls (backend, "cleanup") == 1);
            window.destroy ();
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("EOS guard fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/eos-last-nonideal", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            settings.set_string ("preferred-quality", "720");
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            backend.position = 10.0;
            backend.duration = 1500.0;
            var view = new Kitsune.PlayerView (release, release.episodes[1],
                library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            backend.emit_eos ();
            assert (library.positions.get_position (42, 2.0) == -1.0);
            assert (count_calls (backend, "cleanup") == 1);
            window.destroy ();
            assert (count_calls (backend, "cleanup") == 1);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("last EOS fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/dispose-before-first-map-cancels-start-idle", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            // Present maps the view; the first map schedules start_idle,
            // which must be cancelled when the view is disposed before it
            // fires, so no play_uri call may ever reach the backend.
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            view.unparent ();
            view.dispose ();
            window.destroy ();
            // Drive the loop past the idle period: the cancelled start_idle
            // must never reach play_uri, and cleanup must run exactly once.
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (1500, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (count_calls (backend, "play_uri") == 0);
            assert (count_calls (backend, "cleanup") == 1);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("dispose-before-map fixture error: %s", e.message);
        }
    });

    Test.add_func ("/player-view/dispose-cancels-pending-timers", () => {
        try {
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
            settings.set_string ("preferred-quality", "720");
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            backend.duration = 1440.0;
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (count_calls (backend, "play_uri") == 1);
            // Arm hide (auto-hide after 2s), seek reset (1s) and seek
            // debounce (500ms) timers, then tear the view down without
            // unmapping: destroy the window, then dispose the view.
            backend.emit_state ("playing");
            backend.emit_position (100, 1440);
            find_button_by_icon (view, "net.armatik.Kitsune.seek-forward-10-symbolic").clicked ();
            view.unparent ();
            view.dispose ();
            window.destroy ();
            int seek_calls = count_calls (backend, "seek");
            int position_calls = count_calls (backend, "toggle");
            // Drive the loop well past every timer period: no callback may
            // resurrect playback, seek or save state after dispose.
            GLib.Timeout.add (2600, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (count_calls (backend, "seek") == seek_calls);
            assert (count_calls (backend, "toggle") == position_calls);
            assert (count_calls (backend, "cleanup") == 1);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("dispose timers fixture error: %s", e.message);
        }
    });

#if DARWIN
    Test.add_func ("/player-view/media-keys-linux-noop", () => {
        try {
            var keys = new Kitsune.MacOsMediaKeys ();
            assert (!keys.available);
            var directory = StoreTest.make_directory ();
            var settings = new GLib.Settings ("net.armatik.Kitsune");
            var library = new Kitsune.Library (
                Kitsune.StoragePaths.for_profile (directory,
                    GLib.Path.build_filename (directory, "cache"), "kitsune-test"),
                null, settings);
            library.paths.data_dir.make_directory_with_parents ();
            var release = make_release ();
            var backend = new FakeBackend ();
            backend.duration = 1440.0;
            var view = new Kitsune.PlayerView (release, release.episodes[0],
                library, null, settings, backend);
            var window = new Gtk.Window ();
            window.child = view;
            window.present ();
            var loop = new GLib.MainLoop ();
            GLib.Timeout.add (300, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            assert (count_calls (backend, "play_uri") == 1);
            // State and position updates must not disturb the backend.
            backend.emit_state ("playing");
            backend.emit_state ("paused");
            backend.emit_state ("stopped");
            backend.emit_position (100, 1440);
            assert (count_calls (backend, "toggle") == 0);
            assert (count_calls (backend, "play") == 0);
            assert (count_calls (backend, "pause") == 0);
            assert (count_calls (backend, "seek") == 0);
            assert (count_calls (backend, "cleanup") == 0);
            // Teardown is a clean no-op too.
            view.unparent ();
            view.dispose ();
            window.destroy ();
            assert (count_calls (backend, "cleanup") == 1);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("media keys no-op fixture error: %s", e.message);
        }
    });
#endif

    int result = Test.run ();
    dbus.down ();
    return result;
}
