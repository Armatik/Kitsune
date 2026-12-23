// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class HomeSlide : Object {
        public string heading = "";
        public string title = "";
        public string subtitle = "";
        public string image = "";
        public string action = "";
        public int release_id;
        public double ordinal;
        public double progress;
        public string remaining = "";
    }

    // The device illustration and the two screen rectangles share one coordinate
    // system, so window resizing never separates the screenshots from the bezels.
    private class HomeArtwork : Gtk.Widget {
        private Gdk.Texture? picture;
        private Gdk.Texture? laptop;
        private Gdk.Texture? phone;
        private string kind;
        private Cancellable? pending_assets;

        internal HomeArtwork (ImageLoader loader, string image, string kind, Cancellable cancel) {
            this.kind = kind;
            add_css_class ("home-image");
            can_target = false;
            if (kind == "release") {
                load.begin (this, loader, image, cancel);
            } else {
                pending_assets = cancel;
                map.connect (load_assets);
            }
        }

        private void load_assets () {
            if (pending_assets == null || pending_assets.is_cancelled ()) return;
            load.begin (this, null, "", pending_assets);
            pending_assets = null;
        }

        private static async Gdk.Texture asset (string name, Cancellable cancel) throws Error {
            var bytes = resources_lookup_data ("/net/armatik/Kitsune/home/" + name + ".webp", ResourceLookupFlags.NONE);
            return yield new ImageDecode (null, bytes).decode (cancel);
        }

        private static async void load (HomeArtwork artwork, ImageLoader? loader, string image,
                                        Cancellable cancel) {
            Gdk.Texture? picture = null;
            Gdk.Texture? laptop = null;
            Gdk.Texture? phone = null;
            try {
                if (artwork.kind == "platforms") {
                    picture = yield asset ("devices-dusk", cancel);
                    laptop = yield asset ("catalog-dark", cancel);
                    phone = yield asset ("release-mobile-dark", cancel);
                } else if (artwork.kind == "catalog") {
                    picture = yield asset ("kitsune-spirit", cancel);
                } else if (loader != null && image != "") {
                    picture = yield loader.load_with (image, cancel);
                }
            } catch (Error error) {
                if (!cancel.is_cancelled ()) {
                    warning ("Cannot load home artwork: %s", error.message);
                }
            }
            if (!cancel.is_cancelled ()) {
                artwork.picture = picture;
                artwork.laptop = laptop;
                artwork.phone = phone;
                artwork.add_css_class ("loaded");
                artwork.queue_draw ();
            }
        }

        public override void snapshot (Gtk.Snapshot snapshot) {
            if (picture == null) {
                return;
            }
            float w = get_width ();
            float h = get_height ();
            // Composite the artwork and shade before applying the slide mask. Both
            // layers extend past the edge even when a pixel spans the clip.
            const float BLEED = 2;
            var bounds = Graphene.Rect ().init (-BLEED, -BLEED, w + 2 * BLEED, h + 2 * BLEED);
            snapshot.push_blend (Gsk.BlendMode.DEFAULT);
            snapshot.push_clip (bounds);
            if (kind == "platforms") {
                draw_devices (snapshot, bounds);
            } else {
                float scale = float.max ((w + 2 * BLEED) / picture.width, (h + 2 * BLEED) / picture.height);
                float x = -BLEED + (w + 2 * BLEED - picture.width * scale) * (kind == "catalog" ? 0.78f : 0.5f);
                snapshot.append_texture (picture, Graphene.Rect ().init (
                    x, (h - picture.height * scale) / 2, picture.width * scale, picture.height * scale));
            }
            snapshot.pop ();
            snapshot.pop ();
            append_shade (snapshot, bounds, w, h);
            snapshot.pop ();
        }

        private void draw_devices (Gtk.Snapshot snapshot, Graphene.Rect bounds) {
            float ratio = (float) picture.width / picture.height;
            // Limit cropping at both extremes so the text clears the laptop
            // and the keyboard remains visible on wide screens.
            float natural_width = bounds.size.height * ratio;
            float width = float.min (bounds.size.width * 1.08f, natural_width);
            width = float.max (width, float.min (bounds.size.width, natural_width * 1.12f));
            float height = width / ratio;
            float extra = float.max (0, bounds.size.height - height);
            float x = bounds.origin.x + bounds.size.width - width;
            float y = bounds.origin.y + (bounds.size.height - height) / 2;

            // Keep the devices and both screen inserts at a single scale. On
            // narrow cards only extend the sky and the table beyond the devices.
            if (extra > 0) {
                const float SKY = 0.30f;
                const float TABLE = 0.09f;
                y = bounds.origin.y + extra * SKY / (SKY + TABLE);
                float stretched = height + extra / (SKY + TABLE);
                float top = y + height * SKY;
                float bottom = y + height * (1 - TABLE);
                float end = bounds.origin.y + bounds.size.height;
                snapshot.push_clip (Graphene.Rect ().init (x, bounds.origin.y, width, top - bounds.origin.y + 1));
                snapshot.append_texture (picture, Graphene.Rect ().init (x, bounds.origin.y, width, stretched));
                snapshot.pop ();
                snapshot.push_clip (Graphene.Rect ().init (x, bottom - 1, width, end - bottom + 1));
                snapshot.append_texture (picture, Graphene.Rect ().init (x, end - stretched, width, stretched));
                snapshot.pop ();
                snapshot.push_clip (Graphene.Rect ().init (x, top, width, bottom - top));
            }
            snapshot.save ();
            snapshot.translate (Graphene.Point ().init (x, y));
            snapshot.scale (width, height);
            snapshot.append_texture (picture, Graphene.Rect ().init (0, 0, 1, 1));
            if (laptop != null && phone != null) {
                snapshot.append_texture (laptop, Graphene.Rect ().init (0.52f, 0.36f, 0.276f, 0.392f));
                snapshot.append_texture (phone, Graphene.Rect ().init (0.823f, 0.437f, 0.069f, 0.365f));
            }
            snapshot.restore ();
            if (extra > 0) snapshot.pop ();
        }

        private void append_shade (Gtk.Snapshot snapshot, Graphene.Rect bounds, float w, float h) {
            var transparent = Gdk.RGBA ();
            if (kind == "release") {
                Gsk.ColorStop[] shade = {
                    { 0, Gdk.RGBA () { red = 10 / 255f, green = 9 / 255f, blue = 16 / 255f, alpha = 0.96f } },
                    { 0.6f, Gdk.RGBA () { red = 15 / 255f, green = 9 / 255f, blue = 9 / 255f, alpha = 0.42f } },
                    { 1, transparent }
                };
                snapshot.append_linear_gradient (bounds, Graphene.Point ().init (0, h),
                    Graphene.Point ().init (0, 0), shade);
            } else {
                bool catalog = kind == "catalog";
                var base_color = Gdk.RGBA ();
                base_color.parse (catalog ? "#ffedd5" : "#111932");
                var middle = base_color;
                middle.alpha = catalog ? 0.93f : 0.75f;
                Gsk.ColorStop[] shade = {
                    { catalog ? 0 : 0.30f, base_color },
                    { catalog ? 0.4f : 0.38f, middle },
                    { catalog ? 0.76f : 0.52f, transparent }, { 1, transparent }
                };
                snapshot.append_linear_gradient (bounds, Graphene.Point ().init (0, 0),
                    Graphene.Point ().init (w, 0), shade);
            }
        }
    }

    // Mask the composed slide once. Clipping the picture and shade separately
    // lets the brighter texture show through their antialiased edges.
    private class HomeSlideSurface : Gtk.Box {
        public override void snapshot (Gtk.Snapshot snapshot) {
            var bounds = Graphene.Rect ().init (0, 0, get_width (), get_height ());
            snapshot.push_mask (Gsk.MaskMode.ALPHA);
            snapshot.push_rounded_clip (Gsk.RoundedRect ().init_from_rect (bounds, 16));
            snapshot.append_color (Gdk.RGBA () { alpha = 1 }, bounds);
            snapshot.pop ();
            snapshot.pop ();
            base.snapshot (snapshot);
            snapshot.pop ();
        }
    }

    public class HomeCarousel : Gtk.Box {
        public signal void play (int release_id, double ordinal);
        public signal void open_release (int release_id);
        public signal void catalog_requested ();

        private const string CSS = """
            .home-slide { background: #111932; color: white; }
            .home-slide.catalog { background: #ffedd5; color: #251f2b; }
            .home-slide .slide-title { font-size: 1.85em; font-weight: 800; }
            .compact-home .slide-title { font-size: 1.3em; }
            .compact-home .slide-heading { font-size: 1.1em; }
            .home-slide .slide-action { padding: 8px 14px; min-height: 24px; }
            .compact-home .slide-action { padding: 7px 10px; }
            .home-slide .slide-close { background: rgba(15,14,24,0.75); color: white; }
            .home-slide .slide-close:hover { background: rgba(15,14,24,0.9); }
            .home-strip { min-width: 0; min-height: 34px; padding: 0 2px; }
            .home-strip progressbar, .home-strip trough, .home-strip progress { min-width: 0; min-height: 4px; }
            .home-strip trough { background: alpha(@window_fg_color, 0.25); }
            .home-strip.current trough { background: alpha(@accent_color, 0.5); }
            .home-strip progress { background: @accent_color; }
            .home-slide trough, .home-slide progress { min-height: 4px; }
        """;
        private static bool styled;
        private ImageLoader loader;
        private GLib.Settings? prefs;
        private Gtk.Stack titles;
        private Gtk.Stack cards;
        private HomeSwipeBox swipe;
        private Gtk.Box strips;
        private Gtk.Box controls;
        private HomeSlide[] slides = {};
        private HomeSlide[] content = {};
        private HomeSlide platforms = new HomeSlide ();
        private HomeSlide catalog = new HomeSlide ();
        private bool hide_platforms;
        private bool hide_catalog;
        private GLib.Cancellable cancel = new GLib.Cancellable ();
        private int current;
        private double elapsed;
        private int64 last_tick;
        private uint clock_id;
        private bool hovering;
        private bool compact;
        private Gtk.Label? catalog_label;
        private Gtk.Label? platforms_label;
        private Gtk.EventControllerFocus focus_controller;

        public HomeCarousel (ImageLoader loader, GLib.Settings? settings) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 10, hexpand: true);
            this.loader = loader;
            prefs = settings;
            if (!styled) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string (CSS);
                Gtk.StyleContext.add_provider_for_display (
                    Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                styled = true;
            }
            hide_platforms = prefs != null && prefs.get_boolean ("home-hide-platforms");
            hide_catalog = prefs != null && prefs.get_boolean ("home-hide-catalog");
            platforms.heading = _("Other platforms");
            platforms.title = _("Kitsune for desktop and mobile");
            platforms.subtitle = _("Linux, Android and macOS");
            platforms.action = _("Visit website");
            catalog.title = _("Find your anime in Kitsune");
            catalog.action = _("Open catalog");

            var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) { height_request = 40 };
            titles = new Gtk.Stack () {
                transition_type = Gtk.StackTransitionType.CROSSFADE, transition_duration = 380, hexpand = true
            };
            strips = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { homogeneous = true };
            controls = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) { valign = Gtk.Align.CENTER };
            var previous = new Gtk.Button.from_icon_name ("go-previous-symbolic") {
                tooltip_text = _("Previous slide"), css_classes = { "circular" }
            };
            previous.clicked.connect (go_previous);
            var next = new Gtk.Button.from_icon_name ("go-next-symbolic") {
                tooltip_text = _("Next slide"), css_classes = { "circular" }
            };
            next.clicked.connect (go_next);
            controls.append (previous);
            controls.append (next);
            header.append (titles);
            header.append (strips);
            header.append (controls);
            append (header);
            cards = new Gtk.Stack () {
                transition_type = Gtk.StackTransitionType.CROSSFADE,
                transition_duration = 440, height_request = 286
            };
            swipe = new HomeSwipeBox (cards);
            swipe.stepped.connect (step);
            append (swipe);
            controls.visible = false;
            var motion = new Gtk.EventControllerMotion ();
            motion.enter.connect (on_enter);
            motion.leave.connect (on_leave);
            add_controller (motion);
            focus_controller = new Gtk.EventControllerFocus ();
            add_controller (focus_controller);
            map.connect (start);
            unmap.connect (on_leave);
            unmap.connect (stop);
            set_narrow (false);
            get_settings ().notify["gtk-enable-animations"].connect (sync_animation);
        }

        public void set_narrow (bool narrow) {
            compact = narrow;
            if (catalog_label != null) catalog_label.label = narrow ? _("Catalog") : catalog.action;
            if (platforms_label != null) platforms_label.label = narrow ? _("Website") : platforms.action;
            cards.height_request = narrow ? 210 : 286;
            strips.width_request = narrow ? 82 : 136;
            if (narrow) {
                add_css_class ("compact-home");
            } else {
                remove_css_class ("compact-home");
            }
        }

        public void set_slides (HomeSlide[] items) {
            bool unchanged = slides.length > 0 && items.length == content.length;
            for (int i = 0; unchanged && i < items.length; i++) {
                var a = items[i];
                var b = content[i];
                unchanged = a.release_id == b.release_id && a.ordinal == b.ordinal &&
                    a.remaining == b.remaining && a.progress == b.progress && a.title == b.title && a.heading == b.heading &&
                    a.action == b.action && a.subtitle == b.subtitle && a.image == b.image;
            }
            if (!unchanged) {
                bool had_content = content.length > 0;
                content = items;
                rebuild (had_content);
            }
        }

        private void rebuild (bool preserve = true) {
            HomeSlide? selected = preserve && slides.length > 0 ? slides[current] : null;
            cancel.cancel ();
            cancel = new Cancellable ();
            while (cards.get_first_child () != null) {
                cards.remove (cards.get_first_child ());
                titles.remove (titles.get_first_child ());
                strips.remove (strips.get_first_child ());
            }
            catalog_label = null;
            platforms_label = null;
            slides = {};
            foreach (var item in content) {
                slides += item;
            }
            if (!hide_platforms) {
                slides += platforms;
            }
            if (!hide_catalog || content.length == 0) {
                catalog.heading = content.length == 0 ? _("Getting started") : _("Catalog");
                catalog.subtitle = content.length == 0
                    ? _("Start watching to continue here later.")
                    : _("Choose a genre or search by title.");
                slides += catalog;
            }
            int target = content.length == 0 ? slides.length - 1 : 0;
            for (int i = 0; i < slides.length; i++) {
                var item = slides[i];
                if (selected != null && (item == selected || (item.release_id > 0 &&
                    item.release_id == selected.release_id && item.ordinal == selected.ordinal))) {
                    target = i;
                }
                var title = new Gtk.Label (item.heading) {
                    xalign = 0, wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR,
                    lines = 2, ellipsize = Pango.EllipsizeMode.END,
                    css_classes = { "title-3", "slide-heading" }
                };
                titles.add_named (title, i.to_string ());
                cards.add_named (card (item), i.to_string ());
                var strip = new Gtk.Button () {
                    tooltip_text = item.heading, css_classes = { "flat", "home-strip" },
                    child = new Gtk.ProgressBar () { valign = Gtk.Align.CENTER }
                };
                strip.clicked.connect (on_strip);
                strips.append (strip);
            }
            controls.visible = strips.visible = slides.length > 1;
            swipe.set_steps (slides.length > 1, slides.length > 1);
            select_index (target);
            sync_animation ();
        }

        private Gtk.Widget card (HomeSlide item) {
            var frame = new Gtk.Overlay () {
                hexpand = true, css_classes = { "home-slide" }
            };
            string kind = item == platforms ? "platforms" : item == catalog ? "catalog" : "release";
            frame.add_css_class (kind);
            frame.child = new HomeArtwork (loader, item.image, kind, cancel);
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { homogeneous = true };
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
                valign = kind == "release" ? Gtk.Align.END : Gtk.Align.CENTER,
                margin_start = 16, margin_end = 12, margin_bottom = kind == "release" ? 18 : 0
            };
            text.append (new Gtk.Label (item.title) {
                xalign = 0, wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR, lines = 3,
                ellipsize = Pango.EllipsizeMode.END, css_classes = { "slide-title" }
            });
            text.append (new Gtk.Label (item.subtitle) {
                xalign = 0, wrap = true, lines = 2, ellipsize = Pango.EllipsizeMode.END,
                visible = item.subtitle != ""
            });
            var label = new Gtk.Label (item.action) { ellipsize = Pango.EllipsizeMode.END };
            if (item == catalog) {
                catalog_label = label;
                if (compact) label.label = _("Catalog");
            } else if (item == platforms) {
                platforms_label = label;
                if (compact) label.label = _("Website");
            }
            var button = new Gtk.Button () {
                css_classes = { "suggested-action", "pill", "slide-action" },
                halign = Gtk.Align.START, margin_top = 6, tooltip_text = item.action
            };
            var body = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            if (item.ordinal > 0) {
                body.append (new Gtk.Image.from_icon_name ("media-playback-start-symbolic"));
            }
            body.append (label);
            button.child = body;
            button.clicked.connect (activate_current);
            var actions = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) { halign = Gtk.Align.START };
            actions.append (button);
            if (item.remaining != "") {
                actions.append (new Gtk.Label (item.remaining) {
                    margin_top = 6, ellipsize = Pango.EllipsizeMode.END
                });
            }
            text.append (actions);
            row.append (text);
            if (kind != "release") {
                row.append (new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0));
            }
            frame.add_overlay (row);
            if (item.progress > 0) {
                frame.add_overlay (new Gtk.ProgressBar () {
                    valign = Gtk.Align.END, fraction = item.progress.clamp (0, 1)
                });
            }
            if (item == platforms || (item == catalog && content.length > 0)) {
                var close = new Gtk.Button.from_icon_name ("window-close-symbolic") {
                    tooltip_text = _("Hide banner"), halign = Gtk.Align.END, valign = Gtk.Align.START,
                    margin_top = 10, margin_end = 10, css_classes = { "circular", "slide-close" }
                };
                close.clicked.connect (dismiss);
                frame.add_overlay (close);
            }
            var surface = new HomeSlideSurface ();
            surface.append (frame);
            return surface;
        }

        private void dismiss () {
            if (slides[current] == platforms) {
                hide_platforms = true;
                if (prefs != null) {
                    prefs.set_boolean ("home-hide-platforms", true);
                }
            } else {
                hide_catalog = true;
                if (prefs != null) {
                    prefs.set_boolean ("home-hide-catalog", true);
                }
            }
            rebuild ();
        }

        private void activate_current () {
            var slide = slides[current];
            if (slide == platforms) {
                Browser.open.begin (this, "https://kitsune.armatik.net/downloads.html");
            } else if (slide == catalog) {
                catalog_requested ();
            } else if (slide.ordinal > 0) {
                play (slide.release_id, slide.ordinal);
            } else {
                open_release (slide.release_id);
            }
        }

        private void on_strip (Gtk.Button button) {
            int idx = 0;
            for (var child = strips.get_first_child (); child != null; child = child.get_next_sibling ()) {
                if (child == button) {
                    select_index (idx);
                    return;
                }
                idx++;
            }
        }

        private void step (int delta) {
            select_index ((current + slides.length + delta) % slides.length);
        }

        private void go_previous () {
            step (-1);
        }

        private void go_next () {
            step (1);
        }

        private void select_index (int idx) {
            current = idx;
            elapsed = 0;
            titles.visible_child_name = cards.visible_child_name = idx.to_string ();
            int i = 0;
            for (var child = strips.get_first_child (); child != null; child = child.get_next_sibling ()) {
                var bar = (Gtk.ProgressBar) ((Gtk.Button) child).child;
                if (i++ == current) {
                    child.add_css_class ("current");
                    bar.fraction = get_settings ().gtk_enable_animations ? 0 : 1;
                } else {
                    child.remove_css_class ("current");
                    bar.fraction = 0;
                }
            }
        }

        private void on_enter (double x, double y) {
            hovering = true;
        }

        private void on_leave () {
            hovering = false;
        }

        private void sync_animation () {
            if (slides.length < 2 || !get_settings ().gtk_enable_animations) {
                stop ();
                if (slides.length > 0) select_index (current);
            } else if (get_mapped ()) {
                start ();
            }
        }

        private void start () {
            if (clock_id == 0 && slides.length > 1 && get_settings ().gtk_enable_animations) {
                last_tick = get_monotonic_time ();
                clock_id = Timeout.add (50, tick);
            }
        }

        private void stop () {
            if (clock_id != 0) {
                Source.remove (clock_id);
                clock_id = 0;
            }
        }

        private bool tick () {
            int64 now = get_monotonic_time ();
            double delta = (now - last_tick) / 1000000.0;
            last_tick = now;
            var window = get_root () as Adw.ApplicationWindow;
            if (swipe.swiping || hovering || window?.visible_dialog != null ||
                    (focus_controller.contains_focus && window != null && window.focus_visible)) {
                return Source.CONTINUE;
            }
            var scroll = get_ancestor (typeof (Gtk.ScrolledWindow)) as Gtk.ScrolledWindow;
            Graphene.Rect bounds = Graphene.Rect ();
            if (scroll != null && cards.compute_bounds (scroll, out bounds) &&
                (bounds.origin.y + bounds.size.height <= 0 || bounds.origin.y >= scroll.get_height ())) {
                return Source.CONTINUE;
            }
            elapsed += delta;
            if (elapsed >= 8) {
                go_next ();
            } else {
                var button = (Gtk.Button) strips.get_first_child ();
                for (int i = 0; i < current; i++) {
                    button = (Gtk.Button) button.get_next_sibling ();
                }
                ((Gtk.ProgressBar) button.child).fraction = elapsed / 8;
            }
            return Source.CONTINUE;
        }

        public override void dispose () {
            stop ();
            cancel.cancel ();
            base.dispose ();
        }
    }
}
