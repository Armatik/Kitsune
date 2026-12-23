// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // The day, title length and number of rows must not participate in the
    // horizontal split. Use the actual width inside the page clamp.
    internal class HomeTop : Gtk.Widget {
        private Gtk.Widget banner;
        private Gtk.Widget? side;

        internal HomeTop (Gtk.Widget banner) {
            this.banner = banner;
            banner.set_parent (this);
        }

        internal void set_side (Gtk.Widget? widget) {
            if (side == widget) return;
            if (side != null) side.unparent ();
            side = widget;
            if (side != null) side.set_parent (this);
            queue_resize ();
        }

        public override Gtk.SizeRequestMode get_request_mode () {
            return Gtk.SizeRequestMode.HEIGHT_FOR_WIDTH;
        }

        private void split (int width, out int left, out int right) {
            left = right = -1;
            if (width < 0) return;
            int min_banner;
            banner.measure (Gtk.Orientation.HORIZONTAL, -1, out min_banner, null, null, null);
            if (side == null) {
                left = int.max (width, min_banner);
                return;
            }
            int min_side;
            side.measure (Gtk.Orientation.HORIZONTAL, -1, out min_side, null, null, null);
            right = int.max (min_side, ((width - 24) * 38 / 100).clamp (300, 438));
            left = int.max (min_banner, width - right - 24);
        }

        public override void measure (Gtk.Orientation orientation, int for_size, out int minimum,
                                      out int natural, out int min_baseline, out int nat_baseline) {
            minimum = natural = 0;
            min_baseline = nat_baseline = -1;
            if (orientation == Gtk.Orientation.HORIZONTAL) return;
            int left, right;
            split (for_size, out left, out right);
            banner.measure (orientation, left, out minimum, out natural, null, null);
            if (side != null) {
                int min_side, nat_side;
                side.measure (orientation, for_size < 0 ? -1 : right, out min_side, out nat_side, null, null);
                minimum = int.max (minimum, min_side);
                natural = int.max (natural, nat_side);
            }
        }

        public override void size_allocate (int width, int height, int baseline) {
            int left, right;
            split (width, out left, out right);
            bool rtl = get_direction () == Gtk.TextDirection.RTL;
            banner.allocate (left, height, -1, new Gsk.Transform ().translate (
                Graphene.Point ().init (rtl ? width - left : 0, 0)));
            if (side != null) {
                side.allocate (right, height, -1, new Gsk.Transform ().translate (
                    Graphene.Point ().init (rtl ? 0 : width - right, 0)));
            }
        }

        public override void dispose () {
            set_side (null);
            if (banner.get_parent () == this) banner.unparent ();
            base.dispose ();
        }
    }

    internal enum HomeBlockKind { BANNER, SCHEDULE, RELEASES, VIDEOS, RECOMMENDATIONS }

    // One non-interactive render node tree per section, with no image requests
    // or perpetual animation while the network is idle.
    private class HomeSkeleton : Gtk.Widget {
        private HomeBlockKind kind;
        internal bool compact;

        internal HomeSkeleton (HomeBlockKind kind) {
            this.kind = kind;
            can_target = false;
            overflow = Gtk.Overflow.HIDDEN;
        }

        public override Gtk.SizeRequestMode get_request_mode () {
            return Gtk.SizeRequestMode.HEIGHT_FOR_WIDTH;
        }

        public override void measure (Gtk.Orientation orientation, int for_size, out int minimum,
                                      out int natural, out int min_baseline, out int nat_baseline) {
            min_baseline = nat_baseline = -1;
            minimum = natural = 0;
            if (orientation == Gtk.Orientation.HORIZONTAL) return;
            if (kind == HomeBlockKind.BANNER) minimum = compact ? 260 : 336;
            else if (kind == HomeBlockKind.SCHEDULE) minimum = 330;
            else {
                bool video = kind == HomeBlockKind.VIDEOS;
                int width = HomeShelf.item_width (for_size, video);
                minimum = HomeShelf.ART_TOP + HomeShelf.item_height (width, video) + (video ? 63 : 80);
            }
            natural = minimum;
        }

        private void block (Gtk.Snapshot snapshot, float x, float y, float w, float h, float radius = 6) {
            if (w <= 0 || h <= 0) return;
            var bounds = Graphene.Rect ().init (x, y, w, h);
            var color = get_color ();
            color.alpha = 0.085f;
            snapshot.push_rounded_clip (Gsk.RoundedRect ().init_from_rect (bounds, radius));
            snapshot.append_color (color, bounds);
            snapshot.pop ();
        }

        public override void snapshot (Gtk.Snapshot snapshot) {
            int width = get_width ();
            block (snapshot, 0, 10, int.min (width / 2, 185), 18);
            if (kind == HomeBlockKind.BANNER) {
                block (snapshot, 0, 50, width, get_height () - 50, 16);
                block (snapshot, 16, get_height () - 100, width * 0.52f, 20);
                block (snapshot, 16, get_height () - 58, 112, 38, 19);
            } else if (kind == HomeBlockKind.SCHEDULE) {
                block (snapshot, 0, 50, width, 34, 10);
                for (int i = 0; i < 3; i++) {
                    int y = 94 + i * 79;
                    block (snapshot, 0, y, 64, 74, 10);
                    block (snapshot, 78, y + 16, (width - 90) * (i == 1 ? 0.7f : 0.92f), 14);
                    block (snapshot, 78, y + 43, (width - 90) * 0.48f, 11);
                }
            } else {
                bool video = kind == HomeBlockKind.VIDEOS;
                int w = HomeShelf.item_width (width, video);
                int h = HomeShelf.item_height (w, video);
                for (int x = 6; x < width; x += w + HomeShelf.GAP) {
                    block (snapshot, x, HomeShelf.ART_TOP, w, h, 12);
                    block (snapshot, x, HomeShelf.ART_TOP + h + 9, w * 0.86f, 13);
                    block (snapshot, x, HomeShelf.ART_TOP + h + 30, w * 0.51f, 11);
                }
            }
        }
    }

    internal class HomeBlock : Adw.Bin {
        private Gtk.Stack pages;
        private HomeSkeleton placeholder;
        private Gtk.Widget section;

        internal HomeBlock (Gtk.Widget section, HomeBlockKind kind) {
            this.section = section;
            placeholder = new HomeSkeleton (kind);
            pages = new Gtk.Stack () {
                hhomogeneous = false, vhomogeneous = false, interpolate_size = true,
                transition_type = Gtk.StackTransitionType.CROSSFADE, transition_duration = 200
            };
            pages.add_child (placeholder);
            pages.add_child (section);
            child = pages;
        }

        internal void set_compact (bool value) {
            if (placeholder.compact == value) return;
            placeholder.compact = value;
            placeholder.queue_resize ();
        }

        internal void reset () {
            pages.visible_child = placeholder;
            visible = true;
        }

        internal void finish (bool available = true) {
            visible = available;
            if (!available) return;
            if (section is HomeShelf) ((HomeShelf) section).fit_cards (get_width ());
            pages.visible_child = section;
        }
    }
}
