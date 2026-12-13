// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class AuthRows : Object {
        public Adw.ActionRow wide_row { get; private set; }
        public Adw.ActionRow narrow_row { get; private set; }
        public Adw.Avatar wide_avatar { get; private set; }
        public Adw.Avatar narrow_avatar { get; private set; }

        public signal void activated ();

        public AuthRows () {
            wide_avatar = new Adw.Avatar (28, "", true);
            wide_row = new Adw.ActionRow () { activatable = true };
            wide_row.add_css_class ("auth-row-bold");
            wide_row.add_prefix (wide_avatar);

            narrow_avatar = new Adw.Avatar (28, "", true);
            narrow_row = new Adw.ActionRow () { activatable = true };
            narrow_row.add_css_class ("auth-row-bold");
            narrow_row.add_prefix (narrow_avatar);

            var reference = GLib.WeakRef (this);
            wide_row.activated.connect (() => {
                var target = reference.get () as AuthRows;
                if (target != null) {
                    target.activated ();
                }
            });
            narrow_row.activated.connect (() => {
                var target = reference.get () as AuthRows;
                if (target != null) {
                    target.activated ();
                }
            });
        }

        public void update (User? user, string sync_text) {
            string nick = user != null ? user.nickname : _("Login");
            string subtitle = user != null ? sync_text : "";
            wide_row.title = nick;
            wide_row.subtitle = subtitle;
            wide_avatar.set_text (user != null ? nick : "");
            narrow_row.title = nick;
            narrow_row.subtitle = subtitle;
            narrow_avatar.set_text (user != null ? nick : "");
        }
    }
}
