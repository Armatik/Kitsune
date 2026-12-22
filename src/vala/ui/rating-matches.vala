// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // A ListView can bind rows outside the visible viewport. Fetch images
    // only for visible titles and detach before reusing a row.
    private class RatingMatchRow : Gtk.Button {
        private ImageLoader loader;
        private Gtk.Picture poster;
        private Gtk.Image placeholder;
        private Gtk.Box details;
        private Gtk.Label title;
        private Gtk.Label metadata;
        private Gtk.Box score;
        private Gtk.Label number;
        private Cancellable? request;
        private uint poster_idle;
        private Release? release;

        internal signal void open_release (Release release);

        internal bool compact {
            set {
                details.orientation = value ? Gtk.Orientation.VERTICAL : Gtk.Orientation.HORIZONTAL;
                details.spacing = value ? 4 : 12;
            }
        }

        internal RatingMatchRow (ImageLoader loader) {
            add_css_class ("flat");
            this.loader = loader;
            var content = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
                margin_start = 4,
                margin_end = 4,
                margin_top = 6,
                margin_bottom = 6
            };
            var cover = new Gtk.Overlay () {
                width_request = 48,
                height_request = 68,
                valign = Gtk.Align.CENTER,
                overflow = Gtk.Overflow.HIDDEN,
                css_classes = { "desktop-rating-match-poster" }
            };
            placeholder = new Gtk.Image.from_icon_name ("video-x-generic-symbolic") {
                pixel_size = 24, css_classes = { "dim-label" }
            };
            cover.child = placeholder;
            poster = new Gtk.Picture () { content_fit = Gtk.ContentFit.COVER, can_shrink = true };
            cover.add_overlay (poster);
            content.append (cover);

            details = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
                valign = Gtk.Align.CENTER, hexpand = true
            };
            var labels = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                valign = Gtk.Align.CENTER,
                hexpand = true
            };
            title = new Gtk.Label (null) {
                xalign = 0,
                wrap = true,
                wrap_mode = Pango.WrapMode.WORD_CHAR,
                lines = 2,
                ellipsize = Pango.EllipsizeMode.END,
                css_classes = { "heading" }
            };
            metadata = new Gtk.Label (null) {
                xalign = 0, ellipsize = Pango.EllipsizeMode.END, css_classes = { "caption", "dim-label" }
            };
            labels.append (title);
            labels.append (metadata);
            details.append (labels);

            score = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) { halign = Gtk.Align.START };
            score.append (new Gtk.Image.from_icon_name ("net.armatik.Kitsune.starred-symbolic"));
            number = new Gtk.Label (null) { css_classes = { "heading", "numeric" } };
            score.append (number);
            details.append (score);
            content.append (details);
            content.append (new Gtk.Image.from_icon_name ("go-next-symbolic") {
                css_classes = { "dim-label" }
            });
            child = content;
            clicked.connect (on_clicked);
            unmap.connect (cancel_poster);
        }

        private void on_clicked () {
            if (release != null) {
                open_release (release);
            }
        }

        internal void bind (RatedRelease entry) {
            release = entry.release;
            name = "matching-release-%d".printf (release.id);
            title.label = release.name.main;
            tooltip_text = title.label;
            string[] details = {};
            if (release.year > 0) { details += release.year.to_string (); }
            if (release.type != "") { details += release.type; }
            metadata.label = string.joinv (" · ", details);
            metadata.visible = details.length > 0;
            number.label = entry.score.to_string ();
            RatingStyle.apply (score, entry.score);
            update_property (Gtk.AccessibleProperty.LABEL, title.label,
                             Gtk.AccessibleProperty.DESCRIPTION, metadata.label);
            queue_draw ();
        }

        internal void unbind () {
            cancel_poster ();
            release = null;
            name = "";
            poster.paintable = null;
            placeholder.visible = true;
        }

        private void cancel_poster () {
            if (poster_idle != 0) {
                Source.remove (poster_idle);
                poster_idle = 0;
            }
            if (request != null) {
                request.cancel ();
                request = null;
            }
        }

        // A row may be rebound while still mapped with stale coordinates.
        // Defer image I/O until GTK actually paints this binding.
        public override void snapshot (Gtk.Snapshot snapshot) {
            base.snapshot (snapshot);
            if (release != null && (release.poster_preview != null || release.poster != null) &&
                poster_idle == 0 && request == null && poster.paintable == null) {
                poster_idle = Idle.add (load_poster);
            }
        }

        private bool load_poster () {
            poster_idle = 0;
            if (release != null && get_mapped ()) {
                request = new Cancellable ();
                fetch (loader, release, this, request);
            }
            return Source.REMOVE;
        }

        private static void fetch (ImageLoader loader, Release release, RatingMatchRow row, Cancellable cancel) {
            var reference = WeakRef (row);
            loader.load_with_fallback.begin (release.poster_preview, release.poster, cancel, (source, result) => {
                var texture = loader.load_with_fallback.end (result);
                var target = reference.get () as RatingMatchRow;
                if (target != null && texture != null && !cancel.is_cancelled ()) {
                    target.poster.paintable = texture;
                    target.placeholder.visible = false;
                }
            });
        }
    }

    internal class RatingMatches : Gtk.Box {
        internal signal void release_activated (Release release);
        internal bool is_empty { get { return model.get_n_items () == 0; } }
        internal bool compact_rows { get; set; }
        private ImageLoader loader;
        private RatingHistoryStore? history;
        private int excluded_id;
        private int score;
        private Gtk.Label subtitle;
        private Gtk.ScrolledWindow scroller;
        private Adw.StatusPage empty;
        private ListStore model = new ListStore (typeof (RatedRelease));
        private HashTable<int, RatedRelease> entries = new HashTable<int, RatedRelease> (direct_hash, direct_equal);

        internal RatingMatches (ImageLoader loader, RatingHistoryStore? history, int excluded_id) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 4, hexpand: true,
                margin_start: 24, margin_end: 24, margin_top: 12, margin_bottom: 24);
            add_css_class ("desktop-rating-matches");
            this.loader = loader;
            this.history = history;
            this.excluded_id = excluded_id;
            append (new Gtk.Label (_("With the same rating")) {
                xalign = 0, wrap = true, css_classes = { "title-2" }
            });
            subtitle = new Gtk.Label (null) {
                xalign = 0, wrap = true, css_classes = { "dim-label" }
            };
            append (subtitle);
            var factory = new Gtk.SignalListItemFactory ();
            factory.setup.connect (setup_row);
            factory.bind.connect (bind_row);
            factory.unbind.connect (unbind_row);
            var list = new Gtk.ListView (new Gtk.NoSelection (model), factory) {
                show_separators = true
            };
            scroller = new Gtk.ScrolledWindow () {
                child = list,
                overflow = Gtk.Overflow.HIDDEN,
                propagate_natural_height = true,
                valign = Gtk.Align.START,
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                margin_top = 12,
                vexpand = true,
                css_classes = { "card" }
            };
            append (scroller);
            empty = new Adw.StatusPage () {
                icon_name = "net.armatik.Kitsune.starred-symbolic",
                description = _("No other known titles with this rating"),
                vexpand = true,
                css_classes = { "compact" }
            };
            append (empty);
            if (history != null) {
                history.changed.connect (on_history_changed);
            }
        }

        private void on_release_activated (Release release) {
            release_activated (release);
        }

        private void setup_row (Object object) {
            var item = (Gtk.ListItem) object;
            item.activatable = false;
            item.focusable = false;
            var row = new RatingMatchRow (loader);
            bind_property ("compact-rows", row, "compact", BindingFlags.SYNC_CREATE);
            row.open_release.connect (on_release_activated);
            item.child = row;
        }

        private static void bind_row (Object object) {
            var item = (Gtk.ListItem) object;
            ((RatingMatchRow) item.child).bind ((RatedRelease) item.item);
        }

        private static void unbind_row (Object object) {
            ((RatingMatchRow) ((Gtk.ListItem) object).child).unbind ();
        }

        internal void set_score (int selected) {
            if (score != selected) {
                score = selected;
                reload ();
            }
        }

        private void reload () {
            entries.remove_all ();
            var matches = history == null ? new RatedRelease[0] : history.matching (score, excluded_id);
            foreach (var entry in matches) {
                entries[entry.release.id] = entry;
            }
            model.splice (0, model.get_n_items (), (Object[]) matches);
            scroller.vadjustment.value = 0;
            update_count ();
        }

        private void on_history_changed (int id, int previous, int current) {
            if (id == 0) {
                reload ();
                return;
            }
            if (id == excluded_id || (previous != score && current != score)) {
                return;
            }
            var old = entries.lookup (id);
            uint position = 0;
            if (old != null && model.find (old, out position)) {
                model.remove (position);
                entries.remove (id);
            }
            var entry = history.matching_title (id, score);
            if (entry != null) {
                entries[id] = entry;
                model.insert (0, entry);
            }
            update_count ();
        }

        private void update_count () {
            int count = (int) model.get_n_items ();
            subtitle.label = "%s · %s".printf (_("%d out of 10").printf (score),
                GLib.ngettext ("%d known title", "%d known titles", count).printf (count));
            empty.visible = count == 0;
            scroller.visible = count > 0;
        }
    }
}
