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
    private ulong offline_handler;
    private uint64 token_generation;

    public CommentComposer (Kitsune.ApiClient client, int release_id,
                            string? parent_id = null, string author = "") {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 6);
        this.client = client;
        token_generation = client.transport.token_generation;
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
        offline_handler = client.transport.notify["offline"].connect (update_sensitivity);
        update_sensitivity ();
    }

    private bool current_session () {
        var transport = client.transport;
        return !disposed && token_generation == transport.token_generation && !transport.account_pending &&
            transport.token != null && transport.token.length > 0;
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
        if (!current_session () || closed || in_flight || client.transport.offline) {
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
        bool available = current_session () && !closed && !in_flight && !client.transport.offline;
        entry.sensitive = available;
        spoiler.sensitive = available;
        send_button.sensitive = available;
    }

    public void cancel_pending () {
        if (request_cancellable != null) {
            request_cancellable.cancel ();
            request_cancellable = null;
            in_flight = false;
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
        if (offline_handler != 0) {
            GLib.SignalHandler.disconnect (client.transport, offline_handler);
            offline_handler = 0;
        }
        cancel_pending ();
        base.dispose ();
    }
}
