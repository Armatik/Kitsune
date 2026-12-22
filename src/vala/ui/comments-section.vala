// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.CommentsSection : Gtk.Box {
    public signal void comments_count_changed (int count);
    public signal void login_requested ();
    public bool initial_load_pending { get; private set; }

    private ApiClient client;
    private int release_id;
    private ImageLoader images;
    private Gtk.Box content;
    private Gtk.ListBox list;
    private Adw.Spinner spinner;
    private Gtk.Box status_box;
    private Gtk.Image status_icon;
    private Gtk.Label status_label;
    private Gtk.Button retry_button;
    private Gtk.Button more_button;
    private Adw.Spinner more_spinner;
    private CommentComposer? composer;
    private Gtk.Label closed_label;
    private Cancellable? request_cancellable;
    private Gtk.Button sign_in;
    private ulong token_handler;
    private ulong account_handler;
    private ulong offline_handler;
    private string? next_cursor;
    private bool has_more;
    private bool loading_more;
    private bool reconciling;
    private bool closed;
    private bool disposed;
    private uint generation;
    private GenericArray<Comment> roots = new GenericArray<Comment> ();
    private HashTable<string, CommentThread> threads = new HashTable<string, CommentThread> (str_hash, str_equal);
    // Keep editors independent of rebuilt rows. Drafts never cross a session change.
    private HashTable<string, CommentComposer> drafts = new HashTable<string, CommentComposer> (str_hash, str_equal);
    private HashTable<string, bool> consumed_cursors = new HashTable<string, bool> (str_hash, str_equal);
    private HashTable<string, bool> optimistic_roots = new HashTable<string, bool> (str_hash, str_equal);
    private bool has_loaded_later_pages;

    public CommentsSection (ApiClient client, int release_id, ImageLoader images) {
        Object (orientation: Gtk.Orientation.VERTICAL, margin_top: 6, margin_bottom: 12);
        this.client = client;
        this.release_id = release_id;
        this.images = images;
        content = new Gtk.Box (Gtk.Orientation.VERTICAL, 16);
        append (new Adw.Clamp () { maximum_size = 760, tightening_threshold = 520, child = content });
        set_narrow (false);

        sign_in = new Gtk.Button () {
            halign = Gtk.Align.CENTER, css_classes = { "pill" },
            child = new Gtk.Label (_("Sign in to comment")) {
                justify = Gtk.Justification.CENTER, wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR
            }
        };
        sign_in.clicked.connect (request_login);
        content.append (sign_in);
        closed_label = new Gtk.Label (_("Comments are closed")) {
            visible = false, wrap = true, css_classes = { "dim-label" }
        };
        content.append (closed_label);
        spinner = new Adw.Spinner () {
            halign = Gtk.Align.CENTER, width_request = 24, height_request = 24, visible = false
        };
        content.append (spinner);
        list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE, show_separators = true,
            visible = false, css_classes = { "boxed-list" }
        };
        content.append (list);
        status_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 10) {
            halign = Gtk.Align.CENTER, visible = false
        };
        status_icon = new Gtk.Image () { pixel_size = 40, css_classes = { "dim-label" } };
        status_box.append (status_icon);
        status_label = new Gtk.Label ("") {
            wrap = true, justify = Gtk.Justification.CENTER, wrap_mode = Pango.WrapMode.WORD_CHAR
        };
        status_box.append (status_label);
        retry_button = new Gtk.Button.with_label (_("Retry")) {
            halign = Gtk.Align.CENTER, css_classes = { "pill" }
        };
        retry_button.clicked.connect (retry);
        content.append (status_box);
        more_spinner = new Adw.Spinner () {
            halign = Gtk.Align.CENTER, width_request = 24, height_request = 24, visible = false
        };
        content.append (more_spinner);
        more_button = new Gtk.Button.with_label (_("Load more")) {
            halign = Gtk.Align.CENTER, visible = false, css_classes = { "pill" }
        };
        more_button.clicked.connect (load_more);
        content.append (more_button);
        token_handler = client.transport.notify["token"].connect (on_session_changed);
        account_handler = client.transport.notify["account-pending"].connect (on_session_changed);
        offline_handler = client.transport.notify["offline"].connect (update_offline_state);
        on_session_changed ();
    }

    private bool signed_in () {
        return client.transport.token != null && client.transport.token.length > 0;
    }

    private void request_login () {
        if (!disposed && !closed && !signed_in () && !client.transport.offline) {
            login_requested ();
        }
    }

    private void on_session_changed () {
        if (disposed) {
            return;
        }
        clear_drafts ();
        if (composer != null) {
            composer.set_closed (true);
            composer.cancel_pending ();
            content.remove (composer);
            composer = null;
        }
        sign_in.visible = !closed && !signed_in ();
        if (signed_in () && !client.transport.account_pending) {
            composer = new CommentComposer (client, release_id);
            composer.set_closed (closed);
            composer.comment_created.connect (on_comment_created);
            content.prepend (composer);
        }
        refresh ();
        update_offline_state ();
    }

    private void hide_status () {
        if (retry_button.get_parent () == status_box) {
            status_box.remove (retry_button);
        }
        status_box.visible = false;
    }

    private void retry () {
        if (client.transport.offline) {
            return;
        }
        if (list.visible) {
            reconcile_first_page ();
        } else {
            refresh ();
        }
    }

    private void update_offline_state () {
        bool online = !client.transport.offline;
        sign_in.sensitive = online;
        retry_button.sensitive = online;
        more_button.sensitive = online && has_more && !loading_more && !reconciling;
        foreach (var thread in threads.get_values ()) {
            thread.set_offline (!online);
        }
    }

    public void refresh () {
        if (disposed) {
            return;
        }
        cancel_request ();
        roots.remove_range (0, roots.length);
        consumed_cursors.remove_all ();
        optimistic_roots.remove_all ();
        has_loaded_later_pages = false;
        reconciling = false;
        clear_list ();
        next_cursor = null;
        has_more = false;
        loading_more = false;
        more_spinner.visible = false;
        more_button.visible = false;
        more_button.label = _("Load more");
        hide_status ();
        list.visible = false;
        initial_load_pending = !signed_in () || !client.transport.account_pending;
        spinner.visible = initial_load_pending;
        if (initial_load_pending) {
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
        more_spinner.visible = false;
        more_button.sensitive = false;
        hide_status ();
        spinner.visible = true;
        request_page (this, null);
    }

    public void set_narrow (bool narrow) {
        if (narrow) {
            add_css_class ("narrow");
        } else {
            remove_css_class ("narrow");
        }
        content.margin_start = content.margin_end = narrow ? 12 : 24;
        foreach (var draft in drafts.get_values ()) {
            draft.set_narrow (narrow);
        }
        foreach (var thread in threads.get_values ()) {
            thread.set_narrow (narrow);
        }
    }

    public void set_closed (bool value) {
        closed = value;
        closed_label.visible = closed;
        sign_in.visible = !closed && !signed_in ();
        if (composer != null) {
            composer.set_closed (closed);
        }
        foreach (var draft in drafts.get_values ()) {
            draft.set_closed (closed);
        }
        foreach (var thread in threads.get_values ()) {
            thread.set_closed (closed);
        }
    }

    private void on_comment_created (CommentComposer source, Comment comment) {
        if (!disposed && signed_in () && !client.transport.account_pending) {
            if (source.parent_id != null) {
                dismiss_reply (source);
            }
            insert_created_comment (comment);
            reconcile_first_page ();
        }
    }

    private void clear_drafts () {
        foreach (var draft in drafts.get_values ()) {
            draft.set_closed (true);
            draft.cancel_pending ();
        }
        drafts.remove_all ();
    }

    private void dismiss_reply (CommentComposer draft) {
        if (drafts.lookup (draft.parent_id) != draft) {
            return;
        }
        var parent = draft.get_parent () as CommentRow;
        draft.set_closed (true);
        drafts.remove (draft.parent_id);
        if (parent != null) {
            parent.remove (draft);
            parent.focus_reply ();
        }
    }

    private void show_reply_composer (CommentRow row, string parent_id, string author) {
        if (disposed || closed || !signed_in () || client.transport.account_pending ||
            client.transport.offline || !row.is_ancestor (list)) {
            return;
        }
        var draft = drafts.lookup (parent_id);
        if (draft == null) {
            draft = new CommentComposer (client, release_id, parent_id, author);
            draft.set_narrow (has_css_class ("narrow"));
            draft.comment_created.connect (on_comment_created);
            draft.dismissed.connect (dismiss_reply);
            drafts[parent_id] = draft;
            row.append (draft);
        }
        draft.focus_editor ();
    }

    private void insert_created_comment (Comment comment) {
        if (comment.parent_id == null) {
            if (!threads.contains (comment.id)) {
                optimistic_roots.set (comment.id, true);
                roots.insert (0, comment);
                append_comment (comment, 0);
            }
            list.visible = true;
            hide_status ();
            return;
        }
        var thread = threads.lookup (comment.parent_id);
        if (thread == null) {
            // The server can return a direct reply as the parent. Render
            // that response inside its original discussion.
            foreach (var candidate in threads.get_values ()) {
                if (candidate.has_reply (comment.parent_id)) {
                    thread = candidate;
                    break;
                }
            }
        }
        if (thread == null || thread.has_reply (comment.id)) {
            return;
        }
        thread.add_reply (comment.id, make_comment_row (comment, true), true);
    }

    private void load_more () {
        if (disposed || client.transport.offline || reconciling || loading_more || !has_more || next_cursor == null ||
            consumed_cursors.contains (next_cursor)) {
            return;
        }
        loading_more = true;
        more_button.sensitive = false;
        more_spinner.visible = true;
        hide_status ();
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
            more_spinner.visible = false;
            more_button.label = _("Load more");
            bool appending = loading_more;
            bool preserve_pagination = reconciling && has_loaded_later_pages && page.has_more;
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
                    if (threads.contains (comment.id)) {
                        continue;
                    }
                    roots.add (comment);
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
                hide_status ();
            }
            if (initial_load_pending) {
                initial_load_pending = false;
            }
        } catch (GLib.Error error) {
            if (disposed || request_id != generation) {
                return;
            }
            request_cancellable = null;
            bool failed_next = loading_more;
            loading_more = false;
            reconciling = false;
            spinner.visible = false;
            more_spinner.visible = false;
            more_button.sensitive = has_more && !client.transport.offline;
            if (failed_next) {
                more_button.label = _("Retry");
            }
            show_status (_("Failed to load comments"), !failed_next);
            if (initial_load_pending) {
                initial_load_pending = false;
            }
        }
    }

    private void apply_first_page (CommentPage page) {
        // A post can push the previous page boundary down by one. The
        // cursor may already be past that item if later pages were loaded.
        var merged = new GenericArray<Comment> ();
        var seen = new HashTable<string, bool> (str_hash, str_equal);
        foreach (var comment in page.comments) {
            if (seen.contains (comment.id)) {
                continue;
            }
            seen[comment.id] = true;
            optimistic_roots.remove (comment.id);
            merged.add (comment);
        }

        bool tail = page.has_more;
        for (int index = (int) roots.length - 1; index >= 0; index--) {
            var previous = roots.get (index);
            if (seen.contains (previous.id)) {
                tail = false;
            } else if (!tail && !optimistic_roots.contains (previous.id)) {
                var removed = threads[previous.id];
                removed.cancel_pending ();
                list.remove (removed);
                threads.remove (previous.id);
            }
        }
        for (int index = 0; index < roots.length; index++) {
            var previous = roots.get (index);
            if (!seen.contains (previous.id) && threads.contains (previous.id)) {
                merged.add (previous);
            }
        }

        // Reuse live threads, including their loaded replies, outstanding
        // requests and collapse state. Only replace rows whose data changed.
        var focus = get_root ()?.get_focus ();
        for (int index = 0; index < merged.length; index++) {
            var comment = merged.get (index);
            var thread = threads[comment.id];
            if (thread == null) {
                append_comment (comment, index);
                continue;
            }
            if (thread.comment != comment) {
                thread.update_header (comment, make_comment_row (comment, false, thread.header));
                sync_preview (thread);
            }
            if (thread.get_index () != index) {
                list.remove (thread);
                list.insert (thread, index);
            }
        }
        roots = merged;
        if (focus != null && focus.is_ancestor (list) && !focus.has_focus) {
            focus.grab_focus ();
        }
    }

    private CommentRow make_comment_row (Comment comment, bool reply, CommentRow? old = null) {
        if (old != null) {
            if (old.update_if_compatible (comment)) {
                return old;
            }
            old.cancel_pending ();
        }
        var row = new CommentRow (comment, images, client, release_id, reply);
        row.set_data<string> ("comment-id", comment.id);
        row.set_closed (closed);
        row.set_narrow (has_css_class ("narrow"));
        row.reply_requested.connect (show_reply_composer);
        var draft = drafts.lookup (comment.id);
        if (draft != null) {
            var parent = draft.get_parent () as CommentRow;
            if (parent != null) {
                parent.remove (draft);
            }
            if (!comment.is_tombstone && !comment.is_spoiler_by_moderator) {
                row.append (draft);
            } else {
                draft.cancel_pending ();
                draft.set_closed (true);
                drafts.remove (comment.id);
            }
        }
        return row;
    }

    private void append_comment (Comment comment, int position = -1) {
        var thread = new CommentThread (comment, make_comment_row (comment, false));
        threads[comment.id] = thread;
        thread.load_requested.connect (load_replies);
        thread.set_offline (client.transport.offline);
        sync_preview (thread);
        list.insert (thread, position);
    }

    private void sync_preview (CommentThread thread) {
        var comment = thread.comment;
        var seen = new HashTable<string, bool> (str_hash, str_equal);
        CommentRow? after = null;
        for (int index = 0; index < comment.replies.length; index++) {
            var reply = comment.replies[index];
            if (seen.contains (reply.id)) {
                continue;
            }
            seen[reply.id] = true;
            var old = thread.lookup_reply (reply.id);
            if (old == null && index >= 3 && !drafts.contains (reply.id)) {
                continue;
            }
            var row = make_comment_row (reply, true, old);
            thread.place_reply (reply.id, row, after);
            after = row;
        }
        thread.prepare_replies (seen);
    }

    private void load_replies (CommentThread thread) {
        if (disposed || client.transport.offline || threads.lookup (thread.id) != thread ||
            thread.request != null) {
            return;
        }
        // Some responses embed more replies than the initial preview shows.
        foreach (var reply in thread.comment.replies) {
            if (!thread.has_reply (reply.id)) {
                thread.add_reply (reply.id, make_comment_row (reply, true));
            }
        }
        if (thread.next_cursor == null && thread.remaining <= 0) {
            thread.finish_loading (false);
            return;
        }
        thread.begin_loading ();
        request_replies (this, thread.id, thread.request, thread.next_cursor);
    }

    private static void request_replies (CommentsSection owner, string id, Cancellable cancellable, string? cursor) {
        var section_ref = WeakRef (owner);
        owner.client.get_comment_replies.begin (owner.release_id, id, 50, cursor, cancellable, (source, result) => {
            var section = section_ref.get () as CommentsSection;
            if (section != null && !section.disposed && !cancellable.is_cancelled ()) {
                var thread = section.threads.lookup (id);
                if (thread != null && thread.request == cancellable) {
                    section.finish_replies (thread, result);
                }
            }
        });
    }

    private void finish_replies (CommentThread thread, AsyncResult result) {
        try {
            var page = client.get_comment_replies.end (result);
            foreach (var reply in page.comments) {
                if (!thread.has_reply (reply.id)) {
                    thread.add_reply (reply.id, make_comment_row (reply, true));
                }
            }
            if (page.has_more && page.next_cursor != null && thread.advance (page.next_cursor)) {
                request_replies (this, thread.id, thread.request, thread.next_cursor);
                return;
            }
            thread.finish_loading (false);
        } catch (Error error) {
            thread.finish_loading (true);
        }
    }

    private void show_status (string text, bool retry) {
        status_label.label = text;
        status_icon.visible = !list.visible;
        status_icon.icon_name = retry ? "dialog-warning-symbolic" : "chat-message-new-symbolic";
        hide_status ();
        if (retry) {
            status_box.append (retry_button);
        }
        status_box.margin_top = list.visible ? 0 : 16;
        status_box.visible = true;
        status_label.announce (text, Gtk.AccessibleAnnouncementPriority.MEDIUM);
    }

    private void clear_list () {
        foreach (var draft in drafts.get_values ()) {
            var parent = draft.get_parent () as CommentRow;
            if (parent != null) {
                parent.remove (draft);
            }
        }
        foreach (var thread in threads.get_values ()) {
            thread.cancel_pending ();
        }
        threads.remove_all ();
        list.remove_all ();
    }

    private void cancel_request () {
        generation++;
        if (request_cancellable != null) {
            request_cancellable.cancel ();
            request_cancellable = null;
        }
        if (initial_load_pending) {
            initial_load_pending = false;
        }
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
        clear_drafts ();
        clear_list ();
        base.dispose ();
    }
}

// One list row per conversation keeps every reply and its pager together.
private class Kitsune.CommentThread : Gtk.ListBoxRow {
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
