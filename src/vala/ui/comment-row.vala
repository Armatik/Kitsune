// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.CommentRow : Gtk.Box {
    private const string HEART = "net.armatik.Kitsune.heart-symbolic";
    private const string HEART_OUTLINE = "net.armatik.Kitsune.heart-outline-symbolic";

    public signal void reply_requested (Kitsune.CommentRow row, string parent_id, string author);

    private Comment comment;
    private string author;
    private ApiClient? client;
    private int release_id;
    private Cancellable avatar_cancellable = new Cancellable ();
    private Cancellable? like_cancellable;
    private Gtk.Box body;
    private Gtk.Label? timestamp;
    private DateTime? published;
    private Gtk.Label? message_label;
    private Gtk.Button? reveal_button;
    private Panel? spoiler_panel;
    private Panel? reply_panel;
    private Gtk.Button? like_button;
    private Adw.ButtonContent? like_content;
    private Gtk.Button? reply_button;
    private Gtk.Label? like_error;
    private bool disposed;
    private ulong offline_handler;
    private uint64 token_generation;

    public CommentRow (Comment comment, ImageLoader images, ApiClient? client = null,
                       int release_id = 0, bool reply = false) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 6);
        this.comment = comment;
        this.client = client;
        this.release_id = release_id;
        token_generation = client == null ? 0 : client.transport.token_generation;
        author = comment.author.nickname.strip () == "" ? _("Unknown author") : comment.author.nickname;
        var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, reply ? 8 : 12);
        var avatar = new Adw.Avatar (reply ? 28 : 36, author, true) {
            valign = Gtk.Align.START
        };
        line.append (avatar);
        body = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) { hexpand = true };
        line.append (body);
        append (line);

        var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        header.append (new Gtk.Label (author) {
            hexpand = true, xalign = 0, ellipsize = Pango.EllipsizeMode.END,
            tooltip_text = author, css_classes = { "heading" }
        });
        if (comment.created_at.length > 0) {
            var date = new DateTime.from_iso8601 (comment.created_at, null);
            if (date != null) {
                published = date.to_local ();
                timestamp = new Gtk.Label (published.format ("%x %H:%M")) {
                    tooltip_text = published.format ("%c"), css_classes = { "dim-label", "caption" }
                };
                header.append (timestamp);
            }
        }
        body.append (header);

        if (comment.is_tombstone || comment.is_spoiler_by_moderator) {
            body.append (new Gtk.Label (comment.is_tombstone ? _("Comment deleted") : _("Hidden by moderator")) {
                xalign = 0, wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR, css_classes = { "dim-label" }
            });
        } else if (comment.is_spoiler) {
            reveal_button = disclosure_button (_("Show spoiler"));
            reveal_button.clicked.connect (toggle_spoiler);
            body.append (reveal_button);
        } else {
            message_label = message_widget ();
            body.append (message_label);
        }
        if (!comment.is_tombstone && !comment.is_spoiler_by_moderator) {
            if (current_session ()) {
                build_actions ();
            } else if (comment.likes_count > 0) {
                var total = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
                    halign = Gtk.Align.START, css_classes = { "dim-label", "numeric" },
                    accessible_role = Gtk.AccessibleRole.LABEL
                };
                total.append (new Gtk.Image.from_icon_name (HEART_OUTLINE));
                total.append (new Gtk.Label (comment.likes_count.to_string ()));
                total.update_property (Gtk.AccessibleProperty.LABEL, like_total ());
                body.append (total);
            }
        }
        if (!comment.is_tombstone && comment.author.avatar_thumbnail != null) {
            load_avatar.begin (images, comment.author.avatar_thumbnail, avatar, avatar_cancellable);
        }
    }

    // Text edits and reactions keep the same reply editor and selection.
    internal bool update_if_compatible (Comment updated) {
        if (comment.status != updated.status ||
            comment.is_spoiler != updated.is_spoiler ||
            comment.is_spoiler_by_moderator != updated.is_spoiler_by_moderator ||
            comment.author.nickname != updated.author.nickname ||
            comment.author.avatar_thumbnail != updated.author.avatar_thumbnail ||
            comment.created_at != updated.created_at) {
            return false;
        }
        bool reactions_changed = comment.is_liked != updated.is_liked || comment.likes_count != updated.likes_count;
        if (reactions_changed && like_button == null) {
            return false;
        }
        if (message_label != null && comment.message != updated.message) {
            message_label.label = updated.message;
        }
        if (like_cancellable != null) {
            // Until the mutation settles, keep its optimistic values.
            comment.message = updated.message;
            return true;
        }
        comment = updated;
        if (reactions_changed) {
            render_like ();
        }
        return true;
    }

    internal static Gtk.Button disclosure_button (string text) {
        var button = new Gtk.Button.with_label (text) {
            halign = Gtk.Align.START, css_classes = { "flat", "accent" }
        };
        var label = button.child as Gtk.Label;
        if (label != null) {
            label.wrap = true;
            label.wrap_mode = Pango.WrapMode.WORD_CHAR;
            label.justify = Gtk.Justification.CENTER;
        }
        return button;
    }

    private Gtk.Label message_widget () {
        // Let Pango break long URLs without displaying inserted hyphens
        // or modifying the selectable text.
        var attrs = new Pango.AttrList ();
        attrs.insert (Pango.attr_insert_hyphens_new (false));
        var label = new Gtk.Label (comment.message) {
            attributes = attrs, xalign = 0, wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR,
            use_markup = false
        };
#if ANDROID
        // GtkLabel's selection drag otherwise consumes vertical swipes.
        var press = new Gtk.GestureLongPress ();
        press.pressed.connect (on_message_hold);
        label.add_controller (press);
#else
        label.selectable = true;
#endif
        return label;
    }

#if ANDROID
    private static void on_message_hold (Gtk.GestureLongPress gesture, double x, double y) {
        var label = (Gtk.Label) gesture.get_widget ();
        gesture.set_state (Gtk.EventSequenceState.CLAIMED);
        label.selectable = true;
        label.select_region (0, -1);
        var copy = new Gtk.Button.with_mnemonic (GLib.dgettext ("gtk40", "_Copy")) {
            css_classes = { "flat" }
        };
        copy.clicked.connect (copy_message);
        // Autohide dismisses on touch-down, before Android decides whether
        // this is a Back swipe. Wait for a completed outside tap instead.
        var menu = new Gtk.Popover () { child = copy, has_arrow = false, autohide = false };
        menu.set_pointing_to (Gdk.Rectangle () { x = (int) x, y = (int) y, width = 1, height = 1 });
        menu.set_parent (label);
        label.unmap.connect (menu.popdown);
        var outside = new Gtk.GestureClick () { propagation_phase = Gtk.PropagationPhase.CAPTURE };
        watch_outside_taps (outside, menu);
        ((Gtk.Widget) label.get_root ()).add_controller (outside);
        menu.closed.connect (() => {
            var root = outside.get_widget ();
            if (root != null) { root.remove_controller (outside); }
        });
        menu.closed.connect (on_copy_menu_closed);
        menu.popup ();
        copy.grab_focus ();
    }

    private static void watch_outside_taps (Gtk.GestureClick outside, Gtk.Popover menu) {
        var reference = GLib.WeakRef (menu);
        outside.pressed.connect ((gesture, n, px, py) => {
            var popup = reference.get () as Gtk.Popover;
            if (popup != null && gesture.get_current_event ().get_surface () != popup.get_surface ()) {
                gesture.set_state (Gtk.EventSequenceState.CLAIMED);
            }
        });
        outside.released.connect ((gesture, n, px, py) => {
            var popup = reference.get () as Gtk.Popover;
            if (popup != null && gesture.get_current_event ().get_surface () != popup.get_surface ()) {
                popup.popdown ();
            }
        });
    }

    private static void copy_message (Gtk.Button button) {
        var menu = button.get_ancestor (typeof (Gtk.Popover)) as Gtk.Popover;
        if (menu == null) { return; }
        var label = menu.get_parent () as Gtk.Label;
        if (label != null) {
            label.get_clipboard ().set_text (label.get_text ());
        }
        menu.popdown ();
    }

    private static void on_copy_menu_closed (Gtk.Popover menu) {
        var label = menu.get_parent () as Gtk.Label;
        if (label != null) {
            label.selectable = false;
            menu.unparent ();
        }
    }
#endif

    private void build_actions () {
        var actions = new Adw.WrapBox () { child_spacing = 4 };
        like_content = new Adw.ButtonContent ();
        like_button = new Gtk.Button () {
            child = like_content, css_classes = { "flat", "numeric" },
            accessible_role = Gtk.AccessibleRole.TOGGLE_BUTTON
        };
        render_like ();
        like_button.clicked.connect (toggle_like);
        actions.append (like_button);
        reply_button = new Gtk.Button.with_label (_("Reply")) { css_classes = { "flat" } };
        reply_button.clicked.connect (request_reply);
        actions.append (reply_button);
        body.append (actions);
        like_error = new Gtk.Label ("") {
            visible = false, xalign = 0, wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR,
            css_classes = { "error" }
        };
        body.append (like_error);
        offline_handler = client.transport.notify["offline"].connect (update_action_sensitivity);
        update_action_sensitivity ();
    }

    internal void set_narrow (bool narrow) {
        if (timestamp == null) {
            return;
        }
        if (!narrow) {
            timestamp.label = published.format ("%x %H:%M");
            return;
        }
        var now = new DateTime.now_local ();
        if (published.get_year () != now.get_year ()) {
            timestamp.label = published.format ("%x");
        } else if (published.get_day_of_year () == now.get_day_of_year ()) {
            timestamp.label = published.format ("%H:%M");
        } else {
#if ANDROID
            // Bionic does not provide localized month names for strftime.
            timestamp.label = published.format ("%d.%m");
#else
            timestamp.label = published.format ("%e %b").strip ();
#endif
        }
    }

    internal void set_closed (bool closed) {
        if (reply_button != null) {
            reply_button.visible = !closed;
        }
    }

    internal void focus_reply () {
        if (reply_button != null) {
            reply_button.grab_focus ();
        }
    }

    private bool current_session () {
        if (disposed || client == null) {
            return false;
        }
        var transport = client.transport;
        return token_generation == transport.token_generation && !transport.account_pending &&
            transport.token != null && transport.token.length > 0;
    }

    private void request_reply () {
        if (current_session () && reply_button.visible && !client.transport.offline) {
            reply_requested (this, comment.id, author);
        }
    }

    private void update_action_sensitivity () {
        bool available = current_session () && !client.transport.offline;
        like_button.sensitive = available && like_cancellable == null;
        reply_button.sensitive = available;
    }

    private string like_total () {
        return ngettext ("%d like", "%d likes", comment.likes_count).printf (comment.likes_count);
    }

    private void render_like () {
        bool liked = comment.is_liked;
        like_content.icon_name = liked ? HEART : HEART_OUTLINE;
        like_content.label = comment.likes_count.to_string ();
        like_button.tooltip_text = liked ? _("Remove like") : _("Like");
        like_button.update_property (Gtk.AccessibleProperty.LABEL,
            "%s, %s".printf (like_button.tooltip_text, like_total ()));
        like_button.update_state (Gtk.AccessibleState.PRESSED,
            liked ? Gtk.AccessibleTristate.TRUE : Gtk.AccessibleTristate.FALSE);
        if (liked) {
            like_button.add_css_class ("accent");
        } else {
            like_button.remove_css_class ("accent");
        }
    }

    private void toggle_like () {
        if (!current_session () || like_cancellable != null || client.transport.offline) {
            return;
        }
        bool old_liked = comment.is_liked;
        int old_count = comment.likes_count;
        comment.is_liked = !old_liked;
        comment.likes_count = (int) ((int64) old_count + (old_liked ? -1 : 1)).clamp (0, int.MAX);
        render_like ();
        like_button.sensitive = false;
        like_error.visible = false;
        var cancellable = new Cancellable ();
        like_cancellable = cancellable;
        send_like (this, cancellable, old_liked, old_count);
    }

    private static void send_like (CommentRow owner, Cancellable cancellable, bool old_liked, int old_count) {
        var row_ref = WeakRef (owner);
        owner.client.set_comment_liked.begin (owner.release_id, owner.comment.id, !old_liked,
            cancellable, (source, result) => {
            var row = row_ref.get () as CommentRow;
            if (row == null || !row.current_session () || row.like_cancellable != cancellable) {
                return;
            }
            row.like_cancellable = null;
            try {
                row.client.set_comment_liked.end (result);
            } catch (ApiError error) {
                row.comment.is_liked = old_liked;
                row.comment.likes_count = old_count;
                row.render_like ();
                if (error.code != ApiError.CANCELLED) {
                    row.like_error.label = _("Failed to update like");
                    row.like_error.visible = true;
                    row.like_error.announce (row.like_error.label, Gtk.AccessibleAnnouncementPriority.MEDIUM);
                }
            }
            row.update_action_sensitivity ();
        });
    }

    // Gtk.Revealer unmaps its child on the first frame at zero progress.
    // Instead clip a fully allocated editor, keeping its input and focus.
    private class Panel : Gtk.Widget {
        private Gtk.Widget? content;
        private Adw.TimedAnimation? animation;

        internal Panel () {
            overflow = Gtk.Overflow.HIDDEN;
            notify["opacity"].connect (queue_resize);
        }

        public override Gtk.SizeRequestMode get_request_mode () {
            return Gtk.SizeRequestMode.HEIGHT_FOR_WIDTH;
        }

        public override void measure (Gtk.Orientation direction, int for_size, out int minimum,
                                      out int natural, out int min_baseline, out int nat_baseline) {
            min_baseline = nat_baseline = -1;
            minimum = natural = 0;
            if (content == null || !content.visible) {
                return;
            }
            if (direction == Gtk.Orientation.HORIZONTAL && for_size >= 0) {
                for_size = opacity > 0 ? (int) Math.ceil (for_size / opacity) : -1;
            }
            content.measure (direction, for_size, out minimum, out natural, null, null);
            if (direction == Gtk.Orientation.VERTICAL) {
                minimum = (int) Math.ceil (minimum * opacity);
                natural = (int) Math.ceil (natural * opacity);
            }
        }

        public override void size_allocate (int width, int height, int baseline) {
            if (content != null && content.visible) {
                int minimum;
                content.measure (Gtk.Orientation.VERTICAL, width, out minimum, null, null, null);
                content.allocate (width, int.max (minimum, height), -1, null);
            }
        }

        private void clear () {
            if (animation != null) {
                animation.pause ();
                animation = null;
            }
            if (content != null) {
                content.unparent ();
                content = null;
            }
        }

        private void animate (double from, double to) {
            animation = new Adw.TimedAnimation (this, from, to, 190,
                new Adw.PropertyAnimationTarget (this, "opacity"));
            animation.done.connect (on_transition_done);
            animation.play ();
        }

        private void on_transition_done () {
            animation = null;
            if (opacity == 0) {
                finish_close ();
            }
        }

        private void finish_close () {
            visible = false;
            clear ();
        }

        internal void expand (Gtk.Widget widget) {
            clear ();
            content = widget;
            widget.set_parent (this);
            visible = true;
            animate (0, 1);
        }

        internal void collapse (bool animated) {
            // Detach the editable or selectable child immediately. Only
            // the immutable frame remains while the panel slides closed.
            if (!animated || !get_mapped () || get_height () == 0 || !get_settings ().gtk_enable_animations) {
                finish_close ();
                return;
            }
            var frame = new Gtk.WidgetPaintable (content).get_current_image ();
            int height = content.get_height ();
            clear ();
            content = new Gtk.Picture.for_paintable (frame) {
                height_request = height, can_target = false,
                accessible_role = Gtk.AccessibleRole.PRESENTATION
            };
            content.set_parent (this);
            animate (opacity, 0);
        }

        public override void dispose () {
            clear ();
            base.dispose ();
        }
    }

    internal void show_reply (CommentComposer draft) {
        if (reply_panel == null) {
            reply_panel = new Panel ();
            append (reply_panel);
        }
        reply_panel.expand (draft);
    }

    internal void remove_reply (bool animate) {
        reply_panel.collapse (animate);
    }

    private void toggle_spoiler () {
        if (message_label == null) {
            reveal_spoiler ();
        } else {
            spoiler_panel.collapse (true);
            message_label = null;
            reveal_button.label = _("Show spoiler");
        }
    }

    public void reveal_spoiler () {
        if (disposed || reveal_button == null || message_label != null) {
            return;
        }
        // Keep the content before the actions. Hidden text is absent from the accessible tree.
        message_label = message_widget ();
        if (spoiler_panel == null) {
            spoiler_panel = new Panel ();
            body.insert_child_after (spoiler_panel, reveal_button.get_prev_sibling ());
        }
        spoiler_panel.expand (message_label);
        reveal_button.label = _("Hide spoiler");
    }

    private static async void load_avatar (ImageLoader images, string url,
                                            Adw.Avatar avatar, Cancellable cancellable) {
        var avatar_ref = WeakRef (avatar);
        var texture = yield images.load_with (url, cancellable);
        var target = avatar_ref.get () as Adw.Avatar;
        if (target != null && texture != null && !cancellable.is_cancelled ()) {
            target.custom_image = texture;
        }
    }

    public void cancel_pending () {
        avatar_cancellable.cancel ();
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
        if (offline_handler != 0) {
            SignalHandler.disconnect (client.transport, offline_handler);
            offline_handler = 0;
        }
        cancel_pending ();
        base.dispose ();
    }
}
