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
            page = 0;
            last_page = 1;
            retry ();
        }

        public override void retry () {
            grid.clear_error ();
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
            cancel_fetch ();
            loading = true;
            reached_end = false;
            grid.set_spinner_visible (true);
            uint generation = fetch_generation;
            var cancellable = new GLib.Cancellable ();
            fetch_cancellable = cancellable;
            var filters = new CatalogFilters ();
            filters.genre_ids = { genre.id };
            client.get_catalog_filtered.begin (page + 1, PAGE_SIZE, filters, cancellable,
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
                try {
                    var response = view.client.get_catalog_filtered.end (result);
                    if (response.meta.current_page != view.page + 1) {
                        throw new ApiError.DECODE ("Unexpected genre page");
                    }
                    // Commit pagination and replace the old first page only
                    // after the response has passed decoding and validation.
                    if (view.page == 0) {
                        view.grid.clear ();
                    }
                    view.page++;
                    view.last_page = response.meta.last_page;
                    foreach (var release in response.releases) {
                        view.grid.append_child (new ReleaseCard (release, view.image_loader, null, view.library));
                    }
                    view.grid.set_spinner_visible (false);
                    if (view.page >= view.last_page) {
                        view.show_end ();
                    }
                } catch (GLib.Error error) {
                    view.reached_end = true;
                    view.grid.show_error ();
                } finally {
                    view.loading = false;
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
            loading = false;
            reached_end = true;
            fetch_generation++;
            if (fetch_cancellable != null) {
                fetch_cancellable.cancel ();
                fetch_cancellable = null;
            }
        }
    }
}