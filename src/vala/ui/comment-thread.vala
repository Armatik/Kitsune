// SPDX-License-Identifier: GPL-3.0-or-later

// One list row per conversation keeps every reply and its pager together.
internal class Kitsune.CommentThread : Gtk.ListBoxRow {
    internal signal void load_requested ();
    internal Comment comment;
    internal string id { get { return comment.id; } }
    internal int remaining {
        get { return int.max (server_total, posted_total) - (int) replies.size (); }
    }
    private int server_total {
        get { return int.max (comment.replies_count, comment.replies.length); }
    }
    private int posted_total;
    private HashTable<string, bool> posted = new HashTable<string, bool> (str_hash, str_equal);
    internal string? next_cursor;
    internal Cancellable? request;
    private HashTable<string, bool> cursors = new HashTable<string, bool> (str_hash, str_equal);
    private HashTable<string, CommentRow> replies = new HashTable<string, CommentRow> (str_hash, str_equal);
    internal CommentRow header { get; private set; }
    private Gtk.Box group;
    private Gtk.Box? discussion;
    private Gtk.Box? messages;
    private Gtk.Button? toggle;
    private Gtk.Label? error;
    private Adw.Spinner? loading;
    private bool offline;
    private bool complete;

    internal CommentThread (Comment comment, CommentRow header) {
        Object (activatable: false, selectable: false);
        this.comment = comment;
        this.header = header;
        set_data<string> ("comment-id", comment.id);
        group = new Gtk.Box (Gtk.Orientation.VERTICAL, 10) {
            margin_top = 14, margin_bottom = 10, margin_start = 12, margin_end = 12
        };
        group.append (header);
        child = group;
    }

    private void ensure_discussion () {
        if (discussion != null) {
            return;
        }
        var branch = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 16) { margin_start = 18 };
        branch.append (new Gtk.Separator (Gtk.Orientation.VERTICAL));
        discussion = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) { hexpand = true };
        messages = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
        discussion.append (messages);
        branch.append (discussion);
        group.append (branch);
    }

    internal void update_header (Comment fresh, CommentRow row) {
        comment = fresh;
        if (row != header) {
            group.remove (header);
            header = row;
            group.prepend (row);
        }
    }

    internal void prepare_replies (HashTable<string, bool> seen) {
        // The first GET can still report the count from before our POST.
        // Confirm by ID and never evict a fetched reply to make room for a
        // locally posted one. A complete preview supersedes older data.
        foreach (var id in seen.get_keys ()) {
            posted.remove (id);
        }
        if (posted.size () == 0 || server_total >= posted_total) {
            posted_total = 0;
        }
        int confirmed = (int) replies.size () - (int) posted.size ();
        if (server_total == comment.replies.length || confirmed > server_total) {
            foreach (var id in replies.get_keys ()) {
                if (!seen.contains (id) && !posted.contains (id)) {
                    var removed = replies[id];
                    removed.cancel_pending ();
                    messages.remove (removed);
                    replies.remove (id);
                }
            }
        }
        if (toggle != null) {
            if (remaining <= 0) {
                if (request != null) {
                    request.cancel ();
                }
                finish_loading (false);
            } else if (request == null && !error.visible) {
                if (complete) {
                    cursors.remove_all ();
                    next_cursor = null;
                }
                complete = false;
                update_toggle ();
            }
            return;
        }
        if (remaining <= 0) {
            return;
        }
        ensure_discussion ();
        error = new Gtk.Label ("") {
            visible = false, xalign = 0, wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR,
            css_classes = { "error" }
        };
        discussion.append (error);
        var controls = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
        toggle = new Gtk.Button () {
            name = "comment-more-replies", css_classes = { "flat", "accent" }
        };
        update_toggle ();
        toggle.clicked.connect (toggle_replies);
        controls.append (toggle);
        loading = new Adw.Spinner () {
            visible = false, width_request = 20, height_request = 20, valign = Gtk.Align.CENTER
        };
        controls.append (loading);
        discussion.append (controls);
    }

    internal void set_closed (bool closed) {
        header.set_closed (closed);
        foreach (var row in replies.get_values ()) {
            row.set_closed (closed);
        }
    }

    internal void set_narrow (bool narrow) {
        header.set_narrow (narrow);
        foreach (var row in replies.get_values ()) {
            row.set_narrow (narrow);
        }
    }

    internal void set_offline (bool offline) {
        this.offline = offline;
        if (toggle != null) {
            update_toggle ();
        }
    }

    internal bool has_reply (string id) {
        return replies.contains (id);
    }

    internal void add_reply (string id, CommentRow row, bool created = false) {
        if (created) {
            posted[id] = true;
            posted_total = int.max (posted_total, server_total);
            if (posted_total < int.MAX) {
                posted_total++;
            }
        }
        ensure_discussion ();
        replies[id] = row;
        messages.append (row);
    }

    internal CommentRow? lookup_reply (string id) {
        return replies.lookup (id);
    }

    internal void place_reply (string id, CommentRow row, CommentRow? after) {
        ensure_discussion ();
        var old = replies.lookup (id);
        if (old != row) {
            if (old != null) {
                messages.remove (old);
            }
            replies[id] = row;
            messages.insert_child_after (row, after);
        } else if (row.get_prev_sibling () != after) {
            messages.reorder_child_after (row, after);
        }
    }

    private void update_toggle () {
        if (request != null) {
            toggle.sensitive = false;
            return;
        }
        toggle.visible = !complete || replies.size () > 0;
        toggle.sensitive = complete || !messages.visible || !offline;
        if (!messages.visible) {
            toggle.label = _("Show replies");
        } else if (complete) {
            toggle.label = _("Hide replies");
        } else if (error.visible) {
            toggle.label = _("Retry");
        } else {
            int count = remaining;
            toggle.label = ngettext ("%d more reply", "%d more replies", count).printf (count);
        }
    }

    private void toggle_replies () {
        if (messages.visible && !complete) {
            load_requested ();
        } else {
            messages.visible = !messages.visible;
            update_toggle ();
        }
    }

    internal void begin_loading () {
        request = new Cancellable ();
        error.visible = false;
        toggle.sensitive = false;
        loading.visible = true;
    }

    internal bool advance (string next) {
        if (cursors.contains (next)) {
            return false;
        }
        cursors[next] = true;
        next_cursor = next;
        return true;
    }

    internal void finish_loading (bool failed) {
        request = null;
        complete = !failed;
        loading.visible = false;
        error.visible = failed;
        update_toggle ();
        if (failed) {
            error.label = _("Failed to load replies");
            error.announce (error.label, Gtk.AccessibleAnnouncementPriority.MEDIUM);
        }
    }

    internal void cancel_pending () {
        if (request != null) {
            request.cancel ();
            request = null;
        }
        header.cancel_pending ();
        foreach (var row in replies.get_values ()) {
            row.cancel_pending ();
        }
    }
}
