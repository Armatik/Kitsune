// SPDX-License-Identifier: GPL-3.0-or-later

// GTK and libadwaita retain their session bus connection for the process
// lifetime. Keep GTestDBus in a parent that never initializes GTK, so it
// shuts down only after every client has exited.
public int main (string[] args) {
    var address = GLib.Environment.get_variable ("KITSUNE_TEST_BUS");
    if (address != null && address == GLib.Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS")) {
        return run_tests (args);
    }

    var display = GLib.Environment.get_variable ("DISPLAY");
    var dbus = new GLib.TestDBus (GLib.TestDBusFlags.NONE);
    dbus.up ();
    string? root = null;
    try {
        root = GLib.DirUtils.make_tmp ("kitsune-ui-XXXXXX");
        var launcher = new GLib.SubprocessLauncher (GLib.SubprocessFlags.NONE);
        launcher.setenv ("TMPDIR", root, true);
        launcher.setenv ("XDG_CACHE_HOME", GLib.Path.build_filename (root, "cache"), true);
        launcher.setenv ("XDG_DATA_HOME", GLib.Path.build_filename (root, "data"), true);
        launcher.setenv ("XDG_CONFIG_HOME", GLib.Path.build_filename (root, "config"), true);
        launcher.setenv ("GSETTINGS_BACKEND", "memory", true);
        launcher.setenv ("GTK_A11Y", "none", true);
        launcher.setenv ("KITSUNE_TEST_BUS", dbus.get_bus_address (), true);
        if (display != null) {
            launcher.setenv ("DISPLAY", display, true);
        }
        var child = launcher.spawnv (args);
        child.wait ();
        return child.get_if_exited () ? child.get_exit_status () : 128 + child.get_term_sig ();
    } catch (GLib.Error error) {
        stderr.printf ("Could not run GTK tests on a private session bus: %s\n", error.message);
        return 1;
    } finally {
        dbus.down ();
        if (root != null) {
            StoreTest.remove_tree (GLib.File.new_for_path (root));
        }
    }
}
