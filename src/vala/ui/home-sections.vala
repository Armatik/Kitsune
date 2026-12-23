// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    internal class HomeThumbnail : Gtk.Box {
        private Cancellable cancel = new Cancellable ();
        private bool fade;
        private Gtk.Overlay overlay;
        private Gtk.Picture image;

        internal void fit_poster () {
            image.content_fit = Gtk.ContentFit.CONTAIN;
            valign = Gtk.Align.CENTER;
            add_css_class ("agenda-poster");
        }

        internal void show_play_icon () {
            overlay.add_overlay (new Gtk.Image.from_icon_name ("media-playback-start-symbolic") {
                valign = Gtk.Align.END, halign = Gtk.Align.END, css_classes = {"home-video-play"},
                margin_end = 8, margin_bottom = 8, pixel_size = 18, can_target = false
            });
        }

        internal HomeThumbnail (ImageLoader loader, string? url, string? backup, bool fade = false) {
            this.fade = fade;
            hexpand = false;
            overlay = new Gtk.Overlay () { hexpand = true };
            append (overlay);
            image = new Gtk.Picture () { content_fit = Gtk.ContentFit.COVER, can_shrink = true };
            image.add_css_class ("home-image");
            CardAmbilight? lights = null;
            if (fade) {
                overlay.add_overlay (image);
            } else {
                var glow = new Gtk.Picture () { content_fit = Gtk.ContentFit.COVER };
                overlay.add_overlay (glow);
                lights = new CardAmbilight (overlay, image, glow);
                var surface = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                    overflow = Gtk.Overflow.HIDDEN, css_classes = {"home-art","card-hover-glow"}
                };
                overlay.add_overlay (surface);
                image.hexpand = image.vexpand = true;
                surface.append (image);
            }
            load.begin (loader, url, backup, image, lights, cancel);
        }

        private static async void load (ImageLoader loader, string? url, string? backup,
                                        Gtk.Picture image, CardAmbilight? lights, Cancellable cancel) {
            var texture = yield loader.load_with_fallback (url, backup, cancel);
            if (cancel.is_cancelled ()) return;
            if (lights != null) lights.set_paintable (texture);
            else image.paintable = texture;
            if (texture != null) image.add_css_class ("loaded");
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
        internal Gtk.Label? caption;

        public override bool query_tooltip (int x, int y, bool keyboard, Gtk.Tooltip tip) {
            if (caption == null || !caption.get_layout ().is_ellipsized ()) return false;
            tip.set_text (caption.label);
            return true;
        }

        internal HomeButton (ImageLoader loader, Release? release, string? image, bool fade = false) {
            this.release = release;
            string? backup = release == null ? null : (image == release.poster ? release.poster_preview : release.poster);
            art = new HomeThumbnail (loader, image, backup, fade);
            add_css_class ("flat");
            add_css_class ("home-button");
        }
    }

    internal class HomeShelf : Gtk.Box {
        internal signal void activated (HomeButton button);
        private Gtk.Box strip;
        private Gtk.ScrolledWindow scroll;
        private bool video;
        internal bool has_cards { get { return strip.get_first_child () != null; } }
        internal const int HEADER_HEIGHT = 34;
        internal const int GUTTER = 16;
        internal const int ART_TOP = HEADER_HEIGHT + 22;
        internal const int SPACING = GUTTER;
        internal const int GAP = 12 + SPACING; // Both sides of the card padding plus strip spacing.
        private uint resize_id;
        private Gtk.Label caption;
        private Gtk.Button prev;
        private Gtk.Button next;

        internal HomeShelf (string title, bool video = false) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 8);
            this.video = video;
            var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) { height_request = HEADER_HEIGHT };
            var heading = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
                hexpand = true, valign = Gtk.Align.CENTER
            };
            var title_label = new Gtk.Label (title) {
                css_classes = {"title-2"}, xalign = 0, wrap = true
            };
            if (video) {
                var title_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) { halign = Gtk.Align.START };
                title_row.append (title_label);
                title_row.append (new Gtk.Image.from_icon_name ("net.armatik.Kitsune.external-link-symbolic") {
                    css_classes = {"dim-label"}, pixel_size = 16, tooltip_text = _("Videos open in your browser")
                });
                heading.append (title_row);
            } else {
                heading.append (title_label);
            }
            caption = new Gtk.Label (null) { xalign = 0, css_classes = {"dim-label"},
                visible = false, ellipsize = Pango.EllipsizeMode.END };
            heading.append (caption);
            header.append (heading);
            prev = new Gtk.Button.from_icon_name ("go-previous-symbolic") {
                valign = Gtk.Align.CENTER, css_classes = {"flat","circular"}, tooltip_text = _("Previous")
            };
            next = new Gtk.Button.from_icon_name ("go-next-symbolic") {
                valign = Gtk.Align.CENTER, css_classes = {"flat","circular"}, tooltip_text = _("Next")
            };
            prev.clicked.connect (move);
            next.clicked.connect (move);
            header.append (prev);
            header.append (next);
            append (header);
            strip = new Gtk.Box (Gtk.Orientation.HORIZONTAL, SPACING) {
                margin_top = GUTTER, margin_start = GUTTER, margin_end = GUTTER, margin_bottom = 16
            };
            scroll = new Gtk.ScrolledWindow () {
                vscrollbar_policy = Gtk.PolicyType.NEVER, hscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
                child = strip, propagate_natural_height = true, css_classes = {"home-rail"}
            };
            append (scroll);
            scroll.hadjustment.changed.connect (queue_resize_cards);
            scroll.hadjustment.value_changed.connect (arrows);
        }

        private void move (Gtk.Button button) {
            var a = scroll.hadjustment;
            var first = strip.get_first_child ();
            if (first == null) return;
            int pitch = first.get_width () + GAP;
            double count = double.max (1, Math.floor ((a.page_size - 2 * GUTTER + SPACING) / pitch));
            double page = Math.round (a.value / pitch) + (button == next ? count : -count);
            a.value = page * pitch;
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

        internal static int item_width (int width, bool video) {
            int min_width = video ? 218 : 128;
            int available = width + SPACING;
            int count = (available / (min_width + GAP)).clamp (1, video ? 4 : 6);
            return count < 3 ? min_width : available / count - GAP;
        }

        internal static int item_height (int width, bool video) {
            return video ? width * 9 / 16 : width * 7 / 5;
        }

        private void resize_cards () {
            fit_cards ((int) scroll.hadjustment.page_size - 2 * GUTTER);
            arrows ();
        }

        internal void fit_cards (int width) {
            int w = item_width (width, video);
            for (var c = strip.get_first_child (); c != null; c = c.get_next_sibling ()) {
                var card = (HomeButton) c;
                card.art.set_size_request (w, item_height (w, video));
            }
        }

        internal void reset (string subtitle = "") {
            while (strip.get_first_child () != null) strip.remove (strip.get_first_child ());
            caption.label = subtitle;
            caption.visible = subtitle != "";
        }

        internal void add_card (HomeButton card, string title, string detail = "") {
            var body = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            body.append (card.art);
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 1) {
                css_classes = { detail == "" ? "home-video-caption" : "home-caption" }
            };
            card.caption = new Gtk.Label (title) {
                xalign = 0, wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR,
                lines = 2, max_width_chars = 1, ellipsize = Pango.EllipsizeMode.END,
                css_classes = {"heading"}, valign = Gtk.Align.START, yalign = 0
            };
            text.append (card.caption);
            if (detail != "") {
                text.append (new Gtk.Label (detail) { xalign = 0, css_classes = {"dim-label","caption"} });
            }
            body.append (text);
            card.child = body;
            card.add_css_class ("card-hover-cell");
            body.valign = Gtk.Align.START;
            card.has_tooltip = true;
            card.clicked.connect (on_clicked);
            strip.append (card);
        }

        private void on_clicked (Gtk.Button button) {
            activated ((HomeButton) button);
        }
    }

    internal class HomeAgenda : Gtk.Box {
        internal signal void activated (HomeButton button);
        internal signal void play_episode (int id, double ordinal);
        private ImageLoader loader;
        private HomeSchedule? schedule;
        private HomeLibrary? profile;
        private Gtk.Box preview;
        private HomeSwipeBox swipe;
        private Gtk.Button all;
        private Adw.ToggleGroup days;
        private Adw.Dialog? dialog;
        private Gtk.Box? full;
        private HomeRow[] entries = {};

        internal HomeAgenda (ImageLoader loader) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 10, hexpand: false);
            this.loader = loader;
            var header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) { height_request = 40 };
            header.append (new Gtk.Label (_("Schedule")) {
                xalign = 0, hexpand = true, css_classes = {"title-2"}
            });
            all = new Gtk.Button () { name = "home-schedule-all", css_classes = {"flat","accent"}, visible = false };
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
            swipe = new HomeSwipeBox (preview);
            swipe.stepped.connect (change_day);
            append (swipe);
        }

        private void change_day (int delta) {
            days.active = (uint) ((int) days.active + delta).clamp (0, 2);
        }

        private static Gtk.Box rows () {
            return new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                css_classes = {"card", "home-agenda-preview"}, overflow = Gtk.Overflow.HIDDEN, valign = Gtk.Align.START
            };
        }

        internal void clear () {
            schedule = null;
            profile = null;
            render ();
        }

        internal void update (HomeSchedule? data, HomeLibrary profile) {
            this.schedule = data;
            this.profile = profile;
            render ();
        }

        private void render () {
            swipe.set_steps (schedule != null && days.active > 0, schedule != null && days.active < 2);
            if (schedule == null) {
                if (dialog != null) dialog.close ();
                entries = {};
                all.visible = false;
                fill (preview, {}, 0, _("No schedule available"));
                return;
            }
            entries = days.active == 0 ? profile.rank (schedule.yesterday) :
                days.active == 2 ? profile.rank (schedule.tomorrow) : profile.rank (schedule.today);
            all.visible = entries.length > 0;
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
                var row = entries[i];
                if (list == full) {
                    list.append (detail_row (row));
                    continue;
                }
                if (i > 0) list.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
                var entry = row.entry;
                var r = entry.release;
                var button = new HomeButton (loader, r, r.poster_preview, true);
                button.ordinal = row.playable ? entry.published : 0;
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
                string status = episode_status (entry);
                string personal = membership (row);
                if (personal != "") status += " · " + personal;
                text.append (new Gtk.Label (status) { xalign = 0, css_classes = {"caption","dim-label"},
                    ellipsize = Pango.EllipsizeMode.END, max_width_chars = 1 });
                content.append (text);
                if (row.playable) content.append (new Gtk.Image.from_icon_name ("media-playback-start-symbolic"));
                content.margin_end = 12;
                button.child = content;
                button.caption = (Gtk.Label) text.get_first_child ();
                button.has_tooltip = true;
                button.clicked.connect (on_clicked);
                list.append (button);
            }
        }

        private static string episode_status (HomeEntry entry) {
            if (entry.published > 0) return _("Episode %s").printf (EpisodeFlows.format_ordinal (entry.published));
            if (entry.complete) return _("Full season");
            if (entry.expected > 0) return _("Waiting for episode %s").printf (EpisodeFlows.format_ordinal (entry.expected));
            return _("Coming soon");
        }

        private static string membership (HomeRow row) {
            if (row.score == 0) return row.group;
            return (row.group == "" ? "" : row.group + " · ") + "★ " + row.score.to_string ();
        }

        private static Gtk.Label line (string value, string style) {
            return new Gtk.Label (value) {
                xalign = 0, wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR,
                max_width_chars = 1, css_classes = {style}, visible = value != ""
            };
        }

        private Gtk.Widget detail_row (HomeRow row) {
            var entry = row.entry;
            var release = entry.release;
            var button = new HomeButton (loader, release, release.poster ?? release.poster_preview);
            button.art.fit_poster ();
            button.add_css_class ("home-detail");
            var content = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
            content.append (button.art);
            var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 5) { hexpand = true, valign = Gtk.Align.CENTER };
            text.append (line (release.name.main, "heading"));
            if (!row.playable) text.append (line (episode_status (entry), "accent"));
            string[] meta = {};
            if (release.year > 0) meta += release.year.to_string ();
            if (release.type != "") meta += release.type;
            if ((release.episodes_total ?? 0) > 0) {
                meta += GLib.ngettext ("%d episode", "%d episodes", release.episodes_total).printf (release.episodes_total);
            }
            text.append (line (string.joinv (" · ", meta), "dim-label"));
            string[] genres = {};
            foreach (var genre in release.genres) {
                if (genres.length == 3) break;
                if (genre.name != "") genres += genre.name;
            }
            text.append (line (string.joinv (" · ", genres), "caption"));
            text.append (line (row.group, "heading"));
            content.append (text);
            if (release.rating != null && release.rating.votes > 0 && release.rating.average != null) {
                content.append (ReleaseRatingSection.badge (release.rating));
            }
            content.append (new Gtk.Image.from_icon_name ("go-next-symbolic") { css_classes = {"dim-label"} });
            button.child = content;
            button.clicked.connect (on_clicked);
            var panel = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                css_classes = {"card"}, overflow = Gtk.Overflow.HIDDEN
            };
            panel.append (button);
            if (row.playable) {
                var play = new QuickPlayButton (entry.published,
                    row.position > 0 ? QuickPlayKind.CONTINUE : QuickPlayKind.NEW_EPISODE);
                play.margin_start = play.margin_end = play.margin_bottom = 12;
                play.set_data<HomeEntry> ("entry", entry);
                play.clicked.connect (on_play);
                panel.append (play);
            }
            return panel;
        }

        private void on_play (Gtk.Button play) {
            var entry = play.get_data<HomeEntry> ("entry");
            if (dialog != null) dialog.close ();
            play_episode (entry.release.id, entry.published);
        }

        private void on_clicked (Gtk.Button button) {
            if (dialog != null) dialog.close ();
            activated ((HomeButton) button);
        }

        private void show_all () {
            if (dialog != null) return;
            dialog = new Adw.Dialog () {
                title = _("Schedule") + " · " + days.get_toggle (days.active).label,
                width_request = 280, height_request = 200, content_width = 580, content_height = 680
            };
            var toolbar = new Adw.ToolbarView ();
            toolbar.add_top_bar (new Adw.HeaderBar ());
            full = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            var compact = new Adw.Breakpoint (Adw.BreakpointCondition.parse ("max-width: 440sp"));
            compact.apply.connect (compact_schedule);
            compact.unapply.connect (expand_schedule);
            dialog.add_breakpoint ((owned) compact);
            full.margin_start = full.margin_end = full.margin_bottom = 12;
            toolbar.content = new Gtk.ScrolledWindow () { child = full, hscrollbar_policy = Gtk.PolicyType.NEVER };
            dialog.child = toolbar;
            dialog.closed.connect (on_closed);
            fill (full, entries, entries.length, _("No releases scheduled"));
            dialog.present (this);
        }

        private void compact_schedule () {
            if (full != null) full.add_css_class ("compact-agenda");
        }

        private void expand_schedule () {
            if (full != null) full.remove_css_class ("compact-agenda");
        }

        private void on_closed () {
            dialog = null;
            full = null;
        }
    }
}
