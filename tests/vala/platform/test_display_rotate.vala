// SPDX-License-Identifier: GPL-3.0-or-later

private const string MOCK_XML = """
<node>
  <interface name='org.gnome.Mutter.DisplayConfig'>
    <method name='GetCurrentState'>
      <arg type='(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssa{sv})a{sv})a{sv})' direction='out'/>
    </method>
    <method name='ApplyMonitorsConfig'>
      <arg type='u' direction='in'/>
      <arg type='u' direction='in'/>
      <arg type='a(iiduba(ssa{sv}))' direction='in'/>
      <arg type='a{sv}' direction='in'/>
    </method>
  </interface>
</node>
""";

private static GLib.Variant empty_props () {
    var b = new GLib.VariantBuilder (new GLib.VariantType ("a{sv}"));
    return b.end ();
}

private static GLib.Variant build_mode (string id, int width, int height, double refresh,
                                        bool is_current) {
    var mode_props = new GLib.VariantBuilder (new GLib.VariantType ("a{sv}"));
    mode_props.add_value (new GLib.Variant.dict_entry (
        new GLib.Variant.string ("is-current"),
        new GLib.Variant.variant (new GLib.Variant.boolean (is_current))));
    var mode = new GLib.VariantBuilder (new GLib.VariantType ("(siiddada{sv})"));
    mode.add_value (new GLib.Variant.string (id));
    mode.add_value (new GLib.Variant.int32 (width));
    mode.add_value (new GLib.Variant.int32 (height));
    mode.add_value (new GLib.Variant.double (refresh));
    mode.add_value (new GLib.Variant.double (1.0));
    mode.add_value (GLib.Variant.new_fixed_array<double> (
        new GLib.VariantType ("d"), new double[] {}, sizeof (double)));
    mode.add_value (mode_props.end ());
    return mode.end ();
}

private static GLib.Variant build_monitor (string connector, GLib.Variant[] modes) {
    var modes_b = new GLib.VariantBuilder (new GLib.VariantType ("a(siiddada{sv})"));
    foreach (var mode in modes) {
        modes_b.add_value (mode);
    }
    var spec = new GLib.VariantBuilder (new GLib.VariantType ("(ssss)"));
    spec.add_value (new GLib.Variant.string (connector));
    spec.add_value (new GLib.Variant.string ("DEL"));
    spec.add_value (new GLib.Variant.string ("P2419H"));
    spec.add_value (new GLib.Variant.string ("serial"));
    var monitor = new GLib.VariantBuilder (new GLib.VariantType ("((ssss)a(siiddada{sv})a{sv})"));
    monitor.add_value (spec.end ());
    monitor.add_value (modes_b.end ());
    monitor.add_value (empty_props ());
    return monitor.end ();
}

private static GLib.Variant build_logical (int x, int y, uint32 transform, bool primary,
                                           string connector, string mode_id) {
    var lm_monitor = new GLib.VariantBuilder (new GLib.VariantType ("(ssa{sv})"));
    lm_monitor.add_value (new GLib.Variant.string (connector));
    lm_monitor.add_value (new GLib.Variant.string (mode_id));
    lm_monitor.add_value (empty_props ());
    var lm_mons = new GLib.VariantBuilder (new GLib.VariantType ("a(ssa{sv})"));
    lm_mons.add_value (lm_monitor.end ());
    var logical = new GLib.VariantBuilder (new GLib.VariantType ("(iiduba(ssa{sv})a{sv})"));
    logical.add_value (new GLib.Variant.int32 (x));
    logical.add_value (new GLib.Variant.int32 (y));
    logical.add_value (new GLib.Variant.double (1.0));
    logical.add_value (new GLib.Variant.uint32 (transform));
    logical.add_value (new GLib.Variant.boolean (primary));
    logical.add_value (lm_mons.end ());
    logical.add_value (empty_props ());
    return logical.end ();
}

private static GLib.Variant build_state (uint32 serial, GLib.Variant[] monitors,
                                         GLib.Variant[] logicals) {
    var monitors_b = new GLib.VariantBuilder (new GLib.VariantType ("a((ssss)a(siiddada{sv})a{sv})"));
    foreach (var mon in monitors) {
        monitors_b.add_value (mon);
    }
    var logicals_b = new GLib.VariantBuilder (new GLib.VariantType ("a(iiduba(ssa{sv})a{sv})"));
    foreach (var lm in logicals) {
        logicals_b.add_value (lm);
    }
    var state = new GLib.VariantBuilder (new GLib.VariantType (
        "(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssa{sv})a{sv})a{sv})"));
    state.add_value (new GLib.Variant.uint32 (serial));
    state.add_value (monitors_b.end ());
    state.add_value (logicals_b.end ());
    state.add_value (empty_props ());
    return state.end ();
}

private static GLib.Variant dual_monitor_state (uint32 serial) {
    // Physical monitors: DP-1 has three modes with is-current false before true;
    // HDMI-1 has two modes with the current one second.
    var dp_modes = new GLib.Variant[] {
        build_mode ("1280x720@60", 1280, 720, 60.0, false),
        build_mode ("1920x1080@60", 1920, 1080, 60.0, false),
        build_mode ("2560x1440@60", 2560, 1440, 60.0, true)
    };
    var hdmi_modes = new GLib.Variant[] {
        build_mode ("1024x768@60", 1024, 768, 60.0, false),
        build_mode ("1920x1080@60", 1920, 1080, 60.0, true)
    };
    var monitors = new GLib.Variant[] {
        build_monitor ("DP-1", dp_modes),
        build_monitor ("HDMI-1", hdmi_modes)
    };
    var logicals = new GLib.Variant[] {
        build_logical (0, 0, 0, true, "DP-1", "2560x1440@60"),
        build_logical (2560, 0, 1, false, "HDMI-1", "1920x1080@60")
    };
    return build_state (serial, monitors, logicals);
}

private static GLib.Variant mock_state (uint32 serial, uint32 transform) {
    var mode_props = new GLib.VariantBuilder (new GLib.VariantType ("a{sv}"));
    mode_props.add_value (new GLib.Variant.dict_entry (
        new GLib.Variant.string ("is-current"),
        new GLib.Variant.variant (new GLib.Variant.boolean (true))));
    var mode = new GLib.VariantBuilder (new GLib.VariantType ("(siiddada{sv})"));
    mode.add_value (new GLib.Variant.string ("1920x1080@60"));
    mode.add_value (new GLib.Variant.int32 (1920));
    mode.add_value (new GLib.Variant.int32 (1080));
    mode.add_value (new GLib.Variant.double (60.0));
    mode.add_value (new GLib.Variant.double (1.0));
    mode.add_value (GLib.Variant.new_fixed_array<double> (
        new GLib.VariantType ("d"), new double[] {}, sizeof (double)));
    mode.add_value (mode_props.end ());
    var modes = new GLib.VariantBuilder (new GLib.VariantType ("a(siiddada{sv})"));
    modes.add_value (mode.end ());
    var spec = new GLib.VariantBuilder (new GLib.VariantType ("(ssss)"));
    spec.add_value (new GLib.Variant.string ("DP-1"));
    spec.add_value (new GLib.Variant.string ("DEL"));
    spec.add_value (new GLib.Variant.string ("P2419H"));
    spec.add_value (new GLib.Variant.string ("serial"));
    var monitor = new GLib.VariantBuilder (new GLib.VariantType ("((ssss)a(siiddada{sv})a{sv})"));
    monitor.add_value (spec.end ());
    monitor.add_value (modes.end ());
    monitor.add_value (empty_props ());
    var monitors = new GLib.VariantBuilder (new GLib.VariantType ("a((ssss)a(siiddada{sv})a{sv})"));
    monitors.add_value (monitor.end ());
    var lm_monitor = new GLib.VariantBuilder (new GLib.VariantType ("(ssa{sv})"));
    lm_monitor.add_value (new GLib.Variant.string ("DP-1"));
    lm_monitor.add_value (new GLib.Variant.string ("1920x1080@60"));
    lm_monitor.add_value (empty_props ());
    var lm_mons = new GLib.VariantBuilder (new GLib.VariantType ("a(ssa{sv})"));
    lm_mons.add_value (lm_monitor.end ());
    var logical = new GLib.VariantBuilder (new GLib.VariantType ("(iiduba(ssa{sv})a{sv})"));
    logical.add_value (new GLib.Variant.int32 (0));
    logical.add_value (new GLib.Variant.int32 (0));
    logical.add_value (new GLib.Variant.double (1.0));
    logical.add_value (new GLib.Variant.uint32 (transform));
    logical.add_value (new GLib.Variant.boolean (true));
    logical.add_value (lm_mons.end ());
    logical.add_value (empty_props ());
    var logicals = new GLib.VariantBuilder (new GLib.VariantType ("a(iiduba(ssa{sv})a{sv})"));
    logicals.add_value (logical.end ());
    var state = new GLib.VariantBuilder (new GLib.VariantType (
        "(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssa{sv})a{sv})a{sv})"));
    state.add_value (new GLib.Variant.uint32 (serial));
    state.add_value (monitors.end ());
    state.add_value (logicals.end ());
    state.add_value (empty_props ());
    return state.end ();
}

[DBus (name = "org.gnome.Mutter.DisplayConfig")]
private class MockDisplayConfig : GLib.Object {
    public uint32 applied_transform = 99;
    public uint apply_count = 0;
    public uint apply_calls = 0;
    public bool delay_apply = false;
    public GLib.Variant state;
    public GLib.GenericArray<uint32> applied_transforms =
        new GLib.GenericArray<uint32> ();
    public GLib.GenericArray<string> applied_connectors =
        new GLib.GenericArray<string> ();

    public MockDisplayConfig (GLib.Variant initial_state) {
        state = initial_state;
    }

    [DBus (signature = "(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssa{sv})a{sv})a{sv})")]
    public GLib.Variant get_current_state () throws GLib.Error {
        return state;
    }

    public async void apply_monitors_config (uint32 serial, uint32 method,
        [DBus (signature = "a(iiduba(ssa{sv}))")] GLib.Variant logical_monitors,
        [DBus (signature = "a{sv}")] GLib.Variant properties) throws GLib.Error {
        apply_calls++;
        while (delay_apply) {
            GLib.Timeout.add (10, apply_monitors_config.callback);
            yield;
        }
        apply_count++;
        applied_transform = logical_monitors.get_child_value (0).get_child_value (3).get_uint32 ();
        for (size_t i = 0; i < logical_monitors.n_children (); i++) {
            var lm = logical_monitors.get_child_value (i);
            applied_transforms.add (lm.get_child_value (3).get_uint32 ());
            var mons = lm.get_child_value (5);
            for (size_t j = 0; j < mons.n_children (); j++) {
                applied_connectors.add (
                    mons.get_child_value (j).get_child_value (0).get_string ());
            }
        }
    }
}

private static bool enter_test_case () {
    if (GLib.Test.subprocess ()) {
        return true;
    }
    GLib.Test.trap_subprocess (null, 0, GLib.TestSubprocessFlags.STDERR);
    GLib.Test.trap_assert_passed ();
    return false;
}

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/display-rotate/available-and-toggle", () => {
        if (!enter_test_case ()) { return; }
        var dbus = new GLib.TestDBus (GLib.TestDBusFlags.NONE);
        dbus.up ();
        try {
            var connection = GLib.Bus.get_sync (GLib.BusType.SESSION, null);
            var mock = new MockDisplayConfig (mock_state (7, 0));
            mock.ref ();
            uint registration_id = connection.register_object ("/org/gnome/Mutter/DisplayConfig", mock);
            uint owner_id = GLib.Bus.own_name (GLib.BusType.SESSION, "org.gnome.Mutter.DisplayConfig",
                GLib.BusNameOwnerFlags.NONE, null, null);

            bool? available = null;
            Kitsune.DisplayRotator.check_available ((a) => { available = a; });
            var loop = new GLib.MainLoop ();
            uint waited = 0;
            while (available == null && waited < 3000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                waited += 50;
            }
            assert (available == true);

            var rotator = new Kitsune.DisplayRotator ();
            uint elapsed = 0;
            while (elapsed < 3000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                elapsed += 50;
                bool? done = null;
                rotator.toggle ((ok) => { done = ok; });
                uint toggle_waited = 0;
                while (done == null && toggle_waited < 2000) {
                    GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                    loop.run ();
                    toggle_waited += 50;
                }
                if (done == true) { break; }
            }
            assert (rotator.is_rotated);
            assert (mock.applied_transform == 1);
            bool? restored = null;
            rotator.restore ((ok) => { restored = ok; });
            uint waited2 = 0;
            while (restored == null && waited2 < 2000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                waited2 += 50;
            }
            assert (restored == true);
            assert (!rotator.is_rotated);
            assert (mock.applied_transform == 0);
            assert (mock.apply_count == 2);
            connection.unregister_object (registration_id);
            GLib.Bus.unown_name (owner_id);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("mock bus error: %s", e.message);
        }
        dbus.down ();
    });

    Test.add_func ("/display-rotate/restore-during-apply", () => {
        if (!enter_test_case ()) { return; }
        var dbus = new GLib.TestDBus (GLib.TestDBusFlags.NONE);
        dbus.up ();
        try {
            var connection = GLib.Bus.get_sync (GLib.BusType.SESSION, null);
            var mock = new MockDisplayConfig (mock_state (7, 0));
            mock.ref ();
            uint registration_id = connection.register_object ("/org/gnome/Mutter/DisplayConfig", mock);
            uint owner_id = GLib.Bus.own_name (GLib.BusType.SESSION, "org.gnome.Mutter.DisplayConfig",
                GLib.BusNameOwnerFlags.NONE, null, null);
            var rotator = new Kitsune.DisplayRotator ();
            var loop = new GLib.MainLoop ();
            bool? rotated = null;
            uint elapsed = 0;
            while (rotated != true && elapsed < 3000) {
                rotator.toggle ((ok) => { rotated = ok; });
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                elapsed += 50;
            }
            assert (rotated == true);
            bool? restored = null;
            rotator.restore ((ok) => { restored = ok; });
            while (restored == null) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
            }
            assert (restored == true);
            mock.delay_apply = true;
            rotator.toggle ();
            elapsed = 0;
            while (mock.apply_calls < 3 && elapsed < 3000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                elapsed += 50;
            }
            if (mock.apply_calls != 3) {
                GLib.Test.fail_printf ("apply calls=%u count=%u rotated=%s", mock.apply_calls,
                    mock.apply_count, rotator.is_rotated.to_string ());
            }
            assert (mock.apply_count == 2);
            rotator.restore ();
            mock.delay_apply = false;
            elapsed = 0;
            while ((mock.apply_count < 4 || mock.applied_transform != 0) && elapsed < 3000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                elapsed += 50;
            }
            assert (mock.apply_count == 4);
            assert (mock.applied_transform == 0);
            assert (!rotator.is_rotated);
            connection.unregister_object (registration_id);
            GLib.Bus.unown_name (owner_id);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("mock bus error: %s", e.message);
        }
        dbus.down ();
    });

    Test.add_func ("/display-rotate/unavailable", () => {
        if (!enter_test_case ()) { return; }
        var dbus = new GLib.TestDBus (GLib.TestDBusFlags.NONE);
        dbus.up ();
        bool? available = null;
        Kitsune.DisplayRotator.check_available ((a) => { available = a; });
        var loop = new GLib.MainLoop ();
        uint waited = 0;
        while (available == null && waited < 3000) {
            GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
            loop.run ();
            waited += 50;
        }
        assert (available == false);
        dbus.down ();
    });

    Test.add_func ("/display-rotate/dual-monitor-transform", () => {
        if (!enter_test_case ()) { return; }
        var dbus = new GLib.TestDBus (GLib.TestDBusFlags.NONE);
        dbus.up ();
        try {
            var connection = GLib.Bus.get_sync (GLib.BusType.SESSION, null);
            var mock = new MockDisplayConfig (dual_monitor_state (11));
            mock.ref ();
            uint registration_id = connection.register_object ("/org/gnome/Mutter/DisplayConfig", mock);
            uint owner_id = GLib.Bus.own_name (GLib.BusType.SESSION, "org.gnome.Mutter.DisplayConfig",
                GLib.BusNameOwnerFlags.NONE, null, null);

            var rotator = new Kitsune.DisplayRotator ();
            var loop = new GLib.MainLoop ();
            bool? done = null;
            uint elapsed = 0;
            while (elapsed < 3000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                elapsed += 50;
                bool? probe = null;
                rotator.toggle ((ok) => { probe = ok; });
                uint pw = 0;
                while (probe == null && pw < 500) {
                    GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                    loop.run ();
                    pw += 50;
                }
                if (probe == true) { done = true; break; }
            }
            assert (done == true);
            assert (rotator.is_rotated);
            assert (mock.apply_count == 1);
            // First logical monitor gets the new transform; second keeps its own.
            assert (mock.applied_transforms.length == 2);
            assert (mock.applied_transforms.get (0) == 1);
            assert (mock.applied_transforms.get (1) == 1);
            // Mode IDs come from the is-current entries of each connector.
            assert (mock.applied_connectors.length == 2);
            assert (mock.applied_connectors.get (0) == "DP-1");
            assert (mock.applied_connectors.get (1) == "HDMI-1");

            done = null;
            elapsed = 0;
            rotator.toggle ((ok) => { done = ok; });
            while (done == null && elapsed < 3000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                elapsed += 50;
            }
            assert (done == true);
            assert (!rotator.is_rotated);
            assert (mock.apply_count == 2);
            // Restore puts the first logical back to baseline 0; second stays at 1.
            assert (mock.applied_transforms.length == 4);
            assert (mock.applied_transforms.get (2) == 0);
            assert (mock.applied_transforms.get (3) == 1);
            connection.unregister_object (registration_id);
            GLib.Bus.unown_name (owner_id);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("mock bus error: %s", e.message);
        }
        dbus.down ();
    });

    Test.add_func ("/display-rotate/empty-logicals-no-apply", () => {
        if (!enter_test_case ()) { return; }
        var dbus = new GLib.TestDBus (GLib.TestDBusFlags.NONE);
        dbus.up ();
        try {
            var connection = GLib.Bus.get_sync (GLib.BusType.SESSION, null);
            var empty_logical_state = build_state (7,
                new GLib.Variant[] { build_monitor ("DP-1", new GLib.Variant[] {
                    build_mode ("1920x1080@60", 1920, 1080, 60.0, true) }) },
                new GLib.Variant[] {});
            var mock = new MockDisplayConfig (empty_logical_state);
            mock.ref ();
            uint registration_id = connection.register_object ("/org/gnome/Mutter/DisplayConfig", mock);
            uint owner_id = GLib.Bus.own_name (GLib.BusType.SESSION, "org.gnome.Mutter.DisplayConfig",
                GLib.BusNameOwnerFlags.NONE, null, null);
            var rotator = new Kitsune.DisplayRotator ();
            var loop = new GLib.MainLoop ();
            bool? done = null;
            uint elapsed = 0;
            while (elapsed < 3000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                elapsed += 50;
                if (mock.apply_calls >= 1) { break; }
            }
            rotator.toggle ((ok) => { done = ok; });
            elapsed = 0;
            while (done == null && elapsed < 3000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                elapsed += 50;
            }
            assert (done == false);
            assert (mock.apply_count == 0);
            assert (mock.apply_calls == 0);
            // No stuck rotated state: a second toggle retries instead of restoring.
            done = null;
            elapsed = 0;
            while (elapsed < 3000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                elapsed += 50;
                bool? probe = null;
                rotator.toggle ((ok) => { probe = ok; });
                uint pw = 0;
                while (probe == null && pw < 500) {
                    GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                    loop.run ();
                    pw += 50;
                }
                if (probe == false) { done = false; break; }
            }
            assert (done == false);
            assert (mock.apply_count == 0);
            assert (mock.apply_calls == 0);
            connection.unregister_object (registration_id);
            GLib.Bus.unown_name (owner_id);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("mock bus error: %s", e.message);
        }
        dbus.down ();
    });

    Test.add_func ("/display-rotate/missing-current-mode", () => {
        if (!enter_test_case ()) { return; }
        var dbus = new GLib.TestDBus (GLib.TestDBusFlags.NONE);
        dbus.up ();
        try {
            var connection = GLib.Bus.get_sync (GLib.BusType.SESSION, null);
            var no_current_state = build_state (7,
                new GLib.Variant[] { build_monitor ("DP-1", new GLib.Variant[] {
                    build_mode ("1920x1080@60", 1920, 1080, 60.0, false) }) },
                new GLib.Variant[] { build_logical (0, 0, 0, true, "DP-1", "1920x1080@60") });
            var mock = new MockDisplayConfig (no_current_state);
            // DP-1 has modes but none marked is-current; HDMI-1 connector is absent.
            mock.ref ();
            uint registration_id = connection.register_object ("/org/gnome/Mutter/DisplayConfig", mock);
            uint owner_id = GLib.Bus.own_name (GLib.BusType.SESSION, "org.gnome.Mutter.DisplayConfig",
                GLib.BusNameOwnerFlags.NONE, null, null);
            var rotator = new Kitsune.DisplayRotator ();
            var loop = new GLib.MainLoop ();
            bool? done = null;
            uint elapsed = 0;
            while (elapsed < 3000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                elapsed += 50;
                if (mock.apply_calls >= 1) { break; }
            }
            rotator.toggle ((ok) => { done = ok; });
            elapsed = 0;
            while (done == null && elapsed < 3000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                elapsed += 50;
            }
            assert (done == false);
            assert (mock.apply_count == 0);
            assert (mock.apply_calls == 0);
            done = null;
            elapsed = 0;
            rotator.toggle ((ok) => { done = ok; });
            while (done == null && elapsed < 3000) {
                GLib.Timeout.add (50, () => { loop.quit (); return GLib.Source.REMOVE; });
                loop.run ();
                elapsed += 50;
            }
            assert (done == false);
            assert (mock.apply_count == 0);
            assert (mock.apply_calls == 0);
            connection.unregister_object (registration_id);
            GLib.Bus.unown_name (owner_id);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("mock bus error: %s", e.message);
        }
        dbus.down ();
    });

    return Test.run ();
}
