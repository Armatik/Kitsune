// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.CatalogView : Gtk.Box, Kitsune.RefreshableView {
    private const int CARD_WIDTH_PX = 192;
    private const int CARD_HEIGHT_PX = 312;
    private const int BUFFER_ROWS = 1;
    private const int MIN_PAGE_LIMIT = 6;
    private const int MAX_PAGE_LIMIT = 36;
    private const int DEFAULT_PAGE_LIMIT = 12;
    private const int BATCH_SIZE = 4;
    private const double NEAR_END_OFFSET = 200;

    public ApiClient client { get; construct; }
    public ImageLoader image_loader { get; construct; }
    public Library? library { get; construct; }
    public signal void release_activated (Release release);
    public CatalogFilters? current_filters { get; private set; }

    private ContentGrid grid;
    private int page = 0;
    private int last_page = 1;
    private bool loading = false;
    private bool reached_end = false;
    private bool failed = false;
    private int page_limit = 0;
    private Release[] pending_releases = {};
    private uint batch_idle = 0;
    private uint recheck_idle = 0;
    private uint viewport_idle = 0;
    private GLib.Cancellable? request_cancellable = null;
    private uint request_generation = 0;
    // Pull-to-refresh state (oracle parity: edge-overshot at the top edge,
    // mouse-wheel rejection, two-second debounce, one-second deliberate hold).
    private Gdk.InputSource? last_scroll_source = null;
    private bool pull_refresh_active = false;
    private uint pull_timer_id = 0;
    private double last_overshot = 0;

    public CatalogView (ApiClient client, ImageLoader image_loader, Library? library = null) {
        Object (orientation: Gtk.Orientation.VERTICAL, client: client, image_loader: image_loader,
                library: library);
    }

    construct {
        grid = new ContentGrid ();
        append (grid);
        grid.scroll_near_end.connect (on_scroll_near_end);
        grid.child_activated.connect (on_child_activated);
        grid.retry.connect (retry);
        grid.get_scrolled_window ().get_vadjustment ().changed.connect (on_viewport_changed);
        map.connect (on_map);
        var scroll_ctrl = new Gtk.EventControllerScroll (
            Gtk.EventControllerScrollFlags.VERTICAL | Gtk.EventControllerScrollFlags.KINETIC);
        scroll_ctrl.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
        scroll_ctrl.scroll.connect ((dx, dy) => {
            track_scroll_source (scroll_ctrl.get_current_event_device ()?.get_source ());
            return false;
        });
        grid.get_scrolled_window ().add_controller (scroll_ctrl);
        grid.get_scrolled_window ().edge_overshot.connect (on_edge_overshot);
        load_next_page ();
    }

    public override void dispose () {
        cancel_batch ();
        cancel_recheck ();
        cancel_viewport_check ();
        if (pull_timer_id != 0) {
            GLib.Source.remove (pull_timer_id);
            pull_timer_id = 0;
        }
        request_generation++;
        if (request_cancellable != null) {
            request_cancellable.cancel ();
            request_cancellable = null;
        }
        base.dispose ();
    }

    public override void unmap () {
        cancel_batch ();
        cancel_recheck ();
        cancel_viewport_check ();
        if (pull_timer_id != 0) {
            GLib.Source.remove (pull_timer_id);
            pull_timer_id = 0;
        }
        base.unmap ();
    }

    public void set_narrow (bool narrow) {
        grid.set_narrow (narrow);
    }

    public void retry () {
        if (loading) {
            return;
        }
        grid.clear_error ();
        if (page >= last_page) {
            last_page = page + 1;
        }
        loading = false;
        reached_end = false;
        failed = false;
        request_generation++;
        if (request_cancellable != null) {
            request_cancellable.cancel ();
        }
        request_cancellable = new GLib.Cancellable ();
        pending_releases = {};
        cancel_batch ();
        cancel_recheck ();
        cancel_viewport_check ();
        load_next_page ();
    }

    public void refresh () {
        restart_requests ();
    }

    // Test seam: record the last scroll event's input source.
    public void track_scroll_source (Gdk.InputSource? source) {
        last_scroll_source = source;
    }

    private void on_edge_overshot (Gtk.PositionType position) {
        if (position != Gtk.PositionType.TOP || loading) {
            return;
        }
        if (last_scroll_source == Gdk.InputSource.MOUSE) {
            return;
        }
        double now = GLib.get_monotonic_time () / 1e6;
        if (now - last_overshot < 2.0) {
            return;
        }
        last_overshot = now;
        pull_refresh_active = true;
        grid.set_pull_refresh_active (true);
        if (pull_timer_id != 0) {
            GLib.Source.remove (pull_timer_id);
        }
        pull_timer_id = GLib.Timeout.add (1000, fire_pull_refresh);
    }

    private bool fire_pull_refresh () {
        pull_timer_id = 0;
        refresh ();
        return GLib.Source.REMOVE;
    }

    private void end_pull_refresh () {
        if (pull_refresh_active) {
            pull_refresh_active = false;
            grid.set_pull_refresh_active (false);
        }
    }

    public void apply_filters (CatalogFilters? filters) {
        current_filters = filters == null ? null : filters.copy ();
        refresh ();
    }

    private void restart_requests () {
        request_generation++;
        if (request_cancellable != null) {
            request_cancellable.cancel ();
        }
        request_cancellable = new GLib.Cancellable ();
        pending_releases = {};
        cancel_batch ();
        cancel_recheck ();
        cancel_viewport_check ();
        page = 0;
        last_page = 1;
        loading = false;
        reached_end = false;
        failed = false;
        grid.clear ();
        load_next_page ();
    }

    private int compute_page_limit () {
        if (page_limit != 0) {
            return page_limit;
        }
        Gtk.Allocation allocation;
        grid.get_scrolled_window ().get_allocation (out allocation);
        if (allocation.width <= 0 || allocation.height <= 0) {
            return DEFAULT_PAGE_LIMIT;
        }
        int cards_per_row = int.max (1, allocation.width / CARD_WIDTH_PX);
        int visible_rows = int.max (1, allocation.height / CARD_HEIGHT_PX);
        int limit = (visible_rows + BUFFER_ROWS) * cards_per_row;
        page_limit = int.max (MIN_PAGE_LIMIT, int.min (MAX_PAGE_LIMIT, limit));
        return page_limit;
    }

    private void load_next_page () {
        if (page >= last_page) {
            show_end ();
            return;
        }
        loading = true;
        page++;
        grid.set_spinner_visible (true);
        uint generation = request_generation;
        var snapshot = current_filters == null ? null : current_filters.copy ();
        var cancellable = request_cancellable ?? new GLib.Cancellable ();
        request_cancellable = cancellable;
        client.get_catalog_filtered.begin (page, compute_page_limit (), snapshot,
            cancellable, (source, result) => {
            if (generation != request_generation) {
                return;
            }
            try {
                var response = client.get_catalog_filtered.end (result);
                loading = false;
                failed = false;
                end_pull_refresh ();
                last_page = response.meta.last_page;
                pending_releases = response.releases;
                add_pending_batch ();
            } catch (ApiError error) {
                loading = false;
                if (error.code != ApiError.CANCELLED) {
                    failed = true;
                    end_pull_refresh ();
                    page = int.max (0, page - 1);
                    grid.show_error ();
                }
            }
        });
    }

    private void on_scroll_near_end () {
        if (!loading && !reached_end && !failed && pending_releases.length == 0 && batch_idle == 0) {
            schedule_load_next_page ();
        }
    }

    private void on_viewport_changed (Gtk.Adjustment adjustment) {
        if (loading || reached_end || failed || pending_releases.length > 0 || batch_idle != 0) {
            return;
        }
        if (adjustment.get_upper () - adjustment.get_value () <= adjustment.get_page_size () + NEAR_END_OFFSET) {
            schedule_load_next_page ();
        }
    }

    // Adjustment signals can fire in the middle of a size-allocation pass.
    // Loading a page there shows the pagination spinner re-entrantly, growing
    // the clamp's minimum height after its allocation was already computed
    // (Gtk-CRITICAL "Allocation height too small"). Defer the decision to an
    // idle so the grid is only mutated between allocation passes.
    private void schedule_load_next_page () {
        if (viewport_idle != 0) {
            return;
        }
        viewport_idle = GLib.Idle.add (() => {
            viewport_idle = 0;
            if (!loading && !reached_end && !failed && pending_releases.length == 0 && batch_idle == 0) {
                load_next_page ();
            }
            return GLib.Source.REMOVE;
        });
    }

    private bool add_pending_batch () {
        batch_idle = 0;
        if (!get_mapped ()) {
            return GLib.Source.REMOVE;
        }
        int count = int.min (BATCH_SIZE, pending_releases.length);
        for (int index = 0; index < count; index++) {
            grid.append_child (new ReleaseCard (pending_releases[index], image_loader, null, library));
        }
        if (count < pending_releases.length) {
            Release[] remaining = {};
            for (int index = count; index < pending_releases.length; index++) {
                remaining += pending_releases[index];
            }
            pending_releases = remaining;
        } else {
            pending_releases = {};
        }

        if (pending_releases.length > 0) {
            batch_idle = GLib.Idle.add (add_pending_batch);
        } else {
            grid.set_spinner_visible (false);
            if (page >= last_page) {
                show_end ();
            } else {
                cancel_recheck ();
                recheck_idle = GLib.Idle.add (recheck_near_end);
            }
        }
        return GLib.Source.REMOVE;
    }

    private bool recheck_near_end () {
        recheck_idle = 0;
        on_viewport_changed (grid.get_scrolled_window ().get_vadjustment ());
        return GLib.Source.REMOVE;
    }

    private void show_end () {
        reached_end = true;
        if (current_filters != null && !grid.has_content ()) {
            grid.show_end (_("Nothing matches the current filters"));
        } else {
            grid.show_end ();
        }
    }

    private void on_map () {
        if (pending_releases.length > 0 && batch_idle == 0) {
            batch_idle = GLib.Idle.add (add_pending_batch);
        }
    }

    private void on_child_activated (Gtk.FlowBoxChild child) {
        var card = child as ReleaseCard;
        if (card != null) {
            release_activated (card.release);
        }
    }

    private void cancel_batch () {
        if (batch_idle != 0) {
            GLib.Source.remove (batch_idle);
            batch_idle = 0;
        }
    }

    private void cancel_recheck () {
        if (recheck_idle != 0) {
            GLib.Source.remove (recheck_idle);
            recheck_idle = 0;
        }
    }

    private void cancel_viewport_check () {
        if (viewport_idle != 0) {
            GLib.Source.remove (viewport_idle);
            viewport_idle = 0;
        }
    }
}
