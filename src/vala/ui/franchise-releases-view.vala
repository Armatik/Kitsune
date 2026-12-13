// SPDX-License-Identifier: GPL-3.0-or-later

// Nested release list for one franchise. Port of
// src/kitsune/ui/franchise_releases_view.py: preloaded releases render
// immediately without a detail request, otherwise the franchise detail is
// fetched once and populated exactly once.

public class Kitsune.FranchiseReleasesView : Kitsune.NestedReleasesView {
    private const int BATCH_SIZE = 4;

    public Franchise franchise { get; private set; }
    private ApiClient client;
    private ImageLoader image_loader;
    private Library? library;
    private ContentGrid grid;
    private Release[] batch = {};
    private uint batch_idle = 0;
    private bool populated = false;
    private GLib.Cancellable? fetch_cancellable = null;
    private uint fetch_generation = 0;

    public FranchiseReleasesView (Franchise franchise, ApiClient client, ImageLoader image_loader,
                                  Library? library = null) {
        Object (orientation: Gtk.Orientation.VERTICAL);
        this.franchise = franchise;
        this.client = client;
        this.image_loader = image_loader;
        this.library = library;
        grid = new ContentGrid ();
        grid.child_activated.connect (on_child_activated);
        grid.retry.connect (() => { retry (); });
        append (grid);
        map.connect (on_map);
        if (franchise.releases.length > 0) {
            populate (franchise.releases);
        } else {
            load_franchise ();
        }
    }

    public override void refresh () {
        retry ();
    }

    public override void retry () {
        cancel_fetch ();
        cancel_batch ();
        batch = {};
        populated = false;
        grid.clear_error ();
        grid.clear ();
        load_franchise ();
    }

    public override void set_narrow (bool narrow) {
        grid.set_narrow (narrow);
    }

    public override void dispose () {
        cancel_fetch ();
        cancel_batch ();
        base.dispose ();
    }

    public override void unmap () {
        cancel_batch ();
        base.unmap ();
    }

    private void load_franchise () {
        grid.set_spinner_visible (true);
        fetch_generation++;
        uint generation = fetch_generation;
        var cancellable = new GLib.Cancellable ();
        fetch_cancellable = cancellable;
        // The view can be disposed before the reply lands, so the callback
        // must not touch fields through a captured `this`.
        var reference = GLib.WeakRef (this);
        client.get_franchise.begin (franchise.id, cancellable, (source, result) => {
            var view = (Kitsune.FranchiseReleasesView) reference.get ();
            if (view == null || generation != view.fetch_generation) {
                return;
            }
            view.fetch_cancellable = null;
            view.grid.set_spinner_visible (false);
            Franchise detail = null;
            try {
                detail = client.get_franchise.end (result);
            } catch (GLib.Error error) {
                view.grid.show_error ();
                return;
            }
            view.franchise = detail;
            view.populate (detail.releases);
        });
    }

    private void populate (Release[] releases) {
        if (populated) {
            return;
        }
        populated = true;
        grid.set_spinner_visible (false);
        if (releases.length == 0) {
            grid.show_end (_("No releases in this franchise yet"));
            return;
        }
        batch = releases;
        add_batch ();
    }

    private bool add_batch () {
        batch_idle = 0;
        if (!get_mapped ()) {
            return GLib.Source.REMOVE;
        }
        int count = int.min (BATCH_SIZE, batch.length);
        for (int index = 0; index < count; index++) {
            grid.append_child (new ReleaseCard (batch[index], image_loader, null, library));
        }
        if (count < batch.length) {
            Release[] remaining = {};
            for (int index = count; index < batch.length; index++) {
                remaining += batch[index];
            }
            batch = remaining;
            batch_idle = GLib.Idle.add (add_batch);
        } else {
            batch = {};
            grid.show_end ();
        }
        return GLib.Source.REMOVE;
    }

    private void on_child_activated (Gtk.FlowBoxChild child) {
        var card = child as ReleaseCard;
        if (card != null) {
            release_activated (card.release);
        }
    }

    // A batch queued while the view was unmapped must resume once it maps.
    private void on_map () {
        if (batch.length > 0 && batch_idle == 0) {
            batch_idle = GLib.Idle.add (add_batch);
        }
    }

    private void cancel_fetch () {
        fetch_generation++;
        if (fetch_cancellable != null) {
            fetch_cancellable.cancel ();
            fetch_cancellable = null;
        }
    }

    private void cancel_batch () {
        if (batch_idle != 0) {
            GLib.Source.remove (batch_idle);
            batch_idle = 0;
        }
    }

    // Read accessor so tests can prove the in-flight detail request was cancelled.
    public GLib.Cancellable? fetch_cancellable_snapshot () {
        return fetch_cancellable;
    }
}