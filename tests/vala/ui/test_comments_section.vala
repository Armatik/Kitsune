// SPDX-License-Identifier: GPL-3.0-or-later

private class CommentsEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal string first_page = "";
    internal string next_page = "";
    internal string replies_page = "";
    internal bool fail_first = false;
    internal bool delay_page = false;
    internal bool delay_avatar = false;
    internal bool delay_replies = false;
    internal bool reply_disconnected = false;
    internal int page_requests = 0;
    internal int next_requests = 0;
    internal int replies_requests = 0;
    private Soup.ServerMessage? delayed_page = null;
    private Soup.ServerMessage? delayed_avatar = null;
    private Soup.ServerMessage? delayed_replies = null;
    internal bool page_pending { get { return delayed_page != null; } }
    internal bool avatar_pending { get { return delayed_avatar != null; } }
    internal bool replies_pending { get { return delayed_replies != null; } }

    internal CommentsEndpoints () throws GLib.Error {
        server = new Soup.Server (null);
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    internal void release_page () {
        if (delayed_page != null) {
            delayed_page.set_status (200, null);
            delayed_page.set_response ("application/json", Soup.MemoryUse.COPY, first_page.data);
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

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
                                 string path, GLib.HashTable<string, string>? query) {
        if (path == "/avatar.png") {
            if (delay_avatar) {
                delayed_avatar = message;
                message.pause ();
            } else {
                message.set_status (404, null);
            }
            return;
        }
        if (path == "/anime/releases/42/comments") {
            page_requests++;
            if (query != null && query.lookup ("cursor") == "next-cursor") {
                next_requests++;
                message.set_status (200, null);
                message.set_response ("application/json", Soup.MemoryUse.COPY, next_page.data);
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

private int list_length (Gtk.ListBox list) {
    int count = 0;
    for (var row = list.get_first_child (); row != null; row = row.get_next_sibling ()) {
        count++;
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
    assert (find_type (section, typeof (Adw.EntryRow)) != null);
    assert (comments_list (section) != null);
    assert (comments_list (section).show_separators);
    assert (spin_until (() => endpoints.page_pending));
    endpoints.release_page ();
    if (!spin_until (() => has_text (section, "No comments yet"))) {
        GLib.Test.fail_printf ("empty page was not rendered after %d requests", endpoints.page_requests);
    }
    assert (comments_list (section).visible == false);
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
    assert (list_length (comments_list (section)) == 5);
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
    assert (spin_until (() => {
        var button = find_button_widget (section, "Load more");
        return button != null && button.visible;
    }));
    var more = find_button_widget (section, "Load more");
    more.clicked ();
    more.clicked ();
    assert (spin_until (() => endpoints.next_requests == 1 && has_text (section, "second root")));
    spin_for (20);
    assert (endpoints.next_requests == 1);
    assert (text_occurrences (section, "root") == 1);
    assert (text_occurrences (section, "second root") == 1);
    assert (list_length (comments_list (section)) == 3);
    more.clicked ();
    spin_for (20);
    assert (endpoints.next_requests == 1);
    assert (list_length (comments_list (section)) == 3);
    var replies = find_button_widget (section, "Show replies");
    assert (replies != null);
    replies.clicked ();
    assert (spin_until (() => endpoints.replies_requests == 1 && has_text (section, "loaded reply")));
    assert (text_occurrences (section, "embedded reply") == 1);
    assert (text_occurrences (section, "loaded reply") == 1);
    assert (list_length (comments_list (section)) == 4);
    section.dispose ();
}

private void test_error_retry () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = empty_page ();
    endpoints.fail_first = true;
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    assert (spin_until (() => has_text (section, "Failed to load comments")));
    var retry = find_button_widget (section, "Retry");
    assert (retry != null);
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
    assert (has_text (row, "Spoiler"));
    assert (!has_text (row, "ordinary secret"));
    var reveal = find_button_widget (row, "Show spoiler");
    assert (reveal != null);
    reveal.clicked ();
    assert (has_text (row, "ordinary secret"));
    assert (!has_text (row, "Spoiler"));
    row.reveal_spoiler ();

    var moderated = comment_from_json ("{\"id\":\"moderated\",\"message\":\"moderated secret\",\"is_spoiler\":true,\"is_spoiler_by_moderator\":true,\"author\":{\"nickname\":\"Alice\"},\"replies\":[]}");
    var hidden = new Kitsune.CommentRow (moderated, images);
    assert (has_text (hidden, "Hidden by moderator"));
    assert (find_button_widget (hidden, "Show spoiler") == null);
    hidden.reveal_spoiler ();
    assert (!has_text (hidden, "moderated secret"));
    row.dispose ();
    hidden.dispose ();
}

private void test_closed_state () {
    var endpoints = new CommentsEndpoints ();
    endpoints.first_page = empty_page ();
    var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (endpoints.base_url));
    var section = new Kitsune.CommentsSection (client, 42, test_images (endpoints));
    section.set_closed (true);
    assert (spin_until (() => has_text (section, "Comments are closed")));
    var composer = find_type (section, typeof (Adw.EntryRow)) as Adw.EntryRow;
    assert (!composer.sensitive);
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
        var button = find_button_widget (section, "Show replies");
        return button != null && button.sensitive;
    }));
    find_button_widget (section, "Show replies").clicked ();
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

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    Gtk.init ();
    Adw.init ();
    Test.add_func ("/comments/loading-empty-composer", test_loading_empty_and_composer);
    Test.add_func ("/comments/roots-replies-order-markup", test_roots_replies_order_and_markup);
    Test.add_func ("/comments/cursor-and-replies", test_cursor_in_flight_guard_and_reply_loading);
    Test.add_func ("/comments/error-retry", test_error_retry);
    Test.add_func ("/comments/tombstone-avatar", test_tombstone_deleted_author_and_no_avatar_fallback);
    Test.add_func ("/comments/spoilers", test_spoilers);
    Test.add_func ("/comments/closed", test_closed_state);
    Test.add_func ("/comments/dispose-page", test_dispose_cancels_delayed_page);
    Test.add_func ("/comments/dispose-replies", test_dispose_cancels_delayed_replies);
    Test.add_func ("/comments/dispose-avatar", test_dispose_cancels_delayed_avatar);
    return Test.run ();
}
