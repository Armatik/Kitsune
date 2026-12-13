// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public delegate void RotationCallback (bool success);

    public class DisplayRotator : Object {
        private const string BUS_NAME = "org.gnome.Mutter.DisplayConfig";
        private const string OBJ_PATH = "/org/gnome/Mutter/DisplayConfig";
        private const string IFACE = "org.gnome.Mutter.DisplayConfig";
        private const GLib.DBusProxyFlags PROBE_FLAGS =
            GLib.DBusProxyFlags.DO_NOT_LOAD_PROPERTIES |
            GLib.DBusProxyFlags.DO_NOT_CONNECT_SIGNALS;

        private GLib.DBusProxy? proxy;
        private uint32 serial = 0;
        private uint32 baseline_transform = 0;
        private bool rotated = false;
        private bool ready = false;
        private uint operation_generation = 0;
        private bool apply_active = false;
        private bool restore_pending = false;
        private RotationCallback? pending_restore_callback = null;

        public bool is_rotated { get { return rotated; } }

        public static void check_available (owned RotationCallback callback) {
            GLib.DBusProxy.create_for_bus.begin (
                GLib.BusType.SESSION, PROBE_FLAGS | GLib.DBusProxyFlags.DO_NOT_AUTO_START,
                null, BUS_NAME, OBJ_PATH, IFACE, null, (obj, res) => {
                    try {
                        var probe = GLib.DBusProxy.create_for_bus.end (res);
                        callback (probe.get_name_owner () != null);
                    } catch (GLib.Error e) {
                        callback (false);
                    }
                });
        }

        public DisplayRotator () {
            GLib.DBusProxy.create_for_bus.begin (
                GLib.BusType.SESSION, PROBE_FLAGS,
                null, BUS_NAME, OBJ_PATH, IFACE, null, (obj, res) => {
                    try {
                        proxy = GLib.DBusProxy.create_for_bus.end (res);
                        fetch_state ();
                    } catch (GLib.Error e) {
                        GLib.warning ("DisplayConfig proxy failed: %s", e.message);
                    }
                });
        }

        private void fetch_state () {
            proxy.call.begin ("GetCurrentState", null, GLib.DBusCallFlags.NONE, -1, null,
                (obj, res) => {
                    try {
                        var result = proxy.call.end (res);
                        if (!result.get_type_string ().has_prefix ("(u")) {
                            result = result.get_child_value (0);
                        }
                        serial = result.get_child_value (0).get_uint32 ();
                        baseline_transform = parse_transform (result);
                        ready = true;
                    } catch (GLib.Error e) {
                        GLib.warning ("GetCurrentState failed: %s", e.message);
                    }
                });
        }

        private static uint32 parse_transform (GLib.Variant result) {
            var logical = result.get_child_value (2);
            if (logical.n_children () > 0) {
                return logical.get_child_value (0).get_child_value (3).get_uint32 ();
            }
            return 0;
        }

        private static string? parse_current_mode (GLib.Variant result, string connector) {
            var monitors = result.get_child_value (1);
            for (size_t i = 0; i < monitors.n_children (); i++) {
                var mon = monitors.get_child_value (i);
                if (mon.get_child_value (0).get_child_value (0).get_string () != connector) {
                    continue;
                }
                var modes = mon.get_child_value (1);
                for (size_t j = 0; j < modes.n_children (); j++) {
                    var mode = modes.get_child_value (j);
                    var props = mode.get_child_value (6);
                    for (size_t k = 0; k < props.n_children (); k++) {
                        var entry = props.get_child_value (k);
                        if (entry.get_child_value (0).get_string () == "is-current" &&
                            entry.get_child_value (1).get_variant ().get_boolean ()) {
                            return mode.get_child_value (0).get_string ();
                        }
                    }
                }
            }
            return null;
        }

        private void finish_apply (uint generation, bool rotated_after, bool ok,
                                   RotationCallback? callback) {
            if (generation != operation_generation) {
                return;
            }
            apply_active = false;
            if (ok || rotated_after) {
                rotated = ok && rotated_after;
            }
            if (callback != null) { callback (ok); }
            if (restore_pending) {
                restore_pending = false;
                var pending_callback = pending_restore_callback;
                pending_restore_callback = null;
                restore (pending_callback);
            }
        }

        private void apply_config (uint32 target_transform, bool rotated_after, RotationCallback? callback) {
            if (proxy == null || !ready) {
                if (callback != null) { callback (false); }
                return;
            }
            apply_active = true;
            uint generation = ++operation_generation;
            proxy.call.begin ("GetCurrentState", null, GLib.DBusCallFlags.NONE, -1, null,
                (obj, res) => {
                    try {
                        var result = proxy.call.end (res);
                        if (!result.get_type_string ().has_prefix ("(u")) {
                            result = result.get_child_value (0);
                        }
                        uint32 fresh_serial = result.get_child_value (0).get_uint32 ();
                        var logical = result.get_child_value (2);
                        if (logical.n_children () == 0) {
                            finish_apply (generation, rotated_after, false, callback);
                            return;
                        }
                        var apply_logical = new GLib.VariantBuilder (
                            new GLib.VariantType ("a(iiduba(ssa{sv}))"));
                        bool first = true;
                        for (size_t i = 0; i < logical.n_children (); i++) {
                            var lm = logical.get_child_value (i);
                            uint32 t = first ? target_transform : lm.get_child_value (3).get_uint32 ();
                            first = false;
                            var mons = lm.get_child_value (5);
                            var specs = new GLib.VariantBuilder (new GLib.VariantType ("a(ssa{sv})"));
                            bool have_mode = false;
                            for (size_t j = 0; j < mons.n_children (); j++) {
                                string connector = mons.get_child_value (j).get_child_value (0).get_string ();
                                string? mode_id = parse_current_mode (result, connector);
                                if (mode_id != null) {
                                    var empty = new GLib.VariantBuilder (new GLib.VariantType ("a{sv}"));
                                    var spec = new GLib.VariantBuilder (new GLib.VariantType ("(ssa{sv})"));
                                    spec.add_value (new GLib.Variant.string (connector));
                                    spec.add_value (new GLib.Variant.string (mode_id));
                                    spec.add_value (empty.end ());
                                    specs.add_value (spec.end ());
                                    have_mode = true;
                                }
                            }
                            if (!have_mode) {
                                finish_apply (generation, rotated_after, false, callback);
                                return;
                            }
                            var out_lm = new GLib.VariantBuilder (
                                new GLib.VariantType ("(iiduba(ssa{sv}))"));
                            out_lm.add_value (new GLib.Variant.int32 (lm.get_child_value (0).get_int32 ()));
                            out_lm.add_value (new GLib.Variant.int32 (lm.get_child_value (1).get_int32 ()));
                            out_lm.add_value (new GLib.Variant.double (lm.get_child_value (2).get_double ()));
                            out_lm.add_value (new GLib.Variant.uint32 (t));
                            out_lm.add_value (new GLib.Variant.boolean (lm.get_child_value (4).get_boolean ()));
                            out_lm.add_value (specs.end ());
                            apply_logical.add_value (out_lm.end ());
                        }
                        var props = new GLib.VariantBuilder (new GLib.VariantType ("a{sv}"));
                        var parameters_builder = new GLib.VariantBuilder (
                            new GLib.VariantType ("(uua(iiduba(ssa{sv}))a{sv})"));
                        parameters_builder.add_value (new GLib.Variant.uint32 (fresh_serial));
                        parameters_builder.add_value (new GLib.Variant.uint32 (1));
                        parameters_builder.add_value (apply_logical.end ());
                        parameters_builder.add_value (props.end ());
                        var parameters = parameters_builder.end ();
                        proxy.call.begin ("ApplyMonitorsConfig", parameters,
                            GLib.DBusCallFlags.NONE, -1, null, (obj2, res2) => {
                                bool ok = false;
                                try {
                                    proxy.call.end (res2);
                                    ok = true;
                                } catch (GLib.Error e) {
                                    GLib.warning ("ApplyMonitorsConfig failed: %s", e.message);
                                }
                                finish_apply (generation, rotated_after, ok, callback);
                            });
                    } catch (GLib.Error e) {
                        GLib.warning ("apply config failed: %s", e.message);
                        finish_apply (generation, rotated_after, false, callback);
                    }
                });
        }

        public void toggle (RotationCallback? callback = null) {
            if (rotated) {
                restore (callback);
                return;
            }
            uint32 target = baseline_transform == 1 ? 0 : 1;
            rotated = true;
            apply_config (target, true, callback);
        }

        public void restore (RotationCallback? callback = null) {
            if (apply_active) {
                restore_pending = true;
                pending_restore_callback = callback;
                return;
            }
            apply_config (baseline_transform, false, callback);
        }
    }
}
