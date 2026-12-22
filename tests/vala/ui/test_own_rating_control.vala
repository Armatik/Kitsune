// SPDX-License-Identifier: GPL-3.0-or-later

private class OwnRatingControlEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal string own_rating = "{\"release_id\":42,\"score\":7}";
    internal uint mutation_status = 200;
    internal bool delay_get = false;
    internal bool delay_mutation = false;
    internal bool fail_transport = false;
    internal bool request_arrived = false;
    internal int get_requests = 0;
    internal int post_requests = 0;
    internal int delete_requests = 0;
    internal string request_body = "";
    private Soup.ServerMessage? delayed_message = null;
    private string delayed_method = "";

    internal OwnRatingControlEndpoints () throws GLib.Error {
        server = new Soup.Server (null);
        server.add_handler ("/anime/releases/42/rating", handle_rating);
        server.listen_local (0, 0);
        base_url = "http://127.0.0.1:%u".printf (server.get_uris ().data.get_port ());
    }

    ~OwnRatingControlEndpoints () {
        release_delayed (200);
        server.disconnect ();
    }

    internal void release_delayed (uint status) {
        if (delayed_message == null) {
            return;
        }
        var message = delayed_message;
        delayed_message = null;
        message.set_status (status, null);
        if (status >= 200 && status < 300) {
            string response = delayed_method == "GET"
                ? own_rating
                : delayed_method == "POST"
                    ? "{\"release_id\":42,\"score\":7}"
                    : "{\"release_id\":42,\"score\":null}";
            message.set_response ("application/json", Soup.MemoryUse.COPY, response.data);
        }
        message.unpause ();
        delayed_method = "";
    }

    private void handle_rating (Soup.Server server, Soup.ServerMessage message, string path, GLib.HashTable? query) {
        if (fail_transport) {
            try {
                message.get_socket ().close ();
            } catch (GLib.Error error) {
            }
            return;
        }
        string method = message.get_method ();
        request_body = (string) message.get_request_body ().flatten ().get_data ();
        if (method == "GET") {
            get_requests++;
        } else if (method == "POST") {
            post_requests++;
        } else if (method == "DELETE") {
            delete_requests++;
        }
        if ((method == "GET" && delay_get) || (method != "GET" && delay_mutation)) {
            delayed_message = message;
            delayed_method = method;
            request_arrived = true;
            message.pause ();
            return;
        }
        uint status = method == "GET" ? 200 : mutation_status;
        message.set_status (status, null);
        if (status >= 200 && status < 300) {
            string response = method == "GET"
                ? own_rating
                : method == "POST"
                    ? "{\"release_id\":42,\"score\":7}"
                    : "{\"release_id\":42,\"score\":null}";
            message.set_response ("application/json", Soup.MemoryUse.COPY, response.data);
        }
    }
}

private Gtk.Widget? own_find_descendant (Gtk.Widget root, GLib.Type type) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type) {
            return child;
        }
        var found = own_find_descendant (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Image? own_find_icon (Gtk.Widget root, string resource) {
    var image = root as Gtk.Image;
    if (image != null && image.name == resource) {
        return image;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = own_find_icon (child, resource);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Widget? own_find_named (Gtk.Widget root, string name) {
    if (root.name == name) {
        return root;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = own_find_named (child, name);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? own_summary_button (Kitsune.OwnRatingControl control) {
    return own_find_descendant (control, typeof (Gtk.Button)) as Gtk.Button;
}

private bool own_has_label (Gtk.Widget root, string text) {
    var label = root as Gtk.Label;
    if (label != null && label.label == text) {
        return true;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (own_has_label (child, text)) {
            return true;
        }
    }
    return false;
}

private Gtk.Button? own_score_button (Gtk.Widget root, int score) {
    string tooltip = score == 0 ? "Do not rate" : "Rate %d".printf (score);
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.tooltip_text == tooltip) {
            return button;
        }
        var found = own_score_button (child, score);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? own_labeled_button (Gtk.Widget root, string label) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.label == label) {
            return button;
        }
        var found = own_labeled_button (child, label);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void own_collect_score_buttons (Gtk.Widget root, GLib.GenericArray<Gtk.Button> buttons) {
    var button = root as Gtk.Button;
    if (button != null && button.tooltip_text != null && button.tooltip_text.has_prefix ("Rate ")) {
        buttons.add (button);
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        own_collect_score_buttons (child, buttons);
    }
}

private Adw.Dialog? own_editor_dialog () {
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        var dialog = own_find_descendant (toplevel, typeof (Adw.Dialog)) as Adw.Dialog;
        if (dialog != null && dialog.get_mapped ()) {
            return dialog;
        }
    }
    return null;
}

private bool own_spin_until (owned GLib.SourceFunc condition, int timeout_ms = 5000) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (!condition ()) {
        if (timer.elapsed () * 1000 > timeout_ms) {
            return false;
        }
        while (GLib.MainContext.default ().iteration (false)) {}
        GLib.Thread.usleep (2000);
    }
    return true;
}

private void own_spin_for (int milliseconds) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (timer.elapsed () * 1000 < milliseconds) {
        while (GLib.MainContext.default ().iteration (false)) {}
        GLib.Thread.usleep (2000);
    }
}

private Kitsune.OwnRatingControl own_control (OwnRatingControlEndpoints endpoints, bool authenticated = true,
                                               Kitsune.RatingHistoryStore? history = null,
                                               Kitsune.ApiTransport? transport = null) {
    var actual_transport = transport ?? new Kitsune.ApiTransport (endpoints.base_url);
    if (authenticated) {
        actual_transport.token = "fixture-token";
    }
    var release = new Kitsune.Release ();
    release.id = 42;
    release.name.main = "Fixture release";
    release.year = 2024;
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path ("/tmp/kitsune-own-rating-test"));
    return new Kitsune.OwnRatingControl (new Kitsune.ApiClient (actual_transport), release, loader, history);
}

private void own_set_offline (OwnRatingControlEndpoints endpoints, Kitsune.ApiTransport transport,
                              bool offline) {
    endpoints.fail_transport = offline;
    bool completed = false;
    transport.request_json.begin ("GET", "/anime/releases/42/rating", null, null, (source, result) => {
        try {
            transport.request_json.end (result);
        } catch (Kitsune.ApiError error) {
        }
        completed = true;
    });
    assert (own_spin_until (() => completed));
    assert (transport.offline == offline);
}

private void own_save_screenshot (Gtk.Widget widget, string path) {
    var paintable = new Gtk.WidgetPaintable (widget);
    var snapshot = new Gtk.Snapshot ();
    paintable.snapshot (snapshot, widget.get_allocated_width (), widget.get_allocated_height ());
    var node = snapshot.to_node ();
    assert (node != null);
    var renderer = new Gsk.CairoRenderer ();
    assert (renderer.realize_for_display (Gdk.Display.get_default ()));
    var texture = renderer.render_texture (node, null);
    assert (texture.save_to_png (path));
    Test.message ("Screenshot %s, %dx%d CSS px, scale %d", path,
        widget.get_allocated_width (), widget.get_allocated_height (), widget.get_scale_factor ());
    renderer.unrealize ();
}

private Adw.ApplicationWindow own_show (Kitsune.OwnRatingControl control, int width = 600) {
    var window = new Adw.ApplicationWindow (null);
    window.default_width = width;
    window.default_height = 650;
    window.set_content (control);
    window.present ();
    return window;
}

private void own_open_editor (Kitsune.OwnRatingControl control) {
    own_summary_button (control).clicked ();
    assert (own_spin_until (() => own_score_button (control, 7) != null || own_editor_dialog () != null));
}

private void test_anonymous_click_requests_login_toast_without_get () {
    var endpoints = new OwnRatingControlEndpoints ();
    var control = own_control (endpoints, false);
    Adw.Toast? toast = null;
    control.toast_requested.connect ((value) => { toast = value; });
    own_spin_for (50);
    assert (endpoints.get_requests == 0);
    assert (own_has_label (control, "—"));
    var icon = own_find_icon (control, "/net/armatik/Kitsune/rating-own-symbolic.svg");
    assert (icon == null);
    var star = own_find_icon (control, "own-rating-star");
    assert (star.has_css_class ("rating-summary-neutral"));
    var paintable = Gtk.IconTheme.get_for_display (Gdk.Display.get_default ()).lookup_icon (
        "net.armatik.Kitsune.starred-symbolic", null, 16, 1, Gtk.TextDirection.NONE, 0);
    assert (paintable is Gtk.SymbolicPaintable);
    assert (own_summary_button (control).has_css_class ("rating-summary-neutral"));
    assert (!own_has_label (control, "Sign in to rate releases"));
    assert (own_summary_button (control).sensitive);
    own_summary_button (control).clicked ();
    assert (toast != null);
    assert (toast.title == "Sign in to rate releases");
    assert (toast.button_label == "Sign in");
    assert (own_find_descendant (control, typeof (Gtk.Popover)) == null);
    assert (endpoints.get_requests == 0);
    assert (endpoints.post_requests == 0);
    assert (endpoints.delete_requests == 0);
}

private void test_authenticated_initial_get_and_flat_score_style () {
    var endpoints = new OwnRatingControlEndpoints ();
    var control = own_control (endpoints);
    assert (own_spin_until (() => endpoints.get_requests == 1 && own_has_label (control, "7")));
    var summary = own_summary_button (control);
    assert (summary.has_css_class ("flat"));
    assert (summary.has_css_class ("rating-summary-button"));
    assert (summary.margin_top == 0 && summary.margin_bottom == 0);
    assert (summary.margin_start == 0 && summary.margin_end == 0);
    assert (!summary.has_css_class ("card"));
    assert (!summary.has_css_class ("pill"));
    var icon = own_find_icon (summary, "/net/armatik/Kitsune/rating-own-symbolic.svg");
    assert (icon == null);
    assert (summary.has_css_class ("rating-summary-high"));
    assert (own_find_icon (summary, "own-rating-star").has_css_class ("rating-summary-high"));
    assert (!own_has_label (control, "Your rating: 7"));
}

private void test_selecting_score_posts_and_keeps_optimistic_value () {
    var endpoints = new OwnRatingControlEndpoints ();
    endpoints.own_rating = "{\"release_id\":42,\"score\":4}";
    endpoints.delay_mutation = true;
    var control = own_control (endpoints);
    var window = own_show (control);
    assert (own_spin_until (() => endpoints.get_requests == 1));
    own_open_editor (control);
    own_score_button (own_editor_dialog (), 7).clicked ();
    own_labeled_button (own_editor_dialog (), "Set rating").clicked ();
    assert (own_has_label (control, "7"));
    assert (own_spin_until (() => endpoints.post_requests == 1));
    assert (endpoints.request_body == "{\"score\":7}");
    endpoints.release_delayed (200);
    own_spin_for (50);
    assert (own_has_label (control, "7"));
    window.destroy ();
}

private void test_desktop_delete_requires_explicit_action () {
    var endpoints = new OwnRatingControlEndpoints ();
    var control = own_control (endpoints);
    var window = own_show (control);
    assert (own_spin_until (() => endpoints.get_requests == 1 && own_has_label (control, "7")));
    own_open_editor (control);
    var dialog = own_editor_dialog ();
    own_score_button (dialog, 7).clicked ();
    own_spin_for (50);
    assert (endpoints.delete_requests == 0);
    assert (endpoints.post_requests == 0);
    var remove = own_labeled_button (dialog, "Do not rate");
    assert (remove != null && remove.visible);
    assert (!remove.has_css_class ("pill"));
    assert (remove.has_css_class ("desktop-rating-remove"));
    remove.clicked ();
    assert (own_spin_until (() => endpoints.delete_requests == 1));
    assert (own_has_label (control, "—"));
    assert (endpoints.post_requests == 0);
    window.destroy ();
}

private void test_failed_optimistic_update_rolls_back () {
    var endpoints = new OwnRatingControlEndpoints ();
    endpoints.own_rating = "{\"release_id\":42,\"score\":4}";
    endpoints.mutation_status = 500;
    var control = own_control (endpoints);
    var window = own_show (control);
    Adw.Toast? toast = null;
    control.toast_requested.connect ((value) => { toast = value; });
    assert (own_spin_until (() => own_has_label (control, "4")));
    own_open_editor (control);
    own_score_button (own_editor_dialog (), 7).clicked ();
    own_labeled_button (own_editor_dialog (), "Set rating").clicked ();
    assert (own_has_label (control, "7"));
    assert (own_spin_until (() => own_has_label (control, "4") && toast != null));
    assert (toast.title == "Failed to save rating");
    window.destroy ();
}

private void test_authorization_failure_restores_score_and_requests_login () {
    var endpoints = new OwnRatingControlEndpoints ();
    endpoints.own_rating = "{\"release_id\":42,\"score\":4}";
    endpoints.mutation_status = 403;
    var control = own_control (endpoints);
    var window = own_show (control);
    Adw.Toast? toast = null;
    control.toast_requested.connect ((value) => { toast = value; });
    assert (own_spin_until (() => own_has_label (control, "4")));
    own_open_editor (control);
    own_score_button (own_editor_dialog (), 7).clicked ();
    own_labeled_button (own_editor_dialog (), "Set rating").clicked ();
    assert (own_spin_until (() => own_has_label (control, "4") && toast != null));
    assert (toast.title == "Sign in to rate releases");
    window.destroy ();
}

private void test_changed_history_aborts_untracked_write () {
    foreach (bool remove in new bool[] { false, true }) {
        var directory = StoreTest.make_directory ();
        try {
            var file = StoreTest.data_file (directory, "ratings.json");
            var history = new Kitsune.RatingHistoryStore (file);
            var endpoints = new OwnRatingControlEndpoints ();
            var control = own_control (endpoints, true, history);
            var window = own_show (control, 1000);
            Adw.Toast? toast = null;
            control.toast_requested.connect ((value) => { toast = value; });
            assert (own_spin_until (() => own_has_label (control, "7")));
            own_open_editor (control);
            var dialog = own_editor_dialog ();
            own_score_button (dialog, 8).clicked ();
            // A second instance published a different revision after this
            // dialog opened. Its file must not be clobbered or bypassed.
            var other = new Kitsune.RatingHistoryStore (file);
            var release = new Kitsune.Release ();
            release.id = 73;
            release.name.main = "Another title";
            other.record (release, 6);
            var snapshot = file.load_bytes (null, null);
            own_labeled_button (dialog, remove ? "Do not rate" : "Set rating").clicked ();
            assert (own_spin_until (() => !dialog.get_mapped ()));
            own_spin_for (50);
            assert (endpoints.post_requests == 0 && endpoints.delete_requests == 0);
            assert (toast != null && toast.title == "Failed to save rating");
            assert (own_has_label (control, "7") && own_summary_button (control).sensitive);
            assert (snapshot.compare (file.load_bytes (null, null)) == 0);
            window.destroy ();
        } catch (Error error) {
            Test.fail_printf ("%s", error.message);
        } finally {
            StoreTest.remove_tree (File.new_for_path (directory));
        }
    }
}

private void test_desktop_dialog_has_grid_and_confirms_preview () {
    var directory = StoreTest.make_directory ();
    var history = new Kitsune.RatingHistoryStore (StoreTest.data_file (directory, "ratings.json"));
    var endpoints = new OwnRatingControlEndpoints ();
    var control = own_control (endpoints, true, history);
    var window = own_show (control, 1000);
    assert (own_spin_until (() => endpoints.get_requests == 1));
    own_open_editor (control);
    var dialog = own_editor_dialog ();
    assert (dialog != null);
    assert (dialog.presentation_mode == Adw.DialogPresentationMode.FLOATING);
    assert (own_find_descendant (dialog, typeof (Kitsune.DesktopRatingEditor)) != null);
    assert (own_find_descendant (control, typeof (Gtk.Popover)) == null);
    assert (!(dialog.child is Adw.BottomSheet));
    assert (own_find_descendant (dialog, typeof (Adw.Carousel)) == null);
    var scores = new GLib.GenericArray<Gtk.Button> ();
    own_collect_score_buttons (dialog, scores);
    assert (scores.length == 10);
    var grid = scores.get (0).get_parent () as Gtk.Grid;
    assert (grid != null);
    own_spin_for (100);
    double first_x = 0, first_y = 0, sixth_x = 0, sixth_y = 0, fifth_x = 0, fifth_y = 0;
    own_score_button (dialog, 1).translate_coordinates (dialog, 0, 0, out first_x, out first_y);
    own_score_button (dialog, 6).translate_coordinates (dialog, 0, 0, out sixth_x, out sixth_y);
    own_score_button (dialog, 5).translate_coordinates (dialog, 0, 0, out fifth_x, out fifth_y);
    assert (first_x == sixth_x);
    assert (first_y == fifth_y);
    assert (sixth_y > first_y);
    scores.get (6).clicked ();
    var current = own_find_named (dialog, "desktop-rating-current") as Gtk.Label;
    assert (current != null && current.label == "7");
    assert (endpoints.post_requests == 0);
    own_labeled_button (dialog, "Set rating").clicked ();
    assert (own_spin_until (() => endpoints.post_requests == 1));
    assert (endpoints.request_body == "{\"score\":7}");
    assert (history.matching (7, 0).length == 1);
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_desktop_matching_titles_follow_selection_and_activate () {
    var directory = StoreTest.make_directory ();
    var history = new Kitsune.RatingHistoryStore (StoreTest.data_file (directory, "ratings.json"));
    var same = new Kitsune.Release ();
    same.id = 7;
    same.name.main = "Same seven";
    history.record (same, 7);
    var other = new Kitsune.Release ();
    other.id = 8;
    other.name.main = "Same eight";
    history.record (other, 8);
    for (int id = 10; id <= 12; id++) {
        var extra = new Kitsune.Release ();
        extra.id = id;
        extra.name.main = "Matching title %d".printf (id);
        extra.year = 2024;
        extra.type = "TV";
        history.record (extra, 8);
    }
    history.record (same, 7);

    var endpoints = new OwnRatingControlEndpoints ();
    var control = own_control (endpoints, true, history);
    Kitsune.Release? activated = null;
    control.release_activated.connect ((release) => { activated = release; });
    var window = own_show (control, 1000);
    assert (own_spin_until (() => endpoints.get_requests == 1));
    own_open_editor (control);
    var dialog = own_editor_dialog ();
    assert (own_find_named (dialog, "matching-release-7") != null);
    assert (own_find_named (dialog, "matching-release-8") == null);
    own_score_button (dialog, 8).clicked ();
    assert (own_find_named (dialog, "matching-release-7") == null);
    assert (own_find_named (dialog, "matching-release-8") != null);
    var screenshot = GLib.Environment.get_variable ("KITSUNE_RATING_SCREENSHOT");
    if (screenshot != null) {
        var row = own_find_named (dialog, "matching-release-8");
        assert (own_spin_until (() => row.get_mapped () && row.get_allocated_width () > 0));
        own_spin_for (400);
        own_save_screenshot (window, screenshot);
    }
    (own_find_named (dialog, "matching-release-8") as Gtk.Button).clicked ();
    assert (activated != null && activated.id == 8);
    assert (own_spin_until (() => own_editor_dialog () == null));
    window.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_narrow_bottom_sheet_previews_then_confirms () {
    var endpoints = new OwnRatingControlEndpoints ();
    var control = own_control (endpoints);
    control.set_narrow (true);
    var window = own_show (control, 360);
    assert (own_spin_until (() => endpoints.get_requests == 1 && own_has_label (control, "7")));
    own_summary_button (control).clicked ();
    assert (own_spin_until (() => own_editor_dialog () != null));
    var dialog = own_editor_dialog ();
    assert (dialog.presentation_mode == Adw.DialogPresentationMode.BOTTOM_SHEET);
    assert (!(dialog.child is Adw.BottomSheet));
    assert (!own_has_label (dialog, "Rate release"));
    assert (own_has_label (dialog, "Fixture release"));
    assert (own_score_button (dialog, 0) != null && own_score_button (dialog, 0).label == "—");
    var carousel = own_find_descendant (dialog, typeof (Adw.Carousel)) as Adw.Carousel;
    var seven = own_score_button (dialog, 7);
    assert (own_spin_until (() => carousel.get_allocated_width () > 0 &&
        dialog.get_focus () == seven && Math.fabs (carousel.position - 7) < 0.01));
    own_spin_for (100);
    assert (Math.fabs (carousel.position - 7) < 0.01);
    assert (seven.has_css_class ("rating-score-selected"));
    var initial_screenshot = Environment.get_variable ("KITSUNE_RATING_INITIAL_SCREENSHOT");
    if (initial_screenshot != null) {
        own_spin_for (400);
        assert (Math.fabs (carousel.position - 7) < 0.01);
        own_save_screenshot (window, initial_screenshot);
    }
    own_score_button (dialog, 8).clicked ();
    assert (endpoints.post_requests == 0 && endpoints.delete_requests == 0);
    assert (own_has_label (control, "7"));
    var confirm = own_labeled_button (dialog, "Set rating");
    assert (confirm != null && confirm.has_css_class ("suggested-action"));
    var screenshot = Environment.get_variable ("KITSUNE_RATING_MOBILE_SCREENSHOT");
    if (screenshot != null) {
        assert (own_spin_until (() => {
            double x = 0, y = 0;
            return confirm.get_mapped () && Math.fabs (carousel.position - 8) < 0.01 &&
                confirm.translate_coordinates (window, 0, 0, out x, out y) &&
                y + confirm.get_allocated_height () < window.get_allocated_height ();
        }));
        own_spin_for (100);
        own_save_screenshot (window, screenshot);
    }
    confirm.clicked ();
    assert (own_spin_until (() => endpoints.post_requests == 1));
    assert (endpoints.request_body == "{\"score\":8}");
    assert (own_has_label (control, "7"));
    endpoints.release_delayed (200);
    // Wait for the sheet to finish closing before looking up another one.
    assert (own_spin_until (() => !dialog.get_mapped () && own_summary_button (control).sensitive));
    own_summary_button (control).clicked ();
    assert (own_spin_until (() => own_editor_dialog () != null));
    dialog = own_editor_dialog ();
    assert (own_labeled_button (dialog, "Remove rating") == null);
    own_score_button (dialog, 0).clicked ();
    own_labeled_button (dialog, "Do not rate").clicked ();
    assert (own_spin_until (() => endpoints.delete_requests == 1));
    assert (own_has_label (control, "—"));
    window.destroy ();
}

private void test_desktop_open_history_tracks_new_matches () {
    try {
        var directory = StoreTest.make_directory ();
        var history = new Kitsune.RatingHistoryStore (StoreTest.data_file (directory, "ratings.json"));
        var endpoints = new OwnRatingControlEndpoints ();
        var control = own_control (endpoints, true, history);
        var window = own_show (control, 1000);
        assert (own_spin_until (() => own_has_label (control, "7")));
        own_open_editor (control);
        var dialog = own_editor_dialog ();
        own_score_button (dialog, 8).clicked ();
        var other = new Kitsune.Release ();
        other.id = 73;
        other.name.main = "Local title";
        history.record (other, 8);
        assert (own_spin_until (() => own_find_named (dialog, "matching-release-73") != null, 500));
        assert (own_has_label (dialog, "Local title"));
        assert (own_has_label (dialog, "Your rating 8 · 1 known title"));
        assert ((own_find_named (dialog, "desktop-rating-current") as Gtk.Label).label == "8");
        var screenshot = Environment.get_variable ("KITSUNE_RATING_LIVE_SCREENSHOT");
        if (screenshot != null) {
            var row = own_find_named (dialog, "matching-release-73");
            assert (own_spin_until (() => row.get_mapped () && row.get_allocated_width () > 0));
            own_spin_for (300);
            own_save_screenshot (window, screenshot);
        }
        history.record (other, null);
        assert (own_spin_until (() => own_find_named (dialog, "matching-release-73") == null, 500));
        assert (own_has_label (dialog, "Your rating 8 · 0 known titles"));
        assert (endpoints.get_requests == 1 && endpoints.post_requests == 0);
        var reference = WeakRef (own_find_descendant (dialog, typeof (Kitsune.DesktopRatingEditor)));
        dialog.close ();
        dialog = null;
        assert (own_spin_until (() => reference.get () == null));
        window.destroy ();
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_manual_write_survives_page_close () {
    try {
        var directory = StoreTest.make_directory ();
        var file = StoreTest.data_file (directory, "ratings.json");
        var history = new Kitsune.RatingHistoryStore (file);
        var endpoints = new OwnRatingControlEndpoints ();
        endpoints.own_rating = """{"release_id":42,"score":3}""";
        endpoints.delay_mutation = true;
        var control = own_control (endpoints, true, history);
        var window = own_show (control, 1000);
        assert (own_spin_until (() => own_has_label (control, "3")));
        own_open_editor (control);
        own_score_button (own_editor_dialog (), 7).clicked ();
        own_labeled_button (own_editor_dialog (), "Set rating").clicked ();
        assert (own_spin_until (() => endpoints.post_requests == 1));
        assert (history.state_for (42) == Kitsune.RatingState.PENDING);
        var reference = WeakRef (control);
        window.destroy ();
        window = null;
        control = null;
        assert (own_spin_until (() => reference.get () == null));
        endpoints.release_delayed (200);
        assert (own_spin_until (() => history.state_for (42) == Kitsune.RatingState.RATED));
        assert (new Kitsune.RatingHistoryStore (file).score_for (42) == 7);
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private OwnRatingControlEndpoints poster_server;

private void test_pending_poster_does_not_keep_editor_alive () {
    try {
        var directory = StoreTest.make_directory ();
        var history = new Kitsune.RatingHistoryStore (StoreTest.data_file (directory, "ratings.json"));
        var endpoints = poster_server;
        endpoints.delay_get = true;
        endpoints.request_arrived = false;
        var other = new Kitsune.Release ();
        other.id = 73;
        other.name.main = "Local title";
        other.poster = endpoints.base_url + "/anime/releases/42/rating";
        history.record (other, 8);
        var current = new Kitsune.Release ();
        current.id = 42;
        current.name.main = "Current";
        var loader = new Kitsune.ImageLoader (File.new_for_path (directory));
        var editor = new Kitsune.DesktopRatingEditor (current, loader, 8, history);
        var reference = WeakRef (editor);
        assert (own_spin_until (() => endpoints.request_arrived));
        editor = null;
        assert (own_spin_until (() => reference.get () == null, 500));
        endpoints.release_delayed (404);
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_write_cannot_repopulate_cleared_history () {
    try {
        var directory = StoreTest.make_directory ();
        var file = StoreTest.data_file (directory, "ratings.json");
        var history = new Kitsune.RatingHistoryStore (file);
        var endpoints = new OwnRatingControlEndpoints ();
        endpoints.delay_mutation = true;
        var transport = new Kitsune.ApiTransport (endpoints.base_url);
        var control = own_control (endpoints, true, history, transport);
        var window = own_show (control, 1000);
        assert (own_spin_until (() => own_has_label (control, "7")));
        own_open_editor (control);
        own_labeled_button (own_editor_dialog (), "Do not rate").clicked ();
        assert (own_spin_until (() => endpoints.delete_requests == 1));
        assert (history.state_for (42) == Kitsune.RatingState.PENDING);
        history.clear_all ();
        endpoints.release_delayed (200);
        assert (own_spin_until (() => transport.scheduler.active == 0));
        assert (history.state_for (42) == Kitsune.RatingState.UNKNOWN);
        assert (new Kitsune.RatingHistoryStore (file).state_for (42) == Kitsune.RatingState.UNKNOWN);
        window.destroy ();
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_foreground_get_cannot_replace_newer_rating () {
    try {
        var directory = StoreTest.make_directory ();
        var history = new Kitsune.RatingHistoryStore (StoreTest.data_file (directory, "ratings.json"));
        var endpoints = new OwnRatingControlEndpoints ();
        endpoints.delay_get = true;
        var control = own_control (endpoints, true, history);
        assert (own_spin_until (() => endpoints.request_arrived));
        var release = new Kitsune.Release ();
        release.id = 42;
        release.name.main = "Manually rated";
        history.record (release, 10);
        endpoints.release_delayed (200);
        own_spin_for (75);
        assert (history.matching (10, 0).length == 1);
        assert (own_has_label (control, "10"));
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_narrow_placeholder_deletes_existing_rating () {
    var endpoints = new OwnRatingControlEndpoints ();
    var control = own_control (endpoints);
    control.set_narrow (true);
    var window = own_show (control, 360);
    assert (own_spin_until (() => endpoints.get_requests == 1));
    own_summary_button (control).clicked ();
    assert (own_spin_until (() => own_editor_dialog () != null));
    var dialog = own_editor_dialog ();
    own_score_button (dialog, 0).clicked ();
    own_labeled_button (dialog, "Do not rate").clicked ();
    assert (own_spin_until (() => endpoints.delete_requests == 1));
    assert (endpoints.post_requests == 0);
    assert (own_has_label (control, "—"));
    window.destroy ();
}

private void test_narrow_interrupted_scroll_confirms_visible_score () {
    try {
        var endpoints = new OwnRatingControlEndpoints ();
        endpoints.own_rating = """{"release_id":42,"score":9}""";
        var control = own_control (endpoints);
        control.set_narrow (true);
        var window = own_show (control, 360);
        assert (own_spin_until (() => own_has_label (control, "9")));
        own_open_editor (control);
        var dialog = own_editor_dialog ();
        var carousel = own_find_descendant (dialog, typeof (Adw.Carousel)) as Adw.Carousel;
        assert (carousel != null && own_spin_until (() => carousel.get_width () > 0 &&
            Math.fabs (carousel.position - 9) < 0.01));
        own_score_button (dialog, 8).clicked ();
        own_spin_for (40);
        var seven = own_score_button (dialog, 7);
        carousel.scroll_to (seven.get_parent (), false);
        assert (own_spin_until (() => Math.fabs (carousel.position - 7) < 0.01));
        assert (endpoints.post_requests == 0 && endpoints.delete_requests == 0);
        own_labeled_button (dialog, "Set rating").clicked ();
        assert (own_spin_until (() => endpoints.post_requests == 1));
        assert (endpoints.request_body == "{\"score\":7}");
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_narrow_carousel_geometry_in_real_dialog () {
    var endpoints = new OwnRatingControlEndpoints ();
    var control = own_control (endpoints);
    control.set_narrow (true);
    var window = own_show (control, 360);
    assert (own_spin_until (() => endpoints.get_requests == 1));
    own_summary_button (control).clicked ();
    assert (own_spin_until (() => own_editor_dialog () != null));
    own_spin_for (400);
    var dialog = own_editor_dialog ();
    var left = own_score_button (dialog, 6);
    var center = own_score_button (dialog, 7);
    var right = own_score_button (dialog, 8);
    double left_x = 0;
    double left_y = 0;
    double center_x = 0;
    double center_y = 0;
    double right_x = 0;
    double right_y = 0;
    left.translate_coordinates (dialog, 0, 0, out left_x, out left_y);
    center.translate_coordinates (dialog, 0, 0, out center_x, out center_y);
    right.translate_coordinates (dialog, 0, 0, out right_x, out right_y);
    double left_center = left_x + left.get_allocated_width () / 2.0;
    double middle = center_x + center.get_allocated_width () / 2.0;
    double right_center = right_x + right.get_allocated_width () / 2.0;
    assert ((middle - left_center) - (right_center - middle) <= 2.0);
    assert ((right_center - middle) - (middle - left_center) <= 2.0);
    var label = center.child as Gtk.Label;
    double label_x = 0;
    double label_y = 0;
    label.translate_coordinates (center, 0, 0, out label_x, out label_y);
    assert (label_y >= 0);
    assert (label_y + label.get_allocated_height () <= center.get_allocated_height ());
    window.destroy ();
}

private void test_dialog_dismissal_reopens_and_switches_presentation () {
    var endpoints = new OwnRatingControlEndpoints ();
    var control = own_control (endpoints);
    control.set_narrow (true);
    var window = own_show (control, 360);
    assert (own_spin_until (() => endpoints.get_requests == 1));
    own_summary_button (control).clicked ();
    assert (own_spin_until (() => own_editor_dialog () != null));
    var dialog = own_editor_dialog ();
    dialog.close ();
    assert (own_spin_until (() => own_editor_dialog () == null));
    control.set_narrow (false);
    own_summary_button (control).clicked ();
    assert (own_spin_until (() => own_editor_dialog () != null));
    dialog = own_editor_dialog ();
    assert (dialog.presentation_mode == Adw.DialogPresentationMode.FLOATING);
    assert (!(dialog.child is Adw.BottomSheet));
    dialog.close ();
    assert (own_spin_until (() => own_editor_dialog () == null));
    window.destroy ();
}

private void test_personal_vote_does_not_mutate_aggregate () {
    var endpoints = new OwnRatingControlEndpoints ();
    endpoints.own_rating = "{\"release_id\":42,\"score\":4}";
    var control = own_control (endpoints);
    var rating = new Kitsune.ReleaseRating ();
    rating.average = 8.5;
    rating.votes = 6;
    var aggregate = new Kitsune.ReleaseRatingSection ();
    aggregate.set_rating (rating);
    var window = own_show (control);
    assert (own_spin_until (() => own_has_label (control, "4")));
    own_open_editor (control);
    var dialog = own_editor_dialog ();
    own_score_button (dialog, 7).clicked ();
    own_labeled_button (dialog, "Set rating").clicked ();
    assert (own_spin_until (() => endpoints.post_requests == 1));
    assert (own_has_label (aggregate, "8.5"));
    assert (own_has_label (aggregate, "6 votes"));
    assert (rating.average == 8.5 && rating.votes == 6);
    window.destroy ();
}

private void test_open_desktop_editor_follows_offline_state () {
    var endpoints = new OwnRatingControlEndpoints ();
    var transport = new Kitsune.ApiTransport (endpoints.base_url);
    var control = own_control (endpoints, true, null, transport);
    var window = own_show (control, 1000);
    assert (own_spin_until (() => endpoints.get_requests == 1));
    own_open_editor (control);
    var dialog = own_editor_dialog ();
    var confirm = own_labeled_button (dialog, "Set rating");
    var remove = own_labeled_button (dialog, "Do not rate");
    assert (own_summary_button (control).sensitive);
    assert (confirm.sensitive && remove.sensitive);

    own_set_offline (endpoints, transport, true);
    assert (!own_summary_button (control).sensitive);
    assert (!confirm.sensitive && !remove.sensitive);
    var score = own_score_button (dialog, 8);
    assert (score.sensitive);
    score.clicked ();
    assert ((own_find_named (dialog, "desktop-rating-current") as Gtk.Label).label == "8");
    confirm.clicked ();
    remove.clicked ();
    own_spin_for (50);
    assert (endpoints.post_requests == 0 && endpoints.delete_requests == 0);
    assert (own_editor_dialog () == dialog);

    own_set_offline (endpoints, transport, false);
    assert (own_summary_button (control).sensitive);
    assert (confirm.sensitive && remove.sensitive);
    window.destroy ();
}

private void test_anonymous_offline_rating_still_offers_login () {
    var endpoints = new OwnRatingControlEndpoints ();
    var transport = new Kitsune.ApiTransport (endpoints.base_url);
    var control = own_control (endpoints, false, null, transport);
    var window = own_show (control);
    Adw.Toast? toast = null;
    control.toast_requested.connect ((value) => { toast = value; });
    own_set_offline (endpoints, transport, true);
    var summary = own_summary_button (control);
    assert (summary.sensitive);
    summary.clicked ();
    assert (toast != null && toast.title == "Sign in to rate releases");
    assert (toast.button_label == "Sign in");
    window.destroy ();
}

private void test_dispose_cancels_and_ignores_delayed_response () {
    var endpoints = new OwnRatingControlEndpoints ();
    endpoints.delay_get = true;
    endpoints.own_rating = "{\"release_id\":42,\"score\":9}";
    var control = own_control (endpoints);
    assert (own_spin_until (() => endpoints.request_arrived));
    control.dispose ();
    endpoints.release_delayed (200);
    own_spin_for (100);
    assert (!own_has_label (control, "9"));
}

private void test_pending_poster_does_not_keep_mobile_editor_alive () {
    var directory = StoreTest.make_directory ();
    var endpoints = poster_server;
    endpoints.delay_get = true;
    endpoints.request_arrived = false;
    var current = new Kitsune.Release ();
    current.id = 42;
    current.name.main = "Current";
    current.poster = endpoints.base_url + "/anime/releases/42/rating";
    var loader = new Kitsune.ImageLoader (File.new_for_path (directory));
    var editor = new Kitsune.MobileRatingEditor (current, loader, 8);
    var reference = WeakRef (editor);
    assert (own_spin_until (() => endpoints.request_arrived));
    editor = null;
    bool released = own_spin_until (() => reference.get () == null, 500);
    endpoints.release_delayed (404);
    assert (released);
    StoreTest.remove_tree (File.new_for_path (directory));
}

private void test_pending_get_does_not_keep_control_alive () {
    try {
        var endpoints = new OwnRatingControlEndpoints ();
        endpoints.delay_get = true;
        var transport = new Kitsune.ApiTransport (endpoints.base_url);
        var control = own_control (endpoints, true, null, transport);
        var reference = WeakRef (control);
        assert (own_spin_until (() => endpoints.request_arrived));
        control = null;
        bool released = own_spin_until (() => reference.get () == null && transport.scheduler.active == 0, 500);
        endpoints.release_delayed (200);
        assert (released);
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_rating_waits_for_verified_account () {
    try {
        var directory = StoreTest.make_directory ();
        var file = StoreTest.data_file (directory, "ratings.json");
        var history = new Kitsune.RatingHistoryStore (file);
        var release = new Kitsune.Release ();
        release.id = 42;
        release.name.main = "Local";
        history.bind_account (1);
        history.record (release, 9);
        var endpoints = new OwnRatingControlEndpoints ();
        var transport = new Kitsune.ApiTransport (endpoints.base_url);
        transport.set ("account-pending", true);
        assert (transport.account_pending);
        var control = own_control (endpoints, true, history, transport);
        bool exposed = own_has_label (control, "9");
        bool enabled = own_summary_button (control).sensitive;
        assert (own_spin_until (() => transport.scheduler.active == 0 && transport.scheduler.queued == 0));
        assert (!exposed && !enabled && endpoints.get_requests == 0 && history.score_for (42) == 9);
        history.bind_account (2);
        transport.set ("account-pending", false);
        assert (own_spin_until (() => own_has_label (control, "7")));
        assert (history.score_for (42) == 7 && endpoints.get_requests == 1);
        assert (own_summary_button (control).sensitive);
        StoreTest.remove_tree (File.new_for_path (directory));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_old_dialog_cannot_write_after_login () {
    try {
        var endpoints = new OwnRatingControlEndpoints ();
        var transport = new Kitsune.ApiTransport (endpoints.base_url);
        var control = own_control (endpoints, true, null, transport);
        var window = own_show (control, 1000);
        assert (own_spin_until (() => own_has_label (control, "7")));
        own_open_editor (control);
        var dialog = own_editor_dialog ();
        own_score_button (dialog, 9).clicked ();
        var old_confirm = own_labeled_button (dialog, "Set rating");
        endpoints.own_rating = """{"release_id":42,"score":3}""";
        transport.token = null;
        transport.token = "second";
        old_confirm.clicked ();
        assert (own_spin_until (() => transport.scheduler.active == 0 && transport.scheduler.queued == 0));
        assert (endpoints.post_requests == 0 && endpoints.delete_requests == 0);
        assert (own_spin_until (() => own_has_label (control, "3")));
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_open_mobile_editor_follows_delayed_get () {
    try {
        var endpoints = new OwnRatingControlEndpoints ();
        endpoints.delay_get = true;
        var control = own_control (endpoints);
        control.set_narrow (true);
        var window = own_show (control, 360);
        assert (own_spin_until (() => endpoints.request_arrived));
        own_open_editor (control);
        var dialog = own_editor_dialog ();
        endpoints.release_delayed (200);
        assert (own_spin_until (() => own_has_label (control, "7")));
        var carousel = own_find_descendant (dialog, typeof (Adw.Carousel)) as Adw.Carousel;
        assert (own_spin_until (() => carousel.get_width () > 0 &&
            Math.fabs (carousel.position - 7) < 0.01 && own_score_button (dialog, 7).has_css_class ("rating-score-selected")));
        own_score_button (dialog, 0).clicked ();
        own_labeled_button (dialog, "Do not rate").clicked ();
        assert (own_spin_until (() => endpoints.delete_requests == 1));
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_mobile_preview_survives_delayed_get () {
    try {
        var endpoints = new OwnRatingControlEndpoints ();
        endpoints.delay_get = true;
        var control = own_control (endpoints);
        control.set_narrow (true);
        var window = own_show (control, 360);
        assert (own_spin_until (() => endpoints.request_arrived));
        own_open_editor (control);
        var dialog = own_editor_dialog ();
        var preview = own_score_button (dialog, 8);
        preview.clicked ();
        endpoints.release_delayed (200);
        assert (own_spin_until (() => own_has_label (control, "7")));
        assert (preview.has_css_class ("rating-score-selected"));
        own_labeled_button (dialog, "Set rating").clicked ();
        assert (own_spin_until (() => endpoints.post_requests == 1));
        assert (endpoints.request_body == """{"score":8}""");
        window.destroy ();
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

private void test_unknown_write_outcome_is_reconciled_without_replay () {
    try {
        var directory = StoreTest.make_directory ();
        var file = StoreTest.data_file (directory, "ratings.json");
        var history = new Kitsune.RatingHistoryStore (file);
        history.bind_account (7);
        var endpoints = new OwnRatingControlEndpoints ();
        endpoints.own_rating = """{"release_id":42,"score":3}""";
        endpoints.mutation_status = 502;
        var control = own_control (endpoints, true, history);
        var window = own_show (control, 1000);
        assert (own_spin_until (() => own_has_label (control, "3")));
        own_open_editor (control);
        own_score_button (own_editor_dialog (), 7).clicked ();
        own_labeled_button (own_editor_dialog (), "Set rating").clicked ();
        assert (own_spin_until (() => endpoints.post_requests == 1 && own_summary_button (control).sensitive));
        assert (own_has_label (control, "3") && history.score_for (42) == 3);
        window.destroy ();
        history = new Kitsune.RatingHistoryStore (file);
        history.bind_account (7);
        assert (history.state_for (42) == Kitsune.RatingState.PENDING);
        endpoints.own_rating = """{"release_id":42,"score":7}""";
        var reopened = own_control (endpoints, true, history);
        assert (own_spin_until (() => own_has_label (reopened, "7")));
        assert (history.state_for (42) == Kitsune.RatingState.RATED && history.score_for (42) == 7);
        assert (endpoints.post_requests == 1 && endpoints.get_requests == 2);
        StoreTest.remove_tree (File.new_for_path (directory));
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    try {
        poster_server = new OwnRatingControlEndpoints ();
    } catch (Error error) {
        GLib.error ("Could not start fixture server: %s", error.message);
    }
    Environment.set_variable ("KITSUNE_MEDIA_BASE_URL", poster_server.base_url, true);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/own-rating/anonymous", test_anonymous_click_requests_login_toast_without_get);
    Test.add_func ("/own-rating/authenticated-get", test_authenticated_initial_get_and_flat_score_style);
    Test.add_func ("/own-rating/select", test_selecting_score_posts_and_keeps_optimistic_value);
    Test.add_func ("/own-rating/delete-current", test_desktop_delete_requires_explicit_action);
    Test.add_func ("/own-rating/rollback", test_failed_optimistic_update_rolls_back);
    Test.add_func ("/own-rating/authorization-rollback", test_authorization_failure_restores_score_and_requests_login);
    Test.add_func ("/own-rating/changed-history-aborts-write", test_changed_history_aborts_untracked_write);
    Test.add_func ("/own-rating/desktop-grid-preview", test_desktop_dialog_has_grid_and_confirms_preview);
    Test.add_func ("/own-rating/desktop-matching-titles", test_desktop_matching_titles_follow_selection_and_activate);
    Test.add_func ("/own-rating/desktop-live-history", test_desktop_open_history_tracks_new_matches);
    Test.add_func ("/own-rating/late-foreground-get", test_foreground_get_cannot_replace_newer_rating);
    Test.add_func ("/own-rating/write-after-close", test_manual_write_survives_page_close);
    Test.add_func ("/own-rating/write-after-clear", test_write_cannot_repopulate_cleared_history);
    Test.add_func ("/own-rating/slow-poster-dispose", test_pending_poster_does_not_keep_editor_alive);
    Test.add_func ("/own-rating/narrow-preview-confirm-delete", test_narrow_bottom_sheet_previews_then_confirms);
    Test.add_func ("/own-rating/narrow-placeholder-delete", test_narrow_placeholder_deletes_existing_rating);
    Test.add_func ("/own-rating/interrupted-carousel", test_narrow_interrupted_scroll_confirms_visible_score);
    Test.add_func ("/own-rating/narrow-dialog-geometry", test_narrow_carousel_geometry_in_real_dialog);
    Test.add_func ("/own-rating/dismissal-reopen-mode-switch", test_dialog_dismissal_reopens_and_switches_presentation);
    Test.add_func ("/own-rating/aggregate-independent", test_personal_vote_does_not_mutate_aggregate);
    Test.add_func ("/own-rating/open-dialog-offline", test_open_desktop_editor_follows_offline_state);
    Test.add_func ("/own-rating/anonymous-offline-login", test_anonymous_offline_rating_still_offers_login);
    Test.add_func ("/own-rating/dispose", test_dispose_cancels_and_ignores_delayed_response);
    Test.add_func ("/own-rating/slow-get-release", test_pending_get_does_not_keep_control_alive);
    Test.add_func ("/own-rating/unverified-account", test_rating_waits_for_verified_account);
    Test.add_func ("/own-rating/old-dialog-new-session", test_old_dialog_cannot_write_after_login);
    Test.add_func ("/own-rating/mobile-delayed-get", test_open_mobile_editor_follows_delayed_get);
    Test.add_func ("/own-rating/mobile-slow-poster-release", test_pending_poster_does_not_keep_mobile_editor_alive);
    Test.add_func ("/own-rating/mobile-delayed-preview", test_mobile_preview_survives_delayed_get);
    Test.add_func ("/own-rating/unknown-outcome", test_unknown_write_outcome_is_reconciled_without_replay);
    return Test.run ();
}
