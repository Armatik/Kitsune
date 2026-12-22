// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.CommentComposer : Gtk.Box {
    public signal void comment_created (Comment comment);
    internal signal void dismissed ();

    private const int MIN_HEIGHT = 42;
    private const int MAX_HEIGHT = 156;
    private const int SHORT_VIEWPORT = 210;
    private const string CSS = """
        .comment-composer textview, .comment-composer textview text { background: transparent; }
        .comment-composer:focus-within { outline: 2px solid @accent_color; outline-offset: -2px; }
        .comment-composer { transition: background-color 150ms ease-out; }
        .comment-composer.marked-spoiler { background-color: alpha(@accent_color, 0.11); }
        .comment-composer checkbutton:checked { color: @accent_color; }
        .comment-composer button.sending > label, .comment-composer button.sending > image { opacity: 0; }
        @keyframes comment-published {
            from { opacity: 0.4; background-color: alpha(@accent_color, 0.18); transform: translateY(4px); }
            to { opacity: 1; background-color: transparent; transform: translateY(0); }
        }
        .comment-published { animation: comment-published 360ms ease-out; border-radius: 8px; }
        .comment-reply-composer { background: alpha(currentColor, 0.06); border-radius: 10px; }
    """;
    private static bool css_registered;
    private Gtk.Box content;
    private Gtk.ScrolledWindow scroll;
    private uint resize_idle;
    private bool input_ready;
    private Gtk.Adjustment? outer_scroll;
    private uint reveal_tick;
    private int revealed_height;
    private ApiClient client;
    private int release_id;
    internal string? parent_id { get; private set; }
    private Gtk.TextView editor;
    private Gtk.Label placeholder;
    private Gtk.CheckButton spoiler;
    private Gtk.Revealer spoiler_hint;
    private Gtk.Button send_button;
    private bool narrow;
    private Gtk.Button? cancel_button;
    private Adw.Spinner sending;
    private Gtk.Label status_label;
    private Cancellable? request_cancellable;
    private bool closed;
    private bool disposed;
    private ulong offline_handler;
    private uint64 token_generation;

    public CommentComposer (ApiClient client, int release_id,
                            string? parent_id = null, string author = "") {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 6);
        this.client = client;
        token_generation = client.transport.token_generation;
        this.release_id = release_id;
        this.parent_id = parent_id;
        if (!css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (CSS);
            Gtk.StyleContext.add_provider_for_display (
                get_display (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }
        add_css_class ("comment-composer");
        add_css_class (parent_id == null ? "card" : "comment-reply-composer");
        content = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
            margin_top = 10, margin_bottom = 10, margin_start = 12, margin_end = 12
        };
        append (content);
        string title = parent_id == null ? _("Write a comment") : _("Reply to %s").printf (author);
        if (parent_id != null) {
            var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            header.append (new Gtk.Label (title) {
                hexpand = true, xalign = 0, wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR,
                lines = 2, ellipsize = Pango.EllipsizeMode.END, tooltip_text = title, css_classes = { "heading" }
            });
            cancel_button = new Gtk.Button.from_icon_name ("window-close-symbolic") {
                tooltip_text = _("Cancel reply"), css_classes = { "flat", "circular" }
            };
            cancel_button.clicked.connect (dismiss);
            header.append (cancel_button);
            content.append (header);
        }

        editor = new Gtk.TextView () {
            wrap_mode = Gtk.WrapMode.WORD_CHAR,
            accepts_tab = false,
            top_margin = 4, bottom_margin = 4, left_margin = 2, right_margin = 2
        };
        editor.update_property (Gtk.AccessibleProperty.LABEL, title);
        scroll = new Gtk.ScrolledWindow () {
            child = editor, hscrollbar_policy = Gtk.PolicyType.NEVER,
            min_content_height = MIN_HEIGHT
        };
        var field = new Gtk.Overlay () { child = scroll };
        placeholder = new Gtk.Label (_("Write a comment")) {
            can_target = false, xalign = 0, valign = Gtk.Align.START, margin_top = 4,
            margin_start = 2, ellipsize = Pango.EllipsizeMode.END, css_classes = { "dim-label" }
        };
        field.add_overlay (placeholder);
        content.append (field);

        status_label = new Gtk.Label ("") {
            visible = false, wrap = true, xalign = 0, wrap_mode = Pango.WrapMode.WORD_CHAR,
            css_classes = { "error" }
        };
        content.append (status_label);
        var controls = new Adw.WrapBox () { child_spacing = 8, line_spacing = 4 };
        spoiler = new Gtk.CheckButton.with_label (_("Spoiler"));
        controls.append (spoiler);
        var actions = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { hexpand = true };
        // Use the space between the checkbox and Send without contributing
        // a minimum width or another line to the mobile layout.
        var space = new Gtk.Overlay () { hexpand = true };
        spoiler_hint = new Gtk.Revealer () {
            can_target = false, transition_type = Gtk.RevealerTransitionType.CROSSFADE, transition_duration = 150,
            child = new Gtk.Label (_("Text will be hidden")) {
                ellipsize = Pango.EllipsizeMode.END, xalign = 0, css_classes = { "caption", "accent" }
            }
        };
        space.add_overlay (spoiler_hint);
        space.set_clip_overlay (spoiler_hint, true);
        actions.append (space);
        spoiler.toggled.connect (update_spoiler);

        sending = new Adw.Spinner () {
            visible = false, can_target = false, width_request = 18, height_request = 18,
            halign = Gtk.Align.CENTER, valign = Gtk.Align.CENTER
        };

        send_button = new Gtk.Button.with_label (parent_id == null ? _("Send") : _("Send reply")) {
            css_classes = { "suggested-action" }, tooltip_text = _("Send with Ctrl+Enter"), focus_on_click = false
        };
        send_button.clicked.connect (submit);
        var submit_overlay = new Gtk.Overlay () { child = send_button, valign = Gtk.Align.CENTER };
        submit_overlay.add_overlay (sending);
        actions.append (submit_overlay);
        controls.append (actions);
        content.append (controls);

        var keys = new Gtk.EventControllerKey () { propagation_phase = Gtk.PropagationPhase.CAPTURE };
        keys.key_pressed.connect (on_key_pressed);
        add_controller (keys);
        var focus = new Gtk.EventControllerFocus ();
        focus.enter.connect (watch_viewport);
        focus.leave.connect (unwatch_viewport);
        add_controller (focus);
        var editor_focus = new Gtk.EventControllerFocus ();
        editor_focus.enter.connect (on_editor_focus);
        editor.add_controller (editor_focus);
        editor.buffer.changed.connect (on_changed);
        scroll.vadjustment.changed.connect (queue_text_resize);
        editor.map.connect (on_editor_mapped);
        offline_handler = client.transport.notify["offline"].connect (update_sensitivity);
        on_changed ();
    }

    private void on_editor_mapped () {
        // Set hints once the text view has an input client. On Wayland this
        // lets GTK initialize text input before the first short-lived reply.
        editor.input_hints = Gtk.InputHints.SPELLCHECK | Gtk.InputHints.WORD_COMPLETION;
        queue_text_resize ();
    }

    private bool current_session () {
        var transport = client.transport;
        return !disposed && token_generation == transport.token_generation && !transport.account_pending &&
            transport.token != null && transport.token.length > 0;
    }

    private void update_spoiler () {
        spoiler_hint.reveal_child = spoiler.active && !narrow;
        if (spoiler.active) {
            add_css_class ("marked-spoiler");
        } else {
            remove_css_class ("marked-spoiler");
        }
    }

    public void set_narrow (bool narrow) {
        this.narrow = narrow;
        update_spoiler ();
        if (parent_id != null && send_button.icon_name == null) {
            send_button.label = narrow ? _("Send") : _("Send reply");
        }
    }

    public void set_closed (bool value) {
        closed = value;
        visible = !closed;
        update_sensitivity ();
    }

    internal void focus_editor () {
        editor.grab_focus ();
        queue_reveal ();
    }

    private void on_editor_focus () {
        // Tab can return from the controls without re-entering the
        // composer or changing the size of the text view.
        revealed_height = 0;
        queue_reveal ();
    }

    // A reply gets focus before its first allocation. Follow changes to
    // the outer page size (including the on-screen keyboard) and content
    // height while editing, without following the user's scroll position.
    private void watch_viewport () {
        var viewport = get_ancestor (typeof (Gtk.Viewport)) as Gtk.Viewport;
        if (viewport != null && viewport.scroll_to_focus && outer_scroll == null) {
            outer_scroll = viewport.vadjustment;
            outer_scroll.changed.connect (queue_reveal);
            queue_reveal ();
        }
    }

    private void unwatch_viewport () {
        if (outer_scroll != null) {
            outer_scroll.changed.disconnect (queue_reveal);
            outer_scroll = null;
            // The input method may hide after focus has already moved.
            queue_text_resize ();
        }
        if (reveal_tick != 0) {
            remove_tick_callback (reveal_tick);
            reveal_tick = 0;
        }
    }

    private void queue_reveal () {
        if (!disposed && outer_scroll != null && reveal_tick == 0) {
            queue_text_resize ();
            reveal_tick = add_tick_callback (reveal_composer);
        }
    }

    // A height change can hide the insertion point. Preserve normal
    // scrolling and text selection between changes.
    private void reveal_cursor () {
        int height = editor.get_height ();
        if (height == revealed_height) {
            return;
        }
        revealed_height = height;
        Gtk.TextIter cursor;
        Gdk.Rectangle line;
        editor.buffer.get_iter_at_mark (out cursor, editor.buffer.get_insert ());
        editor.get_iter_location (cursor, out line);
        int y = line.y + editor.top_margin;
        scroll.vadjustment.clamp_page (y, y + line.height);
    }

    private int top_inset () {
        var toolbar = get_ancestor (typeof (Adw.ToolbarView)) as Adw.ToolbarView;
        return toolbar != null && toolbar.extend_content_to_top_edge ? toolbar.top_bar_height : 0;
    }

    private static bool reveal_composer (Gtk.Widget widget, Gdk.FrameClock clock) {
        var composer = (CommentComposer) widget;
        composer.reveal_tick = 0;
        var viewport = widget.get_ancestor (typeof (Gtk.Viewport)) as Gtk.Viewport;
        var focus = widget.get_root ()?.get_focus ();
        if (viewport != null && focus != null && focus.is_ancestor (widget) && widget.get_height () > 0) {
            if (focus == composer.editor) {
                composer.reveal_cursor ();
            }
            int inset = composer.top_inset ();
            var target = widget.get_height () <= viewport.get_height () - inset ? widget : focus;
            Graphene.Rect bounds;
            if (target.compute_bounds (viewport.child, out bounds)) {
                // Override any focus animation targeting the previous layout.
                var adjustment = viewport.vadjustment;
                double top = bounds.origin.y - inset;
                double bottom = bounds.origin.y + bounds.size.height;
                if (target == composer.editor) {
                    // If the header does not fit, prefer the editable line
                    // and the controls below it over the reply heading.
                    Graphene.Rect all;
                    if (widget.compute_bounds (viewport.child, out all)) {
                        bottom = double.min (all.origin.y + all.size.height, top + adjustment.page_size);
                    }
                }
                adjustment.value = adjustment.value.clamp (double.min (top, bottom - adjustment.page_size), top);
            }
        }
        return Source.REMOVE;
    }

    private void dismiss () {
        if (request_cancellable == null && current_session ()) {
            dismissed ();
        }
    }

    private bool on_key_pressed (uint keyval, uint keycode, Gdk.ModifierType state) {
        var modifiers = state & Gtk.accelerator_get_default_mod_mask ();
        if (modifiers == 0 && keyval == Gdk.Key.Escape && parent_id != null) {
            dismiss ();
            return true;
        }
        if (get_root ()?.get_focus () == editor) {
            if (modifiers == Gdk.ModifierType.CONTROL_MASK &&
                (keyval == Gdk.Key.Return || keyval == Gdk.Key.KP_Enter)) {
                submit ();
                return true;
            }
            enable_input ();
        }
        return false;
    }

    // First focus can be followed by immediate dismissal before the input
    // method is ready. Start editing on layout or the first forwarded key.
    private void enable_input () {
        if (!input_ready) {
            input_ready = true;
            update_sensitivity ();
        }
    }

    // A TextView in a ScrolledWindow reports a natural height independent
    // of soft line breaks. Measure the final wrapped line after allocation.
    private void queue_text_resize () {
        if (!disposed && resize_idle == 0 && editor.get_mapped ()) {
            resize_idle = Idle.add (resize_text);
        }
    }

    private bool resize_text () {
        resize_idle = 0;
        if (!disposed && editor.get_mapped ()) {
            if (editor.get_height () > 0) {
                enable_input ();
            }
            Gtk.TextIter end;
            Gdk.Rectangle rect;
            editor.buffer.get_end_iter (out end);
            editor.get_iter_location (end, out rect);
            int padding = editor.top_margin + editor.bottom_margin;
            int limit = MAX_HEIGHT;
            update_compact_layout ();
            if (outer_scroll != null && outer_scroll.page_size > 0) {
                // In a short viewport keep one line for editing while
                // reserving space for the error and the retry action.
                int height = (int) outer_scroll.page_size - top_inset ();
                int available = height - (get_height () - scroll.get_height ());
                limit = available.clamp (rect.height + padding, MAX_HEIGHT);
            }
            scroll.min_content_height = int.min (limit, int.max (MIN_HEIGHT, rect.y + rect.height + padding));
        }
        return Source.REMOVE;
    }

    private void update_compact_layout () {
        bool short_view = outer_scroll != null && outer_scroll.page_size > 0 &&
            outer_scroll.page_size - top_inset () < SHORT_VIEWPORT;
        bool compact_error = short_view && status_label.visible;
        if (status_label.has_css_class ("caption") != compact_error) {
            content.margin_top = content.margin_bottom = compact_error ? 4 : 10;
            content.spacing = compact_error ? 2 : 6;
            if (compact_error) {
                status_label.add_css_class ("caption");
            } else {
                status_label.remove_css_class ("caption");
            }
        }
        bool icon_only = short_view && get_width () > 0 &&
            Adw.LengthUnit.SP.from_px (get_width (), get_settings ()) < 220;
        if (icon_only == (send_button.icon_name != null)) {
            return;
        }
        var title = parent_id == null || narrow ? _("Send") : _("Send reply");
        if (icon_only) {
            send_button.icon_name = "mail-send-symbolic";
            send_button.update_property (Gtk.AccessibleProperty.LABEL, title);
        } else {
            send_button.label = title;
            send_button.reset_property (Gtk.AccessibleProperty.LABEL);
        }
    }

    private void on_changed () {
        // Update the text view's adjustment before GTK snapshots the scrollbar.
        editor.queue_allocate ();
        queue_text_resize ();
        placeholder.visible = editor.buffer.get_char_count () == 0;
        status_label.visible = false;
        update_sensitivity ();
    }

    private void submit () {
        if (!current_session () || closed || request_cancellable != null || client.transport.offline) {
            return;
        }
        string message = editor.buffer.text;
        if (message.strip ().length == 0) {
            show_error (_("Comment cannot be empty"));
            return;
        }
        status_label.visible = false;
        // All controls except the editor will become insensitive.
        var focus = get_root ()?.get_focus ();
        if (focus != null && focus != editor && focus.is_ancestor (this)) {
            editor.grab_focus ();
        }
        var cancellable = new Cancellable ();
        request_cancellable = cancellable;
        update_sensitivity ();
        send (this, message, cancellable);
    }

    private static void send (CommentComposer composer, string message, Cancellable cancellable) {
        var reference = WeakRef (composer);
        composer.client.create_comment.begin (composer.release_id, message, composer.parent_id,
            composer.spoiler.active, cancellable, (source, result) => {
                var target = reference.get () as CommentComposer;
                if (target != null && target.request_cancellable == cancellable && target.current_session ()) {
                    target.finish_submit (result);
                }
            });
    }

    private void finish_submit (AsyncResult result) {
        request_cancellable = null;
        try {
            var comment = client.create_comment.end (result);
            editor.buffer.text = "";
            spoiler.active = false;
            update_sensitivity ();
            comment_created (comment);
        } catch (ApiError error) {
            update_sensitivity ();
            if (error.code != ApiError.CANCELLED) {
                show_error (_("Failed to post comment"));
            }
        }
    }

    private void show_error (string message) {
        status_label.label = message;
        status_label.visible = true;
        var fade = new Adw.TimedAnimation (status_label, 0, 1, 150,
            new Adw.PropertyAnimationTarget (status_label, "opacity"));
        fade.play ();
        queue_text_resize ();
        status_label.announce (message, Gtk.AccessibleAnnouncementPriority.MEDIUM);
    }

    private void update_sensitivity () {
        // Keep keyboard focus in the text view if the request fails.
        editor.sensitive = current_session () && !closed && !client.transport.offline;
        bool available = editor.sensitive && request_cancellable == null;
        editor.editable = input_ready && available;
        spoiler.sensitive = available;
        send_button.sensitive = available && editor.buffer.text.strip ().length > 0;
        sending.visible = request_cancellable != null;
        if (sending.visible) {
            send_button.add_css_class ("sending");
        } else {
            send_button.remove_css_class ("sending");
        }
        if (cancel_button != null) {
            cancel_button.sensitive = request_cancellable == null;
        }
    }

    public void cancel_pending () {
        if (request_cancellable != null) {
            request_cancellable.cancel ();
            request_cancellable = null;
            if (!disposed) {
                update_sensitivity ();
            }
        }
    }

    public override void dispose () {
        if (disposed) {
            return;
        }
        disposed = true;
        unwatch_viewport ();
        if (resize_idle != 0) {
            Source.remove (resize_idle);
            resize_idle = 0;
        }
        if (offline_handler != 0) {
            SignalHandler.disconnect (client.transport, offline_handler);
            offline_handler = 0;
        }
        cancel_pending ();
        base.dispose ();
    }
}
