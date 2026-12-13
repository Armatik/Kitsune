// SPDX-License-Identifier: GPL-3.0-or-later
//
// Manual acceptance gate (run via tests/vala/run-real-display-rotate.sh):
// drives the real Kitsune.DisplayRotator against a real session-bus
// org.gnome.Mutter.DisplayConfig provided by an isolated headless
// gnome-shell. Not part of the default parallel suite.

private static GLib.MainLoop? loop = null;

private static void spin (int ms) {
    if (loop == null) { loop = new GLib.MainLoop (); }
    GLib.Timeout.add (ms, () => { loop.quit (); return GLib.Source.REMOVE; });
    loop.run ();
}

private static uint32 real_current_transform () throws GLib.Error {
    var connection = GLib.Bus.get_sync (GLib.BusType.SESSION, null);
    var result = connection.call_sync ("org.gnome.Mutter.DisplayConfig",
        "/org/gnome/Mutter/DisplayConfig", "org.gnome.Mutter.DisplayConfig",
        "GetCurrentState", null,
        new GLib.VariantType (
            "(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssss)a{sv})a{sv})"),
        GLib.DBusCallFlags.NONE, 5000, null);
    var state = result;
    var logical_monitors = state.get_child_value (2);
    assert (logical_monitors.n_children () > 0);
    return logical_monitors.get_child_value (0).get_child_value (3).get_uint32 ();
}

private static bool wait_transform (uint32 expected, int timeout_ms) {
    int waited = 0;
    while (waited < timeout_ms) {
        try {
            if (real_current_transform () == expected) { return true; }
        } catch (GLib.Error e) {
            GLib.warning ("GetCurrentState probe failed: %s", e.message);
        }
        spin (100);
        waited += 100;
    }
    return false;
}

private static void wait_toggle (Kitsune.DisplayRotator rotator, int timeout_ms) {
    bool? done = null;
    rotator.toggle ((ok) => { done = ok; });
    int waited = 0;
    while (done == null && waited < timeout_ms) {
        spin (100);
        waited += 100;
    }
    if (done != true) {
        GLib.Test.fail_printf ("toggle did not succeed within %d ms", timeout_ms);
    }
}

private static void wait_restore (Kitsune.DisplayRotator rotator, int timeout_ms) {
    bool? done = null;
    rotator.restore ((ok) => { done = ok; });
    int waited = 0;
    while (done == null && waited < timeout_ms) {
        spin (100);
        waited += 100;
    }
    if (done != true) {
        GLib.Test.fail_printf ("restore did not succeed within %d ms", timeout_ms);
    }
}

private static void real_acceptance () {
    bool? available = null;
    Kitsune.DisplayRotator.check_available ((a) => { available = a; });
    int waited = 0;
    while (available == null && waited < 10000) {
        spin (100);
        waited += 100;
    }
    assert (available == true);

    uint32 initial = 0;
    try {
        initial = real_current_transform ();
    } catch (GLib.Error e) {
        GLib.Test.fail_printf ("initial GetCurrentState failed: %s", e.message);
    }
    assert (initial == 0);

    var rotator = new Kitsune.DisplayRotator ();
    spin (500);
    wait_toggle (rotator, 15000);
    assert (rotator.is_rotated);
    assert (wait_transform (1, 5000));

    wait_restore (rotator, 15000);
    assert (!rotator.is_rotated);
    assert (wait_transform (0, 5000));
}

private static void fixture_regression () {
    string path = Environment.get_variable ("KITSUNE_REAL_MUTTER_FIXTURE");
    assert (path != null);
    string contents = "";
    try {
        GLib.FileUtils.get_contents (path, out contents);
    } catch (GLib.Error e) {
        GLib.Test.fail_printf ("fixture read failed: %s", e.message);
        return;
    }
    contents = contents.replace ("@a{sv} {}", "{}");
    GLib.Variant state;
    try {
        state = GLib.Variant.parse (
            new GLib.VariantType (
                "(ua((ssss)a(siiddada{sv})a{sv})a(iiduba(ssss)a{sv})a{sv})"),
            contents, null, null);
    } catch (GLib.Error e) {
        GLib.Test.fail_printf ("fixture parse failed: %s", e.message);
        return;
    }
    var monitors = state.get_child_value (1);
    assert (monitors.n_children () == 1);
    assert (monitors.get_child_value (0).get_child_value (0).get_child_value (0)
        .get_string () == "Meta-0");
    var modes = monitors.get_child_value (0).get_child_value (1);
    assert (modes.n_children () == 1);
    assert (modes.get_child_value (0).get_child_value (0).get_string () == "1280x720@60.000");
    var mode_props = modes.get_child_value (0).get_child_value (6);
    bool is_current = false;
    for (size_t i = 0; i < mode_props.n_children (); i++) {
        var entry = mode_props.get_child_value (i);
        if (entry.get_child_value (0).get_string () == "is-current") {
            is_current = entry.get_child_value (1).get_variant ().get_boolean ();
        }
    }
    assert (is_current);
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/real-display-rotate/fixture-regression", fixture_regression);
    Test.add_func ("/real-display-rotate/real-mutter-acceptance", real_acceptance);
    return Test.run ();
}