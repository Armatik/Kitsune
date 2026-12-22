// SPDX-License-Identifier: GPL-3.0-or-later

// Render fresh cache immediately. Stale cards stay visible while the
// network refreshes the index or while the user retries a failed request.

public class Kitsune.FranchisesView : ItemsGridView {
    private ApiClient client;
    private Library library;
    private ImageLoader image_loader;

    public FranchisesView (ApiClient client, ImageLoader image_loader, Library library) {
        this.client = client;
        this.library = library;
        this.image_loader = image_loader;
        load ();
    }

    protected override void load_items () {
        var fresh = library.search_index.get_franchises ();
        var cached = fresh ?? library.search_index.get_franchises (false);
        if (cached != null) {
            items_loaded (cached);
        }
        if (fresh == null) {
            refresh ();
        }
    }

    public override void refresh () {
        var request = begin_list_request ();
        client.get_franchises.begin (request, list_callback (this, request));
    }

    private static AsyncReadyCallback list_callback (FranchisesView owner, Cancellable request) {
        var reference = WeakRef (owner);
        return (source, result) => {
            var view = reference.get () as FranchisesView;
            if (view == null || !view.finish_list_request (request)) {
                return;
            }
            try {
                var items = view.client.get_franchises.end (result);
                if (items.length > 0) {
                    try {
                        view.library.search_index.update_franchises (items);
                    } catch (Error error) {
                        // A cache write failure must not hide server data.
                    }
                }
                view.items_loaded (items);
            } catch (ApiError error) {
                view.items_failed ();
            }
        };
    }

    protected override Gtk.Widget create_card (GLib.Object item) {
        return new FranchiseCard ((Franchise) item, image_loader);
    }

    // ItemsGridView hands the card's own child widget here, so walk up to the
    // FranchiseCard that owns it.
    protected override GLib.Object? item_from_card (Gtk.Widget card) {
        var widget = card as Gtk.Widget;
        while (widget != null && !(widget is FranchiseCard)) {
            widget = widget.get_parent ();
        }
        var franchise_card = widget as FranchiseCard;
        return franchise_card == null ? null : franchise_card.franchise;
    }

    protected override string item_name_of (GLib.Object item) {
        return ((Franchise) item).name;
    }

    protected override void show_item_releases (GLib.Object item) {
        show_releases (item, new FranchiseReleasesView ((Franchise) item, client, image_loader, library));
    }

    public NestedReleasesView? franchise_releases_view () {
        return releases_view;
    }

    public Cancellable? fetch_cancellable_snapshot () {
        return list_request;
    }
}
