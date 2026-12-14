// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.CommentRow : Gtk.Box {
    private Kitsune.Comment comment;
    private GLib.Cancellable avatar_cancellable = new GLib.Cancellable ();
    private Gtk.Label? message_label = null;
    private Gtk.Label? spoiler_label = null;
    private Gtk.Button? reveal_button = null;
    private bool disposed = false;

    public CommentRow (Kitsune.Comment comment, Kitsune.ImageLoader images) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 6);
        this.comment = comment;
        margin_top = 12;
        margin_bottom = 12;
        margin_start = 12;
        margin_end = 12;

        var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
        var avatar = new Adw.Avatar (40, comment.author.nickname, false) {
            valign = Gtk.Align.START
        };
        header.append (avatar);
        var author = new Gtk.Label (comment.author.nickname) {
            halign = Gtk.Align.START,
            hexpand = true,
            use_markup = false,
            css_classes = { "heading" }
        };
        header.append (author);
        append (header);

        if (comment.is_tombstone) {
            append (new Gtk.Label (_("Comment deleted")) {
                halign = Gtk.Align.START,
                use_markup = false,
                wrap = true,
                css_classes = { "dim-label" }
            });
        } else if (comment.is_spoiler) {
            spoiler_label = new Gtk.Label (comment.is_spoiler_by_moderator
                ? _("Hidden by moderator") : _("Spoiler")) {
                halign = Gtk.Align.START,
                use_markup = false,
                css_classes = { "dim-label" }
            };
            append (spoiler_label);
            if (!comment.is_spoiler_by_moderator) {
                reveal_button = new Gtk.Button.with_label (_("Show spoiler")) {
                    halign = Gtk.Align.START,
                    css_classes = { "flat" }
                };
                reveal_button.clicked.connect (reveal_spoiler);
                append (reveal_button);
            }
        } else {
            message_label = new Gtk.Label (comment.message) {
                halign = Gtk.Align.START,
                xalign = 0,
                use_markup = false,
                wrap = true,
                selectable = true
            };
            append (message_label);
        }

        if (!comment.is_tombstone && comment.author.avatar_thumbnail != null) {
            load_avatar.begin (images, comment.author.avatar_thumbnail, avatar, avatar_cancellable);
        }
    }

    public void reveal_spoiler () {
        if (disposed || !comment.is_spoiler || comment.is_spoiler_by_moderator ||
            message_label != null) {
            return;
        }
        if (spoiler_label != null) {
            remove (spoiler_label);
            spoiler_label = null;
        }
        if (reveal_button != null) {
            remove (reveal_button);
            reveal_button = null;
        }
        message_label = new Gtk.Label (comment.message) {
            halign = Gtk.Align.START,
            xalign = 0,
            use_markup = false,
            wrap = true,
            selectable = true
        };
        append (message_label);
    }

    private static async void load_avatar (Kitsune.ImageLoader images, string url,
                                            Adw.Avatar avatar, GLib.Cancellable cancellable) {
        var avatar_ref = GLib.WeakRef (avatar);
        var texture = yield images.load_with (url, cancellable);
        var target = avatar_ref.get () as Adw.Avatar;
        if (target != null && texture != null && !cancellable.is_cancelled ()) {
            target.custom_image = texture;
        }
    }

    public override void dispose () {
        if (disposed) {
            return;
        }
        disposed = true;
        avatar_cancellable.cancel ();
        base.dispose ();
    }
}
