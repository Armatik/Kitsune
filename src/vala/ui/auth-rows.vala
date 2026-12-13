// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class AuthRows : Object {
        public Adw.ActionRow wide_row { get; private set; }
        public Adw.ActionRow narrow_row { get; private set; }
        public Adw.Avatar wide_avatar { get; private set; }
        public Adw.Avatar narrow_avatar { get; private set; }
        public Gtk.Button narrow_grid_button { get; private set; }
        public Adw.Avatar narrow_grid_avatar { get; private set; }
        public Gtk.Label narrow_grid_label { get; private set; }

        public signal void activated ();

        public AuthRows () {
            wide_avatar = new Adw.Avatar (28, "", true);
            wide_row = new Adw.ActionRow () { activatable = true };
            wide_row.add_css_class ("auth-row-bold");
            wide_row.add_prefix (wide_avatar);

            narrow_avatar = new Adw.Avatar (24, "", true);
            narrow_row = new Adw.ActionRow () { activatable = true };
            narrow_row.add_prefix (narrow_avatar);

            narrow_grid_avatar = new Adw.Avatar (24, "", true);
            narrow_grid_label = new Gtk.Label (_("Login")) {
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 12,
                css_classes = { "caption" }
            };
            var grid_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                halign = Gtk.Align.CENTER,
                valign = Gtk.Align.CENTER
            };
            grid_box.append (narrow_grid_avatar);
            grid_box.append (narrow_grid_label);
            narrow_grid_button = new Gtk.Button () {
                css_classes = { "flat", "sheet-grid-item" },
                child = grid_box
            };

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
            narrow_grid_avatar.set_text (user != null ? nick : "");
            narrow_grid_label.label = nick;
        }
    }
}
