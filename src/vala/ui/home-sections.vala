// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    internal class HomeThumbnail : Gtk.Box {
        private Cancellable cancel = new Cancellable ();
        private bool fade;
        private Gtk.Overlay overlay;

        internal void show_play_icon () {
            overlay.add_overlay (new Gtk.Image.from_icon_name ("media-playback-start-symbolic") {
                valign = Gtk.Align.END, halign = Gtk.Align.END, css_classes = {"osd","circular"},
                margin_end = 8, margin_bottom = 8, pixel_size = 24
            });
        }

        internal HomeThumbnail (ImageLoader loader, string? url, string? backup, bool fade = false) {
            this.fade = fade;
            overflow = Gtk.Overflow.HIDDEN;
            if (!fade) add_css_class ("home-art");
            hexpand = false;
            overlay = new Gtk.Overlay () { hexpand = true };
            append (overlay);
            var image = new Gtk.Picture () { content_fit = Gtk.ContentFit.COVER, can_shrink = true };
            overlay.add_overlay (image);
            load.begin (loader, url, backup, image, cancel);
        }

        private static async void load (ImageLoader loader, string? url, string? backup,
                                        Gtk.Picture picture, Cancellable cancel) {
            var texture = yield loader.load_with_fallback (url, backup, cancel);
            if (!cancel.is_cancelled ()) picture.paintable = texture;
        }

        public override void snapshot (Gtk.Snapshot snapshot) {
            if (!fade) {
                base.snapshot (snapshot);
                return;
            }
            float w = get_width ();
            float h = get_height ();
            var solid = Gdk.RGBA () { alpha = 1 };
            Gsk.ColorStop[] stops = {
                { 0, solid }, { 0.4f, solid }, { 1, Gdk.RGBA () }
            };
            snapshot.push_mask (Gsk.MaskMode.ALPHA);
            snapshot.append_linear_gradient (Graphene.Rect ().init (0,0,w,h),
                Graphene.Point ().init (0,0), Graphene.Point ().init (w,0), stops);
            snapshot.pop ();
            base.snapshot (snapshot);
            snapshot.pop ();
        }

        public override void dispose () {
            cancel.cancel ();
            base.dispose ();
        }
    }

    internal class HomeButton : Gtk.Button {
        internal Release? release;
        internal double ordinal;
        internal string? url;
        internal HomeThumbnail art;

        internal HomeButton (ImageLoader loader, Release? release, string? image, bool fade = false) {
            this.release = release;
            art = new HomeThumbnail (loader, image, release != null ? release.poster : null, fade);
            add_css_class ("flat");
            add_css_class ("home-button");
        }
    }

    internal class HomeShelf : Gtk.Box {
        internal signal void activated (HomeButton button);
        private Gtk.Box strip;
        private Gtk.ScrolledWindow scroll;
        private int columns;
        private int min_width;
        private uint resize_id;
        private Gtk.Label caption;
        private Gtk.Button prev;
        private Gtk.Button next;

        internal HomeShelf (string title, bool video = false) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 8, visible: false);
            columns = video ? 4 : 6;
            min_width = video ? 218 : 128;
            var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            header.append (new Gtk.Label (title) {
                css_classes = {"title-2"}, hexpand = true, xalign = 0, wrap = true
            });
            prev = new Gtk.Button.from_icon_name ("go-previous-symbolic") {
                css_classes = {"flat","circular"}, tooltip_text = _("Previous")
            };
            next = new Gtk.Button.from_icon_name ("go-next-symbolic") {
                css_classes = {"flat","circular"}, tooltip_text = _("Next")
            };
            prev.clicked.connect (move);
            next.clicked.connect (move);
            header.append (prev);
            header.append (next);
            append (header);
            caption = new Gtk.Label (null) { xalign = 0, css_classes = {"dim-label"},
                visible = false, ellipsize = Pango.EllipsizeMode.END };
            append (caption);
            strip = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 14);
            scroll = new Gtk.ScrolledWindow () {
                vscrollbar_policy = Gtk.PolicyType.NEVER, hscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
                child = strip, propagate_natural_height = true
            };
            append (scroll);
            scroll.hadjustment.changed.connect (queue_resize_cards);
            scroll.hadjustment.value_changed.connect (arrows);
        }

        private void move (Gtk.Button button) {
            var a = scroll.hadjustment;
            a.value += (button == next ? 1 : -1) * a.page_size;
        }

        private void arrows () {
            var a = scroll.hadjustment;
            prev.visible = next.visible = a.upper > a.page_size + 1;
            prev.sensitive = a.value > 1;
            next.sensitive = a.value + a.page_size < a.upper - 1;
        }

        private void queue_resize_cards () {
            if (resize_id == 0) resize_id = Idle.add (resize_idle);
        }

        private bool resize_idle () {
            resize_id = 0;
            resize_cards ();
            return Source.REMOVE;
        }

        public override void dispose () {
            if (resize_id != 0) {
                Source.remove (resize_id);
                resize_id = 0;
            }
            base.dispose ();
        }

        private void resize_cards () {
            int w = int.max (min_width, ((int) scroll.hadjustment.page_size + 14) / columns - 14);
            for (var c = strip.get_first_child (); c != null; c = c.get_next_sibling ()) {
                var card = (HomeButton) c;
                card.art.set_size_request (w, card.url != null ? w * 9 / 16 : w * 7 / 5);
            }
            arrows ();
        }

        internal void reset (string subtitle = "") {
            while (strip.get_first_child () != null) strip.remove (strip.get_first_child ());
            caption.label = subtitle;
            caption.visible = subtitle != "";
            visible = false;
        }

        internal void add_card (HomeButton card, string title, string detail = "") {
            var body = new Gtk.Box (Gtk.Orientation.VERTICAL, 5);
            body.append (card.art);
            body.append (new Gtk.Label (title) {
                xalign = 0, wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR,
                lines = 2, max_width_chars = 1, ellipsize = Pango.EllipsizeMode.END,
                css_classes = {"heading","home-caption"}, valign = Gtk.Align.START, yalign = 0
            });
            if (detail != "") {
                body.append (new Gtk.Label (detail) { xalign = 0, css_classes = {"dim-label","caption"} });
            }
            card.child = body;
            body.valign = Gtk.Align.START;
            card.tooltip_text = title;
            card.clicked.connect (on_clicked);
            strip.append (card);
            visible = true;
            resize_cards ();
        }

        private void on_clicked (Gtk.Button button) {
            activated ((HomeButton) button);
        }
    }

    internal class HomeAgenda : Gtk.Box {
        internal signal void activated (HomeButton button);
        private ImageLoader loader;
        private HomeSchedule? schedule;
        private HomeLibrary? profile;
        private Gtk.Box preview;
        private Gtk.Button all;
        private Adw.ToggleGroup days;
        private Adw.Dialog? dialog;
        private Gtk.Box? full;

        internal HomeAgenda (ImageLoader loader) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 10, hexpand: false);
            this.loader = loader;
            var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) { height_request = 40 };
            header.append (new Gtk.Label (_("Schedule")) {
                xalign = 0, hexpand = true, css_classes = {"title-2"}
            });
            all = new Gtk.Button () { css_classes = {"flat","accent"}, visible = false };
            all.clicked.connect (show_all);
            header.append (all);
            append (header);
            days = new Adw.ToggleGroup () { homogeneous = true };
            days.add (new Adw.Toggle () { label = _("Yesterday") });
            days.add (new Adw.Toggle () { label = _("Today") });
            days.add (new Adw.Toggle () { label = _("Tomorrow") });
            days.active = 1;
            days.notify["active"].connect (render);
            append (days);
            preview = rows ();
            append (preview);
        }

        private static Gtk.Box rows () {
            return new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                css_classes = {"card"}, overflow = Gtk.Overflow.HIDDEN, valign = Gtk.Align.START
            };
        }

        internal void update (HomeSchedule? data, HomeLibrary profile) {
            this.schedule = data;
            this.profile = profile;
            render ();
        }

        private void render () {
            if (schedule == null) {
                all.visible = false;
                fill (preview, {}, 0, _("No schedule available"));
                return;
            }
            var entries = days.active == 0 ? profile.rank (schedule.yesterday) :
                days.active == 2 ? profile.rank (schedule.tomorrow) : profile.rank (schedule.today);
            all.visible = entries.length > 3;
            all.label = _("All %d").printf (entries.length) + "  ›";
            fill (preview, entries, 3, _("No releases scheduled"));
            if (full != null) fill (full, entries, entries.length, _("No releases scheduled"));
        }

        private void fill (Gtk.Box list, HomeRow[] entries, int limit, string empty) {
            while (list.get_first_child () != null) list.remove (list.get_first_child ());
            if (entries.length == 0) {
                list.append (new Gtk.Label (empty) { height_request = 78, css_classes = {"dim-label"} });
            }
            for (int i = 0; i < int.min (limit, entries.length); i++) {
                if (i > 0) list.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
                var row = entries[i];
                var entry = row.entry;
                var r = entry.release;
                var button = new HomeButton (loader, r, r.poster_preview, true);
                button.ordinal = entry.published;
                var content = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) { height_request = 78 };
                button.art.width_request = 78;
                content.append (button.art);
                var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                    valign = Gtk.Align.CENTER, hexpand = true, margin_top = 5, margin_bottom = 5
                };
                text.append (new Gtk.Label (r.name.main) {
                    xalign = 0, lines = 2, wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR,
                    max_width_chars = 1, ellipsize = Pango.EllipsizeMode.END, css_classes = {"heading"}
                });
                string status = entry.published > 0 ? _("Episode %s").printf (EpisodeFlows.format_ordinal (entry.published)) :
                    entry.complete ? _("Full season") : entry.expected > 0 ?
                    _("Waiting for episode %s").printf (EpisodeFlows.format_ordinal (entry.expected)) : _("Coming soon");
                if (row.group != "") status += " · " + row.group;
                if (row.score > 0) status += " · ★ " + row.score.to_string ();
                text.append (new Gtk.Label (status) { xalign = 0, css_classes = {"caption","dim-label"},
                    ellipsize = Pango.EllipsizeMode.END, max_width_chars = 1 });
                content.append (text);
                if (entry.published > 0) content.append (new Gtk.Image.from_icon_name ("media-playback-start-symbolic"));
                content.margin_end = 12;
                button.child = content;
                button.tooltip_text = r.name.main + "\n" + status;
                button.clicked.connect (on_clicked);
                list.append (button);
            }
        }

        private void on_clicked (Gtk.Button button) {
            if (dialog != null) dialog.close ();
            activated ((HomeButton) button);
        }

        private void show_all () {
            if (dialog != null) return;
            dialog = new Adw.Dialog () { title = _("Schedule"), content_width = 460, content_height = 500 };
            var toolbar = new Adw.ToolbarView ();
            toolbar.add_top_bar (new Adw.HeaderBar ());
            full = rows ();
            full.margin_start = full.margin_end = full.margin_bottom = 12;
            toolbar.content = new Gtk.ScrolledWindow () { child = full, hscrollbar_policy = Gtk.PolicyType.NEVER };
            dialog.child = toolbar;
            dialog.closed.connect (on_closed);
            render ();
            dialog.present (this);
        }

        private void on_closed () {
            dialog = null;
            full = null;
        }
    }
}
