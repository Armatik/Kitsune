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
    private GLib.Variant state;

    construct {
        state = mock_state (7, 0);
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
    }
}

int main (string[] args) {
    Test.init (ref args);

    Test.add_func ("/display-rotate/available-and-toggle", () => {
        var dbus = new GLib.TestDBus (GLib.TestDBusFlags.NONE);
        dbus.up ();
        try {
            var connection = GLib.Bus.get_sync (GLib.BusType.SESSION, null);
            var mock = new MockDisplayConfig ();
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
            GLib.Bus.unown_name (owner_id);
            connection.unregister_object (registration_id);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("mock bus error: %s", e.message);
        }
        dbus.down ();
    });

    Test.add_func ("/display-rotate/restore-during-apply", () => {
        var dbus = new GLib.TestDBus (GLib.TestDBusFlags.NONE);
        dbus.up ();
        try {
            var connection = GLib.Bus.get_sync (GLib.BusType.SESSION, null);
            var mock = new MockDisplayConfig ();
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
            GLib.Bus.unown_name (owner_id);
            connection.unregister_object (registration_id);
        } catch (GLib.Error e) {
            GLib.Test.fail_printf ("mock bus error: %s", e.message);
        }
        dbus.down ();
    });

    Test.add_func ("/display-rotate/unavailable", () => {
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

    return Test.run ();
}
