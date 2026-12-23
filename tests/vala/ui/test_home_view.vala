// SPDX-License-Identifier: GPL-3.0-or-later

private Gtk.Widget? widget_for (Gtk.Widget widget, string text) {
    if (widget is Gtk.Label && ((Gtk.Label) widget).label == text) return widget;
    if (widget is Gtk.Button && (widget.tooltip_text == text || widget.name == text)) return widget;
    for (var c = widget.get_first_child (); c != null; c = c.get_next_sibling ()) {
        var match = widget_for (c, text);
        if (match != null) return match;
    }
    return null;
}

private bool wait_for (owned SourceFunc predicate, double timeout = 4) {
    var timer = new Timer ();
    do {
        MainContext.default ().iteration (false);
        if (predicate ()) return true;
        Thread.usleep (1500);
    } while (timer.elapsed () < timeout);
    return false;
}

private class HomeFixture : Object {
    internal ApiTestServer api;
    internal int requests;
    internal bool hold;
    internal bool fail_schedule;
    private Soup.ServerMessage[] delayed = {};

    internal void respond () {
        hold = false;
        foreach (var message in delayed) message.unpause ();
        delayed = {};
    }
    internal string release;
    internal string? root = Environment.get_variable ("KITSUNE_HOME_FIXTURES");

    internal HomeFixture () throws Error {
        api = new ApiTestServer ();
        api.server.add_handler ("/anime", reply);
        api.server.add_handler ("/media", reply);
        release = """{"id":42,"name":{"main":"Fixture title"},"episodes":[{"ordinal":1,"id":"e1","duration":600,
            "hls_720":"https://example.org/1.m3u8","preview":{"src":"BASE/cover.jpg"}}]}""".replace ("BASE", api.base_url);
        if (root != null) {
            Environment.set_variable ("KITSUNE_MEDIA_BASE_URL",api.base_url,true);
            release = read ("release.json");
            api.server.add_handler ("/art", art);
        }
    }

    private string read (string file) {
        try {
            string body;
            FileUtils.get_contents (Path.build_filename (root, file), out body);
            return body.replace ("BASE", api.base_url);
        } catch (Error e) { error ("%s", e.message); }
    }

    private void art (Soup.Server server, Soup.ServerMessage message, string path, HashTable? query) {
        try {
            uint8[] data;
            FileUtils.get_data (Path.build_filename (root, Path.get_basename (path)), out data);
            message.set_status (200, null);
            message.set_response ("image/jpeg", Soup.MemoryUse.COPY, data);
        } catch (Error e) { message.set_status (404, null); }
    }

    private void reply (Soup.Server server, Soup.ServerMessage message, string path, HashTable? query) {
        requests++;
        string body = "[]";
        if (root != null) body = read (Path.get_basename (path) + ".json");
        else if (path == "/anime/schedule/now") {
            body = """{"yesterday":[],"today":[{"release":{"id":2,"name":{"main":"B"}}},
                {"release":{"id":3,"name":{"main":"A"}}},{"release":{"id":4,"name":{"main":"C"},"year":2024,
                "rating":{"average":9.2,"votes":5,"distribution":{"1":0,"2":0,"3":0,"4":0,"5":0,"6":0,"7":0,"8":0,"9":4,"10":1}},
                "genres":[{"name":"Drama"}]},
                "published_release_episode":{"ordinal":7,"duration":600}},
                {"release":{"id":5,"name":{"main":"D"}}}],"tomorrow":[]}""";
        } else if (path == "/anime/releases/latest") body = "[" + release + "]";
        else if (path == "/anime/releases/42") body = release;
        else if (path == "/anime/releases/4") {
            body = """{"id":4,"name":{"main":"C"},"episodes":[{"ordinal":7,"id":"e7","hls_720":"https://example.org/7.m3u8"}]}""";
        }
        else if (path == "/anime/releases/recommended") {
            body = """[{"id":11,"name":{"main":"Short"},"year":2018},
                {"id":12,"name":{"main":"A longer title wrapping onto the next line"},"year":2019},
                {"id":13,"name":{"main":"Another title"},"year":2020}]""";
        }
        message.set_status (200, null);
        message.set_response ("application/json", Soup.MemoryUse.COPY, body.data);
        if (fail_schedule && path == "/anime/schedule/now") message.set_status (400, null);
        if (hold) {
            message.pause ();
            delayed += message;
        }
    }
}

private void capture (Gtk.Widget window, string name, float scale = 1) {
    wait_for (() => false, 1.0);
    var paintable = new Gtk.WidgetPaintable (window);
    Gsk.RenderNode? node = null;
    assert (wait_for (() => {
        var snapshot = new Gtk.Snapshot ();
        snapshot.scale (scale, scale);
        paintable.snapshot (snapshot, window.get_width (), window.get_height ());
        node = snapshot.to_node ();
        return node != null;
    }));
    var renderer = window.get_native ().get_renderer ();
    var texture = renderer.render_texture (node, null);
    assert (texture.save_to_png (Path.build_filename (Environment.get_variable ("KITSUNE_HOME_FIXTURES"),name)));
}

private void capture_schedule (Adw.ApplicationWindow window, string name) {
    var all = widget_for (window, "home-schedule-all") as Gtk.Button;
    if (all == null || !all.visible) return;
    all.clicked ();
    var dialog = window.visible_dialog;
    capture (window, name);
    dialog.close ();
    assert (wait_for (() => !dialog.get_mapped ()));
}

private void swipe (Gtk.Widget child, int delta, bool cancel = false) {
    var area = child.get_ancestor (typeof (Adw.Swipeable));
    Adw.SwipeTracker tracker;
    area.get ("tracker", out tracker);
    assert (tracker.enabled && tracker.orientation == Gtk.Orientation.HORIZONTAL);
    tracker.prepare (delta > 0 ? Adw.NavigationDirection.FORWARD : Adw.NavigationDirection.BACK);
    tracker.begin_swipe ();
    tracker.update_swipe (delta * 0.8);
    tracker.end_swipe (0, cancel ? 0 : delta);
    assert (tracker.swipeable.get_progress () == 0);
}

private void assert_shelf_layout (Gtk.Widget view) {
    assert (wait_for (() => {
        var label = widget_for (view, "2019");
        return label != null && label.get_height () > 0;
    }));
    var detail = widget_for (view, "2019");
    var scroll = (Gtk.ScrolledWindow) detail.get_ancestor (typeof (Gtk.ScrolledWindow));
    var bar = scroll.get_hscrollbar () as Gtk.Scrollbar;
    assert (bar != null && scroll.overlay_scrolling && bar.adjustment == scroll.hadjustment);
    Graphene.Rect bounds;
    assert (detail.compute_bounds (scroll, out bounds));
    assert (bounds.origin.y + bounds.size.height + 16 <= scroll.get_height ());
    var heading = widget_for (view, "You might like").get_parent ();
    var subtitle = heading.get_last_child ();
    assert (subtitle.visible && subtitle.compute_bounds (heading, out bounds));
    assert (bounds.origin.y <= heading.get_first_child ().get_height () + 2);
    for (var arrow = heading.get_next_sibling (); arrow != null; arrow = arrow.get_next_sibling ()) {
        assert (arrow.visible && arrow.compute_bounds (heading, out bounds));
        assert ((bounds.origin.y * 2 + bounds.size.height - heading.get_height ()).abs () <= 1);
    }
    var title = widget_for (view, "Short");
    assert (title.get_next_sibling () == widget_for (view, "2018"));
    assert (title.get_parent ().get_type () == typeof (Gtk.Box));
    assert (title.get_next_sibling ().compute_bounds (title, out bounds));
    assert (bounds.origin.y <= title.get_height () + 2);
}

private void home_view () {
    var dir = StoreTest.make_directory ();
    try {
        var f = new HomeFixture ();
        var paths = Kitsune.StoragePaths.for_profile (dir,dir);
        paths.data_dir.make_directory_with_parents ();
        var library = new Kitsune.Library (paths);
        var parser = new Json.Parser ();
        parser.load_from_data (f.release);
        library.release_cache.save (42, parser.get_root ());
        bool cold = f.root != null && Environment.get_variable ("KITSUNE_HOME_COLD") != null;
        if (!cold) assert (library.save_position (42, 1, 150, "e1"));
        f.hold = cold;
        assert (library.toggle_favorite (5));
        var transport = new Kitsune.ApiTransport (f.api.base_url);
        var client = new Kitsune.ApiClient (transport);
        var loader = new Kitsune.ImageLoader (paths.cache_dir);
        var prefs = new GLib.Settings (Kitsune.ApplicationProfile.ID);
        if (f.root != null) {
            Adw.StyleManager.get_default ().color_scheme = Adw.ColorScheme.FORCE_DARK;
            var app = new Kitsune.Window (client, loader, library, prefs);
            app.set_default_size (1360, 900);
            app.present ();
            if (cold) {
                assert (wait_for (() => f.requests > 0));
                capture (app, "loading.png");
                app.set_default_size (390, 844);
                capture (app, "loading-phone.png");
                f.respond ();
                capture (app, "loaded-phone.png");
                app.set_default_size (1360, 900);
                capture (app, "loaded.png");
                app.destroy ();
                transport.close ();
                StoreTest.remove_tree (File.new_for_path (dir));
                return;
            }
            assert (wait_for (() => f.requests >= 5));
            capture (app, "wide.png");
            var scroll = widget_for (app, _("New episodes")).get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
            scroll.vadjustment.value = scroll.vadjustment.upper;
            capture (app, "shelves.png");
            var title = widget_for (app, _("Videos from the AniLiberty team"));
            var external = title.get_next_sibling () as Gtk.Image;
            assert (external != null && Gtk.IconTheme.get_for_display (app.get_display ()).has_icon (external.icon_name));
            var heading = title.get_parent ().get_parent ();
            var rail = heading.get_parent ().get_next_sibling () as Gtk.ScrolledWindow;
            var video = ((Gtk.Viewport) rail.child).child.get_first_child ();
            video.set_state_flags (Gtk.StateFlags.PRELIGHT, false);
            capture (app, "hover.png");
            video.unset_state_flags (Gtk.StateFlags.PRELIGHT);
            scroll.vadjustment.value = 0;
            capture_schedule (app, "schedule.png");
            app.set_default_size (390,844);
            capture (app,"phone.png");
            Graphene.Rect bounds;
            assert (title.compute_bounds (scroll, out bounds));
            scroll.vadjustment.value += bounds.origin.y - 20;
            capture (app, "videos-phone.png");
            scroll.vadjustment.value = 0;
            capture_schedule (app, "schedule-phone.png");
            var next = (Gtk.Button) widget_for (app, _("Next slide"));
            next.clicked ();
            capture (app,"promotion.png");
            capture (app, "fractional.png", 5.0f / 3);
            next.clicked ();
            capture (app,"devices.png");
            app.set_default_size (360, 720);
            capture (app, "devices-small.png");
            app.set_default_size (720, 840);
            capture (app, "devices-wide.png");
            app.set_default_size (1540, 900);
            capture (app, "devices-desktop.png");
            app.set_default_size (390, 844);
            next.clicked ();
            capture (app,"catalog.png");
            app.set_default_size (320,640);
            capture (app,"small.png");
            capture_schedule (app, "schedule-small.png");
            app.destroy ();
        } else {
            var view = new Kitsune.HomeView (client,loader,library,prefs);
            view.set_narrow (true);
            var window = new Adw.ApplicationWindow (null) { content = view, width_request = 320, default_width = 320, default_height = 620 };
            window.present ();
            assert (wait_for (() => window.get_width () > 0));
            assert (wait_for (() => widget_for (view,"Continue watching") != null && widget_for (view,"All 4  ›") != null));
            assert_shelf_layout (view);
            swipe (widget_for (view, "D"), 1, true);
            swipe (widget_for (view, "D"), 1);
            var empty = widget_for (view, "No releases scheduled");
            assert (empty != null && widget_for (view, "D") == null);
            var area = empty.get_ancestor (typeof (Adw.Swipeable)) as Adw.Swipeable;
            var points = area.get_snap_points ();
            assert (points.length == 2 && points[0] == -1 && points[1] == 0);
            swipe (empty, -1);
            assert (widget_for (view,"D") != null && widget_for (view,"C") == null);
            ((Gtk.Button) widget_for (view,"All 4  ›").get_ancestor (typeof (Gtk.Button))).clicked ();
            assert (wait_for (() => window.visible_dialog != null && widget_for (window.visible_dialog,"C") != null));
            var detail = widget_for (window.visible_dialog, "C").get_ancestor (typeof (Gtk.Button)) as Gtk.Button;
            assert (detail.has_css_class ("home-detail"));
            assert (widget_for (detail, "2024") != null && widget_for (detail, "Drama") != null);
            var rating = widget_for (detail, "%.1f".printf (9.2));
            assert (rating != null && rating.get_parent ().has_css_class ("rating-summary-perfect"));
            assert (((Gtk.Image) detail.child.get_last_child ()).icon_name == "go-next-symbolic");
            bool opened = false;
            view.release_activated.connect ((r) => { opened = r.id == 4; });
            detail.clicked ();
            assert (opened && wait_for (() => window.visible_dialog == null));
            bool scheduled = false;
            bool played = false;
            view.episode_activated.connect ((r,e) => {
                scheduled = r.id == 4 && e.ordinal == 7;
                played = r.id == 42 && e.ordinal == 1;
            });
            ((Gtk.Button) widget_for (view, "home-schedule-all")).clicked ();
            assert (wait_for (() => window.visible_dialog != null));
            var play = widget_for (window.visible_dialog, "C").get_ancestor (typeof (Gtk.Button)).get_next_sibling () as Gtk.Button;
            assert (play != null && widget_for (play, "New episode 7") != null);
            play.clicked ();
            assert (wait_for (() => scheduled && window.visible_dialog == null));
            ((Gtk.Button) widget_for (view,"Episode 1")).clicked ();
            assert (wait_for (() => played));
            assert (library.save_position (4, 7, 540, "e7"));
            assert (wait_for (() => widget_for (view, "All 4  ›") != null));
            ((Gtk.Button) widget_for (view, "home-schedule-all")).clicked ();
            assert (wait_for (() => window.visible_dialog != null &&
                widget_for (window.visible_dialog, "Episode 7") != null));
            assert (widget_for (window.visible_dialog, "New episode 7") == null);
            assert (library.mark_completed (4, 7, "e7"));
            var schedule = window.visible_dialog;
            schedule.close ();
            assert (wait_for (() => window.visible_dialog == null && !schedule.get_mapped ()));
            assert (window.get_width () == 320);
            view.set_narrow (false);
            window.set_default_size (1000,720);
            assert (wait_for (() => window.get_width () == 1000));
            var carousel = widget_for (view, "Next slide").get_ancestor (typeof (Kitsune.HomeCarousel));
            assert (wait_for (() => !carousel.has_css_class ("compact-home") &&
                carousel.get_width () > 0 && carousel.get_width () < view.get_width () * 0.7));
            int width = carousel.get_width ();
            swipe (widget_for (view, "D"), 1);
            assert (wait_for (() => widget_for (view, "No releases scheduled").get_width () > 0));
            assert (carousel.get_width () == width);
            swipe (widget_for (view, "No releases scheduled"), -1);
            assert (wait_for (() => widget_for (view, "D").get_width () > 0));
            assert (carousel.get_width () == width);
            var rated = new Kitsune.Release () { id = 4 };
            rated.name.main = "C";
            library.rating_history.bind_account (7);
            library.rating_history.record (rated, 10);
            assert (wait_for (() => widget_for (view, "C") != null && widget_for (view, "B") == null));
            assert (widget_for (view, "A") != null && widget_for (view, "D") != null);
            opened = false;
            ((Gtk.Button) widget_for (view, "C").get_ancestor (typeof (Gtk.Button))).clicked ();
            assert (opened);
            assert (library.set_membership ("abandoned",42,true));
            assert (wait_for (() => widget_for (view,"Getting started") != null));
            window.destroy ();
        }
        transport.close ();
    } catch (Error e) { Test.fail_printf ("%s",e.message); }
    StoreTest.remove_tree (File.new_for_path (dir));
}

private void test_loading () {
    var dir = StoreTest.make_directory ();
    try {
        var f = new HomeFixture ();
        f.hold = true;
        var transport = new Kitsune.ApiTransport (f.api.base_url);
        var paths = Kitsune.StoragePaths.for_profile (dir, dir);
        paths.data_dir.make_directory_with_parents ();
        var view = new Kitsune.HomeView (new Kitsune.ApiClient (transport),
            new Kitsune.ImageLoader (paths.cache_dir), new Kitsune.Library (paths), null);
        var window = new Adw.ApplicationWindow (null) { content = view, default_width = 1000, default_height = 800 };
        window.present ();
        var latest = widget_for (view, "New episodes");
        assert (wait_for (() => f.requests > 0 && window.get_mapped ()));
        assert (!latest.get_mapped () && widget_for (view, "Getting started") == null);
        window.visible = false;
        f.respond ();
        window.present ();
        assert (wait_for (() => latest.get_mapped () && widget_for (view, "A") != null &&
            widget_for (view, "Getting started") != null));
        int requests = f.requests;
        f.hold = true;
        f.fail_schedule = true;
        view.refresh ();
        assert (wait_for (() => f.requests > requests));
        assert (latest.get_mapped () && widget_for (view, "A").get_mapped ());
        f.respond ();
        var retry = widget_for (view, "Retry").get_ancestor (typeof (Adw.Banner)) as Adw.Banner;
        assert (wait_for (() => retry.revealed));
        assert (latest.get_mapped () && widget_for (view, "A").get_mapped ());
        window.destroy ();
        transport.close ();
    } catch (Error error) { Test.fail_printf ("%s", error.message); }
    StoreTest.remove_tree (File.new_for_path (dir));
}

private void test_carousel () {
    var prefs = new GLib.Settings (Kitsune.ApplicationProfile.ID);
    var root = File.new_for_path (StoreTest.make_directory ());
    var carousel = new Kitsune.HomeCarousel (new Kitsune.ImageLoader (root), prefs);
    var title = new Kitsune.HomeSlide ();
    title.title = "Fixture";
    title.heading = "Continue";
    title.action = "Play";
    title.ordinal = 3;
    title.release_id = 17;
    carousel.set_slides ({title});
    bool played = false;
    carousel.play.connect ((id, ordinal) => { played = id == 17 && ordinal == 3; });
    ((Gtk.Button) widget_for (carousel, "Play")).clicked ();
    assert (played);
    var website = widget_for (carousel, "Visit website") as Gtk.Button;
    carousel.set_narrow (true);
    assert (widget_for (website, "Website") != null);
    carousel.set_narrow (false);
    assert (widget_for (website.child, "Visit website") != null);
    var cards = website.get_ancestor (typeof (Gtk.Stack)) as Gtk.Stack;
    swipe (cards, 1, true);
    assert (cards.visible_child_name == "0");
    swipe (cards, -1);
    assert (cards.visible_child_name == "2");
    swipe (cards, 1);
    assert (cards.visible_child_name == "0");
    swipe (cards, 1);
    assert (cards.visible_child_name == "1");
    ((Gtk.Button) widget_for (carousel, "Hide banner")).clicked ();
    assert (prefs.get_boolean ("home-hide-platforms") && !prefs.get_boolean ("home-hide-catalog"));
    ((Gtk.Button) widget_for (carousel, "Next slide")).clicked ();
    ((Gtk.Button) widget_for (carousel, "Hide banner")).clicked ();
    assert (prefs.get_boolean ("home-hide-catalog"));
    carousel.set_slides ({});
    assert (widget_for (carousel, "Getting started") != null);
    assert (widget_for (carousel, "Hide banner") == null);
    prefs.reset ("home-hide-platforms");
    prefs.reset ("home-hide-catalog");
    StoreTest.remove_tree (root);
}

public int main (string[] args) {
    Test.init (ref args);
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();
    var style = new Gtk.CssProvider ();
    style.load_from_string (Kitsune.ValaApplication.STATIC_CSS);
    Gtk.StyleContext.add_provider_for_display (Gdk.Display.get_default (), style, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
    var locale = Environment.get_variable ("KITSUNE_LOCALEDIR");
    if (locale != null) {
        Intl.bindtextdomain ("kitsune",locale);
        Intl.textdomain ("kitsune");
    }
    Test.add_func ("/home/adaptive-view", home_view);
    if (locale == null) {
        Test.add_func ("/home/carousel", test_carousel);
        Test.add_func ("/home/loading", test_loading);
    }
    return Test.run ();
}
