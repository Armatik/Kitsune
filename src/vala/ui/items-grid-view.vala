// SPDX-License-Identifier: GPL-3.0-or-later

// Shared base for discovery views showing a grid of items (genres,
// franchises) with drill-down to a nested releases view. Port of
// src/kitsune/ui/items_grid_view.py; the Python callback lists become typed
// GObject signals and the abstract hooks stay abstract so concrete views can
// supply their own item loading, cards and releases views.

namespace Kitsune {
    public abstract class ItemsGridView : Gtk.Box, RefreshableView {
        private const int BATCH_SIZE = 4;

        public bool in_releases { get; protected set; default = false; }
        public string current_item_name { get; protected set; default = ""; }

        public signal void release_activated (Release release);
        public signal void navigation_changed ();

        protected ContentGrid grid;
        protected Gtk.Widget? releases_view = null;

        private Gtk.Stack stack;
        private bool narrow = false;
        private bool loaded = false;
        private Object[] pending_items = {};
        private uint batch_idle = 0;

        protected ItemsGridView () {
            Object (orientation: Gtk.Orientation.VERTICAL);
            stack = new Gtk.Stack () {
                transition_type = Gtk.StackTransitionType.SLIDE_LEFT_RIGHT,
            };
            grid = new ContentGrid ();
            grid.child_activated.connect (on_child_activated);
            grid.retry.connect (() => { retry (); });
            stack.add_named (grid, "grid");
            stack.add_named (new Gtk.Box (Gtk.Orientation.VERTICAL, 0), "releases");
            append (stack);
            map.connect (on_map);
        }

        public abstract void refresh ();

        protected abstract void load_items ();
        protected abstract Gtk.Widget create_card (Object item);
        protected abstract Object? item_from_card (Gtk.Widget card);
        protected abstract string item_name_of (Object item);
        protected abstract void show_item_releases (Object item);

        protected void load () {
            if (loaded) {
                return;
            }
            loaded = true;
            load_items ();
        }

        protected void items_loaded (Object[] items) {
            if (items.length == 0) {
                grid.set_spinner_visible (false);
                return;
            }
            pending_items = sort_items (items);
            add_batch ();
        }

        protected void items_failed () {
            grid.show_error ();
        }

        // Helper for subclasses: swap in a freshly created releases view.
        protected void show_releases (Object item, Gtk.Widget view) {
            current_item_name = item_name_of (item);
            var old = stack.get_child_by_name ("releases");
            if (old != null) {
                stack.remove (old);
            }
            releases_view = view;
            apply_narrow (view);
            stack.add_named (view, "releases");
            stack.set_visible_child_name ("releases");
            in_releases = true;
            navigation_changed ();
        }

        public void go_back () {
            stack.set_visible_child_name ("grid");
            in_releases = false;
            current_item_name = "";
            navigation_changed ();
        }

        public void retry () {
            if (in_releases && releases_view != null) {
                if (releases_view is RefreshableView) {
                    ((RefreshableView) releases_view).refresh ();
                }
                return;
            }
            loaded = false;
            grid.clear_error ();
            load ();
        }

        public void set_narrow (bool narrow) {
            this.narrow = narrow;
            grid.set_narrow (narrow);
            apply_narrow (releases_view);
        }

        private void apply_narrow (Gtk.Widget? view) {
            if (view is ContentGrid) {
                ((ContentGrid) view).set_narrow (narrow);
            }
        }

        private Object[] sort_items (Object[] items) {
            Object[] sorted = {};
            foreach (var item in items) {
                int index = 0;
                while (index < sorted.length
                        && item_name_of (sorted[index]).collate (item_name_of (item)) <= 0) {
                    index++;
                }
                Object[] head = {};
                for (int i = 0; i < index; i++) {
                    head += sorted[i];
                }
                head += item;
                for (int i = index; i < sorted.length; i++) {
                    head += sorted[i];
                }
                sorted = head;
            }
            return sorted;
        }

        private bool add_batch () {
            batch_idle = 0;
            if (!get_mapped ()) {
                return GLib.Source.REMOVE;
            }
            int count = int.min (BATCH_SIZE, pending_items.length);
            for (int index = 0; index < count; index++) {
                grid.append_child (create_card (pending_items[index]));
            }
            if (count < pending_items.length) {
                Object[] remaining = {};
                for (int index = count; index < pending_items.length; index++) {
                    remaining += pending_items[index];
                }
                pending_items = remaining;
                batch_idle = GLib.Idle.add (add_batch);
            } else {
                pending_items = {};
                grid.show_end ();
            }
            return GLib.Source.REMOVE;
        }

        private void on_map () {
            if (pending_items.length > 0 && batch_idle == 0) {
                batch_idle = GLib.Idle.add (add_batch);
            }
        }

        private void on_child_activated (Gtk.FlowBoxChild child) {
            var item = item_from_card (child.get_child ());
            if (item != null) {
                show_item_releases (item);
            }
        }

        private void cancel_batch () {
            if (batch_idle != 0) {
                GLib.Source.remove (batch_idle);
                batch_idle = 0;
            }
        }

        public override void unmap () {
            cancel_batch ();
            base.unmap ();
        }

        public override void dispose () {
            cancel_batch ();
            base.dispose ();
        }
    }
}