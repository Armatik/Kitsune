// SPDX-License-Identifier: GPL-3.0-or-later

private class OwnRatingControlEndpoints : Object {
    internal Soup.Server server;
    internal string base_url;
    internal string own_rating = "{\"release_id\":42,\"score\":7}";
    internal uint mutation_status = 200;
    internal bool delay_get = false;
    internal bool delay_mutation = false;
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

private Kitsune.OwnRatingControl own_control (OwnRatingControlEndpoints endpoints, bool authenticated = true) {
    var transport = new Kitsune.ApiTransport (endpoints.base_url);
    if (authenticated) {
        transport.token = "fixture-token";
    }
    var release = new Kitsune.Release ();
    release.id = 42;
    release.name.main = "Fixture release";
    release.year = 2024;
    var loader = new Kitsune.ImageLoader (GLib.File.new_for_path ("/tmp/kitsune-own-rating-test"));
    return new Kitsune.OwnRatingControl (new Kitsune.ApiClient (transport), release, loader);
}

private Adw.ApplicationWindow own_show (Kitsune.OwnRatingControl control, int width = 600) {
    var window = new Adw.ApplicationWindow (null);
    window.default_width = width;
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
    assert (own_has_label (control, "7"));
    assert (own_spin_until (() => endpoints.post_requests == 1));
    assert (endpoints.request_body == "{\"score\":7}");
    endpoints.release_delayed (200);
    own_spin_for (50);
    assert (own_has_label (control, "7"));
    window.destroy ();
}

private void test_selecting_current_score_deletes () {
    var endpoints = new OwnRatingControlEndpoints ();
    var control = own_control (endpoints);
    var window = own_show (control);
    assert (own_spin_until (() => endpoints.get_requests == 1 && own_has_label (control, "7")));
    own_open_editor (control);
    own_score_button (own_editor_dialog (), 7).clicked ();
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
    assert (own_spin_until (() => own_has_label (control, "4") && toast != null));
    assert (toast.title == "Sign in to rate releases");
    window.destroy ();
}

private void test_desktop_dialog_has_one_row_and_focus_preview () {
    var endpoints = new OwnRatingControlEndpoints ();
    var control = own_control (endpoints);
    var window = own_show (control);
    assert (own_spin_until (() => endpoints.get_requests == 1));
    own_open_editor (control);
    var dialog = own_editor_dialog ();
    assert (dialog != null);
    assert (dialog.presentation_mode == Adw.DialogPresentationMode.FLOATING);
    assert (own_find_descendant (control, typeof (Gtk.Popover)) == null);
    assert (!(dialog.child is Adw.BottomSheet));
    var stars = new GLib.GenericArray<Gtk.Button> ();
    own_collect_score_buttons (dialog, stars);
    assert (stars.length == 10);
    var row = stars.get (0).get_parent () as Gtk.Box;
    assert (row != null && row.orientation == Gtk.Orientation.HORIZONTAL);
    for (int index = 0; index < 10; index++) {
        assert (stars.get (index).get_parent () == row);
    }
    var controllers = stars.get (6).observe_controllers ();
    for (uint index = 0; index < controllers.get_n_items (); index++) {
        var motion = controllers.get_item (index) as Gtk.EventControllerMotion;
        if (motion != null) {
            GLib.Signal.emit_by_name (motion, "enter", 0.0, 0.0);
        }
    }
    assert (own_has_label (dialog, "7/10 · Good"));
    window.set_focus (stars.get (6));
    assert (own_has_label (dialog, "7/10 · Good"));
    window.set_focus (null);
    dialog.close ();
    window.destroy ();
}

private void test_narrow_bottom_sheet_previews_then_confirms () {
    var endpoints = new OwnRatingControlEndpoints ();
    var control = own_control (endpoints);
    control.set_narrow (true);
    var window = own_show (control, 360);
    assert (own_spin_until (() => endpoints.get_requests == 1));
    own_summary_button (control).clicked ();
    assert (own_spin_until (() => own_editor_dialog () != null));
    var dialog = own_editor_dialog ();
    assert (dialog.presentation_mode == Adw.DialogPresentationMode.BOTTOM_SHEET);
    assert (!(dialog.child is Adw.BottomSheet));
    assert (!own_has_label (dialog, "Rate release"));
    assert (own_has_label (dialog, "Fixture release"));
    assert (own_score_button (dialog, 0) != null && own_score_button (dialog, 0).label == "—");
    own_score_button (dialog, 8).clicked ();
    assert (endpoints.post_requests == 0 && endpoints.delete_requests == 0);
    assert (own_has_label (control, "7"));
    var confirm = own_labeled_button (dialog, "Set rating");
    assert (confirm != null && confirm.has_css_class ("suggested-action"));
    confirm.clicked ();
    assert (own_spin_until (() => endpoints.post_requests == 1));
    assert (endpoints.request_body == "{\"score\":8}");
    assert (own_has_label (control, "7"));
    endpoints.release_delayed (200);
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
    own_score_button (own_editor_dialog (), 7).clicked ();
    assert (own_spin_until (() => endpoints.post_requests == 1));
    assert (own_has_label (aggregate, "8.5"));
    assert (own_has_label (aggregate, "6 votes"));
    assert (rating.average == 8.5 && rating.votes == 6);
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

public int main (string[] args) {
    Test.init (ref args);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();

    Test.add_func ("/own-rating/anonymous", test_anonymous_click_requests_login_toast_without_get);
    Test.add_func ("/own-rating/authenticated-get", test_authenticated_initial_get_and_flat_score_style);
    Test.add_func ("/own-rating/select", test_selecting_score_posts_and_keeps_optimistic_value);
    Test.add_func ("/own-rating/delete-current", test_selecting_current_score_deletes);
    Test.add_func ("/own-rating/rollback", test_failed_optimistic_update_rolls_back);
    Test.add_func ("/own-rating/authorization-rollback", test_authorization_failure_restores_score_and_requests_login);
    Test.add_func ("/own-rating/desktop-one-row-preview", test_desktop_dialog_has_one_row_and_focus_preview);
    Test.add_func ("/own-rating/narrow-preview-confirm-delete", test_narrow_bottom_sheet_previews_then_confirms);
    Test.add_func ("/own-rating/narrow-placeholder-delete", test_narrow_placeholder_deletes_existing_rating);
    Test.add_func ("/own-rating/narrow-dialog-geometry", test_narrow_carousel_geometry_in_real_dialog);
    Test.add_func ("/own-rating/dismissal-reopen-mode-switch", test_dialog_dismissal_reopens_and_switches_presentation);
    Test.add_func ("/own-rating/aggregate-independent", test_personal_vote_does_not_mutate_aggregate);
    Test.add_func ("/own-rating/dispose", test_dispose_cancels_and_ignores_delayed_response);
    return Test.run ();
}
