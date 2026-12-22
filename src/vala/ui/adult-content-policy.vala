// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public delegate void AdultAccessCallback ();

    private class PendingAccess : GLib.Object {
        public int release_id;
        public AdultAccessCallback callback;
        public PendingAccess (int release_id, owned AdultAccessCallback callback) {
            this.release_id = release_id;
            this.callback = (owned) callback;
        }
    }

    public class AdultContentPolicy : Object {
        public const string CSS_CLASS = "adult-blur";
        public const string SETTINGS_KEY = "adult-warning-disabled";

        private const string CSS =
            "." + CSS_CLASS + " { filter: blur(8px); }";

        public signal void changed ();

        private GLib.WeakRef parent;
        private GLib.Settings settings;
        private int[] accepted = {};
        private PendingAccess[] pending = {};
        private Adw.AlertDialog? dialog = null;
        private Gtk.CheckButton? dialog_check = null;
        private bool disposed = false;
        private bool pending_revert = false;
        private bool suppress_settings_changed = false;

        public AdultContentPolicy (Gtk.Window parent, GLib.Settings settings) {
            this.parent = GLib.WeakRef (parent);
            this.settings = settings;
            settings.changed.connect (on_settings_changed);
        }

        public bool is_accepted (int release_id) {
            foreach (var id in accepted) {
                if (id == release_id) {
                    return true;
                }
            }
            return false;
        }

        public bool should_blur (Release release) {
            return release.is_adult && !warning_disabled ();
        }

        public void apply_poster (Gtk.Picture picture, Release release) {
            var context = picture.get_style_context ();
            if (should_blur (release)) {
                ensure_picture_css (picture);
                context.add_class (CSS_CLASS);
            } else {
                context.remove_class (CSS_CLASS);
            }
        }

        public void with_release_access (Release release,
            owned AdultAccessCallback callback) {
            if (disposed) {
                return;
            }
            if (!release.is_adult || warning_disabled ()
                || is_accepted (release.id)) {
                callback ();
                return;
            }
            var window = parent.get () as Gtk.Window;
            if (window == null) {
                return;
            }
            pending += new PendingAccess (release.id, (owned) callback);
            ensure_dialog (window);
        }

        public override void dispose () {
            close ();
            base.dispose ();
        }

        // Child views can still hold subscriptions while the window closes.
        // Leave those signals intact until the last reference is released.
        public void close () {
            if (disposed) {
                return;
            }
            disposed = true;
            settings.changed.disconnect (on_settings_changed);
            pending = {};
            revert_pending_checkbox ();
            var check = dialog_check;
            dialog_check = null;
            if (check != null) {
                check.toggled.disconnect (on_check_toggled);
            }
            if (dialog != null) {
                var current = dialog;
                dialog = null;
                current.response.disconnect (on_response);
                current.hide ();
                current.destroy ();
            }
        }

        private bool warning_disabled () {
            return settings.get_boolean (SETTINGS_KEY);
        }

        private static void ensure_picture_css (Gtk.Picture picture) {
            var provider = picture.get_data<Gtk.CssProvider> (
                "kitsune-adult-blur-provider");
            if (provider != null) {
                return;
            }
            provider = new Gtk.CssProvider ();
            try {
                provider.load_from_data (CSS.data);
            } catch (GLib.Error error) {
                warning ("Adult blur CSS failed: %s", error.message);
                return;
            }
            picture.get_style_context ().add_provider (provider,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            picture.set_data ("kitsune-adult-blur-provider", provider);
        }

        private void ensure_dialog (Gtk.Window window) {
            if (dialog != null) {
                return;
            }
            var current = new Adw.AlertDialog (_("Adult content"),
                _("This title is marked 18+ and may contain explicit material. Continue?"));
            current.add_response ("cancel", _("Cancel"));
            current.add_response ("continue", _("Continue"));
            current.set_response_appearance ("continue",
                Adw.ResponseAppearance.SUGGESTED);
            current.set_default_response ("cancel");
            current.set_close_response ("cancel");
            var check = new Gtk.CheckButton.with_label (
                _("Don't warn again and show 18+ posters"));
            check.margin_top = 8;
            current.set_extra_child (check);
            dialog_check = check;
            check.toggled.connect (on_check_toggled);
            current.response.connect (on_response);
            dialog = current;
            current.present (window);
        }

        private void on_check_toggled (Gtk.CheckButton check) {
            if (disposed || !check.active) {
                return;
            }
            if (!warning_disabled ()) {
                pending_revert = true;
                set_warning_disabled (true);
            }
            changed ();
        }

        private void on_response (Adw.AlertDialog current, string response) {
            if (disposed) {
                return;
            }
            if (dialog == current) {
                dialog = null;
            }
            var check = dialog_check;
            dialog_check = null;
            if (check != null) {
                check.toggled.disconnect (on_check_toggled);
            }
            current.response.disconnect (on_response);
            var entries = (PendingAccess[]) pending;
            pending = {};
            current.hide ();
            current.destroy ();
            if (response != "continue") {
                revert_pending_checkbox ();
                return;
            }
            pending_revert = false;
            foreach (var entry in entries) {
                if (disposed) {
                    break;
                }
                if (!is_accepted (entry.release_id)) {
                    accepted += entry.release_id;
                }
                entry.callback ();
            }
            if (!disposed) {
                changed ();
            }
        }

        private void revert_pending_checkbox () {
            if (!pending_revert) {
                return;
            }
            pending_revert = false;
            if (warning_disabled ()) {
                set_warning_disabled (false);
                changed ();
            }
        }

        private void set_warning_disabled (bool value) {
            suppress_settings_changed = true;
            settings.set_boolean (SETTINGS_KEY, value);
            suppress_settings_changed = false;
        }

        private void on_settings_changed (string key) {
            if (key != SETTINGS_KEY || suppress_settings_changed
                || !pending_revert) {
                return;
            }
            if (!warning_disabled ()) {
                pending_revert = false;
            }
        }
    }
}