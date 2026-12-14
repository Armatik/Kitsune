// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.CommentRow : Gtk.Box {
    public signal void reply_requested (Kitsune.CommentRow row, string parent_id, string author);

    private Kitsune.Comment comment;
    private Kitsune.ApiClient? client;
    private int release_id;
    private GLib.Cancellable avatar_cancellable = new GLib.Cancellable ();
    private GLib.Cancellable? like_cancellable = null;
    private Gtk.Label? message_label = null;
    private Gtk.Label? spoiler_label = null;
    private Gtk.Button? reveal_button = null;
    private Gtk.Button? like_button = null;
    private Gtk.Label? like_error = null;
    private bool like_in_flight = false;
    private bool disposed = false;

    public CommentRow (Kitsune.Comment comment, Kitsune.ImageLoader images,
                       Kitsune.ApiClient? client = null, int release_id = 0) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 6);
        this.comment = comment;
        this.client = client;
        this.release_id = release_id;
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

        bool authenticated = client != null && client.transport.token != null && client.transport.token.length > 0;
        if (!comment.is_tombstone && authenticated) {
            var actions = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            like_button = new Gtk.Button.with_label (like_text ()) {
                halign = Gtk.Align.START,
                css_classes = { "flat" }
            };
            like_button.clicked.connect (toggle_like);
            actions.append (like_button);
            var reply_button = new Gtk.Button.with_label (_("Reply")) {
                css_classes = { "flat" }
            };
            reply_button.clicked.connect (() => {
                if (!disposed) {
                    reply_requested (this, comment.id, comment.author.nickname);
                }
            });
            actions.append (reply_button);
            append (actions);
            like_error = new Gtk.Label ("") {
                visible = false,
                use_markup = false,
                css_classes = { "dim-label" }
            };
            append (like_error);
        }

        if (!comment.is_tombstone && comment.author.avatar_thumbnail != null) {
            load_avatar.begin (images, comment.author.avatar_thumbnail, avatar, avatar_cancellable);
        }
    }

    private string like_text () {
        return "%s %d".printf (comment.is_liked ? "♥" : "♡", comment.likes_count);
    }

    private void toggle_like () {
        if (disposed || like_in_flight || client == null) {
            return;
        }
        bool old_liked = comment.is_liked;
        int old_count = comment.likes_count;
        bool liked = !old_liked;
        comment.is_liked = liked;
        comment.likes_count = int.max (0, old_count + (liked ? 1 : -1));
        like_button.label = like_text ();
        like_button.sensitive = false;
        like_error.visible = false;
        like_in_flight = true;
        var cancellable = new GLib.Cancellable ();
        like_cancellable = cancellable;
        var row_ref = GLib.WeakRef (this);
        client.set_comment_liked.begin (release_id, comment.id, liked, cancellable, (source, result) => {
            var row = row_ref.get () as Kitsune.CommentRow;
            if (row == null || row.disposed) {
                return;
            }
            row.like_cancellable = null;
            try {
                row.client.set_comment_liked.end (result);
                row.like_in_flight = false;
                row.like_button.sensitive = true;
            } catch (Kitsune.ApiError error) {
                row.comment.is_liked = old_liked;
                row.comment.likes_count = old_count;
                row.like_button.label = row.like_text ();
                row.like_in_flight = false;
                row.like_button.sensitive = true;
                if (error.code != Kitsune.ApiError.CANCELLED) {
                    row.like_error.label = _("Failed to update like");
                    row.like_error.visible = true;
                }
            }
        });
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

    public void cancel_pending () {
        if (like_cancellable != null) {
            like_cancellable.cancel ();
            like_cancellable = null;
        }
    }

    public override void dispose () {
        if (disposed) {
            return;
        }
        disposed = true;
        avatar_cancellable.cancel ();
        cancel_pending ();
        base.dispose ();
    }
}
