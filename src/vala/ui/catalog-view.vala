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
    private ulong session_handler;
    private HashTable<int, ReleaseCard> cards = new HashTable<int, ReleaseCard> (direct_hash, direct_equal);
    private HashTable<int, GenericArray<Tag>>? badges;
    private HashTable<int, bool> dirty_badges = new HashTable<int, bool> (direct_hash, direct_equal);
    private uint badge_idle;
    private Cancellable? badge_read;
    private ulong tags_handler;
    private GenericArray<ReleaseCard> cached_cards = new GenericArray<ReleaseCard> ();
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
        scroll_ctrl.scroll.connect (on_scroll);
        grid.get_scrolled_window ().add_controller (scroll_ctrl);
        grid.get_scrolled_window ().edge_overshot.connect (on_edge_overshot);
        session_handler = client.transport.notify["token-generation"].connect (restart_requests);
        if (library != null) {
            tags_handler = library.tags_changed.connect (on_tags_changed);
        }
        load_next_page ();
    }

    public override void dispose () {
        if (tags_handler != 0) {
            library.disconnect (tags_handler);
            tags_handler = 0;
        }
        cancel_badge_update ();
        cancel_batch ();
        cancel_recheck ();
        cancel_viewport_check ();
        if (pull_timer_id != 0) {
            GLib.Source.remove (pull_timer_id);
            pull_timer_id = 0;
        }
        if (session_handler != 0) {
            client.transport.disconnect (session_handler);
            session_handler = 0;
        }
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
        cancel_badge_update ();
        base.unmap ();
    }

    // Build one read-only index per revision, without touching widgets in
    // the worker. Multiple releases can share the same immutable tag.
    private class BadgeIndex : BackgroundJob {
        private TagsStore store;
        public HashTable<int, GenericArray<Tag>> entries =
            new HashTable<int, GenericArray<Tag>> (direct_hash, direct_equal);

        public BadgeIndex (TagsStore store) {
            this.store = store;
        }

        protected override void compute (Cancellable? cancel) throws Error {
            var snapshot = store.read_for_display (cancel);
            if (snapshot == null) {
                return;
            }
            foreach (var tag in snapshot.get_tags ()) {
                cancel.set_error_if_cancelled ();
                foreach (var id in tag.get_releases ()) {
                    if (!entries.contains (id)) {
                        entries[id] = new GenericArray<Tag> ();
                    }
                    var groups = entries[id];
                    if (groups.length == 0 || groups.get (groups.length - 1) != tag) {
                        groups.add (tag);
                    }
                }
            }
        }
    }

    private void update_badges (ReleaseCard card) {
        if (library == null) {
            return;
        }
        if (badges == null) {
            dirty_badges[card.release.id] = true;
            schedule_badge_update ();
            return;
        }
        var tags = badges[card.release.id];
        card.set_tag_badges (tags == null ? new Tag[0] : tags.data);
    }

    private void on_tags_changed (int id) {
        badges = null;
        if (badge_read != null) {
            badge_read.cancel ();
        }
        if (id == 0 || cards.contains (id)) {
            dirty_badges[id] = true;
            schedule_badge_update ();
        }
    }

    private void schedule_badge_update () {
        if (!get_mapped () || badge_idle != 0 || badge_read != null || dirty_badges.size () == 0) {
            return;
        }
        badge_idle = Idle.add (() => {
            badge_idle = 0;
            badge_read = new Cancellable ();
            read_badges (this, library.tags_store, badge_read);
            return Source.REMOVE;
        });
    }

    private static void read_badges (CatalogView view, TagsStore store, Cancellable cancel) {
        var reference = WeakRef (view);
        var job = new BadgeIndex (store);
        job.run.begin (cancel, (source, result) => {
            try {
                job.run.end (result);
            } catch (Error error) {
                // Missing and unreadable libraries have no displayable badges.
                job.entries.remove_all ();
            }
            var target = reference.get () as CatalogView;
            if (target == null || target.badge_read != cancel) {
                return;
            }
            target.badge_read = null;
            if (cancel.is_cancelled ()) {
                target.schedule_badge_update ();
                return;
            }
            target.badges = job.entries;
            if (target.dirty_badges.contains (0)) {
                target.cards.foreach ((id, card) => target.update_badges (card));
            } else {
                target.dirty_badges.foreach ((id, _) => {
                    var card = target.cards[id];
                    if (card != null) {
                        target.update_badges (card);
                    }
                });
            }
            target.dirty_badges.remove_all ();
        });
    }

    private void cancel_badge_update () {
        if (badge_read != null) {
            badge_read.cancel ();
            badge_read = null;
        }
        if (badge_idle != 0) {
            Source.remove (badge_idle);
            badge_idle = 0;
        }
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
        cached_cards = new GenericArray<ReleaseCard> ();
        if (request_cancellable != null) {
            request_cancellable.cancel ();
        }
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

    private bool on_scroll (Gtk.EventControllerScroll controller, double dx, double dy) {
        track_scroll_source (controller.get_current_event_device ()?.get_source ());
        return false;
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
        cancel_badge_update ();
        dirty_badges.remove_all ();
        badges = null;
        cards.remove_all ();
        cached_cards = new GenericArray<ReleaseCard> ();
        if (request_cancellable != null) {
            request_cancellable.cancel ();
        }
        pending_releases = {};
        cancel_batch ();
        cancel_recheck ();
        cancel_viewport_check ();
        page = 0;
        page_limit = 0;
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
        // The API computes offsets from (page - 1) * limit. Pin the first
        // request's limit even if the initial allocation is still pending.
        var viewport = grid.get_scrolled_window ();
        if (viewport.get_width () <= 0 || viewport.get_height () <= 0) {
            page_limit = DEFAULT_PAGE_LIMIT;
            return page_limit;
        }
        int cards_per_row = int.max (1, viewport.get_width () / CARD_WIDTH_PX);
        int visible_rows = int.max (1, viewport.get_height () / CARD_HEIGHT_PX);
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
        var snapshot = current_filters == null ? null : current_filters.copy ();
        var request = new PublicReleaseCache.catalog (library, client, page, compute_page_limit (), snapshot);
        request_cancellable = new Cancellable ();
        request.updated.connect (on_page_updated);
        request.failed.connect (on_page_failed);
        request.fetch.begin (request_cancellable);
    }

    private void on_page_updated (CatalogResponse response, bool cached, bool unchanged) {
        if (!cached) {
            if (!unchanged && cached_cards.length > 0) {
                // Earlier pages belong to the same viewport and must survive
                // the replacement of this provisional page.
                if (page == 1) {
                    cards.remove_all ();
                    grid.clear (true);
                } else {
                    for (uint i = 0; i < cached_cards.length; i++) {
                        var card = cached_cards.get (i);
                        cards.remove (card.release.id);
                        var parent = card.get_parent () as Gtk.FlowBox;
                        if (parent != null) {
                            parent.remove (card);
                        }
                    }
                }
            }
            cached_cards = new GenericArray<ReleaseCard> ();
            loading = false;
            end_pull_refresh ();
        }
        failed = false;
        last_page = response.meta.last_page;
        cancel_batch ();
        if (!unchanged) {
            pending_releases = response.releases;
        }
        add_pending_batch ();
    }

    private void on_page_failed (bool has_fallback) {
        loading = false;
        end_pull_refresh ();
        if (has_fallback) {
            cached_cards = new GenericArray<ReleaseCard> ();
            cancel_batch ();
            add_pending_batch ();
        } else {
            failed = true;
            page = int.max (0, page - 1);
            grid.show_error ();
        }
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
        if (!get_mapped () && pending_releases.length > 0) {
            return GLib.Source.REMOVE;
        }
        int count = int.min (BATCH_SIZE, pending_releases.length);
        for (int index = 0; index < count; index++) {
            // The API order may change between a live page and a cached
            // fallback. Keep the first card when a release crosses pages.
            var release = pending_releases[index];
            if (cards.contains (release.id)) {
                continue;
            }
            var card = new ReleaseCard (release, image_loader);
            cards[release.id] = card;
            update_badges (card);
            grid.append_child (card);
            if (loading) {
                cached_cards.add (card);
            }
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
            if (loading) {
                // Wait for this page's revalidation before advancing pagination.
                return GLib.Source.REMOVE;
            }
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
        schedule_badge_update ();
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
