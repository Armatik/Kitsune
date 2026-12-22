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

        private ImageLoader image_loader;
        private uint avatar_generation = 0;
        private int avatar_uid;
        private string? avatar_url;
        private GLib.Cancellable? avatar_cancellable = null;

        public signal void activated ();

        public AuthRows (ImageLoader image_loader) {
            this.image_loader = image_loader;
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
            narrow_row.title = nick;
            narrow_row.subtitle = subtitle;
            narrow_grid_label.label = nick;

            var avatars = new Adw.Avatar[] { wide_avatar, narrow_avatar, narrow_grid_avatar };
            foreach (var avatar in avatars) {
                avatar.set_text (user != null ? nick : "");
            }
            if (user != null && user.id == avatar_uid && user.avatar == avatar_url &&
                wide_avatar.custom_image != null) {
                return;
            }
            avatar_uid = user == null ? 0 : user.id;
            avatar_url = user == null ? null : user.avatar;
            uint generation = ++avatar_generation;
            if (avatar_cancellable != null) {
                avatar_cancellable.cancel ();
            }
            avatar_cancellable = null;
            foreach (var avatar in avatars) {
                avatar.custom_image = null;
            }
            if (user != null && user.avatar != null && user.avatar.length > 0) {
                var cancellable = new GLib.Cancellable ();
                avatar_cancellable = cancellable;
                foreach (var avatar in avatars) {
                    load_avatar (image_loader, user.id, user.avatar, cancellable, avatar, generation, this);
                }
            }
        }

        private static void load_avatar (ImageLoader loader, int uid, string url, GLib.Cancellable cancellable,
                                         Adw.Avatar avatar, uint generation, AuthRows owner) {
            var owner_ref = GLib.WeakRef (owner);
            var avatar_ref = GLib.WeakRef (avatar);
            loader.load_profile_avatar.begin (uid, url, cancellable, (source, result) => {
                var texture = loader.load_profile_avatar.end (result);
                var current_owner = owner_ref.get () as AuthRows;
                var target = avatar_ref.get () as Adw.Avatar;
                if (texture != null && current_owner != null && target != null &&
                    generation == current_owner.avatar_generation && !cancellable.is_cancelled ()) {
                    target.custom_image = texture;
                }
            });
        }

        public override void dispose () {
            avatar_generation++;
            if (avatar_cancellable != null) {
                avatar_cancellable.cancel ();
                avatar_cancellable = null;
            }
            base.dispose ();
        }
    }
}
