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

        // A response can arrive after a new account has taken ownership of
        // the same GTK tree. Bind a destructive action to the original owner.
        internal static void confirm_for_account (Gtk.Window? parent, SessionManager? session,
                                                  string title, string body, owned ConfirmCallback callback) {
            uint64 generation = session == null ? 0 : session.generation;
            var user = session?.user;
            bool signed_in = session != null && session.is_logged_in;
            confirm (parent, title, body, () => {
                // Initial token loading and profile validation can complete
                // without a new interactive login generation.
                if (session == null || (session.generation == generation && session.user == user &&
                                        session.is_logged_in == signed_in)) {
                    callback ();
                }
            });
        }

        internal static void confirm_logout (Gtk.Window? parent, SessionManager session) {
            confirm_for_account (parent, session, _("Log Out?"),
                _("Your watch progress, favorites and collections will be removed from this device. Anything not yet synced to the server will be lost."), () => {
                    session.logout.begin ();
                });
        }

        public static void confirm (Gtk.Window? parent, string title, string body,
                                    owned ConfirmCallback callback) {
            build (title, body, (owned) callback).present (parent);
        }
    }
}
