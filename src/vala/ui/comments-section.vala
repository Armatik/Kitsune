// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.CommentsSection : Gtk.Box {
    private Kitsune.ApiClient client;
    private int release_id;
    private Kitsune.ImageLoader images;
    private Gtk.ListBox list;
    private Adw.Spinner spinner;
    private Gtk.Box status_box;
    private Gtk.Label status_label;
    private Gtk.Button retry_button;
    private Gtk.Button more_button;
    private Adw.EntryRow composer;
    private Gtk.Label closed_label;
    private GLib.Cancellable? request_cancellable = null;
    private GLib.GenericArray<GLib.Cancellable> reply_cancellables = new GLib.GenericArray<GLib.Cancellable> ();
    private string? next_cursor = null;
    private bool has_more = false;
    private bool loading_more = false;
    private bool closed = false;
    private bool disposed = false;
    private uint generation = 0;
    private GLib.GenericArray<Kitsune.Comment> roots = new GLib.GenericArray<Kitsune.Comment> ();
    private GLib.HashTable<string, bool> rendered_roots = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
    private GLib.HashTable<string, bool> consumed_cursors = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
    private GLib.HashTable<string, int> embedded_counts = new GLib.HashTable<string, int> (GLib.str_hash, GLib.str_equal);
    private GLib.HashTable<string, GLib.HashTable<string, bool>> rendered_replies =
        new GLib.HashTable<string, GLib.HashTable<string, bool>> (GLib.str_hash, GLib.str_equal);

    public CommentsSection (Kitsune.ApiClient client, int release_id,
                            Kitsune.ImageLoader images) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 12);
        this.client = client;
        this.release_id = release_id;
        this.images = images;
        margin_top = 12;
        margin_bottom = 12;

        composer = new Adw.EntryRow () {
            title = _("Write a comment")
        };
        var composer_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE
        };
        composer_list.append (composer);
        append (composer_list);
        closed_label = new Gtk.Label (_("Comments are closed")) {
            visible = false,
            use_markup = false,
            css_classes = { "dim-label" }
        };
        append (closed_label);
        spinner = new Adw.Spinner () {
            halign = Gtk.Align.CENTER,
            visible = false
        };
        append (spinner);
        status_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            halign = Gtk.Align.CENTER,
            visible = false
        };
        status_label = new Gtk.Label ("") {
            use_markup = false,
            css_classes = { "dim-label" }
        };
        status_box.append (status_label);
        retry_button = new Gtk.Button.with_label (_("Retry")) {
            halign = Gtk.Align.CENTER,
            css_classes = { "pill" }
        };
        retry_button.clicked.connect (refresh);
        append (status_box);
        list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            show_separators = true,
            visible = false,
            css_classes = { "boxed-list" }
        };
        append (list);
        more_button = new Gtk.Button.with_label (_("Load more")) {
            halign = Gtk.Align.CENTER,
            visible = false,
            css_classes = { "pill" }
        };
        more_button.clicked.connect (load_more);
        append (more_button);
        refresh ();
    }

    public void refresh () {
        if (disposed) {
            return;
        }
        cancel_request ();
        roots.remove_range (0, roots.length);
        rendered_roots.remove_all ();
        consumed_cursors.remove_all ();
        embedded_counts.remove_all ();
        rendered_replies.remove_all ();
        clear_list ();
        next_cursor = null;
        has_more = false;
        loading_more = false;
        more_button.visible = false;
        retry_button.visible = false;
        if (retry_button.get_parent () != null) {
            status_box.remove (retry_button);
        }
        status_box.visible = false;
        list.visible = false;
        spinner.visible = true;
        request_page (null);
    }

    public void set_narrow (bool narrow) {
        if (narrow) {
            add_css_class ("narrow");
        } else {
            remove_css_class ("narrow");
        }
        composer.margin_start = narrow ? 0 : 12;
        composer.margin_end = narrow ? 0 : 12;
    }

    public void set_closed (bool value) {
        closed = value;
        closed_label.visible = closed;
        composer.sensitive = !closed;
    }

    private void load_more () {
        if (disposed || loading_more || !has_more || next_cursor == null ||
            consumed_cursors.contains (next_cursor)) {
            return;
        }
        consumed_cursors.set (next_cursor, true);
        loading_more = true;
        more_button.sensitive = false;
        request_page (next_cursor);
    }

    private void request_page (string? cursor) {
        var request_id = generation;
        var cancellable = new GLib.Cancellable ();
        request_cancellable = cancellable;
        var section_ref = GLib.WeakRef (this);
        client.get_release_comments.begin (release_id, 5, cursor, cancellable, (source, result) => {
            var section = section_ref.get () as Kitsune.CommentsSection;
            if (section == null) {
                return;
            }
            section.finish_page (request_id, result);
        });
    }

    private void finish_page (uint request_id, GLib.AsyncResult result) {
        if (disposed || request_id != generation) {
            return;
        }
        try {
            var page = client.get_release_comments.end (result);
            if (disposed || request_id != generation) {
                return;
            }
            request_cancellable = null;
            spinner.visible = false;
            bool appending = loading_more;
            loading_more = false;
            foreach (var comment in page.comments) {
                if (rendered_roots.contains (comment.id)) {
                    continue;
                }
                rendered_roots.set (comment.id, true);
                roots.add (comment);
                append_comment (comment);
            }
            next_cursor = page.next_cursor;
            has_more = page.has_more && next_cursor != null && !consumed_cursors.contains (next_cursor);
            more_button.visible = has_more;
            more_button.sensitive = has_more;
            list.visible = roots.length > 0;
            if (roots.length == 0) {
                show_status (_("No comments yet"), false);
            } else {
                status_box.visible = false;
            }
            if (!appending) {
                retry_button.visible = false;
            }
        } catch (GLib.Error error) {
            if (disposed || request_id != generation) {
                return;
            }
            request_cancellable = null;
            loading_more = false;
            spinner.visible = false;
            more_button.sensitive = has_more;
            show_status (_("Failed to load comments"), true);
        }
    }

    private void append_comment (Kitsune.Comment comment) {
        append_root_row (comment);
        int embedded = int.min (3, comment.replies.length);
        embedded_counts.set (comment.id, embedded);
        var reply_ids = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
        rendered_replies.set (comment.id, reply_ids);
        for (int index = 0; index < embedded; index++) {
            reply_ids.set (comment.replies[index].id, true);
            append_reply_row (comment.replies[index]);
        }
        if (comment.replies_count > embedded) {
            var row = find_root_row (comment.id);
            var button = new Gtk.Button.with_label (_("Show replies")) {
                halign = Gtk.Align.START,
                css_classes = { "flat" }
            };
            var section_ref = GLib.WeakRef (this);
            string id = comment.id;
            button.clicked.connect (() => {
                var section = section_ref.get () as Kitsune.CommentsSection;
                if (section != null) {
                    section.load_replies (id, button);
                }
            });
            row.append (button);
        }
    }

    private void append_root_row (Kitsune.Comment comment) {
        var content = new Kitsune.CommentRow (comment, images);
        content.set_data<string> ("comment-id", comment.id);
        var row = new Gtk.ListBoxRow () {
            activatable = false,
            selectable = false,
            child = content
        };
        row.set_data<string> ("comment-id", comment.id);
        list.append (row);
    }

    private void append_reply_row (Kitsune.Comment reply, int position = -1) {
        var content = new Kitsune.CommentRow (reply, images) {
            margin_start = 44
        };
        var avatars = find_avatar (content);
        if (avatars != null) {
            avatars.size = 30;
        }
        var row = new Gtk.ListBoxRow () {
            activatable = false,
            selectable = false,
            child = content
        };
        if (position < 0) {
            list.append (row);
        } else {
            list.insert (row, position);
        }
    }

    private void load_replies (string id, Gtk.Button button) {
        if (disposed) {
            return;
        }
        button.sensitive = false;
        var request_id = generation;
        var cancellable = new GLib.Cancellable ();
        reply_cancellables.add (cancellable);
        var section_ref = GLib.WeakRef (this);
        var button_ref = GLib.WeakRef (button);
        client.get_comment_replies.begin (release_id, id, 50, null, cancellable, (source, result) => {
            var section = section_ref.get () as Kitsune.CommentsSection;
            if (section == null || section.disposed || request_id != section.generation) {
                return;
            }
            try {
                var page = client.get_comment_replies.end (result);
                var target = button_ref.get () as Gtk.Button;
                if (target != null && target.get_parent () is Gtk.Box) {
                    var parent = target.get_parent () as Gtk.Box;
                    parent.remove (target);
                }
                var root_row = section.find_root_list_row (id);
                if (root_row != null) {
                    int position = root_row.get_index () + section.embedded_counts.get (id) + 1;
                    var reply_ids = section.rendered_replies.get (id);
                    foreach (var reply in page.comments) {
                        if (reply_ids.contains (reply.id)) {
                            continue;
                        }
                        reply_ids.set (reply.id, true);
                        section.append_reply_row (reply, position++);
                    }
                }
            } catch (GLib.Error error) {
                var target = button_ref.get () as Gtk.Button;
                if (target != null) {
                    target.sensitive = true;
                }
            }
            section.reply_cancellables.remove (cancellable);
        });
    }

    private Kitsune.CommentRow? find_root_row (string id) {
        for (var row = list.get_first_child (); row != null; row = row.get_next_sibling ()) {
            if (row.get_data<string> ("comment-id") == id) {
                var list_row = row as Gtk.ListBoxRow;
                return list_row.child as Kitsune.CommentRow;
            }
        }
        return null;
    }

    private Gtk.ListBoxRow? find_root_list_row (string id) {
        for (var row = list.get_first_child (); row != null; row = row.get_next_sibling ()) {
            if (row.get_data<string> ("comment-id") == id) {
                return row as Gtk.ListBoxRow;
            }
        }
        return null;
    }

    private static Adw.Avatar? find_avatar (Gtk.Widget root) {
        for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
            var avatar = child as Adw.Avatar;
            if (avatar != null) {
                return avatar;
            }
            var found = find_avatar (child);
            if (found != null) {
                return found;
            }
        }
        return null;
    }

    private void show_status (string text, bool retry) {
        status_label.label = text;
        if (retry && retry_button.get_parent () == null) {
            status_box.append (retry_button);
        } else if (!retry && retry_button.get_parent () != null) {
            status_box.remove (retry_button);
        }
        status_box.visible = true;
    }

    private void clear_list () {
        while (true) {
            var row = list.get_first_child () as Gtk.ListBoxRow;
            if (row == null) {
                break;
            }
            list.remove (row);
        }
    }

    private void cancel_request () {
        generation++;
        if (request_cancellable != null) {
            request_cancellable.cancel ();
            request_cancellable = null;
        }
        for (int index = 0; index < reply_cancellables.length; index++) {
            reply_cancellables.get (index).cancel ();
        }
        reply_cancellables.remove_range (0, reply_cancellables.length);
    }

    public override void dispose () {
        if (disposed) {
            return;
        }
        disposed = true;
        cancel_request ();
        base.dispose ();
    }
}
