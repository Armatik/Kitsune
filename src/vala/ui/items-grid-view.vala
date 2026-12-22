// SPDX-License-Identifier: GPL-3.0-or-later

// Shared base for discovery views showing a grid of items (genres,
// franchises) with drill-down to a nested releases view. Port of
// src/kitsune/ui/items_grid_view.py; the Python callback lists become typed
// GObject signals and the abstract hooks stay abstract so concrete views can
// supply their own item loading, cards and releases views.

namespace Kitsune {
    // Typed contract for the nested releases view swapped into the stack.
    // Concrete Genres/Franchises releases views derive from this so the base
    // can forward activation, retry and narrow without concrete references.
    public abstract class NestedReleasesView : Gtk.Box, RefreshableView {
        public signal void release_activated (Release release);

        public abstract void refresh ();

        public virtual void retry () {
        }

        public virtual void set_narrow (bool narrow) {
        }

        public virtual void cancel_fetch () {
        }
    }

    public abstract class ItemsGridView : Gtk.Box, RefreshableView {
        private const int BATCH_SIZE = 4;

        public bool in_releases { get; protected set; default = false; }
        public string current_item_name { get; protected set; default = ""; }

        public signal void release_activated (Release release);
        public signal void navigation_changed ();

        protected ContentGrid grid;
        protected NestedReleasesView? releases_view = null;

        private Gtk.Stack stack;
        private bool narrow = false;
        private bool loaded = false;
        protected Cancellable? list_request;
        private bool refresh_failed;
        private Queue<Object> pending_items = new Queue<Object> ();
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
            stack.notify["transition-running"].connect (remove_hidden_releases);
            append (stack);
            map.connect (on_map);
        }

        public abstract void refresh ();

        public void refresh_visible () {
            if (in_releases && releases_view != null) {
                releases_view.refresh ();
                return;
            }
            refresh ();
        }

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

        // Each list refresh owns a subscription, even if the transport
        // shares the actual GET with another view.
        protected Cancellable begin_list_request () {
            if (list_request != null) {
                list_request.cancel ();
            }
            list_request = new Cancellable ();
            refresh_failed = false;
            grid.clear_error ();
            grid.set_spinner_visible (true);
            return list_request;
        }

        protected bool finish_list_request (Cancellable request) {
            if (request != list_request || request.is_cancelled ()) {
                return false;
            }
            list_request = null;
            grid.set_spinner_visible (false);
            return true;
        }

        protected void items_loaded (Object[] items) {
            refresh_failed = false;
            // Single reload boundary: a successful result cancels pending
            // batching and replaces the old grid content instead of appending.
            cancel_batch ();
            pending_items = new Queue<Object> ();
            grid.clear ();
            if (items.length == 0) {
                grid.show_end (_("No items"));
                return;
            }
            // Sort once and consume a bounded number on each main-loop turn.
            foreach (var item in items) {
                pending_items.push_tail (item);
            }
            pending_items.sort ((a, b) => item_name_of (a).collate (item_name_of (b)));
            add_batch ();
        }

        protected void items_failed () {
            // An error may arrive before the first cached batch is mapped.
            // Keep those cards and move the error inline once they appear.
            refresh_failed = true;
            grid.show_error ();
        }

        // Helper for subclasses: swap in a freshly created releases view.
        protected void show_releases (Object item, NestedReleasesView view) {
            detach_releases ();
            current_item_name = item_name_of (item);
            releases_view = view;
            var old = stack.get_child_by_name ("releases");
            if (old != null) {
                stack.remove (old);
            }
            view.release_activated.connect (on_nested_release_activated);
            view.set_narrow (narrow);
            stack.add_named (view, "releases");
            stack.set_visible_child_name ("releases");
            in_releases = true;
            navigation_changed ();
        }

        private void detach_releases () {
            if (releases_view != null) {
                releases_view.release_activated.disconnect (on_nested_release_activated);
                releases_view.cancel_fetch ();
                releases_view = null;
            }
        }

        private void remove_hidden_releases () {
            if (releases_view == null && !stack.transition_running) {
                var old = stack.get_child_by_name ("releases");
                if (old != null) {
                    stack.remove (old);
                }
            }
        }

        public void go_back () {
            // Drop input and HTTP ownership immediately. Let Gtk.Stack finish
            // fading the previous page before removing its widgets.
            detach_releases ();
            stack.set_visible_child_name ("grid");
            remove_hidden_releases ();
            in_releases = false;
            current_item_name = "";
            navigation_changed ();
        }

        public void retry () {
            if (in_releases && releases_view != null) {
                releases_view.retry ();
                return;
            }
            loaded = false;
            grid.clear_error ();
            refresh ();
        }

        public void set_narrow (bool narrow) {
            this.narrow = narrow;
            grid.set_narrow (narrow);
            if (releases_view != null) {
                releases_view.set_narrow (narrow);
            }
        }

        private void on_nested_release_activated (Release release) {
            release_activated (release);
        }

        private bool add_batch () {
            batch_idle = 0;
            if (!get_mapped ()) {
                return GLib.Source.REMOVE;
            }
            bool first = !grid.has_content ();
            for (int count = 0; count < BATCH_SIZE && !pending_items.is_empty (); count++) {
                grid.append_child (create_card (pending_items.pop_head ()));
            }
            if (first && refresh_failed) {
                grid.show_error ();
            }
            if (pending_items.is_empty ()) {
                grid.show_end ();
            } else {
                batch_idle = GLib.Idle.add (add_batch);
            }
            return GLib.Source.REMOVE;
        }

        private void on_map () {
            if (!pending_items.is_empty () && batch_idle == 0) {
                batch_idle = GLib.Idle.add (add_batch);
            }
        }

        private void on_child_activated (Gtk.FlowBoxChild child) {
            // GenreCard/ReleaseCard are themselves FlowBoxChildren, so the
            // activated child is the typed card.
            var item = item_from_card (child);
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
            if (list_request != null) {
                list_request.cancel ();
                list_request = null;
            }
            detach_releases ();
            cancel_batch ();
            base.dispose ();
        }
    }
}
