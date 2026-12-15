// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.CommentsSection : Gtk.Box {
    public signal void comments_count_changed (int count);

    private Kitsune.ApiClient client;
    private int release_id;
    private Kitsune.ImageLoader images;
    private Gtk.ListBox list;
    private Adw.Spinner spinner;
    private Gtk.Box status_box;
    private Gtk.Label status_label;
    private Gtk.Button retry_button;
    private Gtk.Button more_button;
    private Kitsune.CommentComposer? composer;
    private Kitsune.CommentComposer? reply_composer = null;
    private Gtk.Label closed_label;
    private GLib.Cancellable? request_cancellable = null;
    private GLib.GenericArray<GLib.Cancellable> reply_cancellables = new GLib.GenericArray<GLib.Cancellable> ();
    private string? next_cursor = null;
    private bool has_more = false;
    private bool loading_more = false;
    private bool reconciling = false;
    private bool closed = false;
    private bool disposed = false;
    private uint generation = 0;
    private GLib.GenericArray<Kitsune.Comment> roots = new GLib.GenericArray<Kitsune.Comment> ();
    private GLib.HashTable<string, bool> rendered_roots = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
    private GLib.HashTable<string, bool> consumed_cursors = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
    private GLib.HashTable<string, int> embedded_counts = new GLib.HashTable<string, int> (GLib.str_hash, GLib.str_equal);
    private GLib.HashTable<string, GLib.HashTable<string, bool>> rendered_replies =
        new GLib.HashTable<string, GLib.HashTable<string, bool>> (GLib.str_hash, GLib.str_equal);
    private GLib.HashTable<string, bool> optimistic_roots = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
    private GLib.HashTable<string, bool> paged_roots = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
    private bool has_loaded_later_pages = false;
    private GLib.HashTable<string, GLib.GenericArray<Kitsune.Comment>> optimistic_replies =
        new GLib.HashTable<string, GLib.GenericArray<Kitsune.Comment>> (GLib.str_hash, GLib.str_equal);

    public CommentsSection (Kitsune.ApiClient client, int release_id,
                            Kitsune.ImageLoader images) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 12);
        this.client = client;
        this.release_id = release_id;
        this.images = images;
        margin_top = 12;
        margin_bottom = 12;

        bool authenticated = client.transport.token != null && client.transport.token.length > 0;
        if (authenticated) {
            composer = new Kitsune.CommentComposer (client, release_id);
            connect_composer (composer);
            append (composer);
        } else {
            composer = null;
            append (new Gtk.Label (_("Sign in to comment")) {
                use_markup = false,
                css_classes = { "dim-label" }
            });
        }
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
        optimistic_roots.remove_all ();
        paged_roots.remove_all ();
        has_loaded_later_pages = false;
        optimistic_replies.remove_all ();
        reconciling = false;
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

    private void reconcile_first_page () {
        if (disposed) {
            return;
        }
        cancel_request ();
        loading_more = false;
        reconciling = true;
        more_button.sensitive = false;
        retry_button.visible = false;
        spinner.visible = true;
        request_page (null);
    }

    public void set_narrow (bool narrow) {
        if (narrow) {
            add_css_class ("narrow");
        } else {
            remove_css_class ("narrow");
        }
        if (composer != null) {
            composer.set_narrow (narrow);
        }
    }

    public void set_closed (bool value) {
        closed = value;
        closed_label.visible = closed;
        if (composer != null) {
            composer.set_closed (closed);
        }
        if (reply_composer != null) {
            reply_composer.set_closed (closed);
        }
    }

    private void connect_composer (Kitsune.CommentComposer composer) {
        var section_ref = GLib.WeakRef (this);
        composer.comment_created.connect ((comment) => {
            var section = section_ref.get () as Kitsune.CommentsSection;
            if (section != null && !section.disposed) {
                section.insert_created_comment (comment);
                section.reconcile_first_page ();
            }
        });
    }

    private void show_reply_composer (Kitsune.CommentRow row, string parent_id, string author) {
        if (disposed || closed) {
            return;
        }
        if (reply_composer != null && reply_composer.get_parent () != null) {
            var old_parent = reply_composer.get_parent () as Gtk.Box;
            old_parent.remove (reply_composer);
        }
        reply_composer = new Kitsune.CommentComposer (client, release_id, parent_id, author);
        reply_composer.set_closed (closed);
        connect_composer (reply_composer);
        row.append (reply_composer);
    }

    private void insert_created_comment (Kitsune.Comment comment) {
        if (comment.parent_id == null) {
            if (!rendered_roots.contains (comment.id)) {
                rendered_roots.set (comment.id, true);
                optimistic_roots.set (comment.id, true);
                roots.insert (0, comment);
                prepend_root_row (comment);
                rendered_replies.set (comment.id, new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal));
                embedded_counts.set (comment.id, 0);
            }
            list.visible = true;
            status_box.visible = false;
            return;
        }
        var root_row = find_root_list_row (comment.parent_id);
        var reply_ids = rendered_replies.get (comment.parent_id);
        if (root_row != null && reply_ids != null && !reply_ids.contains (comment.id)) {
            var pending = optimistic_replies.get (comment.parent_id);
            if (pending == null) {
                pending = new GLib.GenericArray<Kitsune.Comment> ();
                optimistic_replies.set (comment.parent_id, pending);
            }
            pending.add (comment);
            int embedded = embedded_counts.get (comment.parent_id) + 1;
            embedded_counts.set (comment.parent_id, embedded);
            reply_ids.set (comment.id, true);
            append_reply_row (comment, root_row.get_index () + embedded);
        }
    }

    private void load_more () {
        if (disposed || reconciling || loading_more || !has_more || next_cursor == null ||
            consumed_cursors.contains (next_cursor)) {
            return;
        }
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
            comments_count_changed (page.comments_count);
            request_cancellable = null;
            spinner.visible = false;
            bool appending = loading_more;
            bool preserve_pagination = reconciling && has_loaded_later_pages;
            loading_more = false;
            if (appending) {
                has_loaded_later_pages = true;
                if (next_cursor != null) {
                    consumed_cursors.set (next_cursor, true);
                }
            }
            if (reconciling) {
                reconciling = false;
                apply_first_page (page);
            } else {
                foreach (var comment in page.comments) {
                    if (rendered_roots.contains (comment.id)) {
                        continue;
                    }
                    rendered_roots.set (comment.id, true);
                    roots.add (comment);
                    if (appending) {
                        paged_roots.set (comment.id, true);
                    }
                    append_comment (comment);
                }
            }
            if (!preserve_pagination) {
                next_cursor = page.next_cursor;
                has_more = page.has_more && next_cursor != null && !consumed_cursors.contains (next_cursor);
            }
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
            reconciling = false;
            spinner.visible = false;
            more_button.sensitive = has_more;
            show_status (_("Failed to load comments"), true);
        }
    }

    private void apply_first_page (Kitsune.CommentPage page) {
        var merged = new GLib.GenericArray<Kitsune.Comment> ();
        var server_ids = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
        foreach (var comment in page.comments) {
            if (server_ids.contains (comment.id)) {
                continue;
            }
            server_ids.set (comment.id, true);
            merged.add (with_optimistic_replies (comment));
        }
        for (int index = 0; index < roots.length; index++) {
            var comment = roots.get (index);
            if ((optimistic_roots.contains (comment.id) || paged_roots.contains (comment.id)) &&
                !server_ids.contains (comment.id)) {
                merged.add (with_optimistic_replies (comment));
            }
        }

        roots.remove_range (0, roots.length);
        rendered_roots.remove_all ();
        embedded_counts.remove_all ();
        rendered_replies.remove_all ();
        clear_list ();
        for (int index = 0; index < merged.length; index++) {
            var comment = merged.get (index);
            rendered_roots.set (comment.id, true);
            roots.add (comment);
            append_comment (comment);
        }
    }

    private Kitsune.Comment with_optimistic_replies (Kitsune.Comment comment) {
        var pending = optimistic_replies.get (comment.id);
        if (pending == null) {
            return comment;
        }
        var reply_ids = new GLib.HashTable<string, bool> (GLib.str_hash, GLib.str_equal);
        foreach (var reply in comment.replies) {
            reply_ids.set (reply.id, true);
        }
        for (int index = 0; index < pending.length; index++) {
            var reply = pending.get (index);
            if (!reply_ids.contains (reply.id)) {
                reply_ids.set (reply.id, true);
                var replies = comment.replies;
                replies += reply;
                comment.replies = replies;
            }
        }
        return comment;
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

    private Kitsune.CommentRow make_comment_row (Kitsune.Comment comment) {
        var content = new Kitsune.CommentRow (comment, images, client, release_id);
        content.set_data<string> ("comment-id", comment.id);
        var section_ref = GLib.WeakRef (this);
        content.reply_requested.connect ((row, parent_id, author) => {
            var section = section_ref.get () as Kitsune.CommentsSection;
            if (section != null) {
                section.show_reply_composer (row, parent_id, author);
            }
        });
        return content;
    }

    private void append_root_row (Kitsune.Comment comment) {
        var row = new Gtk.ListBoxRow () {
            activatable = false,
            selectable = false,
            child = make_comment_row (comment)
        };
        row.set_data<string> ("comment-id", comment.id);
        list.append (row);
    }

    private void prepend_root_row (Kitsune.Comment comment) {
        var row = new Gtk.ListBoxRow () {
            activatable = false,
            selectable = false,
            child = make_comment_row (comment)
        };
        row.set_data<string> ("comment-id", comment.id);
        list.insert (row, 0);
    }

    private void append_reply_row (Kitsune.Comment reply, int position = -1) {
        var content = make_comment_row (reply);
        content.margin_start = 44;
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
        request_replies (id, button, null);
    }

    private void request_replies (string id, Gtk.Button button, string? cursor) {
        var request_id = generation;
        var cancellable = new GLib.Cancellable ();
        reply_cancellables.add (cancellable);
        var section_ref = GLib.WeakRef (this);
        var button_ref = GLib.WeakRef (button);
        client.get_comment_replies.begin (release_id, id, 50, cursor, cancellable, (source, result) => {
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
                        section.embedded_counts.set (id, section.embedded_counts.get (id) + 1);
                        section.append_reply_row (reply, position++);
                    }
                }
                section.reply_cancellables.remove (cancellable);
                if (page.has_more && page.next_cursor != null && page.next_cursor != cursor) {
                    section.request_replies (id, button, page.next_cursor);
                }
                return;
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
        if (composer != null) {
            composer.cancel_pending ();
        }
        if (reply_composer != null) {
            reply_composer.cancel_pending ();
        }
        for (var child = list.get_first_child (); child != null; child = child.get_next_sibling ()) {
            var list_row = child as Gtk.ListBoxRow;
            var row = list_row.child as Kitsune.CommentRow;
            if (row != null) {
                row.cancel_pending ();
            }
        }
        base.dispose ();
    }
}
