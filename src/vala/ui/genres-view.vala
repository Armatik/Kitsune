// SPDX-License-Identifier: GPL-3.0-or-later

// Concrete discovery view for genres. Port of
// src/kitsune/ui/genres_view.py on top of the shared ItemsGridView base:
// TTL-valid cache renders immediately without HTTP, a miss fetches once,
// the search index is updated only after a successful decode, and every
// HTTP generation owns a cancellable that newer generations replace.

namespace Kitsune {
    public class GenresView : ItemsGridView {
        private ApiClient client;
        private ImageLoader image_loader;
        private Library library;
        private GLib.Cancellable? fetch_cancellable = null;
        private uint fetch_generation = 0;

        public GenresView (ApiClient client, ImageLoader image_loader, Library library) {
            this.client = client;
            this.image_loader = image_loader;
            this.library = library;
            load ();
        }

        // An explicit refresh (and any retry that follows it) must ask
        // the server for fresh data even while the TTL cache is still
        // valid, so the cached immediate rendering is not served twice.
        private bool force_fresh = false;

        public override void refresh () {
            force_fresh = true;
            cancel_fetch ();
            grid.set_spinner_visible (true);
            // Keep the previously rendered cards visible while the fresh
            // generation is in flight; a decode error must not clear them.
            start_fetch ();
        }

        public override void dispose () {
            cancel_fetch ();
            if (nested != null) {
                nested.cancel_fetch ();
                nested = null;
            }
            base.dispose ();
        }

        protected override void load_items () {
            // A reload repopulates from scratch: the base only appends
            // cards, so a second pass would duplicate them.
            grid.set_spinner_visible (true);
            if (!force_fresh) {
                // Render whatever is cached, even when the TTL has expired,
                // so a cold start never shows a blank grid: the refresh
                // below replaces it as soon as the fresh response lands,
                // and a failed refresh keeps the stale cards.
                var cached = library.search_index.get_genres (false);
                if (cached != null) {
                    items_loaded (genres_to_objects (cached));
                }
                if (cached == null || library.search_index.get_genres () == null) {
                    start_fetch ();
                }
                return;
            }
            force_fresh = false;
            start_fetch ();
        }

        private void start_fetch () {
            fetch_generation++;
            uint generation = fetch_generation;
            var cancellable = new GLib.Cancellable ();
            fetch_cancellable = cancellable;
            client.get_genres.begin (cancellable, (source, result) => {
                if (generation != fetch_generation) {
                    return;
                }
                fetch_cancellable = null;
                try {
                    var genres = client.get_genres.end (result);
                    try {
                        library.search_index.update_genres (genres);
                    } catch (GLib.Error error) {
                    }

                    items_loaded (genres_to_objects (genres));
                } catch (GLib.Error error) {
                    // A decode error must not clear already rendered
                    // cards: keep the grid and only report the failure.
                    grid.show_error ();
                }
            });
        }

        protected override Gtk.Widget create_card (Object item) {
            return new GenreCard ((Genre) item, image_loader);
        }

        protected override Object? item_from_card (Gtk.Widget card) {
            var genre_card = card as GenreCard;
            return genre_card == null ? null : genre_card.genre;
        }

        protected override string item_name_of (Object item) {
            return ((Genre) item).name;
        }

        private NestedReleasesView? nested = null;

        protected override void show_item_releases (Object item) {
            nested = new GenreReleasesView ((Genre) item, client, image_loader, library);
            show_releases (item, nested);
        }

        // Read accessor so hosts and tests can inspect the swapped-in nested view.
        public NestedReleasesView? nested_releases_view () {
            return nested;
        }

        private void cancel_fetch () {
            fetch_generation++;
            if (fetch_cancellable != null) {
                fetch_cancellable.cancel ();
                fetch_cancellable = null;
            }
        }

        private static Object[] genres_to_objects (Genre[] genres) {
            Object[] items = {};
            foreach (var genre in genres) {
                items += genre;
            }
            return items;
        }
    }
}