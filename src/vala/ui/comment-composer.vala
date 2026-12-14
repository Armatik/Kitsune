// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.CommentComposer : Gtk.Box {
    public signal void comment_created (Kitsune.Comment comment);

    private Kitsune.ApiClient client;
    private int release_id;
    private string? parent_id;
    private Adw.EntryRow entry;
    private Gtk.CheckButton spoiler;
    private Gtk.Button send_button;
    private Gtk.Label status_label;
    private GLib.Cancellable? request_cancellable = null;
    private bool in_flight = false;
    private bool closed = false;
    private bool disposed = false;

    public CommentComposer (Kitsune.ApiClient client, int release_id,
                            string? parent_id = null, string author = "") {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 6);
        this.client = client;
        this.release_id = release_id;
        this.parent_id = parent_id;
        entry = new Adw.EntryRow () {
            title = parent_id == null ? _("Write a comment") : _("Reply to %s").printf (author)
        };
        var entry_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE
        };
        entry_list.append (entry);
        append (entry_list);
        var controls = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        spoiler = new Gtk.CheckButton.with_label (_("Spoiler"));
        controls.append (spoiler);
        send_button = new Gtk.Button.with_label (parent_id == null ? _("Send") : _("Send reply")) {
            halign = Gtk.Align.END,
            hexpand = true,
            css_classes = { "suggested-action", "pill" }
        };
        send_button.clicked.connect (submit);
        controls.append (send_button);
        append (controls);
        status_label = new Gtk.Label ("") {
            visible = false,
            use_markup = false,
            wrap = true,
            css_classes = { "dim-label" }
        };
        append (status_label);
    }

    public void set_narrow (bool narrow) {
        margin_start = narrow ? 0 : 12;
        margin_end = narrow ? 0 : 12;
    }

    public void set_closed (bool value) {
        closed = value;
        update_sensitivity ();
    }

    private void submit () {
        if (disposed || closed || in_flight) {
            return;
        }
        string message = entry.text;
        if (message.strip ().length == 0) {
            show_error (_("Comment cannot be empty"));
            return;
        }
        status_label.visible = false;
        in_flight = true;
        update_sensitivity ();
        var cancellable = new GLib.Cancellable ();
        request_cancellable = cancellable;
        var composer_ref = GLib.WeakRef (this);
        client.create_comment.begin (release_id, message, parent_id, spoiler.active,
            cancellable, (source, result) => {
                var composer = composer_ref.get () as Kitsune.CommentComposer;
                if (composer != null) {
                    composer.finish_submit (result);
                }
            });
    }

    private void finish_submit (GLib.AsyncResult result) {
        if (disposed) {
            return;
        }
        request_cancellable = null;
        try {
            var comment = client.create_comment.end (result);
            if (disposed) {
                return;
            }
            in_flight = false;
            update_sensitivity ();
            entry.text = "";
            spoiler.active = false;
            comment_created (comment);
        } catch (Kitsune.ApiError error) {
            in_flight = false;
            update_sensitivity ();
            if (error.code != Kitsune.ApiError.CANCELLED) {
                show_error (_("Failed to post comment"));
            }
        }
    }

    private void show_error (string message) {
        status_label.label = message;
        status_label.visible = true;
    }

    private void update_sensitivity () {
        entry.sensitive = !closed && !in_flight;
        spoiler.sensitive = !closed && !in_flight;
        send_button.sensitive = !closed && !in_flight;
    }

    public void cancel_pending () {
        if (request_cancellable != null) {
            request_cancellable.cancel ();
            request_cancellable = null;
        }
    }

    public override void dispose () {
        if (disposed) {
            return;
        }
        disposed = true;
        cancel_pending ();
        base.dispose ();
    }
}
