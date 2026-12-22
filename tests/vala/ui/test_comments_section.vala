// SPDX-License-Identifier: GPL-3.0-or-later

private class CommentsEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal string first_page = "";
    internal string next_page = "";
    internal string third_page = "";
    internal string replies_page = "";
    internal string replies_next_page = "";
    internal bool fail_first = false;
    internal bool fail_next_once = false;
    internal bool fail_replies_next_once = false;
    internal bool delay_page = false;
    internal bool delay_next = false;
    internal bool delay_avatar = false;
    internal bool delay_replies = false;
    internal bool reply_disconnected = false;
    internal int page_requests = 0;
    internal int next_requests = 0;
    internal int third_requests = 0;
    internal int replies_requests = 0;
    internal int replies_next_requests = 0;
    internal int create_requests = 0;
    internal int like_requests = 0;
    internal uint create_status = 200;
    internal uint like_status = 200;
    internal bool delay_create = false;
    internal bool delay_like = false;
    internal bool mutation_disconnected = false;
    internal bool fail_transport = false;
    internal string request_body = "";
    internal string returned_comment = "";
    internal string reconciled_page = "";
    private Soup.ServerMessage? delayed_create = null;
    private Soup.ServerMessage? delayed_like = null;
    private Soup.ServerMessage? delayed_page = null;
    private Soup.ServerMessage? delayed_avatar = null;
    private Soup.ServerMessage? delayed_replies = null;
    internal bool page_pending { get { return delayed_page != null; } }
    internal bool avatar_pending { get { return delayed_avatar != null; } }
    internal bool replies_pending { get { return delayed_replies != null; } }
    internal bool create_pending { get { return delayed_create != null; } }
    internal bool like_pending { get { return delayed_like != null; } }

    internal CommentsEndpoints () throws GLib.Error {
        server = new Soup.Server (null);
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    internal void release_page (bool next = false) {
        if (delayed_page != null) {
            delayed_page.set_status (200, null);
            delayed_page.set_response ("application/json", Soup.MemoryUse.COPY, (next ? next_page : first_page).data);
            delayed_page.unpause ();
            delayed_page = null;
        }
    }

    internal void release_replies () {
        if (delayed_replies != null) {
            delayed_replies.set_status (200, null);
            delayed_replies.set_response ("application/json", Soup.MemoryUse.COPY, replies_page.data);
            delayed_replies.unpause ();
            delayed_replies = null;
        }
    }

    internal void release_avatar () {
        if (delayed_avatar != null) {
            delayed_avatar.set_status (404, null);
            delayed_avatar.unpause ();
            delayed_avatar = null;
        }
    }

    internal void release_create () {
        if (delayed_create != null) {
            delayed_create.set_status (create_status, null);
            if (create_status == 200) {
                delayed_create.set_response ("application/json", Soup.MemoryUse.COPY, returned_comment.data);
                if (reconciled_page.length > 0) {
                    first_page = reconciled_page;
                }
            }
            delayed_create.unpause ();
            delayed_create = null;
        }
    }

    internal void release_like () {
        if (delayed_like != null) {
            delayed_like.set_status (like_status, null);
            delayed_like.unpause ();
            delayed_like = null;
        }
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
                                 string path, GLib.HashTable<string, string>? query) {
        if (fail_transport) {
            try {
                message.get_socket ().close ();
            } catch (GLib.Error error) {
            }
            return;
        }
        if (path == "/avatar.png") {
            if (delay_avatar) {
                delayed_avatar = message;
                message.pause ();
            } else {
                message.set_status (404, null);
            }
            return;
        }
        if (path == "/anime/releases/42/comments" && message.get_method () == "POST") {
            create_requests++;
            request_body = (string) message.get_request_body ().flatten ().get_data ();
            message.disconnected.connect (() => { mutation_disconnected = true; });
            if (delay_create) {
                delay_create = false;
                delayed_create = message;
                message.pause ();
                return;
            }
            message.set_status (create_status, null);
            if (create_status == 200) {
                message.set_response ("application/json", Soup.MemoryUse.COPY, returned_comment.data);
                if (reconciled_page.length > 0) {
                    first_page = reconciled_page;
                }
            }
            return;
        }
        if (path == "/anime/releases/42/comments/root-uuid/like") {
            like_requests++;
            message.disconnected.connect (() => { mutation_disconnected = true; });
            if (delay_like) {
                delay_like = false;
                delayed_like = message;
                message.pause ();
                return;
            }
            message.set_status (like_status, null);
            return;
        }
        if (path == "/anime/releases/42/comments") {
            page_requests++;
            if (query != null && query.lookup ("cursor") == "next-cursor") {
                next_requests++;
                if (delay_next) {
                    delay_next = false;
                    delayed_page = message;
                    message.pause ();
                    return;
                }
                if (fail_next_once) {
                    fail_next_once = false;
                    message.set_status (500, null);
                    return;
                }
                message.set_status (200, null);
                message.set_response ("application/json", Soup.MemoryUse.COPY, next_page.data);
                return;
            }
            if (query != null && query.lookup ("cursor") == "third-cursor") {
                third_requests++;
                message.set_status (200, null);
                message.set_response ("application/json", Soup.MemoryUse.COPY, third_page.data);
                return;
            }
            if (delay_page) {
                delay_page = false;
                delayed_page = message;
                message.pause ();
                return;
            }
            if (fail_first) {
                fail_first = false;
                message.set_status (500, null);
                return;
            }
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, first_page.data);
            return;
        }
        if (path == "/anime/releases/42/comments/root-uuid/replies") {
            if (query != null && query.lookup ("cursor") == "replies-cursor") {
                replies_next_requests++;
                if (fail_replies_next_once) {
                    fail_replies_next_once = false;
                    message.set_status (500, null);
                    return;
                }
                message.set_status (200, null);
                message.set_response ("application/json", Soup.MemoryUse.COPY, replies_next_page.data);
                return;
            }
            replies_requests++;
            if (delay_replies) {
                delayed_replies = message;
                message.disconnected.connect (() => { reply_disconnected = true; });
                message.pause ();
                return;
            }
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY, replies_page.data);
            return;
        }
        message.set_status (404, null);
    }
}

private Gtk.Widget? find_type (Gtk.Widget root, GLib.Type type) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type) {
            return child;
        }
        var found = find_type (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Label? find_label_widget (Gtk.Widget root, string text) {
    var label = root as Gtk.Label;
    if (label != null && label.label == text) {
        return label;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_label_widget (child, text);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private bool has_text (Gtk.Widget root, string text) {
    return find_label_widget (root, text) != null;
}

private int text_occurrences (Gtk.Widget root, string text) {
    int count = 0;
    var label = root as Gtk.Label;
    if (label != null && label.label == text) {
        count++;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        count += text_occurrences (child, text);
    }
    return count;
}

private Gtk.Button? find_button_widget (Gtk.Widget root, string text) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.label == text) {
            return button;
        }
        var found = find_button_widget (child, text);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? find_reaction (Gtk.Widget root, int count, bool liked = false) {
    var button = root as Gtk.Button;
    var content = button == null ? null : button.child as Adw.ButtonContent;
    if (content != null && content.label == count.to_string () &&
        content.icon_name == (liked ? "net.armatik.Kitsune.heart-symbolic" : "net.armatik.Kitsune.heart-outline-symbolic")) {
        assert (button.tooltip_text == (liked ? "Remove like" : "Like"));
        return button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_reaction (child, count, liked);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.ListBox? comments_list (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var list = child as Gtk.ListBox;
        if (list != null && list.has_css_class ("boxed-list")) {
            return list;
        }
        var found = comments_list (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private int comment_count (Gtk.Widget widget) {
    int count = (widget is Kitsune.CommentRow) ? 1 : 0;
    for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
        count += comment_count (child);
    }
    return count;
}

private void collect_avatars (Gtk.Widget root, GLib.GenericArray<Adw.Avatar> result) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var avatar = child as Adw.Avatar;
        if (avatar != null) {
            result.add (avatar);
        }
        collect_avatars (child, result);
    }
}

private void assert_plain_labels (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var label = child as Gtk.Label;
        if (label != null) {
            assert (!label.use_markup);
        }
        assert_plain_labels (child);
    }
}

private bool spin_until (GLib.SourceFunc condition) {
    for (int index = 0; index < 200; index++) {
        if (condition ()) {
            return true;
        }
        while (GLib.MainContext.default ().iteration (false)) {
        }
        GLib.Thread.usleep (5000);
    }
    return condition ();
}

private void spin_for (int milliseconds) {
    var loop = new GLib.MainLoop ();
    GLib.Timeout.add (milliseconds, () => {
        loop.quit ();
        return GLib.Source.REMOVE;
    });
    loop.run ();
}

private Kitsune.ImageLoader test_images (CommentsEndpoints endpoints) {
    return new Kitsune.ImageLoader (GLib.File.new_for_path ("/tmp/kitsune-comments-test-cache"));
}

private void comments_set_offline (CommentsEndpoints endpoints, Kitsune.ApiTransport transport,
                                   bool offline) {
    endpoints.fail_transport = offline;
    bool completed = false;
    transport.request_json.begin ("GET", "/anime/releases/42/comments", null, null, (source, result) => {
        try {
            transport.request_json.end (result);
        } catch (Kitsune.ApiError error) {
        }
        completed = true;
    });
    assert (spin_until (() => completed));
    assert (transport.offline == offline);
}

private Kitsune.Comment comment_from_json (string json) {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data (json, -1);
        return new Kitsune.Comment.from_json (parser.get_root ());
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        return new Kitsune.Comment ();
    }
}

private string empty_page () {
    return "{\"data\":[],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":0}}";
}

private string one_page (string id, string message) {
    return "{\"data\":[{\"id\":\"%s\",\"message\":\"%s\",\"is_spoiler\":false,\"is_spoiler_by_moderator\":false,\"author\":{\"nickname\":\"Alice\"},\"replies\":[]}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":1}}".printf (id, message);
}

private void test_loading_empty_and_composer () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = empty_page ();
    endpoints.delay_page = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    assert (find_type (section, typeof (Adw.Spinner)) != null);
    assert (comment_input (section) == null);
    assert (has_text (section, "Sign in to comment"));
    assert (comments_list (section) != null);
    assert (comments_list (section).show_separators);
    assert (spin_until (() => endpoints.page_pending));
    endpoints.release_page ();
    if (!spin_until (() => has_text (section, "No comments yet"))) {
        GLib.Test.fail_printf ("empty page was not rendered after %d requests", endpoints.page_requests);
    }
    assert (comments_list (section).visible == false);
    assert (!find_label_widget (section, "That's all!").visible);
    section.dispose ();
}

private void test_roots_replies_order_and_markup () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = """
{"data":[
 {"id":"first","message":"<b>first & root</b>","is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Alice"},"replies":[
  {"id":"r1","message":"reply one","is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Bob"},"replies":[]},
  {"id":"r2","message":"reply two","is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Cara"},"replies":[]},
  {"id":"r3","message":"reply three","is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Dan"},"replies":[]},
  {"id":"r4","message":"must stay hidden","is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Eve"},"replies":[]}
 ]},
 {"id":"second","message":"second root","is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Frank"},"replies":[]}
],"meta":{"next":null,"has_more":false,"comments_count":6}}
""";
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    assert (spin_until (() => has_text (section, "second root")));
    assert (comment_count (comments_list (section)) == 5);
    assert (find_label_widget (section, "That's all!").visible);
    assert (has_text (section, "<b>first & root</b>"));
    assert (!has_text (section, "must stay hidden"));
    var first = find_label_widget (section, "<b>first & root</b>");
    assert (!first.use_markup);
    var avatars = new GLib.GenericArray<Adw.Avatar> ();
    collect_avatars (section, avatars);
    assert (avatars.length == 5);
    assert (avatars.get (1).size < avatars.get (0).size);
    section.set_narrow (true);
    assert (section.has_css_class ("narrow"));
    section.set_narrow (false);
    assert (!section.has_css_class ("narrow"));
    section.dispose ();
}

private Gtk.Window show_comments (Kitsune.CommentsSection section, int height = 600) {
    var scroll = new Gtk.ScrolledWindow () { child = section, hscrollbar_policy = Gtk.PolicyType.NEVER };
    var window = new Gtk.Window () { default_width = 390, default_height = height, child = scroll };
    window.present ();
    return window;
}

private void test_paging_waits_for_tab_layout () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = one_page ("first", string.nfill (1800, 'x')).replace (
        "\"next\":null,\"has_more\":false", "\"next\":\"next-cursor\",\"has_more\":true");
    endpoints.next_page = one_page ("second", "last comment");
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    var stack = new Gtk.Stack () {
        vhomogeneous = false, interpolate_size = true, transition_type = Gtk.StackTransitionType.CROSSFADE,
        transition_duration = 240
    };
    stack.add_named (new Gtk.Label ("Short"), "short");
    stack.add_named (section, "comments");
    var scroll = new Gtk.ScrolledWindow () { child = stack, hscrollbar_policy = Gtk.PolicyType.NEVER };
    var window = new Gtk.Window () { default_width = 390, default_height = 420, child = scroll };
    var settings = window.get_settings ();
    bool animations = settings.gtk_enable_animations;
    settings.gtk_enable_animations = true;
    try {
        window.present ();
        assert (spin_until (() => !section.initial_load_pending && scroll.vadjustment.page_size > 0));
        stack.visible_child_name = "comments";
        assert (spin_until (() => !stack.transition_running && scroll.vadjustment.upper > 800));
        spin_for (60);
        assert (endpoints.next_requests == 0);
        scroll.vadjustment.value = scroll.vadjustment.upper;
        assert (spin_until (() => has_text (section, "last comment")));
        assert (endpoints.next_requests == 1);
    } finally {
        window.destroy ();
        settings.gtk_enable_animations = animations;
    }
}

private void test_scroll_near_end_and_remap () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = one_page ("first", string.nfill (2200, 'x')).replace (
        "\"next\":null,\"has_more\":false", "\"next\":\"next-cursor\",\"has_more\":true");
    endpoints.next_page = one_page ("second", string.nfill (2000, 'y')).replace (
        "\"next\":null,\"has_more\":false", "\"next\":\"third-cursor\",\"has_more\":true");
    endpoints.third_page = one_page ("third", "last comment");
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    var window = show_comments (section, 420);
    var adjustment = ((Gtk.ScrolledWindow) window.child).vadjustment;
    assert (spin_until (() => adjustment.page_size > 0 && adjustment.upper > adjustment.page_size * 2));
    var end = find_label_widget (section, "That's all!");
    assert (end != null && !end.visible);
    double bottom = adjustment.upper - adjustment.page_size;
    adjustment.value = bottom / 2;
    spin_for (80);
    assert (endpoints.next_requests == 0);
    endpoints.delay_next = true;
    adjustment.value = bottom - 30;
    assert (spin_until (() => endpoints.page_pending));
    // A flick to the end should show the spinner without another gesture.
    adjustment.value = bottom;
    var footer = comments_list (section).get_parent ().get_last_child ();
    assert (spin_until (() => footer.get_mapped () && footer.get_height () > 0));
    spin_for (60);
    assert (inside_comments_viewport (footer, (Gtk.ScrolledWindow) window.child));
    assert (!end.visible);
    endpoints.release_page (true);
    assert (spin_until (() => endpoints.next_requests == 1 && adjustment.upper > bottom + adjustment.page_size * 1.5));
    spin_for (80);
    assert (endpoints.third_requests == 0);
    assert (Math.fabs (adjustment.value - bottom) < 1);
    adjustment.value = adjustment.upper - adjustment.page_size;
    window.visible = false;
    spin_for (80);
    assert (endpoints.third_requests == 0);
    window.present ();
    assert (spin_until (() => endpoints.third_requests == 1 && has_text (section, "last comment")));
    assert (end.get_mapped () && !footer.visible);
    assert (end.has_css_class ("dim-label") && end.has_css_class ("title-3"));
    assert (end.margin_top == 24 && end.margin_bottom == 24);
    window.destroy ();
}

private void test_cursor_in_flight_guard_and_reply_loading () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = """
{"data":[{"id":"root-uuid","message":"root","replies_count":5,"is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Alice"},"replies":[{"id":"embedded-reply","message":"embedded reply","is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Bob"},"replies":[]}]}],"meta":{"next":"next-cursor","has_more":true,"comments_count":2}}
""";
    endpoints.next_page = """
{"data":[
 {"id":"root-uuid","message":"root","replies_count":5,"is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Alice"},"replies":[]},
 {"id":"second","message":"second root","is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Alice"},"replies":[]}
],"meta":{"next":"next-cursor","has_more":true,"comments_count":2}}
""";
    endpoints.replies_page = """
{"data":[
 {"id":"embedded-reply","message":"embedded reply","is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Bob"},"replies":[]},
 {"id":"loaded-reply","message":"loaded reply","is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Bob"},"replies":[]}
],"meta":{"next":null,"has_more":false,"comments_count":5}}
""";
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    endpoints.delay_next = true;
    assert (spin_until (() => has_text (section, "root")));
    assert (endpoints.next_requests == 0);
    var window = show_comments (section);
    assert (spin_until (() => endpoints.page_pending));
    assert (find_button_widget (section, "Load more") == null);
    var footer = comments_list (section).get_parent ().get_last_child ();
    var spinner = find_type (footer, typeof (Adw.Spinner)) as Adw.Spinner;
    assert (spinner != null && spinner.get_mapped ());
    var adjustment = ((Gtk.ScrolledWindow) window.child).vadjustment;
    adjustment.changed ();
    spin_for (60);
    assert (endpoints.next_requests == 1);
    endpoints.release_page (true);
    assert (spin_until (() => endpoints.next_requests == 1 && has_text (section, "second root")));
    spin_for (20);
    assert (endpoints.next_requests == 1);
    assert (text_occurrences (section, "root") == 1);
    assert (text_occurrences (section, "second root") == 1);
    assert (comment_count (comments_list (section)) == 3);
    assert (!spinner.visible);
    adjustment.changed ();
    spin_for (20);
    assert (endpoints.next_requests == 1);
    assert (comment_count (comments_list (section)) == 3);
    var replies = find_button_widget (section, "4 more replies");
    assert (replies != null);
    replies.clicked ();
    assert (spin_until (() => endpoints.replies_requests == 1 && has_text (section, "loaded reply")));
    assert (text_occurrences (section, "embedded reply") == 1);
    assert (text_occurrences (section, "loaded reply") == 1);
    assert (comment_count (comments_list (section)) == 4);
    window.destroy ();
}

private void test_error_retry () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = empty_page ();
    endpoints.fail_first = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    assert (spin_until (() => has_text (section, "Failed to load comments")));
    var retry = find_button_widget (section, "Retry");
    assert (retry != null && retry.visible && retry.sensitive);
    retry.clicked ();
    assert (spin_until (() => has_text (section, "No comments yet") && endpoints.page_requests == 2));
    section.dispose ();
}

private void test_tombstone_deleted_author_and_no_avatar_fallback () {
    var tombstone = comment_from_json ("{\"id\":\"deleted\",\"message\":\"secret deleted text\",\"status\":\"DELETED\",\"is_spoiler\":false,\"is_spoiler_by_moderator\":false,\"author\":{\"nickname\":\"Deleted User\"},\"replies\":[]}");
    var images = test_images (new CommentsEndpoints ());
    var row = new Kitsune.CommentRow (tombstone, images);
    assert (has_text (row, "Comment deleted"));
    assert (!has_text (row, "secret deleted text"));
    var avatars = new GLib.GenericArray<Adw.Avatar> ();
    collect_avatars (row, avatars);
    assert (avatars.length == 1);
    assert (avatars.get (0).text == "Deleted User");
    assert (avatars.get (0).custom_image == null);
    row.dispose ();
}

private void test_spoilers () {
    var images = test_images (new CommentsEndpoints ());
    var ordinary = comment_from_json ("{\"id\":\"spoiler\",\"message\":\"ordinary secret\",\"is_spoiler\":true,\"is_spoiler_by_moderator\":false,\"author\":{\"nickname\":\"Alice\"},\"replies\":[]}");
    var row = new Kitsune.CommentRow (ordinary, images);
    assert (!has_text (row, "ordinary secret"));
    var reveal = find_button_widget (row, "Show spoiler");
    assert (reveal != null);
    reveal.clicked ();
    assert (has_text (row, "ordinary secret"));
    assert (reveal.label == "Hide spoiler");
    row.reveal_spoiler ();
    assert (text_occurrences (row, "ordinary secret") == 1);
    reveal.clicked ();
    assert (reveal.label == "Show spoiler" && !has_text (row, "ordinary secret"));

    var moderated = comment_from_json ("{\"id\":\"moderated\",\"message\":\"moderated secret\",\"is_spoiler\":true,\"is_spoiler_by_moderator\":true,\"author\":{\"nickname\":\"Alice\"},\"replies\":[]}");
    var hidden = new Kitsune.CommentRow (moderated, images);
    assert (has_text (hidden, "Hidden by moderator"));
    assert (find_button_widget (hidden, "Show spoiler") == null);
    hidden.reveal_spoiler ();
    assert (!has_text (hidden, "moderated secret"));
    moderated.is_spoiler = false;
    var restricted = new Kitsune.CommentRow (moderated, images);
    assert (!has_text (restricted, "moderated secret"));
    restricted.reveal_spoiler ();
    assert (!has_text (restricted, "moderated secret"));
    restricted.dispose ();
    row.dispose ();
    hidden.dispose ();
}

private void test_closed_state () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = empty_page ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    client.transport.token = "fixture-token";
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    section.set_closed (true);
    assert (spin_until (() => has_text (section, "Comments are closed")));
    var composer = find_type (section, typeof (Kitsune.CommentComposer));
    assert (!composer.visible && !comment_input (section).sensitive);
    section.dispose ();
}

private void test_dispose_cancels_delayed_page () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = empty_page ();
    endpoints.delay_page = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    Kitsune.CommentsSection? section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    var weak = GLib.WeakRef (section);
    assert (spin_until (() => endpoints.page_pending));
    section.dispose ();
    section = null;
    endpoints.release_page ();
    spin_for (50);
    assert (weak.get () == null);
}

private void test_dispose_cancels_delayed_replies () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = """
{"data":[{"id":"root-uuid","message":"root","replies_count":1,"is_spoiler":false,"is_spoiler_by_moderator":false,"author":{"nickname":"Alice"},"replies":[]}],"meta":{"next":null,"has_more":false,"comments_count":1}}
""";
    endpoints.replies_page = one_page ("loaded-reply", "loaded reply");
    endpoints.delay_replies = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    Kitsune.CommentsSection? section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    assert (spin_until (() => {
        var button = find_button_widget (section, "1 more reply");
        return button != null && button.sensitive;
    }));
    find_button_widget (section, "1 more reply").clicked ();
    assert (spin_until (() => endpoints.replies_pending));
    var weak = GLib.WeakRef (section);
    section.dispose ();
    section = null;
    endpoints.release_replies ();
    assert (spin_until (() => endpoints.reply_disconnected));
    spin_for (20);
    assert (weak.get () == null);
}

private void test_dispose_cancels_delayed_avatar () {
    var endpoints = new CommentsEndpoints ();
    GLib.Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", endpoints.base_url, true);
    endpoints.delay_avatar = true;
    var comment = comment_from_json ("{\"id\":\"avatar\",\"message\":\"hello\",\"is_spoiler\":false,\"is_spoiler_by_moderator\":false,\"author\":{\"nickname\":\"Alice\",\"avatar\":{\"thumbnail\":\"%s/avatar.png\"}},\"replies\":[]}".printf (endpoints.base_url));
    Kitsune.CommentRow? row = new Kitsune.CommentRow (comment, test_images (endpoints));
    var weak = GLib.WeakRef (row);
    assert (spin_until (() => endpoints.avatar_pending));
    row.dispose ();
    row = null;
    endpoints.release_avatar ();
    spin_for (50);
    assert (weak.get () == null);
}

private Gtk.CheckButton? find_check_button (Gtk.Widget root, string text) {
    var check = root as Gtk.CheckButton;
    if (check != null && check.label == text) {
        return check;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_check_button (child, text);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.TextView? comment_input (Gtk.Widget root, bool reply = false) {
    if (root is Gtk.TextView && (root.get_ancestor (typeof (Kitsune.CommentRow)) != null) == reply) {
        return (Gtk.TextView) root;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = comment_input (child, reply);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private string returned_comment (string id, string message, string? parent_id = null) {
    string parent = parent_id == null ? "null" : "\"%s\"".printf (parent_id);
    return "{\"id\":\"%s\",\"parent_id\":%s,\"message\":\"%s\",\"is_spoiler\":false,\"is_spoiler_by_moderator\":false,\"likes_count\":0,\"replies_count\":0,\"is_liked\":false,\"author\":{\"nickname\":\"Alice\"},\"replies\":[]}".printf (id, parent, message);
}

private void test_authenticated_submit_spoiler_double_click_and_reconcile () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = empty_page ();
    endpoints.returned_comment = returned_comment ("server-root", "created root");
    endpoints.reconciled_page = one_page ("server-root", "created root");
    endpoints.delay_create = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    client.transport.token = "fixture-token";
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    var entry = comment_input (section);
    assert (entry != null);
    entry.buffer.text = "  original text  ";
    var spoiler = find_check_button (section, "Spoiler");
    assert (spoiler != null);
    spoiler.active = true;
    var send = find_button_widget (section, "Send");
    assert (send != null);
    send.clicked ();
    send.clicked ();
    assert (!send.sensitive);
    assert (spin_until (() => endpoints.create_pending));
    assert (endpoints.create_requests == 1);
    endpoints.release_create ();
    assert (spin_until (() => endpoints.page_requests == 2 && has_text (section, "created root")));
    assert (text_occurrences (section, "created root") == 1);
    var created = find_label_widget (section, "created root").get_ancestor (typeof (Kitsune.CommentRow));
    assert (created.has_css_class ("comment-published"));
    assert (!spoiler.active && !send.has_css_class ("sending"));
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (endpoints.request_body, -1);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
    var body = parser.get_root ().get_object ();
    assert (body.get_string_member ("message") == "  original text  ");
    assert (body.get_null_member ("parent_id"));
    assert (body.get_boolean_member ("is_spoiler"));
    section.dispose ();
}

private string? root_id_at (Gtk.ListBox list, int position) {
    int index = 0;
    for (var widget = list.get_first_child (); widget != null; widget = widget.get_next_sibling ()) {
        var row = widget as Gtk.ListBoxRow;
        string? id = row.get_data<string> ("comment-id");
        if (id != null) {
            if (index == position) {
                return id;
            }
            index++;
        }
    }
    return null;
}

private void test_reconcile_applies_order_and_returned_comment_data () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = one_page ("existing-root", "existing old");
    endpoints.returned_comment = returned_comment ("server-root", "optimistic message");
    endpoints.reconciled_page = "{\"data\":[{\"id\":\"existing-root\",\"message\":\"existing updated\",\"likes_count\":1,\"author\":{\"nickname\":\"Alice\"},\"replies\":[]},{\"id\":\"server-root\",\"message\":\"server updated\",\"likes_count\":7,\"author\":{\"nickname\":\"Updated author\"},\"replies\":[]}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":2}}";
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    client.transport.token = "fixture-token";
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    assert (spin_until (() => has_text (section, "existing old")));
    comment_input (section).buffer.text = "new comment";
    find_button_widget (section, "Send").clicked ();
    assert (spin_until (() => endpoints.page_requests == 2 && has_text (section, "server updated")));
    assert (!has_text (section, "optimistic message"));
    assert (has_text (section, "existing updated"));
    assert (!has_text (section, "existing old"));
    assert (has_text (section, "Updated author"));
    assert (find_reaction (section, 7) != null);
    assert (root_id_at (comments_list (section), 0) == "existing-root");
    assert (root_id_at (comments_list (section), 1) == "server-root");
    assert (text_occurrences (section, "server updated") == 1);
    section.dispose ();
}

private void test_reconcile_retains_absent_optimistic_root () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = empty_page ();
    endpoints.returned_comment = returned_comment ("optimistic-only", "still pending");
    endpoints.reconciled_page = one_page ("server-page-root", "from server");
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    client.transport.token = "fixture-token";
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    comment_input (section).buffer.text = "new comment";
    find_button_widget (section, "Send").clicked ();
    assert (spin_until (() => endpoints.page_requests == 2 && has_text (section, "from server")));
    assert (has_text (section, "still pending"));
    assert (root_id_at (comments_list (section), 0) == "server-page-root");
    assert (root_id_at (comments_list (section), 1) == "optimistic-only");
    section.dispose ();
}

private void test_empty_comment_is_local () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = empty_page ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    client.transport.token = "fixture-token";
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    var entry = comment_input (section);
    entry.buffer.text = " \n\t ";
    find_button_widget (section, "Send").clicked ();
    spin_for (20);
    assert (endpoints.create_requests == 0);
    assert (has_text (section, "Comment cannot be empty"));
    section.dispose ();
}

private void test_reply_uses_parent_and_deduplicates_reconcile () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = one_page ("root-uuid", "root");
    endpoints.returned_comment = returned_comment ("server-reply", "created reply", "root-uuid");
    endpoints.reconciled_page = "{\"data\":[{\"id\":\"root-uuid\",\"message\":\"root\",\"author\":{\"nickname\":\"Alice\"},\"replies_count\":1,\"replies\":[" + returned_comment ("server-reply", "server reply updated", "root-uuid") + "]}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":2}}";
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    client.transport.token = "fixture-token";
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    assert (spin_until (() => find_button_widget (section, "Reply") != null));
    find_button_widget (section, "Reply").clicked ();
    var reply = comment_input (section, true);
    assert (reply != null && has_text (section, "Reply to Alice"));
    reply.buffer.text = "reply text";
    find_button_widget (section, "Send reply").clicked ();
    assert (spin_until (() => endpoints.create_requests == 1 && has_text (section, "server reply updated")));
    assert (spin_until (() => endpoints.page_requests == 2));
    assert (text_occurrences (section, "server reply updated") == 1);
    assert (!has_text (section, "created reply"));
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (endpoints.request_body, -1);
    } catch (GLib.Error error) {
        assert_not_reached ();
    }
    assert (parser.get_root ().get_object ().get_string_member ("parent_id") == "root-uuid");
    section.dispose ();
}

private void assert_submit_error (uint status) {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = empty_page ();
    endpoints.create_status = status;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    client.transport.token = "fixture-token";
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    var entry = comment_input (section);
    entry.buffer.text = "keep me";
    find_button_widget (section, "Send").clicked ();
    assert (spin_until (() => has_text (section, "Failed to post comment")));
    assert (entry.buffer.text == "keep me");
    assert (find_button_widget (section, "Send").sensitive);
    section.dispose ();
}

private void test_submit_errors () {
    assert_submit_error (403);
    assert_submit_error (422);
    assert_submit_error (429);
}

private void test_like_rollback_and_double_click () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = "{\"data\":[{\"id\":\"root-uuid\",\"message\":\"root\",\"likes_count\":2,\"is_liked\":false,\"author\":{\"nickname\":\"Alice\"},\"replies\":[]}],\"meta\":{\"next\":null,\"has_more\":false,\"comments_count\":1}}";
    endpoints.delay_like = true;
    endpoints.like_status = 500;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    client.transport.token = "fixture-token";
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    assert (spin_until (() => find_reaction (section, 2) != null));
    var like = find_reaction (section, 2);
    like.clicked ();
    like.clicked ();
    assert (find_reaction (section, 3, true) != null);
    assert (spin_until (() => endpoints.like_pending));
    assert (endpoints.like_requests == 1);
    endpoints.release_like ();
    assert (spin_until (() => has_text (section, "Failed to update like")));
    assert (find_reaction (section, 2) != null);
    assert (find_reaction (section, 2).sensitive);
    section.dispose ();
}

private void test_offline_disables_mutations_and_loading_but_not_spoilers () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = """
{"data":[{"id":"root-uuid","message":"root","replies_count":1,"likes_count":2,"is_liked":false,"author":{"nickname":"Alice"},"replies":[]}],"meta":{"next":"next-cursor","has_more":true,"comments_count":1}}
""";
    endpoints.next_page = empty_page ();
    endpoints.replies_page = empty_page ();
    var transport = new Kitsune.ApiTransport (endpoints.base_url);
    transport.token = "fixture-token";
    var client = new Kitsune.ApiClient (transport);
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    assert (spin_until (() => {
        var replies = find_button_widget (section, "1 more reply");
        return replies != null && replies.sensitive;
    }));
    var entry = comment_input (section);
    var spoiler = find_check_button (section, "Spoiler");
    var send = find_button_widget (section, "Send");
    var like = find_reaction (section, 2);
    var reply = find_button_widget (section, "Reply");
    var replies = find_button_widget (section, "1 more reply");
    entry.buffer.text = "keep this draft";
    spoiler.active = true;

    comments_set_offline (endpoints, transport, true);
    assert (!entry.sensitive && !spoiler.sensitive && !send.sensitive);
    assert (!like.sensitive && !reply.sensitive);
    var window = show_comments (section);
    assert (!replies.sensitive);
    send.clicked ();
    like.clicked ();
    reply.clicked ();
    replies.clicked ();
    spin_for (30);
    assert (endpoints.create_requests == 0 && endpoints.like_requests == 0);
    assert (endpoints.next_requests == 0 && endpoints.replies_requests == 0);
    assert (comment_input (section, true) == null);
    assert (entry.buffer.text == "keep this draft" && spoiler.active);

    var hidden_comment = comment_from_json ("{\"id\":\"spoiler\",\"message\":\"local secret\",\"is_spoiler\":true,\"is_spoiler_by_moderator\":false,\"author\":{\"nickname\":\"Alice\"},\"replies\":[]}");
    var hidden = new Kitsune.CommentRow (hidden_comment, test_images (endpoints), client, 42);
    var reveal = find_button_widget (hidden, "Show spoiler");
    assert (reveal.sensitive);
    reveal.clicked ();
    assert (has_text (hidden, "local secret"));

    comments_set_offline (endpoints, transport, false);
    assert (entry.sensitive && spoiler.sensitive && send.sensitive);
    assert (like.sensitive && reply.sensitive);
    assert (replies.sensitive);
    assert (spin_until (() => endpoints.next_requests == 1));
    hidden.dispose ();
    window.destroy ();
}

private void test_dispose_cancels_delayed_create () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = empty_page ();
    endpoints.returned_comment = returned_comment ("server-root", "created root");
    endpoints.delay_create = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    client.transport.token = "fixture-token";
    Kitsune.CommentsSection? section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    comment_input (section).buffer.text = "message";
    find_button_widget (section, "Send").clicked ();
    assert (spin_until (() => endpoints.create_pending));
    var weak = GLib.WeakRef (section);
    section.dispose ();
    section = null;
    endpoints.release_create ();
    assert (spin_until (() => endpoints.mutation_disconnected));
    spin_for (20);
    assert (weak.get () == null);
}

private void test_replies_automatically_load_cursor_pages_with_dedup () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = """
{"data":[{"id":"root-uuid","message":"root","replies_count":4,"author":{"nickname":"Alice"},"replies":[{"id":"embedded","message":"embedded","author":{"nickname":"Bob"},"replies":[]}]}],"meta":{"next":null,"has_more":false,"comments_count":5}}
""";
    endpoints.replies_page = """
{"data":[{"id":"embedded","message":"embedded","author":{"nickname":"Bob"},"replies":[]},{"id":"reply-one","message":"reply one","author":{"nickname":"Bob"},"replies":[]}],"meta":{"next":"replies-cursor","has_more":true,"comments_count":4}}
""";
    endpoints.replies_next_page = """
{"data":[{"id":"reply-one","message":"reply one","author":{"nickname":"Bob"},"replies":[]},{"id":"reply-two","message":"reply two","author":{"nickname":"Bob"},"replies":[]}],"meta":{"next":null,"has_more":false,"comments_count":4}}
""";
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    assert (spin_until (() => find_button_widget (section, "3 more replies") != null));
    find_button_widget (section, "3 more replies").clicked ();
    assert (spin_until (() => endpoints.replies_next_requests == 1 && has_text (section, "reply two")));
    assert (endpoints.replies_requests == 1);
    assert (text_occurrences (section, "embedded") == 1);
    assert (text_occurrences (section, "reply one") == 1);
    assert (text_occurrences (section, "reply two") == 1);
    section.dispose ();
}

private void test_failed_load_more_can_retry_same_cursor () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = one_page ("first", "first root").replace (
        "\"next\":null,\"has_more\":false", "\"next\":\"next-cursor\",\"has_more\":true");
    endpoints.next_page = one_page ("second", "second root");
    endpoints.fail_next_once = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    var window = show_comments (section);
    assert (spin_until (() => endpoints.next_requests == 1 && has_text (section, "Failed to load comments")));
    spin_for (100);
    assert (endpoints.next_requests == 1);
    var retry = find_button_widget (section, "Retry");
    assert (retry != null && retry.visible && retry.sensitive);
    retry.clicked ();
    assert (spin_until (() => endpoints.next_requests == 2 && has_text (section, "second root")));
    window.destroy ();
}

private void test_reconcile_retains_later_roots_and_next_cursor () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = one_page ("first", "first root").replace (
        "\"next\":null,\"has_more\":false", "\"next\":\"next-cursor\",\"has_more\":true");
    endpoints.first_page = endpoints.first_page.replace ("],\"meta\"", "," +
        returned_comment ("displaced", "bottom of page one") + "],\"meta\"");
    endpoints.next_page = one_page ("second", "second root").replace (
        "\"next\":null,\"has_more\":false", "\"next\":\"third-cursor\",\"has_more\":true");
    endpoints.third_page = one_page ("third", "third root");
    endpoints.returned_comment = returned_comment ("created", "waiting for server");
    endpoints.reconciled_page = "{\"data\":[" +
        returned_comment ("created", "created root") + "," +
        returned_comment ("first", "first root") +
        "],\"meta\":{\"next\":\"next-cursor\",\"has_more\":true,\"comments_count\":4}}";
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    client.transport.token = "fixture-token";
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    endpoints.delay_next = true;
    var window = show_comments (section);
    assert (spin_until (() => endpoints.page_pending));
    section.visible = false;
    endpoints.release_page (true);
    assert (spin_until (() => endpoints.next_requests == 1 && has_text (section, "second root")));
    comment_input (section).buffer.text = "new root";
    find_button_widget (section, "Send").clicked ();
    assert (spin_until (() => endpoints.page_requests == 3 && has_text (section, "created root")));
    assert (has_text (section, "first root"));
    assert (has_text (section, "second root"));
    assert (root_id_at (comments_list (section), 2) == "displaced");
    assert (root_id_at (comments_list (section), 3) == "second");
    assert (endpoints.third_requests == 0);
    section.visible = true;
    assert (spin_until (() => endpoints.third_requests == 1 && has_text (section, "third root")));
    assert (text_occurrences (section, "first root") == 1);
    assert (text_occurrences (section, "second root") == 1);
    assert (text_occurrences (section, "created root") == 1);
    window.destroy ();
}

private void test_reconcile_retains_loaded_thread (bool collapsed) {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = """
        {"data":[{"id":"root-uuid","message":"original","replies_count":4,"replies":[
            {"id":"a","message":"old text"},{"id":"b","message":"deleted text"},
            {"id":"c","message":"moderated text"}]}],
            "meta":{"next":null,"has_more":false,"comments_count":5}}
        """;
        endpoints.replies_page = one_page ("d", "fourth reply");
        endpoints.returned_comment = returned_comment ("new", "posted");
        endpoints.reconciled_page = """
        {"data":[{"id":"new","message":"posted"},{"id":"root-uuid","message":"updated root","replies_count":4,
            "replies":[{"id":"a","message":"edited reply","likes_count":17},
            {"id":"b","message":"deleted text","status":"DELETED"},
            {"id":"c","message":"moderated text","is_spoiler_by_moderator":true}]}],
            "meta":{"next":null,"has_more":false,"comments_count":6}}
        """;
        var transport = new Kitsune.ApiTransport (endpoints.base_url) { token = "fixture-token" };
        var section = new Kitsune.CommentsSection (new Kitsune.ApiClient (transport), 42, test_images (endpoints));
        int count = 0;
        section.comments_count_changed.connect ((value) => { count = value; });
        var window = new Gtk.Window () {
            default_width = 760, default_height = 800, child = new Gtk.ScrolledWindow () { child = section }
        };
        window.present ();
        assert (spin_until (() => count == 5 && section.get_mapped ()));
        var toggle = find_button_widget (section, "1 more reply");
        toggle.clicked ();
        assert (spin_until (() => has_text (section, "fourth reply")));
        var row = find_label_widget (section, "fourth reply").get_ancestor (typeof (Kitsune.CommentRow));
        find_button_widget (row, "Reply").clicked ();
        var draft = comment_input (row, true);
        draft.buffer.text = "still typing";
        assert (spin_until (() => window.get_focus () == draft));
        if (collapsed) {
            toggle.clicked ();
            assert (toggle.grab_focus () && !row.get_mapped ());
        }

        // A separate post completes while the user is editing a late reply.
        comment_input (section).buffer.text = "posted";
        find_button_widget (section, "Send").clicked ();
        assert (spin_until (() => count == 6 && has_text (section, "updated root")));
        assert (!has_text (section, "old text") && has_text (section, "edited reply"));
        assert (find_reaction (section, 17) != null);
        assert (!has_text (section, "deleted text") && has_text (section, "Comment deleted"));
        assert (!has_text (section, "moderated text") && has_text (section, "Hidden by moderator"));
        assert (text_occurrences (section, "fourth reply") == 1);
        assert (comment_input (section, true) == draft && draft.buffer.text == "still typing");
        if (collapsed) {
            assert (window.get_focus () == toggle && toggle.label == "Show replies" && !draft.get_mapped ());
            toggle.clicked ();
            assert (!editor_key (draft, Gdk.Key.Return, Gdk.ModifierType.CONTROL_MASK));
            assert (draft.grab_focus ());
        } else {
            assert (window.get_focus () == draft);
        }
        assert (draft.get_mapped () && endpoints.replies_requests == 1);

        // A successful POST may precede the updated reply total on the server.
        endpoints.returned_comment = returned_comment ("e", "my response", "d");
        assert (editor_key (draft, Gdk.Key.Return, Gdk.ModifierType.CONTROL_MASK));
        assert (spin_until (() => endpoints.page_requests == 3 && transport.scheduler.active == 0));
        assert (text_occurrences (section, "fourth reply") == 1);
        assert (text_occurrences (section, "my response") == 1);
        assert (window.get_focus () == find_button_widget (row, "Reply"));
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_post_returns_focus_to_originating_thread () {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = """
        {"data":[{"id":"other","message":"unrelated"},{"id":"root-uuid","message":"target"}],
            "meta":{"next":null,"has_more":false,"comments_count":2}}
        """;
        endpoints.returned_comment = returned_comment ("reply-id", "posted", "root-uuid");
        endpoints.reconciled_page = """
        {"data":[{"id":"other","message":"unrelated"},{"id":"root-uuid","message":"target",
            "likes_count":21,"replies_count":1,"replies":[{"id":"reply-id","message":"confirmed"}]}],
            "meta":{"next":null,"has_more":false,"comments_count":3}}
        """;
        var transport = new Kitsune.ApiTransport (endpoints.base_url) { token = "fixture-token" };
        var section = new Kitsune.CommentsSection (new Kitsune.ApiClient (transport), 42, test_images (endpoints));
        var window = new Gtk.Window () { default_width = 760, default_height = 800, child = section };
        window.present ();
        assert (spin_until (() => section.get_mapped () && has_text (section, "target")));
        var row = find_label_widget (section, "target").get_ancestor (typeof (Kitsune.CommentRow));
        var reply = find_button_widget (row, "Reply");
        reply.clicked ();
        var draft = comment_input (row, true);
        draft.buffer.text = "posted";
        assert (spin_until (() => window.get_focus () == draft));
        assert (editor_key (draft, Gdk.Key.Return, Gdk.ModifierType.CONTROL_MASK));
        assert (spin_until (() => has_text (section, "confirmed")));
        assert (window.get_focus () == reply && comment_input (section, true) == null);
        assert (find_reaction (row, 21) != null);
        assert (!has_text (section, "posted") && endpoints.create_requests == 1);
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_reconcile_response_counts_and_removals () {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = """
        {"data":[{"id":"root-uuid","message":"root","replies_count":2,
            "replies":[{"id":"a","message":"first reply"}]}],
            "meta":{"next":null,"has_more":false,"comments_count":3}}
        """;
        endpoints.replies_page = one_page ("b", "second reply");
        var transport = new Kitsune.ApiTransport (endpoints.base_url) { token = "fixture-token" };
        var section = new Kitsune.CommentsSection (new Kitsune.ApiClient (transport), 42, test_images (endpoints));
        assert (spin_until (() => find_button_widget (section, "1 more reply") != null));
        var toggle = find_button_widget (section, "1 more reply");
        toggle.clicked ();
        assert (spin_until (() => has_text (section, "second reply")));
        endpoints.returned_comment = returned_comment ("new", "posted");
        endpoints.reconciled_page = """
        {"data":[{"id":"new","message":"posted"},{"id":"root-uuid","message":"three replies",
            "replies_count":3,"replies":[{"id":"a","message":"first reply"}]}],
            "meta":{"next":null,"has_more":false,"comments_count":5}}
        """;
        comment_input (section).buffer.text = "posted";
        find_button_widget (section, "Send").clicked ();
        assert (spin_until (() => has_text (section, "three replies")));
        assert (toggle.label == "1 more reply" && has_text (section, "second reply"));
        endpoints.returned_comment = returned_comment ("next", "posted again");
        endpoints.reconciled_page = """
        {"data":[{"id":"next","message":"posted again"},{"id":"root-uuid","message":"one reply",
            "replies_count":1,"replies":[{"id":"a","message":"first reply"}]}],
            "meta":{"next":null,"has_more":false,"comments_count":3}}
        """;
        comment_input (section).buffer.text = "posted again";
        find_button_widget (section, "Send").clicked ();
        assert (spin_until (() => has_text (section, "one reply")));
        assert (!has_text (section, "second reply") && !has_text (section, "posted"));
        assert (text_occurrences (section, "first reply") == 1);
        section.dispose ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_account_switch_drops_private_drafts_and_stale_actions () {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = one_page ("root-uuid", "root");
        endpoints.returned_comment = returned_comment ("created", "old draft");
        var transport = new Kitsune.ApiTransport (endpoints.base_url);
        transport.token = "first";
        var client = new Kitsune.ApiClient (transport);
        var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
        assert (spin_until (() => find_button_widget (section, "Reply") != null));
        var old_send = find_button_widget (section, "Send");
        var old_like = find_reaction (section, 0);
        comment_input (section).buffer.text = "old draft";
        find_button_widget (section, "Reply").clicked ();
        comment_input (section, true).buffer.text = "old reply";
        var old_reply = find_button_widget (section, "Send reply");

        transport.token = null;
        bool guest = has_text (section, "Sign in to comment") &&
            comment_input (section) == null &&
            comment_input (section, true) == null;
        transport.token = "second";
        old_send.clicked ();
        old_reply.clicked ();
        old_like.clicked ();
        assert (spin_until (() => transport.scheduler.active == 0 && transport.scheduler.queued == 0));
        var current = comment_input (section);
        assert (endpoints.create_requests == 0 && endpoints.like_requests == 0);
        assert (guest && current != null && current.buffer.text == "");
        assert (comment_input (section, true) == null);
        section.dispose ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_pending_account_cancels_old_mutations () {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = one_page ("root-uuid", "root");
        endpoints.returned_comment = returned_comment ("created", "old draft");
        endpoints.delay_create = true;
        endpoints.delay_like = true;
        var transport = new Kitsune.ApiTransport (endpoints.base_url);
        transport.token = "first";
        var client = new Kitsune.ApiClient (transport);
        var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
        assert (spin_until (() => find_button_widget (section, "Reply") != null));
        comment_input (section).buffer.text = "old draft";
        find_button_widget (section, "Send").clicked ();
        find_reaction (section, 0).clicked ();
        assert (spin_until (() => endpoints.create_pending && endpoints.like_pending));
        transport.set ("account-pending", true);
        assert (spin_until (() => transport.scheduler.active == 0 && transport.scheduler.queued == 0));
        assert (comment_input (section) == null);
        endpoints.release_create ();
        endpoints.release_like ();
        transport.token = "second";
        assert (comment_input (section) == null);
        endpoints.first_page = one_page ("root-uuid", "new page");
        transport.set ("account-pending", false);
        assert (spin_until (() => has_text (section, "new page")));
        assert (find_reaction (section, 0) != null);
        assert (comment_input (section).buffer.text == "");
        assert (!has_text (section, "old draft"));
        assert (endpoints.create_requests == 1 && endpoints.like_requests == 1);
        section.dispose ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_reconnect_does_not_enable_pending_replies () {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = """
    {"data":[{"id":"root-uuid","message":"root","replies_count":1,"author":{"nickname":"Alice"},"replies":[]}],"meta":{"next":null,"has_more":false,"comments_count":1}}
    """;
        endpoints.replies_page = one_page ("loaded", "loaded reply");
        endpoints.delay_replies = true;
        var transport = new Kitsune.ApiTransport (endpoints.base_url);
        var section = new Kitsune.CommentsSection (new Kitsune.ApiClient (transport), 42, test_images (endpoints));
        assert (spin_until (() => find_button_widget (section, "1 more reply") != null));
        var replies = find_button_widget (section, "1 more reply");
        replies.clicked ();
        assert (spin_until (() => endpoints.replies_pending));
        assert (!replies.sensitive);
        comments_set_offline (endpoints, transport, true);
        comments_set_offline (endpoints, transport, false);
        bool disabled = !replies.sensitive;
        endpoints.release_replies ();
        assert (spin_until (() => has_text (section, "loaded reply")));
        assert (disabled);
        section.dispose ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_authenticated_rows_and_section_are_released () {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = """
    {"data":[{"id":"root-uuid","message":"root","replies_count":1,"author":{"nickname":"Alice"},"replies":[]}],"meta":{"next":null,"has_more":false,"comments_count":1}}
    """;
        var transport = new Kitsune.ApiTransport (endpoints.base_url);
        transport.token = "fixture";
        var section = new Kitsune.CommentsSection (new Kitsune.ApiClient (transport), 42, test_images (endpoints));
        assert (spin_until (() => find_button_widget (section, "1 more reply") != null));
        var row_ref = WeakRef (find_type (section, typeof (Kitsune.CommentRow)));
        var button_ref = WeakRef (find_button_widget (section, "1 more reply"));
        var section_ref = WeakRef (section);
        endpoints.first_page = empty_page ();
        section.refresh ();
        assert (spin_until (() => has_text (section, "No comments yet")));
        section = null;
        assert (spin_until (() => row_ref.get () == null && button_ref.get () == null &&
            section_ref.get () == null));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_nested_reply_stays_in_its_thread () {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = """
        {"data":[{"id":"root-uuid","message":"original","replies_count":3,"author":{"nickname":"Alice"},
            "replies":[{"id":"first","message":"one"},{"id":"second","message":"two"},
            {"id":"third","message":"third reply","author":{"nickname":"Bob"}}]}],
            "meta":{"next":null,"has_more":false,"comments_count":4}}
        """;
        endpoints.returned_comment = returned_comment ("new", "fourth reply", "third");
        var transport = new Kitsune.ApiTransport (endpoints.base_url) { token = "fixture-token" };
        var section = new Kitsune.CommentsSection (new Kitsune.ApiClient (transport), 42, test_images (endpoints));
        assert (spin_until (() => has_text (section, "third reply")));
        var row = find_label_widget (section, "third reply").get_ancestor (typeof (Kitsune.CommentRow));
        find_button_widget (row, "Reply").clicked ();
        assert (has_text (row, "Reply to Bob"));
        comment_input (row, true).buffer.text = "fourth reply";
        find_button_widget (row, "Send reply").clicked ();
        // The list GET still returns only the previous three embedded replies.
        assert (spin_until (() => endpoints.page_requests == 2 && transport.scheduler.active == 0));
        assert (text_occurrences (section, "fourth reply") == 1 && comment_input (section, true) == null);
        var root = find_label_widget (section, "original").get_ancestor (typeof (Gtk.ListBoxRow));
        assert (find_label_widget (section, "fourth reply").is_ancestor (root));
        var parser = new Json.Parser ();
        parser.load_from_data (endpoints.request_body, -1);
        assert (parser.get_root ().get_object ().get_string_member ("parent_id") == "third");
        section.dispose ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_guest_login_and_initial_load () {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = one_page ("root-uuid", "first").replace (
            "\"next\":null,\"has_more\":false", "\"next\":\"next-cursor\",\"has_more\":true");
        endpoints.next_page = one_page ("second", "second");
        endpoints.delay_page = true;
        var transport = new Kitsune.ApiTransport (endpoints.base_url);
        var section = new Kitsune.CommentsSection (new Kitsune.ApiClient (transport), 42, test_images (endpoints));
        int logins = 0;
        int notifications = 0;
        section.login_requested.connect (() => { logins++; });
        section.notify["initial-load-pending"].connect (() => { notifications++; });
        assert (section.initial_load_pending && spin_until (() => endpoints.page_pending));
        var login = find_label_widget (section, "Sign in to comment").get_ancestor (typeof (Gtk.Button)) as Gtk.Button;
        assert (login != null && login.visible);
        login.clicked ();
        section.set_closed (true);
        login.clicked ();
        assert (!login.visible && logins == 1 && endpoints.create_requests == 0);
        section.set_closed (false);
        endpoints.release_page ();
        assert (spin_until (() => !section.initial_load_pending && has_text (section, "first")));
        assert (notifications == 1);
        var window = show_comments (section);
        assert (spin_until (() => has_text (section, "second")));
        assert (notifications == 1 && !section.initial_load_pending);
        var end = find_label_widget (section, "That's all!");
        assert (end.get_mapped ());
        endpoints.fail_first = true;
        section.refresh ();
        assert (section.initial_load_pending && !end.visible);
        assert (spin_until (() => !section.initial_load_pending && has_text (section, "Failed to load comments")));
        assert (!end.visible);
        transport.token = "fixture-token";
        assert (section.initial_load_pending);
        transport.set ("account-pending", true);
        assert (!section.initial_load_pending && !login.visible && comment_input (section) == null);
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private bool editor_key (Gtk.Widget widget, uint key, Gdk.ModifierType state = 0) {
    var composer = widget.get_ancestor (typeof (Kitsune.CommentComposer));
    var controllers = composer.observe_controllers ();
    for (uint index = 0; index < controllers.get_n_items (); index++) {
        var keys = controllers.get_item (index) as Gtk.EventControllerKey;
        if (keys != null && keys.propagation_phase == Gtk.PropagationPhase.CAPTURE) {
            bool handled;
            Signal.emit_by_name (keys, "key-pressed", key, 0, state, out handled);
            return handled;
        }
    }
    assert_not_reached ();
}

private void test_first_reply_immediate_dismissal (bool just_opened) {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = one_page ("root-uuid", "First");
        var transport = new Kitsune.ApiTransport (endpoints.base_url) { token = "fixture-token" };
        var section = new Kitsune.CommentsSection (new Kitsune.ApiClient (transport), 42, test_images (endpoints));
        var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        var tab = new Gtk.Button.with_label ("Comments");
        page.append (tab);
        section.visible = !just_opened;
        page.append (section);
        var window = new Gtk.Window () { default_width = 390, default_height = 660, child = page };
        // On a fresh window the first text input can be an inline reply.
        window.set_focus (tab);
        window.present ();
        assert (spin_until (() => find_button_widget (section, "Reply") != null && page.get_mapped ()));
        var button = find_button_widget (section, "Reply");
        if (just_opened) {
            section.visible = true;
        } else {
            assert (spin_until (() => button.get_height () > 0 && window.get_focus () == tab));
        }
        button.clicked ();
        var reply = comment_input (section, true);
        assert (reply != null && reply.get_mapped () && window.get_focus () == reply);
        reply.buffer.text = "Draft";
        assert (editor_key (reply, Gdk.Key.Escape));
        // Process any pending input-method events after removal.
        spin_for (120);
        assert (comment_input (section, true) == null && window.get_focus () == button);
        assert (endpoints.create_requests == 0);
        button.clicked ();
        var next = comment_input (section, true);
        assert (!editor_key (next, Gdk.Key.a) && next.editable);
        assert (spin_until (() => next.get_height () > 0 && next.editable));
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_multiline_draft_and_reply_dismissal () {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = one_page ("root-uuid", "first version");
        endpoints.returned_comment = returned_comment ("created", "sent");
        var transport = new Kitsune.ApiTransport (endpoints.base_url) { token = "fixture-token" };
        var section = new Kitsune.CommentsSection (new Kitsune.ApiClient (transport), 42, test_images (endpoints));
        var window = new Gtk.Window () {
            default_width = 360, default_height = 660, child = new Gtk.ScrolledWindow () { child = section }
        };
        section.set_narrow (true);
        window.present ();
        assert (spin_until (() => section.get_mapped () && has_text (section, "first version")));
        var main = comment_input (section);
        var send = find_button_widget (section, "Send");
        assert (!send.sensitive && !main.accepts_tab);
        string text = "  First line\nSecond line\nThird line\nFourth line  ";
        main.buffer.text = text;
        var area = main.get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
        assert (spin_until (() => area.get_height () > 56 && send.sensitive));
        assert (!editor_key (main, Gdk.Key.Return));
        find_button_widget (section, "Reply").clicked ();
        var reply = comment_input (section, true);
        assert (reply != null && spin_until (() => window.get_focus () == reply));
        reply.buffer.text = "private\nreply";
        var reply_box = reply.get_ancestor (typeof (Kitsune.CommentComposer));
        var spoiler = find_check_button (reply_box, "Spoiler");
        spoiler.active = true;
        int unmaps = 0;
        reply.unmap.connect (() => { unmaps++; });
        endpoints.first_page = one_page ("root-uuid", "fresh text");
        section.refresh ();
        assert (window.get_focus () == reply && reply.get_mapped ());
        assert (spin_until (() => has_text (section, "fresh text")));
        assert (main.buffer.text == text && comment_input (section, true) == reply);
        assert (window.get_focus () == reply && unmaps == 0);
        assert (reply.buffer.text == "private\nreply" && spoiler.active);
        var cancel = find_type (reply_box, typeof (Gtk.Button)) as Gtk.Button;
        assert (cancel != null && cancel.tooltip_text == "Cancel reply");
        cancel.clicked ();
        assert (comment_input (section, true) == null);
        var button = find_button_widget (section, "Reply");
        assert (window.get_focus () == button);
        button.clicked ();
        reply = comment_input (section, true);
        assert (reply != null && reply.buffer.text == "");
        assert (editor_key (reply, Gdk.Key.Escape));
        assert (comment_input (section, true) == null && endpoints.create_requests == 0);
        assert (main.grab_focus ());
        assert (editor_key (main, Gdk.Key.Return, Gdk.ModifierType.CONTROL_MASK));
        assert (spin_until (() => endpoints.create_requests == 1 && main.buffer.text == ""));
        var parser = new Json.Parser ();
        parser.load_from_data (endpoints.request_body, -1);
        assert (parser.get_root ().get_object ().get_string_member ("message") == text);
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private bool inside_comments_viewport (Gtk.Widget widget, Gtk.ScrolledWindow viewport) {
    Graphene.Rect bounds;
    if (!widget.compute_bounds (viewport, out bounds)) {
        return false;
    }
    return widget.get_mapped () && bounds.size.height > 0 && bounds.origin.y >= -1 &&
        bounds.origin.y + bounds.size.height <= viewport.get_height () + 1;
}

private bool comment_cursor_visible (Gtk.TextView editor) {
    Gtk.TextIter cursor;
    Gdk.Rectangle line;
    Gdk.Rectangle visible;
    editor.buffer.get_iter_at_mark (out cursor, editor.buffer.get_insert ());
    editor.get_iter_location (cursor, out line);
    editor.get_visible_rect (out visible);
    return line.y >= visible.y && line.y + line.height <= visible.y + visible.height;
}

private void test_reply_focus_in_scrolled_page () {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = one_page ("root-uuid", "A comment near the bottom");
        var transport = new Kitsune.ApiTransport (endpoints.base_url) { token = "fixture-token" };
        var section = new Kitsune.CommentsSection (new Kitsune.ApiClient (transport), 42, test_images (endpoints));
        section.set_narrow (true);
        var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        page.append (new Gtk.Box (Gtk.Orientation.VERTICAL, 0) { height_request = 640 });
        page.append (section);
        page.append (new Gtk.Box (Gtk.Orientation.VERTICAL, 0) { height_request = 640 });
        var viewport = new Gtk.ScrolledWindow () { child = page, vexpand = true };
        var keyboard = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) { visible = false, height_request = 300 };
        var layout = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        layout.append (viewport);
        layout.append (keyboard);
        var window = new Gtk.Window () { default_width = 360, default_height = 600, child = layout };
        window.present ();
        assert (spin_until (() => find_button_widget (section, "Reply") != null));
        var button = find_button_widget (section, "Reply");
        // The request can finish before the first frame. Tab navigation
        // needs a mapped, allocated button for GtkViewport to scroll to.
        assert (spin_until (() => button.get_mapped () && button.get_height () > 0));
        assert (button.grab_focus ());
        assert (spin_until (() => inside_comments_viewport (button, viewport)));
        button.clicked ();
        var reply = comment_input (section, true);
        var box = reply.get_ancestor (typeof (Kitsune.CommentComposer));
        assert (spin_until (() => window.get_focus () == reply && inside_comments_viewport (box, viewport)));
        reply.buffer.text = string.nfill (600, 'x');
        assert (spin_until (() => reply.get_height () >= 150 && inside_comments_viewport (box, viewport)));
        keyboard.visible = true;
        assert (spin_until (() => viewport.get_height () <= 300 && inside_comments_viewport (box, viewport)));
        Gtk.TextIter end, anchor;
        reply.buffer.get_end_iter (out end);
        anchor = end;
        assert (anchor.backward_char ());
        reply.buffer.select_range (end, anchor);
        reply.scroll_mark_onscreen (reply.buffer.get_insert ());
        assert (spin_until (() => comment_cursor_visible (reply)));
        keyboard.height_request = keyboard.get_height () + viewport.get_height () - 164;
        assert (spin_until (() => viewport.get_height () <= 164 && inside_comments_viewport (box, viewport) &&
            comment_cursor_visible (reply)));
        Gtk.TextIter first, last;
        assert (reply.buffer.get_selection_bounds (out first, out last));
        assert (first.equal (anchor) && last.equal (end));
        var inner = (Gtk.ScrolledWindow) reply.get_ancestor (typeof (Gtk.ScrolledWindow));
        assert (inner.vadjustment.value > 0);
        inner.vadjustment.value = 0;
        spin_for (300);
        assert (inner.vadjustment.value == 0 && !comment_cursor_visible (reply));
        assert (reply.buffer.get_selection_bounds (out first, out last));
        assert (first.equal (anchor) && last.equal (end));
        // Moving focus within the composer does not change its height.
        // Shift+Tab back into the text still needs to reveal the cursor.
        var spoiler = find_check_button (box, "Spoiler");
        assert (spoiler.grab_focus ());
        assert (box.child_focus (Gtk.DirectionType.TAB_BACKWARD));
        assert (window.get_focus () == reply);
        assert (spin_until (() => comment_cursor_visible (reply)));
        assert (reply.buffer.get_selection_bounds (out first, out last));
        assert (first.equal (anchor) && last.equal (end));
        keyboard.height_request = 460;
        assert (spin_until (() => viewport.get_height () <= 140 && inside_comments_viewport (reply, viewport)));
        keyboard.visible = false;
        assert (spin_until (() => viewport.get_height () > 500 && reply.get_height () >= 150));
        window.set_focus (null);
        viewport.vadjustment.value = 0;
        reply.buffer.text = "Unfocused draft";
        spin_for (350);
        assert (viewport.vadjustment.value == 0 && window.get_focus () == null);
        assert (spoiler.grab_focus ());
        assert (!editor_key (spoiler, Gdk.Key.Return, Gdk.ModifierType.CONTROL_MASK));
        assert (editor_key (spoiler, Gdk.Key.Escape));
        assert (comment_input (section, true) == null && window.get_focus () == button);
        assert (endpoints.create_requests == 0);
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_failed_keyboard_submit_keeps_focus () {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = one_page ("root-uuid", "A comment");
        endpoints.create_status = 500;
        endpoints.delay_create = true;
        var transport = new Kitsune.ApiTransport (endpoints.base_url) { token = "fixture-token" };
        var section = new Kitsune.CommentsSection (new Kitsune.ApiClient (transport), 42, test_images (endpoints));
        var window = new Gtk.Window () { default_width = 540, default_height = 580, child = section };
        window.present ();
        assert (spin_until (() => find_button_widget (section, "Reply") != null));
        var main = comment_input (section);
        assert (main.grab_focus ());
        main.buffer.text = "One\ntwo";
        var composer = main.get_ancestor (typeof (Kitsune.CommentComposer));
        var send = find_button_widget (composer, "Send");
        var spoiler = find_check_button (composer, "Spoiler");
        spoiler.active = true;
        assert (composer.has_css_class ("marked-spoiler"));
        assert (spin_until (() => send.get_width () > 0));
        int width = send.get_width ();
        assert (editor_key (main, Gdk.Key.KP_Enter, Gdk.ModifierType.CONTROL_MASK));
        assert (spin_until (() => endpoints.create_pending && !main.editable));
        var spinner = find_type (send.get_parent (), typeof (Adw.Spinner));
        assert (spinner != null && spinner.get_mapped () && send.has_css_class ("sending"));
        assert (send.get_width () == width);
        endpoints.release_create ();
        assert (spin_until (() => main.editable && has_text (section, "Failed to post comment")));
        assert (window.get_focus () == main && main.buffer.text == "One\ntwo");
        assert (!spinner.visible && !send.has_css_class ("sending") && send.sensitive);
        assert (spoiler.active && composer.has_css_class ("marked-spoiler"));
        spoiler.active = false;
        assert (!composer.has_css_class ("marked-spoiler"));
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_long_spoiler_and_nickname_fit_phone () {
    try {
        var endpoints = new CommentsEndpoints ();
        string url = "https://example.invalid/" + string.nfill (120, 'a');
        var item = new Kitsune.Comment () {
            id = "spoiler", is_spoiler = true, message = url, created_at = "2024-01-02T03:04:05Z"
        };
        item.author.nickname = string.nfill (96, 'B');
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url) { token = "fixture-token" });
        var row = new Kitsune.CommentRow (item, test_images (endpoints), client, 42);
        var window = new Gtk.Window () { default_width = 320, default_height = 480, child = row };
        window.present ();
        assert (spin_until (() => row.get_width () > 0));
        assert (!has_text (row, url));
        var reveal = find_button_widget (row, "Show spoiler");
        reveal.clicked ();
        var label = find_label_widget (row, url);
        assert (label != null && label.selectable && label.is_ancestor (reveal.get_prev_sibling ()));
        assert (spin_until (() => label.get_width () > 0 && label.get_layout ().get_line_count () > 1));
        assert (label.get_layout ().get_text () == url && label.get_text () == url);
        assert (window.get_width () == 320 && row.get_width () == 320);
        assert (find_label_widget (row, item.author.nickname).get_layout ().is_ellipsized ());
        reveal.clicked ();
        assert (!has_text (row, url));
        // Reopening during collapse must replace the closing frame and
        // must not let an earlier completion remove the new label.
        reveal.clicked ();
        var panel = reveal.get_prev_sibling ();
        assert (spin_until (() => panel.visible && panel.opacity == 1 && has_text (row, url)));
        assert (text_occurrences (row, url) == 1);
        reveal.clicked ();
        assert (!has_text (row, url));
        assert (spin_until (() => !panel.visible && panel.get_first_child () == null));
        var settings = window.get_settings ();
        bool animations = settings.gtk_enable_animations;
        settings.gtk_enable_animations = false;
        reveal.clicked ();
        assert (panel.visible && panel.opacity == 1 && has_text (row, url));
        reveal.clicked ();
        assert (!panel.visible && panel.get_first_child () == null);
        settings.gtk_enable_animations = animations;
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_reply_failure_continues_at_failed_cursor () {
    try {
        var endpoints = new CommentsEndpoints ();
        endpoints.first_page = one_page ("root-uuid", "root").replace ("\"replies\":[]", "\"replies_count\":3");
        endpoints.replies_page = one_page ("one", "first reply").replace (
            "\"next\":null,\"has_more\":false", "\"next\":\"replies-cursor\",\"has_more\":true");
        endpoints.replies_next_page = one_page ("two", "second reply");
        endpoints.fail_replies_next_once = true;
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
        var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
        assert (spin_until (() => find_button_widget (section, "3 more replies") != null));
        var load = find_button_widget (section, "3 more replies");
        load.clicked ();
        assert (spin_until (() => has_text (section, "Failed to load replies")));
        assert (load.sensitive && load.label == "Retry" && has_text (section, "first reply"));
        load.clicked ();
        assert (spin_until (() => has_text (section, "second reply")));
        assert (endpoints.replies_requests == 1 && endpoints.replies_next_requests == 2);
        assert (text_occurrences (section, "first reply") == 1 && load.label == "Hide replies");
        load.clicked ();
        assert (load.label == "Show replies");
        load.clicked ();
        assert (load.label == "Hide replies" && endpoints.replies_requests == 1);
        section.dispose ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();
    Test.add_func ("/comments/first-reply-before-layout", () => { test_first_reply_immediate_dismissal (true); });
    Test.add_func ("/comments/first-reply-immediate-dismissal", () => { test_first_reply_immediate_dismissal (false); });
    Test.add_func ("/comments/loading-empty-composer", test_loading_empty_and_composer);
    Test.add_func ("/comments/roots-replies-order-markup", test_roots_replies_order_and_markup);
    Test.add_func ("/comments/paging-tab-layout", test_paging_waits_for_tab_layout);
    Test.add_func ("/comments/scroll-near-end", test_scroll_near_end_and_remap);
    Test.add_func ("/comments/cursor-and-replies", test_cursor_in_flight_guard_and_reply_loading);
    Test.add_func ("/comments/error-retry", test_error_retry);
    Test.add_func ("/comments/tombstone-avatar", test_tombstone_deleted_author_and_no_avatar_fallback);
    Test.add_func ("/comments/spoilers", test_spoilers);
    Test.add_func ("/comments/closed", test_closed_state);
    Test.add_func ("/comments/dispose-page", test_dispose_cancels_delayed_page);
    Test.add_func ("/comments/dispose-replies", test_dispose_cancels_delayed_replies);
    Test.add_func ("/comments/dispose-avatar", test_dispose_cancels_delayed_avatar);
    Test.add_func ("/comments/auth-submit-spoiler-double-click-reconcile", test_authenticated_submit_spoiler_double_click_and_reconcile);
    Test.add_func ("/comments/reconcile-order-returned-data", test_reconcile_applies_order_and_returned_comment_data);
    Test.add_func ("/comments/reconcile-retains-optimistic-only", test_reconcile_retains_absent_optimistic_root);
    Test.add_func ("/comments/empty-local", test_empty_comment_is_local);
    Test.add_func ("/comments/reply-parent-dedup-reconcile", test_reply_uses_parent_and_deduplicates_reconcile);
    Test.add_func ("/comments/submit-errors", test_submit_errors);
    Test.add_func ("/comments/like-rollback-double-click", test_like_rollback_and_double_click);
    Test.add_func ("/comments/offline-actions", test_offline_disables_mutations_and_loading_but_not_spoilers);
    Test.add_func ("/comments/dispose-create", test_dispose_cancels_delayed_create);
    Test.add_func ("/comments/replies-cursor-pages", test_replies_automatically_load_cursor_pages_with_dedup);
    Test.add_func ("/comments/load-more-retry", test_failed_load_more_can_retry_same_cursor);
    Test.add_func ("/comments/reconcile-retains-tail-cursor", test_reconcile_retains_later_roots_and_next_cursor);
    Test.add_func ("/comments/account-switch", test_account_switch_drops_private_drafts_and_stale_actions);
    Test.add_func ("/comments/reconnect-pending-replies", test_reconnect_does_not_enable_pending_replies);
    Test.add_func ("/comments/release-rows-section", test_authenticated_rows_and_section_are_released);
    Test.add_func ("/comments/pending-account", test_pending_account_cancels_old_mutations);
    Test.add_func ("/comments/login-and-initial-load", test_guest_login_and_initial_load);
    Test.add_func ("/comments/multiline-and-reply-drafts", test_multiline_draft_and_reply_dismissal);
    Test.add_func ("/comments/reply-viewport", test_reply_focus_in_scrolled_page);
    Test.add_func ("/comments/failed-keyboard-submit", test_failed_keyboard_submit_keeps_focus);
    Test.add_func ("/comments/long-spoiler-phone", test_long_spoiler_and_nickname_fit_phone);
    Test.add_func ("/comments/replies-retry-cursor", test_reply_failure_continues_at_failed_cursor);
    Test.add_func ("/comments/nested-reply", test_nested_reply_stays_in_its_thread);
    Test.add_func ("/comments/reconcile-expanded", () => { test_reconcile_retains_loaded_thread (false); });
    Test.add_func ("/comments/reconcile-collapsed", () => { test_reconcile_retains_loaded_thread (true); });
    Test.add_func ("/comments/reconcile-origin-focus", test_post_returns_focus_to_originating_thread);
    Test.add_func ("/comments/reconcile-counts", test_reconcile_response_counts_and_removals);
    return Test.run ();
}
