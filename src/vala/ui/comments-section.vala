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
    private HashTable<string, Cancellable> reply_cancellables = new HashTable<string, Cancellable> (str_hash, str_equal);
    private HashTable<string, Gtk.Button> reply_load_buttons = new HashTable<string, Gtk.Button> (str_hash, str_equal);
    private Gtk.Label login_hint;
    private ulong token_handler;
    private ulong account_handler;
    private ulong offline_handler;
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

        login_hint = new Gtk.Label (_("Sign in to comment")) {
            use_markup = false,
            css_classes = { "dim-label" }
        };
        append (login_hint);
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
        retry_button.clicked.connect (retry);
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
        token_handler = client.transport.notify["token"].connect (on_session_changed);
        account_handler = client.transport.notify["account-pending"].connect (on_session_changed);
        offline_handler = client.transport.notify["offline"].connect (update_offline_state);
        on_session_changed ();
    }

    private bool signed_in () {
        return client.transport.token != null && client.transport.token.length > 0;
    }

    private void on_session_changed () {
        if (disposed) {
            return;
        }
        // Draft text and the server's is_liked flags belong to one session.
        if (composer != null) {
            composer.set_closed (true);
            composer.cancel_pending ();
            remove (composer);
            composer = null;
        }
        login_hint.visible = !signed_in ();
        if (signed_in () && !client.transport.account_pending) {
            composer = new CommentComposer (client, release_id);
            composer.set_closed (closed);
            composer.set_narrow (has_css_class ("narrow"));
            composer.comment_created.connect (on_comment_created);
            prepend (composer);
        }
        refresh ();
        update_offline_state ();
    }

    private void retry () {
        if (!client.transport.offline) {
            refresh ();
        }
    }

    private void update_offline_state () {
        bool online = !client.transport.offline;
        retry_button.sensitive = online;
        more_button.sensitive = online && has_more && !loading_more && !reconciling;
        foreach (var id in reply_load_buttons.get_keys ()) {
            reply_load_buttons.lookup (id).sensitive = online && !reply_cancellables.contains (id);
        }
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
        spinner.visible = !signed_in () || !client.transport.account_pending;
        if (spinner.visible) {
            request_page (this, null);
        }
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
        request_page (this, null);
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

    private void on_comment_created (Comment comment) {
        if (!disposed && signed_in () && !client.transport.account_pending) {
            insert_created_comment (comment);
            reconcile_first_page ();
        }
    }

    private void clear_reply_composer () {
        if (reply_composer != null) {
            reply_composer.set_closed (true);
            reply_composer.cancel_pending ();
            var parent = reply_composer.get_parent () as Gtk.Box;
            if (parent != null) {
                parent.remove (reply_composer);
            }
            reply_composer = null;
        }
    }

    private void show_reply_composer (Kitsune.CommentRow row, string parent_id, string author) {
        if (disposed || closed || !signed_in () || client.transport.account_pending || client.transport.offline ||
            !row.is_ancestor (list)) {
            return;
        }
        clear_reply_composer ();
        reply_composer = new CommentComposer (client, release_id, parent_id, author);
        reply_composer.comment_created.connect (on_comment_created);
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
        if (disposed || client.transport.offline || reconciling || loading_more || !has_more || next_cursor == null ||
            consumed_cursors.contains (next_cursor)) {
            return;
        }
        loading_more = true;
        more_button.sensitive = false;
        request_page (this, next_cursor);
    }

    private static void request_page (CommentsSection owner, string? cursor) {
        var request_id = owner.generation;
        var cancellable = new Cancellable ();
        owner.request_cancellable = cancellable;
        var section_ref = WeakRef (owner);
        owner.client.get_release_comments.begin (owner.release_id, 5, cursor, cancellable, (source, result) => {
            var section = section_ref.get () as CommentsSection;
            if (section != null) {
                section.finish_page (request_id, result);
            }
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
            if (disposed || request_id != generation) {
                return;
            }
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
            more_button.sensitive = has_more && !client.transport.offline;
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
            more_button.sensitive = has_more && !client.transport.offline;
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
                sensitive = !client.transport.offline,
                css_classes = { "flat" }
            };
            reply_load_buttons.insert (comment.id, button);
            connect_load_replies (this, comment.id, button);
            row.append (button);
        }
    }

    private Kitsune.CommentRow make_comment_row (Kitsune.Comment comment) {
        var content = new Kitsune.CommentRow (comment, images, client, release_id);
        content.set_data<string> ("comment-id", comment.id);
        content.reply_requested.connect (show_reply_composer);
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

    private static void connect_load_replies (CommentsSection owner, string id, Gtk.Button button) {
        var section_ref = WeakRef (owner);
        var button_ref = WeakRef (button);
        button.clicked.connect (() => {
            var section = section_ref.get () as CommentsSection;
            var target = button_ref.get () as Gtk.Button;
            if (section == null || section.disposed || target == null || section.client.transport.offline ||
                section.reply_load_buttons.lookup (id) != target || section.reply_cancellables.contains (id)) {
                return;
            }
            var cancellable = new Cancellable ();
            target.sensitive = false;
            section.reply_cancellables.insert (id, cancellable);
            request_replies (section, id, cancellable, null);
        });
    }

    private static void request_replies (CommentsSection owner, string id, Cancellable cancellable, string? cursor) {
        var section_ref = WeakRef (owner);
        owner.client.get_comment_replies.begin (owner.release_id, id, 50, cursor, cancellable, (source, result) => {
            var section = section_ref.get () as CommentsSection;
            if (section != null && !section.disposed && section.reply_cancellables.lookup (id) == cancellable) {
                section.finish_replies (id, cancellable, cursor, result);
            }
        });
    }

    private void finish_replies (string id, Cancellable cancellable, string? cursor, AsyncResult result) {
        var button = reply_load_buttons.lookup (id);
        try {
            var page = client.get_comment_replies.end (result);
            var root_row = find_root_list_row (id);
            if (root_row != null) {
                int position = root_row.get_index () + embedded_counts.get (id) + 1;
                var reply_ids = rendered_replies.get (id);
                foreach (var reply in page.comments) {
                    if (reply_ids.contains (reply.id)) {
                        continue;
                    }
                    reply_ids.set (reply.id, true);
                    embedded_counts.set (id, embedded_counts.get (id) + 1);
                    append_reply_row (reply, position++);
                }
            }
            if (page.has_more && page.next_cursor != null && page.next_cursor != cursor) {
                request_replies (this, id, cancellable, page.next_cursor);
                return;
            }
            reply_load_buttons.remove (id);
            if (button != null && button.get_parent () is Gtk.Box) {
                ((Gtk.Box) button.get_parent ()).remove (button);
            }
        } catch (Error error) {
            if (button != null) {
                button.sensitive = !client.transport.offline;
            }
        }
        reply_cancellables.remove (id);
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
        retry_button.visible = retry;
        if (retry && retry_button.get_parent () == null) {
            status_box.append (retry_button);
        } else if (!retry && retry_button.get_parent () != null) {
            status_box.remove (retry_button);
        }
        status_box.visible = true;
    }

    private void clear_list () {
        clear_reply_composer ();
        reply_load_buttons.remove_all ();
        while (true) {
            var row = list.get_first_child () as Gtk.ListBoxRow;
            if (row == null) {
                break;
            }
            var content = row.child as CommentRow;
            if (content != null) {
                content.cancel_pending ();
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
        foreach (var token in reply_cancellables.get_values ()) {
            token.cancel ();
        }
        reply_cancellables.remove_all ();
        update_offline_state ();
    }

    public override void dispose () {
        if (disposed) {
            return;
        }
        disposed = true;
        SignalHandler.disconnect (client.transport, token_handler);
        SignalHandler.disconnect (client.transport, account_handler);
        SignalHandler.disconnect (client.transport, offline_handler);
        cancel_request ();
        if (composer != null) {
            composer.cancel_pending ();
        }
        clear_list ();
        base.dispose ();
    }
}
