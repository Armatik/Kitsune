// SPDX-License-Identifier: GPL-3.0-or-later

// Render fresh cache immediately. Stale cards stay visible while the
// network refreshes the index or while the user retries a failed request.

namespace Kitsune {
    public class GenresView : ItemsGridView {
        private ApiClient client;
        private ImageLoader image_loader;
        private Library library;

        public GenresView (ApiClient client, ImageLoader image_loader, Library library) {
            this.client = client;
            this.image_loader = image_loader;
            this.library = library;
            load ();
        }

        protected override void load_items () {
            var fresh = library.search_index.get_genres ();
            var cached = fresh ?? library.search_index.get_genres (false);
            if (cached != null) {
                items_loaded (cached);
            }
            if (fresh == null) {
                refresh ();
            }
        }

        public override void refresh () {
            var request = begin_list_request ();
            client.get_genres.begin (request, list_callback (this, request));
        }

        private static AsyncReadyCallback list_callback (GenresView owner, Cancellable request) {
            var reference = WeakRef (owner);
            return (source, result) => {
                var view = reference.get () as GenresView;
                if (view == null || !view.finish_list_request (request)) {
                    return;
                }
                try {
                    var items = view.client.get_genres.end (result);
                    try {
                        view.library.search_index.update_genres (items);
                    } catch (Error error) {
                        // A cache write failure must not hide server data.
                    }
                    view.items_loaded (items);
                } catch (ApiError error) {
                    view.items_failed ();
                }
            };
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

        protected override void show_item_releases (GLib.Object item) {
            show_releases (item, new GenreReleasesView ((Genre) item, client, image_loader, library));
        }

        public NestedReleasesView? nested_releases_view () {
            return releases_view;
        }
    }
}
