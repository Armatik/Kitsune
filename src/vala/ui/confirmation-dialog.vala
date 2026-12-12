// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public delegate void ConfirmCallback ();

    // One shared destructive confirmation: a single Adw.AlertDialog with a
    // Cancel response and a destructive Confirm response. The callback fires
    // exactly once, only on confirm.
    public class ConfirmationDialog : Object {
        // Build the dialog without presenting it; tests drive the response
        // path directly through dialog.response().
        public static Adw.AlertDialog build (string title, string body,
                                             owned ConfirmCallback callback) {
            var dialog = new Adw.AlertDialog (title, body);
            dialog.add_response ("cancel", _ ("Cancel"));
            dialog.add_response ("confirm", _ ("Confirm"));
            dialog.set_response_appearance ("confirm", Adw.ResponseAppearance.DESTRUCTIVE);
            dialog.set_default_response ("cancel");
            dialog.set_close_response ("cancel");
            bool fired = false;
            dialog.response.connect ((response) => {
                if (response == "confirm" && !fired) {
                    fired = true;
                    callback ();
                }
            });
            return dialog;
        }

        public static void confirm (Gtk.Window? parent, string title, string body,
                                    owned ConfirmCallback callback) {
            build (title, body, (owned) callback).present (parent);
        }
    }
}
