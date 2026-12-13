// SPDX-License-Identifier: GPL-3.0-or-later

// Nested paginated release list for a single genre. Port of
// src/kitsune/ui/genre_releases_view.py; derives from the shared
// NestedReleasesView contract so ItemsGridView can forward activation,
// retry and narrow without concrete references.

namespace Kitsune {
    public class GenreReleasesView : NestedReleasesView {
        private const int PAGE_SIZE = 20;

        public Genre genre { get; construct; }

        private ApiClient client;
        private ImageLoader image_loader;
        private Library? library;
        private ContentGrid grid;
        private int page = 0;
        private int last_page = 1;
        private bool loading = false;
        private bool reached_end = false;
        private GLib.Cancellable? fetch_cancellable = null;
        private uint fetch_generation = 0;

        public GenreReleasesView (Genre genre, ApiClient client, ImageLoader image_loader,
                                  Library? library = null) {
            Object (orientation: Gtk.Orientation.VERTICAL, genre: genre);
            this.client = client;
            this.image_loader = image_loader;
            this.library = library;
            grid = new ContentGrid ();
            append (grid);
            grid.child_activated.connect (on_child_activated);
            grid.scroll_near_end.connect (on_scroll_near_end);
            grid.retry.connect (() => { retry (); });
            load_next_page ();
        }

        public override void dispose () {
            cancel_fetch ();
            base.dispose ();
        }

        public override void refresh () {
            cancel_fetch ();
            page = 0;
            last_page = 1;
            loading = false;
            reached_end = false;
            grid.clear ();
            load_next_page ();
        }

        public override void retry () {
            grid.clear_error ();
            loading = false;
            reached_end = false;
            load_next_page ();
        }

        public override void set_narrow (bool narrow) {
            grid.set_narrow (narrow);
        }

        private void on_scroll_near_end () {
            if (!loading && !reached_end) {
                load_next_page ();
            }
        }

        private void load_next_page () {
            if (page >= last_page) {
                show_end ();
                return;
            }
            loading = true;
            page++;
            grid.set_spinner_visible (true);
            cancel_fetch ();
            uint generation = fetch_generation;
            var cancellable = new GLib.Cancellable ();
            fetch_cancellable = cancellable;
            var filters = new CatalogFilters ();
            filters.genre_ids = { genre.id };
            client.get_catalog_filtered.begin (page, PAGE_SIZE, filters, cancellable,
                make_catalog_callback (this, generation));
        }

        private static GLib.AsyncReadyCallback make_catalog_callback (GenreReleasesView owner,
                                                                       uint generation) {
            var reference = GLib.WeakRef (owner);
            return (source, result) => {
                var view = (Kitsune.GenreReleasesView) reference.get ();
                if (view == null || generation != view.fetch_generation) {
                    return;
                }
                view.fetch_cancellable = null;
                view.loading = false;
                try {
                    var response = view.client.get_catalog_filtered.end (result);
                    view.last_page = response.meta.last_page;
                    foreach (var release in response.releases) {
                        view.grid.append_child (new ReleaseCard (release, view.image_loader, null, view.library));
                    }
                    if (view.page >= view.last_page) {
                        view.show_end ();
                    }
                } catch (GLib.Error error) {
                    view.page = int.max (0, view.page - 1);
                    view.grid.show_error ();
                }
            };
        }

        private void show_end () {
            reached_end = true;
            grid.show_end ();
        }

        private void on_child_activated (Gtk.FlowBoxChild child) {
            var card = child as ReleaseCard;
            if (card != null) {
                release_activated (card.release);
            }
        }

        public override void cancel_fetch () {
            fetch_generation++;
            if (fetch_cancellable != null) {
                fetch_cancellable.cancel ();
                fetch_cancellable = null;
            }
        }
    }
}