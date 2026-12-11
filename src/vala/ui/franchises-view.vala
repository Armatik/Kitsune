// SPDX-License-Identifier: GPL-3.0-or-later

// Franchises discovery grid. Port of src/kitsune/ui/franchises_view.py on top
// of the shared ItemsGridView: cache-first render from SearchIndex, network
// fetch only on TTL miss, and the index updated only after a successful
// non-empty fetch.

public class Kitsune.FranchisesView : ItemsGridView {
    private ApiClient client;
    private Library library;
    private ImageLoader image_loader;
    private GLib.Cancellable? fetch_cancellable = null;
    private uint fetch_generation = 0;
    private NestedReleasesView? nested = null;

    public FranchisesView (ApiClient client, ImageLoader image_loader, Library library) {
        this.client = client;
        this.library = library;
        this.image_loader = image_loader;
    }

    public override void refresh () {
        cancel_fetch ();
        grid.clear ();
        grid.clear_error ();
        retry ();
    }

    protected override void load_items () {
        grid.set_spinner_visible (true);
        var cached = library.search_index.get_franchises ();
        if (cached != null) {
            items_loaded (cached);
            return;
        }
        fetch_generation++;
        uint generation = fetch_generation;
        var cancellable = new GLib.Cancellable ();
        fetch_cancellable = cancellable;
        client.get_franchises.begin (cancellable, (source, result) => {
            if (generation != fetch_generation) {
                return;
            }
            fetch_cancellable = null;
            grid.set_spinner_visible (false);
            Franchise[] franchises = {};
            try {
                franchises = client.get_franchises.end (result);
            } catch (GLib.Error error) {
                items_failed ();
                return;
            }

            if (franchises.length > 0) {
                try {
                    library.search_index.update_franchises (franchises);
                } catch (GLib.Error error) {
                }
            }
            items_loaded (franchises);
        });
    }

    protected override Gtk.Widget create_card (GLib.Object item) {
        return new FranchiseCard ((Franchise) item);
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
        nested = new FranchiseReleasesView ((Franchise) item, client, image_loader);
        show_releases (item, nested);
    }

    // Read accessor so hosts and tests can inspect the swapped-in nested view.
    public NestedReleasesView? franchise_releases_view () {
        return nested;
    }

    private void cancel_fetch () {
        fetch_generation++;
        if (fetch_cancellable != null) {
            fetch_cancellable.cancel ();
            fetch_cancellable = null;
        }
    }

    public override void dispose () {
        cancel_fetch ();
        base.dispose ();
    }
}