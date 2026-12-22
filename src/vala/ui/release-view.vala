// SPDX-License-Identifier: GPL-3.0-or-later

[GtkTemplate (ui = "/net/armatik/Kitsune/release_view.ui")]
public class Kitsune.ReleaseView : Adw.NavigationPage, Kitsune.RefreshableView, Kitsune.WatchingPage {
    private const string LIST_PROGRESS_CSS = """
        splitbutton.favorite-over-poster > button {
            background: alpha(black, 0.65);
            color: white;
        }
        splitbutton.favorite-over-poster > button:hover { background: alpha(black, 0.76); }
        splitbutton.favorite-over-poster > button:active { background: alpha(black, 0.85); }
        .list-progress { min-width: 60px; }
        .compact-episodes .list-progress { min-width: 36px; }
        .compact-episodes .episode-viewers { padding: 0 6px; }
        .list-progress trough { min-height: 4px; }
        .list-progress progress { min-height: 4px; background: @accent_bg_color; }
    """;
    private static bool list_progress_css_registered = false;

    [GtkChild] private unowned Adw.ToolbarView toolbar;
    [GtkChild] private unowned Adw.HeaderBar header_bar;
    [GtkChild] private unowned Gtk.ScrolledWindow scrolled;
    [GtkChild] private unowned Adw.Clamp page_clamp;
    [GtkChild] private unowned Gtk.Overlay hero;
    [GtkChild] private unowned Gtk.Picture poster;
    [GtkChild] private unowned Gtk.Box info_box;
    [GtkChild] private unowned Gtk.Label description_label;
    [GtkChild] private unowned Gtk.Overlay bg_wrapper;
    [GtkChild] private unowned Gtk.Button home_btn;
    [GtkChild] private unowned Gtk.Picture bg_poster;
    [GtkChild] private unowned Adw.Spinner loading_spinner;
    [GtkChild] private unowned Gtk.ScrolledWindow tabs_scroll;
    [GtkChild] private unowned Gtk.Revealer scroll_up_revealer;
    [GtkChild] private unowned Gtk.Box tabs_header;
    [GtkChild] private unowned Gtk.Stack tabs_stack;
    [GtkChild] private unowned Adw.Bin episodes_page;
    [GtkChild] private unowned Gtk.Box episodes_toolbar;
    [GtkChild] private unowned Adw.Spinner episodes_spinner;
    [GtkChild] private unowned Gtk.Label episodes_empty;
    [GtkChild] private unowned Gtk.ListBox episodes_list;
    private Gtk.Box comments_page;
    private Kitsune.CommentsSection comments_section;
    [GtkChild] private unowned Adw.Bin related_page;
    [GtkChild] private unowned Adw.Spinner related_spinner;
    [GtkChild] private unowned Gtk.Label related_empty;
    [GtkChild] private unowned Gtk.Box related_header;
    [GtkChild] private unowned Gtk.ListBox related_list;
    [GtkChild] private unowned Adw.Bin team_page;
    [GtkChild] private unowned Gtk.Label team_empty;
    [GtkChild] private unowned Gtk.ListBox team_list;
    [GtkChild] private unowned Adw.Bin torrents_page;
    [GtkChild] private unowned Gtk.Label torrents_empty;
    [GtkChild] private unowned Gtk.ListBox torrents_list;
    [GtkChild] private unowned Adw.SplitButton tag_split_btn;
    [GtkChild] private unowned Gtk.Box episodes_controls;
    [GtkChild] private unowned Gtk.SearchEntry episodes_search;
    [GtkChild] private unowned Gtk.FlowBox episodes_grid;
    [GtkChild] private unowned Gtk.Picture gradient_bg;

    public signal void related_activated (Release release);
    public signal void home_requested ();
    public signal void tag_pill_clicked (Tag tag);
    public signal void toast_requested (Adw.Toast toast);
    public signal void login_requested ();
    public signal void episode_activated (Release release, Episode episode);
    public signal void genre_activated (Genre genre);

    public Release release { get; construct set; }
    public ApiClient client { get; construct; }
    public ImageLoader image_loader { get; construct; }
    public Library? library { get; construct; }
    public GLib.Settings settings { get; construct; }
    public ImageLoader preview_image_loader { get; construct; }
    public Gtk.Window? torrent_window { get; construct; }
    public MagnetLauncher? magnet_launcher { get; construct; }
    public TorrentActions? torrent_actions { get; construct; }
    public AdultContentPolicy? adult_policy { get; construct; }
    private class RelatedPoster : Object {
        public Gtk.Picture picture { get; construct; }
        public Release release { get; construct; }
        public RelatedPoster (Gtk.Picture picture, Release release) {
            Object (picture: picture, release: release);
        }
    }
    private GLib.GenericArray<RelatedPoster> related_posters = new GLib.GenericArray<RelatedPoster> ();
    private ulong adult_policy_handler = 0;
    private string episodes_view_mode = "list";
    private WatchingCounts? watching_counts;
    private int watching_id;
    public int watching_release_id { get { return watching_id; } }
    private bool release_pending = true;
    private Episode[] displayed_episodes = {};
    private double[] displayed_positions = {};
    private bool displayed_grid;
    private bool displayed_blur;
    private int episode_cursor;
    private uint episode_tick;
    private bool related_pending;
    private GenericArray<WatchingIndicator> episode_viewers = new GenericArray<WatchingIndicator> ();
    private TagPopover? tag_popover = null;
    private Gtk.Button? favorite_button = null;
    private ReleaseRatingSection rating_section = new ReleaseRatingSection ();
    private OwnRatingControl? own_rating_control = null;
    private Gtk.Box rating_summary = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
        halign = Gtk.Align.START
    };
    private Adw.WrapBox? tag_pills_wrap = null;
    private Adw.ToggleGroup? episodes_filter = null;
    private Adw.ToggleGroup? episodes_view_toggle = null;
    private Gtk.MenuButton? episodes_filter_menu = null;
    private Gtk.ListBox? episodes_filter_menu_list = null;
    private Gtk.Box? episodes_mark_box = null;
    private Gtk.Button? episodes_sort_button = null;
    private ulong episodes_view_handler = 0;
    private ulong blur_handler = 0;
    private string[] episodes_filter_names = { "all", "watched", "unwatched" };
    private string[] episodes_filter_labels = { N_("All"), N_("Watched"), N_("Unwatched") };
    private string watch_filter = "all";
    private string search_text = "";
    private bool sort_newest_first = false;
    private ulong tags_handler = 0;
    private ulong positions_handler = 0;
    private ulong collection_moved_handler = 0;
    private ulong episodes_filter_handler = 0;
    private Adw.ToggleGroup tabs_toggle;
    private Adw.TimedAnimation? tab_scroll;
    private const uint COMMENT_SCROLL_HIDE_MS = 1500;
    private GLib.TimeoutSource? comment_scroll_timeout;
    private bool has_related;
    private int? comments_total;
    private Adw.Spinner header_spinner;
    private Gtk.Image header_check;
    private Gtk.Box header_status;
    private Gtk.Image? header_error = null;
    private Gtk.Button? header_retry = null;
    private Gtk.Box? episodes_error_widget = null;
    private GLib.Cancellable? request_cancellable = null;
    private GLib.Cancellable? torrent_download_cancellable = null;
    private uint torrent_download_generation = 0;
    private uint torrent_magnet_generation = 0;
    private bool initial_refresh_started = false;
    private bool first_transition_done;
    private bool narrow_mode = false;
    private Cancellable poster_cancel = new Cancellable ();
    private bool poster_loading;
    private Cancellable images_cancel = new Cancellable ();
    private uint refresh_timer = 0;
    private bool disposed = false;
    private ulong accent_style_handler = 0;
    private ulong accent_points_handler = 0;
    private ulong accent_glass_handler = 0;
    private ulong accent_fade_handler = 0;
    private ulong accent_mobile_handler = 0;
    private GLib.Cancellable? accent_cancellable = null;
    private Adw.TimedAnimation? accent_fade_anim = null;
    private RgbPoint[] accent_colors = {};
    private bool accent_colors_ready = false;
    private bool accent_applied = false;
    private string accent_key = "";
    private bool accent_poster_pending = false;
    private Gtk.CssProvider? accent_provider = null;

    public ReleaseView (Release release, ApiClient client, ImageLoader image_loader,
                        Library? library = null,
                        GLib.Settings? settings = null,
                        ImageLoader? preview_image_loader = null,
                        Gtk.Window? torrent_window = null,
                        MagnetLauncher? magnet_launcher = null,
                        TorrentActions? torrent_actions = null,
                        AdultContentPolicy? adult_policy = null) {
        var meta = library == null ? null : library.search_index.get_release_meta (release.id);
        string cached_title = meta == null ? "" : meta.name.main;
        Object (title: cached_title == "" ? release.name.main : cached_title, release: release, client: client,
                image_loader: image_loader, library: library,
                settings: settings, preview_image_loader: preview_image_loader,
                torrent_window: torrent_window, magnet_launcher: magnet_launcher,
                torrent_actions: torrent_actions, adult_policy: adult_policy);
    }

    construct {
        home_btn.visible = false;
        if (settings == null) {
            settings = new GLib.Settings (ApplicationProfile.ID);
        }
        if (preview_image_loader == null) {
            preview_image_loader = image_loader;
        }
        episodes_view_mode = episodes_view ();
        settings.notify["episodes-view"].connect (on_episodes_view_setting_changed);
        blur_handler = settings.notify["blur-unwatched-episodes"].connect (on_blur_setting_changed);
        accent_style_handler = settings.changed["release-page-style"].connect (on_accent_style_changed);
        accent_points_handler = settings.changed["accent-color-points"].connect (on_accent_points_changed);
        accent_glass_handler = settings.changed["accent-glass-effect"].connect (on_accent_glass_changed);
        accent_fade_handler = settings.changed["accent-fade-duration"].connect (on_accent_fade_changed);
        accent_mobile_handler = settings.changed["accent-mobile-enabled"].connect (on_accent_mobile_changed);
        if (library != null) {
            tag_popover = new TagPopover (release.id, library);
            collection_moved_handler = connect_collection_moved (tag_popover, this);
            tag_split_btn.popover = tag_popover;
        }
        setup_episodes_controls ();
        account_handler = client.transport.notify["account-pending"].connect (apply_library_availability);
        token_handler = client.transport.notify["token"].connect (apply_library_availability);
        offline_handler = client.transport.notify["offline"].connect (apply_library_availability);
        comments_page = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        comments_section = new Kitsune.CommentsSection (client, release.id, image_loader);
        comments_section.comments_count_changed.connect (on_comments_count_changed);
        comments_section.login_requested.connect (forward_login_request);
        comments_section.set_closed (release.is_comments_closed);
        comments_page.append (comments_section);
        tabs_stack.add_titled (comments_page, "comments", _("Comments"));
        episodes_toolbar.visible = true;
        update_favorite_icon ();
        if (library != null) {
            tags_handler = library.tags_changed.connect (on_library_tags_changed);
            positions_handler = library.positions_changed.connect (on_library_positions_changed);
            if (!list_progress_css_registered) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string (LIST_PROGRESS_CSS);
                Gtk.StyleContext.add_provider_for_display (
                    Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                list_progress_css_registered = true;
            }
        }
        setup_tabs ();
        own_rating_control = new OwnRatingControl (client, release, image_loader,
            library == null ? null : library.rating_history);
        connect_own_rating_toast (own_rating_control, this);
        own_rating_control.login_requested.connect (forward_login_request);
        comments_section.notify["initial-load-pending"].connect (check_watching_ready);
        own_rating_control.notify["initial-load-pending"].connect (check_watching_ready);
        connect_own_rating_release (own_rating_control, this);
        rating_summary.append (rating_section);
        rating_summary.append (own_rating_control);
        populate_release ();
        if (adult_policy != null) {
            adult_policy_handler = adult_policy.changed.connect (apply_adult_policy);
        }
        apply_adult_policy ();
        setup_header_status ();
        scrolled.vadjustment.value_changed.connect (on_scroll_changed);
        scrolled.vadjustment.changed.connect (update_scroll_button);
        realize.connect (update_toolbar);
        showing.connect (on_showing);
        shown.connect (on_shown);
        if (release.poster != null && release.poster.length > 0) {
            load_poster (this, release.poster);
        }
    }

    public override void dispose () {
        if (disposed) {
            return;
        }
        disposed = true;
        stop_episode_build ();
        stop_tab_scroll ();
        cancel_comment_scroll_timeout ();
        if (account_handler != 0) {
            GLib.SignalHandler.disconnect (client.transport, account_handler);
            account_handler = 0;
        }
        if (token_handler != 0) {
            GLib.SignalHandler.disconnect (client.transport, token_handler);
            token_handler = 0;
        }
        if (offline_handler != 0) {
            GLib.SignalHandler.disconnect (client.transport, offline_handler);
            offline_handler = 0;
        }
        comments_page.remove (comments_section);
        comments_section.dispose ();
        if (adult_policy_handler != 0 && adult_policy != null) {
            GLib.SignalHandler.disconnect (adult_policy, adult_policy_handler);
            adult_policy_handler = 0;
        }
        related_posters = new GLib.GenericArray<RelatedPoster> ();
        poster_cancel.cancel ();
        images_cancel.cancel ();
        cancel_requests ();
        cancel_torrent_actions ();
        cancel_accent ();
        if (refresh_timer != 0) {
            GLib.Source.remove (refresh_timer);
            refresh_timer = 0;
        }
        if (library != null) {
            if (tags_handler != 0) {
                GLib.SignalHandler.disconnect (library, tags_handler);
                tags_handler = 0;
            }
            if (positions_handler != 0) {
                GLib.SignalHandler.disconnect (library, positions_handler);
                positions_handler = 0;
            }
        }
        if (tag_popover != null) {
            if (collection_moved_handler != 0) {
                GLib.SignalHandler.disconnect (tag_popover, collection_moved_handler);
                collection_moved_handler = 0;
            }
            tag_popover = null;
        }
        if (episodes_filter != null) {
            if (episodes_filter_handler != 0) {
                GLib.SignalHandler.disconnect (episodes_filter, episodes_filter_handler);
                episodes_filter_handler = 0;
            }
            episodes_filter = null;
        }
        if (episodes_view_toggle != null) {
            if (episodes_view_handler != 0) {
                GLib.SignalHandler.disconnect (episodes_view_toggle, episodes_view_handler);
                episodes_view_handler = 0;
            }
            episodes_view_toggle = null;
        }
        if (settings != null) {
            settings.notify["episodes-view"].disconnect (on_episodes_view_setting_changed);
            if (blur_handler != 0) {
                GLib.SignalHandler.disconnect (settings, blur_handler);
                blur_handler = 0;
            }
            if (accent_style_handler != 0) {
                GLib.SignalHandler.disconnect (settings, accent_style_handler);
                accent_style_handler = 0;
            }
            if (accent_points_handler != 0) {
                GLib.SignalHandler.disconnect (settings, accent_points_handler);
                accent_points_handler = 0;
            }
            if (accent_glass_handler != 0) {
                GLib.SignalHandler.disconnect (settings, accent_glass_handler);
                accent_glass_handler = 0;
            }
            if (accent_fade_handler != 0) {
                GLib.SignalHandler.disconnect (settings, accent_fade_handler);
                accent_fade_handler = 0;
            }
            if (accent_mobile_handler != 0) {
                GLib.SignalHandler.disconnect (settings, accent_mobile_handler);
                accent_mobile_handler = 0;
            }
        }
        base.dispose ();
    }

    private string episodes_view () {
        string saved = settings.get_string ("episodes-view");
        return saved == "list" || saved == "grid" ? saved : "list";
    }

    private void on_episodes_view_setting_changed () {
        string saved = episodes_view ();
        if (saved == episodes_view_mode) {
            return;
        }
        episodes_view_mode = saved;
        if (episodes_view_toggle != null) {
            // The toggle's active-name handler populates the episodes;
            // setting it here is the single refresh path.
            episodes_view_toggle.active_name = episodes_view_mode;
            return;
        }
        populate_episodes ();
    }

    private void on_blur_setting_changed () {
        if (episodes_view_mode == "grid") {
            populate_episodes ();
        }
    }

    private void setup_header_status () {
        header_spinner = new Adw.Spinner ();
        header_check = new Gtk.Image.from_icon_name ("net.armatik.Kitsune.object-select-symbolic") {
            opacity = 0
        };
        header_check.add_css_class ("success");
        header_status = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        header_status.append (header_spinner);
        header_bar.pack_end (header_status);
    }

    private void on_shown () {
        // A cancelled Back gesture only shows a preview of this page.
        own_rating_control.resume_editor ();
        if (!first_transition_done) {
            first_transition_done = true;
            if (accent_colors_ready && accent_visible ()) {
                apply_accent (true);
            }
        }
    }

    private void on_showing () {
        // Overlap cache and HTTP latency with the push transition. Returning
        // to an existing page must not restart requests during a Back gesture.
        if (initial_refresh_started) {
            return;
        }
        initial_refresh_started = true;
        loading_spinner.visible = false;
        tabs_scroll.visible = true;
        tabs_stack.visible = true;
        start_refresh (true, true);
    }

    // Resolve the release, franchise, first discussion page and personal
    // rating before doing optional realtime work. A cache hit is provisional.
    private void check_watching_ready () {
        if (disposed || !initial_refresh_started || release_pending || related_pending ||
            (client.transport.account_pending && client.transport.token != null && client.transport.token.length > 0) ||
            comments_section.initial_load_pending || own_rating_control.initial_load_pending) {
            return;
        }
        int id = 0;
        foreach (var episode in release.episodes) {
            if (Uuid.string_is_valid (episode.id)) {
                id = release.id;
                break;
            }
        }
        if (id != watching_id) {
            watching_id = id;
            notify_property ("watching-release-id");
        }
    }

    private void cancel_requests () {
        if (request_cancellable != null) {
            request_cancellable.cancel ();
            request_cancellable = null;
        }
    }

    private void cancel_torrent_actions () {
        torrent_download_generation++;
        torrent_magnet_generation++;
        if (torrent_download_cancellable != null) {
            torrent_download_cancellable.cancel ();
            torrent_download_cancellable = null;
        }
    }

    public void retry () {
        start_refresh (false, true);
    }

    public void refresh () {
        start_refresh (false, related_pending);
    }

    private void start_refresh (bool initial, bool load_related) {
        // Closing the previous discussion request can synchronously
        // notify us. Mark its replacement pending before any cancellation.
        release_pending = true;
        related_pending = load_related;
        cancel_requests ();
        request_cancellable = new GLib.Cancellable ();
        clear_refresh_error ();
        // CommentsSection already requested the first page at construction.
        if (!initial) {
            comments_section.refresh ();
        }
        related_spinner.visible = load_related;
        header_spinner.visible = release.episodes.length > 0;
        update_episode_status ();
        var request = new ReleaseRequest ();
        request.loaded.connect (display_release);
        request.failed.connect (show_refresh_error);
        request.fetch.begin (client, library == null ? null : library.release_cache,
            release.id, release.alias, initial && release.episodes.length == 0, request_cancellable);
        if (load_related) {
            fetch_related (this, client, release.id, request_cancellable);
        }
    }

    private void display_release (Release updated, bool cached) {
        // An identical network response confirms the provisional document.
        // Leave the active widgets, scroll position and image transfers alone.
        if (release != updated) {
            bool same_poster = release.poster == updated.poster;
            release = updated;
            title = updated.name.main;
            populate_release ();
            if (!same_poster || (!poster_loading && poster.paintable == null)) {
                load_poster_if_needed ();
            }
        }
        if (!cached) {
            release_pending = false;
            show_refresh_done ();
            check_watching_ready ();
        }
    }

    // Only the reader and cache survive an await. Signal targets are the
    // page's methods and disconnect when the page releases its subscription.
    private class ReleaseRequest : Object {
        public signal void loaded (Release release, bool cached);
        public signal void failed ();

        internal async void fetch (ApiClient client, ReleaseCache? cache, int id,
                                   string alias, bool read_cache, Cancellable cancel) {
            uint64 cache_generation = cache != null ? cache.generation : 0;
            Bytes? cached_bytes = null;
            Release? provisional = null;
            if (read_cache && cache != null) {
                var cached = yield cache.get_document (id, cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                if (cached != null) {
                    try {
                        provisional = new Release.from_json (cached.root);
                        cached_bytes = cached.bytes;
                        loaded (provisional, true);
                    } catch (CoreError error) {
                        // Ignore a malformed cache entry and refresh from the API.
                    }
                }
            }
            try {
                var document = yield client.get_release_document (alias.length > 0 ? alias : id.to_string (), cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                if (provisional != null && id > 0 && cached_bytes.compare (document.bytes) == 0) {
                    loaded (provisional, false);
                    return;
                }
                var updated = new Release.from_json (document.root);
                if (updated.id != id || updated.id <= 0) {
                    throw new ApiError.DECODE ("Unexpected release");
                }
                loaded (updated, false);
                if (!cancel.is_cancelled () && cache != null && cache_generation == cache.generation) {
                    try {
                        yield cache.save_async (id, document, cancel);
                    } catch (Error error) {
                        // The release remains usable even with a read-only cache.
                    }
                }
            } catch (Error error) {
                // Session changes can invalidate a response while the page
                // remains open. Stop its spinner and offer an explicit retry.
                if (!cancel.is_cancelled ()) {
                    failed ();
                }
            }
        }
    }

    private static void fetch_related (ReleaseView view, ApiClient client, int id, Cancellable cancel) {
        var reference = WeakRef (view);
        client.get_franchise_for_release.begin (id, cancel, (source, result) => {
            var target = reference.get () as ReleaseView;
            if (target == null || target.disposed || cancel.is_cancelled ()) {
                return;
            }
            target.related_spinner.visible = false;
            try {
                var franchise = client.get_franchise_for_release.end (result);
                if (franchise == null) {
                    target.has_related = false;
                    target.sync_tabs ();
                    return;
                }
                target.populate_related (franchise);
                target.has_related = true;
                target.sync_tabs ();
            } catch (ApiError error) {
            } finally {
                target.related_pending = false;
                target.check_watching_ready ();
            }
        });
    }

    private void populate_release () {
        clear_box (info_box);
        rating_section.set_rating (release.rating);
        populate_info ();
        description_label.label = release.description ?? "";
        description_label.visible = release.description != null && release.description.length > 0;
        populate_episodes ();
        populate_team ();
        populate_torrents ();
        comments_section.set_closed (release.is_comments_closed);
        sync_tabs ();
        tabs_stack.queue_resize ();
        apply_adult_policy ();
    }

    private void apply_adult_policy () {
        if (adult_policy == null) {
            return;
        }
        adult_policy.apply_poster (poster, release);
        adult_policy.apply_poster (bg_poster, release);
        for (uint index = 0; index < related_posters.length; index++) {
            var binding = related_posters.get (index);
            adult_policy.apply_poster (binding.picture, binding.release);
        }
    }

    private void populate_info () {
        info_box.append (new Gtk.Label (release.name.main) {
            wrap = true,
            wrap_mode = Pango.WrapMode.WORD_CHAR,
            xalign = 0,
            use_markup = false,
            css_classes = { "title-1" }
        });
        if (release.name.english != null && release.name.english.length > 0) {
            info_box.append (new Gtk.Label (release.name.english) {
                wrap = true,
                wrap_mode = Pango.WrapMode.WORD_CHAR,
                xalign = 0,
                use_markup = false,
                css_classes = { "dim-label" }
            });
        }
        info_box.append (rating_summary);
        if (release.genres.length > 0) {
            var genres = new Adw.WrapBox () {
                line_spacing = 6,
                child_spacing = 6,
                margin_top = 8
            };
            foreach (var genre in release.genres) {
                var pill = new Gtk.Button.with_label (genre.name) {
                    css_classes = { "pill", "release-chip" }
                };
                connect_genre_button (pill, this, genre);
                genres.append (pill);
            }
            info_box.append (genres);
        }
        if (library != null) {
            tag_pills_wrap = new Adw.WrapBox () { line_spacing = 6, child_spacing = 6, margin_top = 4 };
            update_tag_pills ();
            info_box.append (tag_pills_wrap);
        }
        var meta_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
            margin_top = 12
        };
        if (release.type.length > 0) {
            meta_box.append (meta_row (_("Type"), release.type));
        }
        if (release.year > 0) {
            meta_box.append (meta_row (_("Year"), release.year.to_string ()));
        }
        if (release.season != null && release.season.length > 0) {
            meta_box.append (meta_row (_("Season"), season_label (release.season)));
        }
        if (release.age_rating.length > 0) {
            meta_box.append (meta_row (_("Age rating"), format_age_rating (release.age_rating)));
        }
        if (release.episodes_total != null) {
            meta_box.append (meta_row (_("Episodes"), release.episodes_total.to_string ()));
        }
        meta_box.append (meta_row (_("Status"), release.is_ongoing ? _("Ongoing") : _("Completed")));
        if (release.is_ongoing && release.publish_day.length > 0) {
            meta_box.append (meta_row (_("Release day"), release.publish_day));
        }
        info_box.append (meta_box);
    }

    private static void connect_own_rating_toast (OwnRatingControl control, ReleaseView view) {
        var weak_view = GLib.WeakRef (view);
        control.toast_requested.connect ((toast) => {
            var target = weak_view.get () as ReleaseView;
            if (target != null && !target.disposed) {
                target.toast_requested (toast);
            }
        });
    }

    private void forward_login_request () {
        if (!disposed) {
            login_requested ();
        }
    }

    private static void connect_own_rating_release (OwnRatingControl control, ReleaseView view) {
        var weak_view = GLib.WeakRef (view);
        control.release_activated.connect ((release) => {
            var target = weak_view.get () as ReleaseView;
            if (target != null && !target.disposed) {
                target.related_activated (release);
            }
        });
    }

    private static void connect_genre_button (Gtk.Button button, ReleaseView view, Genre genre) {
        var weak_view = GLib.WeakRef (view);
        button.clicked.connect (() => {
            var target = weak_view.get () as ReleaseView;
            if (target != null) {
                target.genre_activated (genre);
            }
        });
    }

    private static Gtk.Box meta_row (string label, string value) {
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        row.append (new Gtk.Label (label + ":") {
            xalign = 0,
            wrap = true,
            wrap_mode = Pango.WrapMode.WORD_CHAR,
            css_classes = { "dim-label" }
        });
        row.append (new Gtk.Label (value) {
            xalign = 0,
            wrap = true,
            wrap_mode = Pango.WrapMode.WORD_CHAR,
            hexpand = true
        });
        return row;
    }

    private static string format_age_rating (string rating) {
        switch (rating) {
            case "R0_PLUS": return "0+";
            case "R6_PLUS": return "6+";
            case "R12_PLUS": return "12+";
            case "R16_PLUS": return "16+";
            case "R18_PLUS": return "18+";
            default: return rating;
        }
    }

    public void set_watching_counts (WatchingCounts? counts) {
        watching_counts = counts;
        foreach (var indicator in episode_viewers) {
            indicator.update (counts);
        }
    }

    private void track_viewers (WatchingIndicator indicator) {
        episode_viewers.add (indicator);
        indicator.update (watching_counts);
    }

    private void stop_episode_build () {
        if (episode_tick != 0) {
            remove_tick_callback (episode_tick);
            episode_tick = 0;
        }
    }

    // Only compare fields rendered by the rows. Activation always resolves
    // against the latest release, including refreshed playback URLs.
    private bool same_rows (Episode[] next, double[] positions, bool grid, bool blur) {
        if (next.length != displayed_episodes.length || grid != displayed_grid ||
            blur != displayed_blur) {
            return false;
        }
        for (int i = 0; i < next.length; i++) {
            unowned Episode a = displayed_episodes[i];
            unowned Episode b = next[i];
            if (a.id != b.id || a.ordinal != b.ordinal || a.name != b.name ||
                a.duration != b.duration || (grid && a.preview != b.preview) ||
                displayed_positions[i] != positions[i]) {
                return false;
            }
        }
        return true;
    }

    private void populate_episodes () {
        var data = watch_data ();
        var filtered = EpisodeFlows.filter (release.episodes, watch_filter, search_text,
                                            sort_newest_first, data);
        bool grid = episodes_view_mode == "grid";
        bool blur = grid && settings.get_boolean ("blur-unwatched-episodes");
        var positions = new double[filtered.length];
        for (int i = 0; i < filtered.length; i++) {
            positions[i] = data.lookup (filtered[i].ordinal) ?? 0.0;
        }
        bool reuse = filtered.length > 0 && same_rows (filtered, positions, grid, blur);
        displayed_episodes = (owned) filtered;
        if (reuse) {
            update_episode_status ();
            return;
        }

        stop_episode_build ();
        displayed_positions = (owned) positions;
        displayed_grid = grid;
        displayed_blur = blur;
        episode_cursor = 0;
        episode_viewers = new GenericArray<WatchingIndicator> ();
        clear_list (episodes_list);
        clear_grid (episodes_grid);
        episodes_grid.visible = displayed_episodes.length > 0 && grid;
        episodes_list.visible = displayed_episodes.length > 0 && !grid;
        if (append_episode_batch ()) {
            episode_tick = add_tick_callback (next_episode_frame (this));
        }
        update_episode_status ();
    }

    private static Gtk.TickCallback next_episode_frame (ReleaseView view) {
        var reference = WeakRef (view);
        return (widget, clock) => {
            var target = reference.get () as ReleaseView;
            if (target == null || target.disposed) {
                return Source.REMOVE;
            }
            if (target.append_episode_batch ()) {
                return Source.CONTINUE;
            }
            target.episode_tick = 0;
            target.update_episode_status ();
            return Source.REMOVE;
        };
    }

    // Reserve most of the frame for GTK measurement, layout and painting.
    private bool append_episode_batch () {
        int64 deadline = get_monotonic_time () + 4000;
        int limit = int.min (episode_cursor + 16, displayed_episodes.length);
        while (episode_cursor < limit) {
            int index = episode_cursor++;
            append_episode (displayed_episodes[index], displayed_positions[index]);
            if (get_monotonic_time () >= deadline) {
                break;
            }
        }
        return episode_cursor < displayed_episodes.length;
    }

    private void append_episode (Episode episode, double pos) {
        if (displayed_grid) {
            var card = new EpisodePreviewCard (preview_image_loader);
            card.set_episode (episode, pos, displayed_blur);
            track_viewers (card.viewers);
            card.episode_activated.connect (on_card_activated);
            episodes_grid.append (card);
            return;
        }
        var row = new Adw.ActionRow () {
            title = EpisodeFlows.title (episode),
            subtitle = EpisodeFlows.subtitle (episode, pos),
            use_markup = false
        };
        row.activatable = true;
        connect_episode_row (row, this, episode);
        bool completed = WatchPositions.is_completed (pos, episode.duration ?? 0);
        var viewers = new WatchingIndicator (episode.id) { halign = Gtk.Align.END };
        track_viewers (viewers);
        row.add_suffix (viewers);
        if (!completed && pos > 0.0 && episode.duration != null && episode.duration > 0) {
            row.add_suffix (new Gtk.ProgressBar () {
                fraction = (pos / episode.duration).clamp (0.0, 1.0),
                valign = Gtk.Align.CENTER,
                css_classes = { "list-progress" }
            });
        }
        if (completed) {
            row.add_suffix (new Gtk.Image.from_icon_name ("net.armatik.Kitsune.object-select-symbolic") {
                css_classes = { "accent" },
                valign = Gtk.Align.CENTER
            });
        }
        var play_button = new Gtk.Button.from_icon_name ("net.armatik.Kitsune.media-playback-start-symbolic") {
            valign = Gtk.Align.CENTER,
            css_classes = { "flat" },
            tooltip_text = _("Play episode")
        };
        connect_episode_play_button (play_button, this, episode);
        row.add_suffix (play_button);
        episodes_list.append (row);
    }

    private void update_episode_status () {
        // An empty release is provisional until the request succeeds.
        // A search with no matches is meaningful even with cached data.
        bool no_episodes = release.episodes.length == 0;
        episodes_spinner.visible = episode_tick != 0 || (no_episodes && release_pending);
        episodes_empty.visible = no_episodes ? !release_pending && episodes_error_widget == null
            : !episodes_grid.visible && !episodes_list.visible;
        if (episodes_empty.visible) {
            episodes_empty.label = no_episodes ? _("Nothing here yet") : _("No episodes match your search or filter");
        }
    }

    private void on_card_activated (Episode episode) {
        foreach (var current in release.episodes) {
            if (current.id == episode.id && current.ordinal == episode.ordinal) {
                episode_activated (release, current);
                return;
            }
        }
    }

    private static void connect_episode_row (Adw.ActionRow row, ReleaseView view, Episode episode) {
        var weak_view = GLib.WeakRef (view);
        row.activated.connect (() => {
            var target = weak_view.get () as ReleaseView;
            if (target != null) {
                target.on_card_activated (episode);
            }
        });
    }

    private static void connect_episode_play_button (Gtk.Button button, ReleaseView view, Episode episode) {
        var weak_view = GLib.WeakRef (view);
        button.clicked.connect (() => {
            var target = weak_view.get () as ReleaseView;
            if (target != null) {
                target.on_card_activated (episode);
            }
        });
    }

    private GLib.HashTable<double?, double?> watch_data () {
        var table = new GLib.HashTable<double?, double?> (GLib.double_hash, GLib.double_equal);
        if (library != null) {
            foreach (var entry in library.positions.get_all_for_release (release.id)) {
                table.insert (entry.ordinal, entry.position);
            }
        }
        return table;
    }

    private void populate_team () {
        clear_list (team_list);
        team_empty.visible = release.members.length == 0;
        team_list.visible = release.members.length > 0;
        foreach (var member in release.members) {
            var row = new Adw.ActionRow () {
                title = member.nickname,
                subtitle = member.role,
                use_markup = false
            };
            var avatar = new Adw.Avatar (40, member.nickname, false);
            row.add_prefix (avatar);
            team_list.append (row);
            if (member.avatar != null && member.avatar.length > 0) {
                load_avatar (image_loader, member.avatar, avatar, images_cancel);
            }
        }
    }

    private static void load_avatar (ImageLoader loader, string url, Adw.Avatar avatar, Cancellable cancel) {
        var reference = WeakRef (avatar);
        loader.load_with.begin (url, cancel, (source, result) => {
            var texture = loader.load_with.end (result);
            var target = reference.get () as Adw.Avatar;
            if (texture != null && target != null && !cancel.is_cancelled ()) {
                target.custom_image = texture;
            }
        });
    }

    private void populate_torrents () {
        clear_list (torrents_list);
        torrents_empty.visible = release.torrents.length == 0;
        torrents_list.visible = release.torrents.length > 0;
        foreach (var torrent in release.torrents) {
            string[] title_parts = {};
            if (torrent.episode_range.length > 0) {
                title_parts += _("Episodes: %s").printf (torrent.episode_range);
            }
            if (torrent.codec.length > 0) {
                title_parts += torrent.codec;
            }
            string[] subtitle_parts = { format_size (torrent.size) };
            if (torrent.quality.length > 0) {
                subtitle_parts += torrent.quality;
            }
            if (torrent.seeders > 0) {
                subtitle_parts += "↑%d".printf (torrent.seeders);
            }
            if (torrent.leechers > 0) {
                subtitle_parts += "↓%d".printf (torrent.leechers);
            }
            if (torrent.completed_times > 0) {
                subtitle_parts += "✓%d".printf (torrent.completed_times);
            }
            if (torrent.is_hardsub) {
                subtitle_parts += _("Hardsub");
            }
            var row = new Adw.ActionRow () {
                title = title_parts.length > 0 ? string.joinv ("  ", title_parts) : torrent.label,
                subtitle = string.joinv (" • ", subtitle_parts),
                use_markup = false
            };
            var download_button = new Gtk.Button.from_icon_name ("folder-download-symbolic") {
                valign = Gtk.Align.CENTER,
                css_classes = { "flat" },
                tooltip_text = _("Download torrent")
            };
            connect_torrent_download_button (download_button, this, torrent);
            row.add_suffix (download_button);
            var magnet_button = new Gtk.Button.from_icon_name ("net.armatik.Kitsune.magnet-symbolic") {
                valign = Gtk.Align.CENTER,
                css_classes = { "flat" },
                tooltip_text = _("Open magnet link")
            };
            connect_torrent_magnet_button (magnet_button, this, torrent);
            row.add_suffix (magnet_button);
            torrents_list.append (row);
        }
    }

    private static void connect_torrent_download_button (Gtk.Button button, ReleaseView view, Torrent torrent) {
        var weak_view = GLib.WeakRef (view);
        button.clicked.connect (() => {
            var target = weak_view.get () as ReleaseView;
            if (target != null) {
                target.on_torrent_download (torrent);
            }
        });
    }

    private static void connect_torrent_magnet_button (Gtk.Button button, ReleaseView view, Torrent torrent) {
        var weak_view = GLib.WeakRef (view);
        button.clicked.connect (() => {
            var target = weak_view.get () as ReleaseView;
            if (target != null) {
                target.on_torrent_magnet (torrent);
            }
        });
    }

    private void populate_related (Franchise franchise) {
        related_posters = new GLib.GenericArray<RelatedPoster> ();
        clear_box (related_header);
        clear_list (related_list);
        related_header.visible = true;
        related_header.append (new Gtk.Label (franchise.name) {
            xalign = 0,
            wrap = true,
            margin_start = 16,
            margin_end = 16,
            margin_top = 12,
            css_classes = { "title-4" }
        });
        if (franchise.name_english != null && franchise.name_english.length > 0) {
            related_header.append (new Gtk.Label (franchise.name_english) {
                xalign = 0,
                wrap = true,
                margin_start = 16,
                margin_end = 16,
                css_classes = { "dim-label" }
            });
        }
        string[] meta = {};
        if (franchise.first_year != null && franchise.last_year != null) {
            meta += "%d — %d".printf (franchise.first_year, franchise.last_year);
        } else if (franchise.first_year != null) {
            meta += franchise.first_year.to_string ();
        }
        if (franchise.total_releases != null) {
            meta += GLib.ngettext ("%d season", "%d seasons", franchise.total_releases)
                .printf (franchise.total_releases);
        }
        if (franchise.total_episodes != null) {
            meta += GLib.ngettext ("%d episode", "%d episodes", franchise.total_episodes)
                .printf (franchise.total_episodes);
        }
        if (franchise.total_duration != null) {
            meta += franchise.total_duration;
        }
        if (meta.length > 0) {
            related_header.append (new Gtk.Label (string.joinv (" • ", meta)) {
                xalign = 0,
                wrap = true,
                margin_start = 16,
                margin_end = 16,
                margin_bottom = 12,
                css_classes = { "dim-label", "caption" }
            });
        }

        related_empty.visible = false;
        related_list.visible = true;
        for (int index = 0; index < franchise.releases.length; index++) {
            var related = franchise.releases[index];
            bool current = related.id == release.id;
            var row = new Adw.ActionRow () {
                title = related.name.main,
                subtitle = related_subtitle (related),
                activatable = !current,
                use_markup = false,
                css_classes = { "heading" }
            };
            var number = new Gtk.Label ("#%d".printf (index + 1)) {
                valign = Gtk.Align.CENTER,
                css_classes = { "title-2", current ? "accent" : "dim-label" }
            };
            row.add_suffix (number);
            var picture = new Gtk.Picture () {
                width_request = 90,
                height_request = 126,
                content_fit = Gtk.ContentFit.COVER
            };
            related_posters.add (new RelatedPoster (picture, related));
            if (adult_policy != null) {
                adult_policy.apply_poster (picture, related);
            }
            var overlay = new Gtk.Overlay () {
                width_request = 90,
                height_request = 126,
                overflow = Gtk.Overflow.HIDDEN,
                child = picture,
                css_classes = { "card" }
            };
            row.add_prefix (new Adw.Clamp () {
                maximum_size = 90,
                valign = Gtk.Align.CENTER,
                margin_top = 8,
                margin_bottom = 8,
                child = overlay
            });
            related_list.append (row);
            if (!current) {
                connect_related_row (row, this, related);
            }
            if (related.poster != null && related.poster.length > 0) {
                var spinner = new Adw.Spinner () {
                    halign = Gtk.Align.CENTER,
                    valign = Gtk.Align.CENTER,
                    width_request = 32,
                    height_request = 32,
                    visible = true
                };
                overlay.add_overlay (spinner);
                load_related_poster (image_loader, related.poster, picture, spinner, images_cancel);
            }
        }
    }

    private static void connect_related_row (Adw.ActionRow row, ReleaseView view, Release release) {
        var reference = WeakRef (view);
        row.activated.connect (() => {
            var target = reference.get () as ReleaseView;
            if (target != null && !target.disposed) {
                target.related_activated (release);
            }
        });
    }

    private static void load_related_poster (ImageLoader image_loader, string url,
            Gtk.Picture picture, Adw.Spinner spinner, Cancellable cancel) {
        var picture_ref = GLib.WeakRef (picture);
        var spinner_ref = GLib.WeakRef (spinner);
        image_loader.load_with.begin (url, cancel, (source, result) => {
            var texture = image_loader.load_with.end (result);
            if (cancel.is_cancelled ()) {
                return;
            }
            var target_spinner = spinner_ref.get () as Adw.Spinner;
            if (target_spinner != null) {
                target_spinner.visible = false;
            }
            var target_picture = picture_ref.get () as Gtk.Picture;
            if (texture != null && target_picture != null) {
                target_picture.paintable = texture;
            }
        });
    }

    private static string related_subtitle (Release related) {
        string[] parts = {};
        if (related.year > 0) {
            parts += related.year.to_string ();
        }
        if (related.season != null && related.season.length > 0) {
            parts += season_label (related.season);
        }
        if (related.type.length > 0) {
            parts += related.type;
        }
        if (related.episodes_total != null) {
            parts += GLib.ngettext ("%d episode", "%d episodes", related.episodes_total)
                .printf (related.episodes_total);
        }
        return string.joinv (" • ", parts);
    }

    private static void load_poster (ReleaseView view, string url) {
        view.poster_loading = true;
        var reference = WeakRef (view);
        var cancel = view.poster_cancel;
        var loader = view.image_loader;
        loader.load_with.begin (url, cancel, (source, result) => {
            var texture = loader.load_with.end (result);
            var target = reference.get () as ReleaseView;
            if (target == null || target.disposed || cancel.is_cancelled () || target.release.poster != url) {
                return;
            }
            target.poster_loading = false;
            if (texture != null) {
                target.poster.paintable = texture;
                target.bg_poster.paintable = texture;
                target.bg_wrapper.queue_draw ();
                target.accent_poster_pending = true;
                target.refresh_accent ();
            }
        });
    }

    private void load_poster_if_needed () {
        poster_cancel.cancel ();
        poster_cancel = new Cancellable ();
        poster_loading = false;
        poster.paintable = null;
        bg_poster.paintable = null;
        accent_poster_pending = false;
        if (release.poster != null && release.poster.length > 0) {
            load_poster (this, release.poster);
        } else {
            refresh_accent ();
        }
    }

    // --- Torrent actions ---

    private TorrentActions resolve_torrent_actions () {
        if (torrent_actions != null) {
            return torrent_actions;
        }
        return new TorrentActions (torrent_window ?? get_root () as Gtk.Window, magnet_launcher);
    }

    protected virtual async bool download_torrent (TorrentActions actions, Torrent torrent,
        ApiTransport transport, GLib.Cancellable? cancellable) throws GLib.Error {
        return yield actions.download (torrent, transport, cancellable);
    }

    protected virtual async bool launch_torrent_magnet (TorrentActions actions,
        string uri) throws GLib.Error {
        return yield actions.launch_magnet (uri);
    }

    private void on_torrent_download (Torrent torrent) {
        if (disposed) {
            return;
        }
        torrent_download_generation++;
        uint generation = torrent_download_generation;
        if (torrent_download_cancellable != null) {
            torrent_download_cancellable.cancel ();
        }
        var cancellable = new GLib.Cancellable ();
        torrent_download_cancellable = cancellable;
        var actions = resolve_torrent_actions ();
        var transport = client.transport;
        download_torrent.begin (actions, torrent, transport, cancellable, (source, result) => {
            if (disposed || generation != torrent_download_generation ||
                cancellable != torrent_download_cancellable) {
                return;
            }
            torrent_download_cancellable = null;
            try {
                bool saved = download_torrent.end (result);
                if (saved) {
                    toast_requested (new Adw.Toast (_("Torrent saved")) { timeout = 4 });
                }
            } catch (GLib.Error error) {
                if (!error.matches (GLib.IOError.quark (), GLib.IOError.CANCELLED) &&
                    !error.matches (Gtk.DialogError.quark (), Gtk.DialogError.DISMISSED)) {
                    toast_requested (new Adw.Toast (_("Download failed")) { timeout = 4 });
                }
            }
        });
    }

    private void on_torrent_magnet (Torrent torrent) {
        if (disposed) {
            return;
        }
        uint generation = ++torrent_magnet_generation;
        var actions = resolve_torrent_actions ();
        if (!TorrentActions.valid_magnet (torrent.magnet)) {
            toast_requested (new Adw.Toast (_("No magnet link")) { timeout = 4 });
            return;
        }
        launch_torrent_magnet.begin (actions, torrent.magnet, (source, result) => {
            if (disposed || generation != torrent_magnet_generation) {
                return;
            }
            bool opened = false;
            try {
                opened = launch_torrent_magnet.end (result);
            } catch (GLib.Error error) {
                opened = false;
            }
            toast_requested (new Adw.Toast (opened ? _("Magnet link opened")
                : _("Magnet launch failed")) { timeout = 4 });
        });
    }

    // --- Accent lifecycle ---

    private bool accent_enabled () {
        return settings.get_string ("release-page-style") == "accent";
    }

    private bool accent_visible () {
        if (!accent_enabled ()) {
            return false;
        }
        return !narrow_mode || settings.get_boolean ("accent-mobile-enabled");
    }

    private int accent_points () {
        int points = settings.get_int ("accent-color-points");
        return points >= 2 && points <= 6 ? points : 4;
    }

    private void cancel_accent () {
        if (accent_cancellable != null) {
            accent_cancellable.cancel ();
            accent_cancellable = null;
        }
        if (accent_fade_anim != null) {
            accent_fade_anim.skip ();
            accent_fade_anim = null;
        }
    }

    private void reset_accent () {
        cancel_accent ();
        accent_applied = false;
        if (accent_provider != null) {
            gradient_bg.get_style_context ().remove_provider (accent_provider);
            accent_provider = null;
        }
        accent_colors_ready = false;
        accent_colors = {};
        accent_key = "";
        accent_poster_pending = false;
        gradient_bg.remove_css_class ("accent-glass");
        gradient_bg.paintable = null;
        gradient_bg.opacity = 0;
    }

    private void refresh_accent () {
        if (disposed) {
            return;
        }
        if (!accent_enabled ()) {
            reset_accent ();
            return;
        }
        string poster_url = release.poster ?? "";
        string key = "%d|%s".printf (release.id, poster_url);
        if (key != accent_key) {
            cancel_accent ();
            accent_colors_ready = false;
            accent_colors = {};
            accent_applied = false;
            accent_key = key;
        }
        if (accent_colors_ready) {
            apply_accent ();
            return;
        }
        var meta = library != null ? library.search_index.get_release_meta (release.id) : null;
        if (meta != null && meta.colors != null && meta.colors.length > 0) {
            accent_colors = colors_from_indexed (meta.colors);
            if (accent_colors.length > 0) {
                accent_colors_ready = true;
                apply_accent (true);
                return;
            }
        }
        if (!accent_poster_pending && bg_poster.paintable == null) {
            return;
        }
        extract_accent ();
    }

    private static RgbPoint[] colors_from_indexed (GLib.GenericArray<IndexedColor> indexed) {
        RgbPoint[] colors = {};
        foreach (var color in indexed) {
            if (color.channels.length == 3 &&
                color.channels[0] >= 0 && color.channels[0] <= 255 &&
                color.channels[1] >= 0 && color.channels[1] <= 255 &&
                color.channels[2] >= 0 && color.channels[2] <= 255) {
                var point = RgbPoint ();
                point.r = (uint8) color.channels[0];
                point.g = (uint8) color.channels[1];
                point.b = (uint8) color.channels[2];
                colors += point;
            }
        }
        return colors;
    }

    private void extract_accent () {
        if (accent_cancellable != null) {
            return;
        }
        var texture = bg_poster.paintable as Gdk.Texture;
        if (texture == null) {
            return;
        }
        accent_cancellable = new Cancellable ();
        extract_colors (this, texture, accent_points (), accent_cancellable);
    }

    private static void extract_colors (ReleaseView view, Gdk.Texture texture, int points, Cancellable cancel) {
        var reference = WeakRef (view);
        var extractor = new AccentColorExtractor ();
        extractor.extract.begin (texture, points, cancel, (source, result) => {
            var target = reference.get () as ReleaseView;
            if (target == null || target.disposed || target.accent_cancellable != cancel) {
                return;
            }
            target.accent_cancellable = null;
            try {
                var colors = extractor.extract.end (result);
                target.accent_colors = colors;
                target.accent_colors_ready = true;
                target.store_accent_colors (colors);
                target.apply_accent (true);
            } catch (GLib.Error error) {
                // Failure leaves the classic page usable.
            }
        });
    }

    private void store_accent_colors (RgbPoint[] colors) {
        if (library == null || colors.length == 0) {
            return;
        }
        var indexed = new GLib.GenericArray<IndexedColor> ();
        foreach (var point in colors) {
            var color = new IndexedColor ();
            color.channels = { (int) point.r, (int) point.g, (int) point.b };
            indexed.add (color);
        }
        try {
            library.search_index.update_colors (release.id, indexed);
        } catch (GLib.Error error) {
        }
    }

    private void apply_accent (bool animate = false) {
        // Computing the palette can overlap navigation. Painting multiple
        // radial gradients on every frame of the push transition cannot.
        if (!first_transition_done) {
            return;
        }
        bool glass = settings.get_boolean ("accent-glass-effect");
        gradient_bg.remove_css_class ("accent-glass");
        gradient_bg.paintable = null;
        if (accent_provider != null) {
            gradient_bg.get_style_context ().remove_provider (accent_provider);
            accent_provider = null;
        }
        if (accent_visible ()) {
            var provider = new Gtk.CssProvider ();
            string css = AccentColorExtractor.gradient_css (accent_colors, accent_points (), glass);
            try {
                provider.load_from_string ("picture { %s }".printf (css));
                accent_provider = provider;
                gradient_bg.get_style_context ().add_provider (accent_provider,
                    Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            } catch (GLib.Error error) {
                accent_provider = null;
            }
            if (glass) {
                gradient_bg.add_css_class ("accent-glass");
            }
            if (animate && !accent_applied) {
                start_accent_fade ();
            } else if (accent_fade_anim == null ||
                       accent_fade_anim.state != Adw.AnimationState.PLAYING) {
                gradient_bg.opacity = 0.3;
            }
            accent_applied = true;
        } else {
            accent_applied = false;
            gradient_bg.opacity = 0;
        }
    }

    private void start_accent_fade () {
        if (accent_fade_anim != null) {
            accent_fade_anim.skip ();
            accent_fade_anim = null;
        }
        int duration = settings.get_int ("accent-fade-duration");
        if (duration < 100) duration = 100;
        if (duration > 3000) duration = 3000;
        var target = new Adw.PropertyAnimationTarget (gradient_bg, "opacity");
        accent_fade_anim = new Adw.TimedAnimation (gradient_bg, 0, 0.3, duration, target);
        accent_fade_anim.play ();
    }

    private void on_accent_style_changed () {
        refresh_accent ();
    }

    private void on_accent_points_changed () {
        if (accent_applied || accent_colors_ready) {
            apply_accent ();
        }
    }

    private void on_accent_glass_changed () {
        if (accent_applied || accent_colors_ready) {
            apply_accent ();
        }
    }

    private void on_accent_fade_changed () {
        if (accent_fade_anim != null && accent_visible ()) {
            start_accent_fade ();
        }
    }

    private void on_accent_mobile_changed () {
        if (accent_applied || accent_colors_ready) {
            apply_accent ();
        }
    }

    private void show_refresh_error () {
        release_pending = false;
        check_watching_ready ();
        header_spinner.visible = false;
        header_check.opacity = 0;
        if (header_error == null) {
            header_error = new Gtk.Image.from_icon_name ("net.armatik.Kitsune.cross-large-symbolic");
            header_error.add_css_class ("error");
            header_status.append (header_error);
        }
        if (release.episodes.length > 0) {
            header_retry = new Gtk.Button.with_label (_("Retry")) {
                valign = Gtk.Align.CENTER,
                css_classes = { "flat" }
            };
            header_retry.clicked.connect (() => retry ());
            header_status.append (header_retry);
        }
        if (release.episodes.length == 0) {
            clear_episodes_error ();
            episodes_error_widget = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
                halign = Gtk.Align.CENTER,
                valign = Gtk.Align.CENTER
            };
            var image = new Gtk.Image.from_icon_name ("net.armatik.Kitsune.cross-large-symbolic") {
                pixel_size = 32
            };
            image.add_css_class ("error");
            episodes_error_widget.append (image);
            episodes_error_widget.append (new Gtk.Label (_("Failed to load")) {
                wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR, justify = Gtk.Justification.CENTER,
                css_classes = { "dim-label" }
            });
            var button = new Gtk.Button.with_label (_("Retry")) {
                halign = Gtk.Align.CENTER,
                css_classes = { "pill" }
            };
            button.clicked.connect (() => retry ());
            episodes_error_widget.append (button);
            var parent = episodes_spinner.get_parent () as Gtk.Box;
            parent.insert_child_after (episodes_error_widget, episodes_spinner);
        }
        update_episode_status ();
    }

    private void clear_refresh_error () {
        if (header_error != null) {
            header_status.remove (header_error);
            header_error = null;
        }
        if (header_retry != null) {
            header_status.remove (header_retry);
            header_retry = null;
        }
        header_check.opacity = 0;
        clear_episodes_error ();
    }

    private void clear_episodes_error () {
        if (episodes_error_widget != null) {
            var parent = episodes_error_widget.get_parent () as Gtk.Box;
            if (parent != null) {
                parent.remove (episodes_error_widget);
            }
            episodes_error_widget = null;
        }
    }

    private void show_refresh_done () {
        header_spinner.visible = false;
        clear_refresh_error ();
        update_episode_status ();
        if (header_check.get_parent () == null) {
            header_status.append (header_check);
        }
        header_check.opacity = 1;
        if (refresh_timer != 0) {
            GLib.Source.remove (refresh_timer);
        }
        refresh_timer = hide_refresh_check_later (this);
    }

    private static uint hide_refresh_check_later (ReleaseView view) {
        var reference = WeakRef (view);
        return Timeout.add (3000, () => {
            var target = reference.get () as ReleaseView;
            if (target != null && !target.disposed) {
                target.refresh_timer = 0;
                target.header_check.opacity = 0;
            }
            return Source.REMOVE;
        });
    }

    private void setup_tabs () {
        tabs_toggle = new Adw.ToggleGroup () { can_shrink = false };
        tabs_stack.get_page (episodes_page).name = "episodes";
        tabs_stack.get_page (comments_page).name = "comments";
        tabs_stack.get_page (related_page).name = "related";
        tabs_stack.get_page (team_page).name = "team";
        tabs_stack.get_page (torrents_page).name = "torrents";
        tabs_toggle.notify["active-name"].connect (switch_tab);
        var input = new Gtk.EventControllerLegacy () { propagation_phase = Gtk.PropagationPhase.CAPTURE };
        input.event.connect (on_scroll_input);
        scrolled.add_controller (input);
        tabs_header.append (tabs_toggle);
        sync_tabs ();
    }

    private void switch_tab () {
        string? name = tabs_toggle.active_name;
        if (name == null || name == tabs_stack.visible_child_name) {
            return;
        }
        stop_tab_scroll ();
        var adj = scrolled.vadjustment;
        double start = adj.value;
        double bottom = adj.upper - adj.page_size;
        int previous_height = tabs_stack.get_height ();
        cancel_comment_scroll_timeout ();
        tabs_stack.visible_child_name = name;
        update_scroll_button ();
        if (start <= 0 || !tabs_stack.transition_running || previous_height <= 0) {
            return;
        }

        // A very tall outgoing page keeps the adjustment in range until
        // the last frames of the crossfade. Start moving at the same time
        // as the stack and preserve the position if the new page fits.
        int height;
        tabs_stack.visible_child.measure (Gtk.Orientation.VERTICAL, tabs_stack.get_width (),
            null, out height, null, null);
        double target = double.max (0, bottom - previous_height + height);
        if (target >= start) {
            return;
        }
        tab_scroll = new Adw.TimedAnimation (scrolled, start, target, tabs_stack.transition_duration,
            new Adw.PropertyAnimationTarget (adj, "value"));
        tab_scroll.play ();
    }

    private bool on_scroll_input (Gdk.Event event) {
        switch (event.get_event_type ()) {
            case Gdk.EventType.SCROLL:
            case Gdk.EventType.TOUCH_BEGIN:
            case Gdk.EventType.BUTTON_PRESS:
            case Gdk.EventType.KEY_PRESS:
                stop_tab_scroll ();
                break;
        }
        return false;
    }

    private void stop_tab_scroll () {
        if (tab_scroll != null) {
            tab_scroll.pause ();
            tab_scroll = null;
        }
    }

    private void on_comments_count_changed (int count) {
        // The comments endpoint may be newer than the release summary.
        comments_total = count;
        release.comments_count = count;
        tabs_toggle.get_toggle_by_name ("comments").label = tab_label ("comments");
    }

    private void sync_tabs () {
        string[] names = { "episodes", "comments" };
        if (has_related) {
            names += "related";
        }
        if (release.members.length > 0) {
            names += "team";
        }
        if (release.torrents.length > 0) {
            names += "torrents";
        }

        // Preserve the buttons and focus in the unchanged prefix. Updating
        // the optional tabs must not switch the stack during an async load.
        string? active = tabs_toggle.active_name;
        uint keep = 0;
        while (keep < names.length && keep < tabs_toggle.n_toggles &&
               tabs_toggle.get_toggle (keep).name == names[keep]) {
            keep++;
        }
        tabs_toggle.freeze_notify ();
        while (tabs_toggle.n_toggles > keep) {
            tabs_toggle.remove (tabs_toggle.get_toggle (tabs_toggle.n_toggles - 1));
        }
        for (uint i = keep; i < names.length; i++) {
            tabs_toggle.add (new Adw.Toggle () { name = names[i], label = tab_label (names[i]) });
        }
        tabs_toggle.active_name = active != null && active in names ? active : "episodes";
        tabs_toggle.get_toggle_by_name ("comments").label = tab_label ("comments");
        tabs_toggle.thaw_notify ();
    }

    private string tab_label (string name) {
        switch (name) {
            case "comments":
                int count = comments_total ?? release.comments_count;
                return count > 0 ? _("Comments (%d)").printf (count) : _("Comments");
            case "related": return _("Related");
            case "team": return _("Team");
            case "torrents": return _("Torrents");
            default: return _("Episodes");
        }
    }

    [GtkCallback]
    private void on_rating_narrow () {
        own_rating_control.set_narrow (true);
    }

    [GtkCallback]
    private void on_rating_wide () {
        own_rating_control.set_narrow (false);
    }

    [GtkCallback]
    private void on_bp_apply () {
        narrow_mode = true;
        episodes_list.add_css_class ("compact-episodes");
        comments_section.set_narrow (true);
        rating_section.set_narrow (true);
        on_rating_narrow ();
        home_btn.visible = true;
        if (episodes_filter != null) {
            episodes_filter.visible = false;
        }
        if (episodes_filter_menu != null) {
            episodes_filter_menu.visible = true;
        }
        episodes_toolbar.reorder_child_after (episodes_controls, null);
        episodes_controls.halign = Gtk.Align.CENTER;
        update_tag_pills ();
        update_toolbar ();
        if (accent_applied || accent_colors_ready) {
            apply_accent ();
        }
    }

    [GtkCallback]
    private void on_bp_unapply () {
        narrow_mode = false;
        episodes_list.remove_css_class ("compact-episodes");
        comments_section.set_narrow (false);
        rating_section.set_narrow (false);
        on_rating_wide ();
        home_btn.visible = false;
        if (episodes_filter != null) {
            episodes_filter.visible = true;
        }
        if (episodes_filter_menu != null) {
            episodes_filter_menu.visible = false;
        }
        episodes_toolbar.reorder_child_after (episodes_controls, episodes_search);
        episodes_controls.halign = Gtk.Align.FILL;
        update_tag_pills ();
        update_toolbar ();
        if (accent_applied || accent_colors_ready) {
            apply_accent ();
        }
    }

    [GtkCallback]
    private void on_scroll_up () {
        stop_tab_scroll ();
        scrolled.scroll_child (Gtk.ScrollType.START, false);
    }

    private void cancel_comment_scroll_timeout () {
        if (comment_scroll_timeout != null) {
            comment_scroll_timeout.destroy ();
            comment_scroll_timeout = null;
        }
    }

    private static GLib.TimeoutSource comment_scroll_timer (ReleaseView view) {
        var reference = GLib.WeakRef (view);
        var timer = new GLib.TimeoutSource (COMMENT_SCROLL_HIDE_MS);
        timer.set_callback (() => {
            var target = reference.get () as ReleaseView;
            if (target != null && !target.disposed) {
                target.comment_scroll_timeout = null;
                target.update_scroll_button ();
            }
            return Source.REMOVE;
        });
        timer.attach ();
        return timer;
    }

    private void on_scroll_changed () {
        if (disposed) { return; }
        // Reuse a single timer during kinetic scrolling. Layout changes from
        // pagination must not bring the button back while the user is reading.
        if (tabs_stack.visible_child == comments_page) {
            if (comment_scroll_timeout == null) {
                comment_scroll_timeout = comment_scroll_timer (this);
            } else {
                comment_scroll_timeout.set_ready_time (get_monotonic_time () + COMMENT_SCROLL_HIDE_MS * 1000);
            }
        }
        update_toolbar ();
    }

    private void update_scroll_button () {
        if (tabs_stack.visible_child == comments_page && comment_scroll_timeout == null) {
            scroll_up_revealer.reveal_child = false;
            return;
        }
        Graphene.Rect bounds;
        scroll_up_revealer.reveal_child = tabs_scroll.compute_bounds (page_clamp, out bounds) &&
            tabs_scroll.visible && tabs_scroll.get_height () > 0 &&
            bounds.origin.y + bounds.size.height <= scrolled.vadjustment.value;
    }

    private void update_toolbar () {
        update_scroll_button ();
        int hero_height = hero.get_height ();
        bool past_hero = hero_height > 0 && scrolled.get_vadjustment ().value > hero_height;
        if (narrow_mode && !past_hero) {
            tag_split_btn.add_css_class ("favorite-over-poster");
        } else {
            tag_split_btn.remove_css_class ("favorite-over-poster");
        }
        if (!narrow_mode) {
            toolbar.top_bar_style = Adw.ToolbarStyle.FLAT;
            toolbar.extend_content_to_top_edge = false;
            header_bar.show_title = past_hero;
        } else {
            toolbar.top_bar_style = past_hero ? Adw.ToolbarStyle.RAISED : Adw.ToolbarStyle.FLAT;
            toolbar.extend_content_to_top_edge = !past_hero;
            header_bar.show_title = past_hero;
        }
    }

    private void update_favorite_icon () {
        if (library == null) {
            return;
        }
        bool is_fav = library.is_favorited (release.id);
        tag_split_btn.icon_name = is_fav
            ? "net.armatik.Kitsune.starred-symbolic"
            : "net.armatik.Kitsune.non-starred-symbolic";
        tag_split_btn.tooltip_text = is_fav ? _("Remove from favorites") : _("Add to favorites");
        if (is_fav) {
            tag_split_btn.add_css_class ("favorite-active");
        } else {
            tag_split_btn.remove_css_class ("favorite-active");
        }
    }

    private void on_library_tags_changed (int release_id) {
        if (release_id != 0 && release_id != release.id) {
            return;
        }
        update_favorite_icon ();
        update_tag_pills ();
        if (release_id == 0) {
            populate_episodes ();
            apply_adult_policy ();
        }
    }

    private void on_library_positions_changed (int release_id) {
        if (release_id != 0 && release_id != release.id) {
            return;
        }
        populate_episodes ();
        if (release_id == 0) {
            update_favorite_icon ();
            update_tag_pills ();
            apply_adult_policy ();
        }
    }

    private static ulong connect_collection_moved (TagPopover popover, ReleaseView view) {
        var weak_view = GLib.WeakRef (view);
        return popover.collection_moved.connect ((from_tag, to_tag) => {
            var target = weak_view.get () as ReleaseView;
            if (target != null) {
                target.on_collection_moved (from_tag, to_tag);
            }
        });
    }

    private void on_collection_moved (string from_tag, string to_tag) {
        var toast = new Adw.Toast (
            _("Moved to \"%s\" (removed from \"%s\")").printf (
                TagStyle.collection_name (to_tag), TagStyle.collection_name (from_tag))) {
            timeout = 4
        };
        toast_requested (toast);
    }

    private void update_tag_pills () {
        if (tag_pills_wrap == null || library == null) {
            return;
        }
        Gtk.Widget? pill;
        while ((pill = tag_pills_wrap.get_first_child ()) != null) {
            tag_pills_wrap.remove (pill);
        }
        var snapshot = library.tags_snapshot ();
        Tag[] tags = snapshot == null ? new Tag[0] : snapshot.tags_for_release (release.id);
        if (tags.length == 0) {
            tag_pills_wrap.visible = false;
            return;
        }
        tag_pills_wrap.visible = true;
        bool compact = tags.length > (narrow_mode ? 3 : 5);
        foreach (var tag in tags) {
            Gtk.Button tag_pill;
            if (compact) {
                tag_pill = new Gtk.Button () {
                    child = TagStyle.create_icon (tag, 16),
                    css_classes = { "release-chip-compact" },
                    tooltip_text = TagStyle.display_name (tag)
                };
            } else {
                var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 5) { halign = Gtk.Align.CENTER };
                box.append (TagStyle.create_icon (tag, 16));
                box.append (new Gtk.Label (TagStyle.display_name (tag)));
                tag_pill = new Gtk.Button () { child = box, css_classes = { "pill", "release-chip" } };
            }
            connect_tag_pill (tag_pill, this, tag);
            tag_pills_wrap.append (tag_pill);
        }
    }

    private static void connect_tag_pill (Gtk.Button pill, ReleaseView view, Tag tag) {
        var reference = WeakRef (view);
        pill.clicked.connect (() => {
            var target = reference.get () as ReleaseView;
            if (target != null && !target.disposed) {
                target.tag_pill_clicked (tag);
            }
        });
    }

    private void setup_episodes_controls () {
        episodes_search.visible = true;
        episodes_search.set_text ("");
        episodes_search.notify["text"].connect (() => {
            search_text = episodes_search.get_text ().strip ();
            populate_episodes ();
        });
        episodes_controls.spacing = 6;
        episodes_filter = new Adw.ToggleGroup ();
        episodes_filter.add (new Adw.Toggle () { name = "all", label = _("All") });
        episodes_filter.add (new Adw.Toggle () { name = "watched", label = _("Watched") });
        episodes_filter.add (new Adw.Toggle () { name = "unwatched", label = _("Unwatched") });
        episodes_filter.active_name = "all";
        episodes_filter_handler = connect_episodes_filter (episodes_filter, this);
        episodes_controls.append (episodes_filter);

        episodes_filter_menu = new Gtk.MenuButton () {
            icon_name = "net.armatik.Kitsune.funnel-symbolic",
            tooltip_text = _("Filter episodes"),
            visible = false
        };
        episodes_filter_menu_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE
        };
        episodes_filter_menu_list.add_css_class ("boxed-list");
        episodes_filter_menu_list.row_activated.connect ((row) => {
            int index = row.get_index ();
            if (index < 0 || index >= episodes_filter_names.length) {
                return;
            }
            string name = episodes_filter_names[index];
            episodes_filter.active_name = name;
            episodes_filter_menu.popdown ();
        });
        var popover = new Gtk.Popover ();
        popover.set_child (episodes_filter_menu_list);
        episodes_filter_menu.set_popover (popover);
        episodes_controls.append (episodes_filter_menu);
        update_filter_menu_checks ();

        var sort_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            css_classes = { "linked" }
        };
        episodes_sort_button = new Gtk.Button () {
            icon_name = "view-sort-descending-symbolic",
            tooltip_text = _("Newest first")
        };
        episodes_sort_button.clicked.connect (() => {
            sort_newest_first = !sort_newest_first;
            episodes_sort_button.icon_name = sort_newest_first
                ? "view-sort-ascending-symbolic"
                : "view-sort-descending-symbolic";
            episodes_sort_button.tooltip_text = sort_newest_first ? _("Oldest first") : _("Newest first");
            populate_episodes ();
        });
        sort_box.append (episodes_sort_button);
        episodes_controls.append (sort_box);

        episodes_view_toggle = new Adw.ToggleGroup ();
        episodes_view_toggle.add (new Adw.Toggle () {
            name = "list",
            icon_name = "net.armatik.Kitsune.view-list-symbolic",
            tooltip = _("List view")
        });
        episodes_view_toggle.add (new Adw.Toggle () {
            name = "grid",
            icon_name = "net.armatik.Kitsune.view-grid-symbolic",
            tooltip = _("Grid view")
        });
        episodes_view_toggle.active_name = episodes_view_mode;
        episodes_view_handler = connect_episodes_view_toggle (episodes_view_toggle, this);
        episodes_controls.append (episodes_view_toggle);

        var mark_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { css_classes = { "linked" } };
        episodes_mark_box = mark_box;
        var mark_all = new Gtk.Button.from_icon_name ("net.armatik.Kitsune.object-select-symbolic") {
            tooltip_text = _("Mark all as watched")
        };
        mark_all.clicked.connect (on_mark_all_watched);
        var unmark_all = new Gtk.Button.from_icon_name ("net.armatik.Kitsune.cross-large-symbolic") {
            tooltip_text = _("Unmark all")
        };
        unmark_all.clicked.connect (on_unmark_all);
        mark_box.append (mark_all);
        mark_box.append (unmark_all);
        episodes_controls.append (mark_box);
        apply_library_availability ();
    }

    private ulong account_handler;
    private ulong token_handler;
    private ulong offline_handler;


    private bool synced_actions_unavailable () {
        return (library != null && !library.writer.allows_synced_writes ()) ||
            (client.transport.offline && client.transport.token != null && client.transport.token.length > 0);
    }

    private static Gtk.Button? find_favorite_button (Gtk.Widget root) {
        for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
            var button = child as Gtk.Button;
            if (button != null) {
                return button;
            }
            var found = find_favorite_button (child);
            if (found != null) {
                return found;
            }
        }
        return null;
    }

    private void apply_library_availability () {
        bool has_library = library != null;
        bool synced_available = !synced_actions_unavailable ();
        tag_split_btn.visible = has_library;
        tag_split_btn.sensitive = has_library;
        if (favorite_button == null) {
            favorite_button = find_favorite_button (tag_split_btn);
        }
        if (favorite_button != null) {
            favorite_button.sensitive = has_library && synced_available;
        } else {
            tag_split_btn.sensitive = has_library && synced_available;
        }
        if (tag_popover != null) {
            tag_popover.set_server_actions_available (synced_available);
        }
        episodes_mark_box.visible = has_library;
        for (var child = episodes_mark_box.get_first_child (); child != null; child = child.get_next_sibling ()) {
            child.sensitive = has_library && synced_available;
        }
    }

    private static ulong connect_episodes_filter (Adw.ToggleGroup filter, ReleaseView view) {
        var weak_view = GLib.WeakRef (view);
        return filter.notify["active-name"].connect (() => {
            var target = weak_view.get () as ReleaseView;
            if (target != null) {
                target.watch_filter = filter.active_name ?? "all";
                target.update_filter_menu_checks ();
                target.populate_episodes ();
            }
        });
    }

    private static ulong connect_episodes_view_toggle (Adw.ToggleGroup toggle, ReleaseView view) {
        var weak_view = GLib.WeakRef (view);
        return toggle.notify["active-name"].connect (() => {
            var target = weak_view.get () as ReleaseView;
            if (target == null) {
                return;
            }
            string name = toggle.active_name ?? "list";
            if (name != target.episodes_view_mode) {
                target.episodes_view_mode = name;
                target.settings.set_string ("episodes-view", name);
            }
            target.populate_episodes ();
        });
    }

    private void update_filter_menu_checks () {
        if (episodes_filter_menu_list == null) {
            return;
        }
        Gtk.Widget? child;
        while ((child = episodes_filter_menu_list.get_first_child ()) != null) {
            episodes_filter_menu_list.remove (child);
        }
        for (uint index = 0; index < episodes_filter_names.length; index++) {
            var row = new Adw.ActionRow () {
                title = _(episodes_filter_labels[index]),
                activatable = true
            };
            if (episodes_filter_names[index] == watch_filter) {
                row.add_prefix (new Gtk.Image.from_icon_name ("net.armatik.Kitsune.object-select-symbolic") {
                    visible = true
                });
            }
            episodes_filter_menu_list.append (row);
        }
    }

    private void on_mark_all_watched () {
        if (library == null || synced_actions_unavailable ()) {
            return;
        }
        if (!library.mark_all_watched (release)) {
            return;
        }
    }

    private void on_unmark_all () {
        if (library == null || synced_actions_unavailable ()) {
            return;
        }
        ConfirmationDialog.confirm (get_root () as Gtk.Window,
            _("Clear Watch Progress?"),
            GLib.ngettext (
                "Progress for %d episode will be removed, including partially watched positions. This cannot be undone.",
                "Progress for all %d episodes will be removed, including partially watched positions. This cannot be undone.",
                release.episodes.length).printf (release.episodes.length), confirm_unmark (this));
    }

    private static ConfirmCallback confirm_unmark (ReleaseView view) {
        var reference = WeakRef (view);
        uint64 generation = view.client.transport.token_generation;
        var selected = view.release;
        return () => {
            var target = reference.get () as ReleaseView;
            if (target == null || target.disposed || target.synced_actions_unavailable () ||
                generation != target.client.transport.token_generation || selected.id != target.release.id) {
                return;
            }
            if (target.library.unmark_all (selected)) {
                target.maybe_suggest_remove_from_watched ();
            }
        };
    }

    private void maybe_suggest_remove_from_watched () {
        var snapshot = library.tags_snapshot ();
        if (snapshot == null) {
            return;
        }
        bool in_watched = false;
        foreach (var release_id in snapshot.release_ids_for_tag ("watched")) {
            if (release_id == release.id) {
                in_watched = true;
            }
        }
        if (!in_watched) {
            return;
        }
        var toast = new Adw.Toast (_("Remove this title from “Watched”?")) {
            button_label = _("Remove"),
            timeout = 15
        };
        connect_remove_watched (this, toast);
        toast_requested (toast);
    }

    private static void connect_remove_watched (ReleaseView view, Adw.Toast toast) {
        var reference = WeakRef (view);
        uint64 generation = view.client.transport.token_generation;
        int id = view.release.id;
        toast.button_clicked.connect (() => {
            var target = reference.get () as ReleaseView;
            if (target == null || target.disposed || target.synced_actions_unavailable () ||
                generation != target.client.transport.token_generation || id != target.release.id) {
                return;
            }
            target.library.set_membership ("watched", id, false);
        });
    }

    [GtkCallback]
    private void on_home_clicked () {
        home_requested ();
    }

    [GtkCallback]
    private void on_favorite_clicked () {
        if (library == null || synced_actions_unavailable ()) {
            return;
        }
        library.toggle_favorite (release.id);
        update_favorite_icon ();
    }

    private static void clear_box (Gtk.Box box) {
        Gtk.Widget? child;
        while ((child = box.get_first_child ()) != null) {
            box.remove (child);
        }
    }

    private static void clear_grid (Gtk.FlowBox grid) {
        Gtk.Widget? child;
        while ((child = grid.get_first_child ()) != null) {
            grid.remove (child);
        }
    }

    private static void clear_list (Gtk.ListBox list) {
        Gtk.Widget? child;
        while ((child = list.get_first_child ()) != null) {
            list.remove (child);
        }
    }

    private static string format_size (int64 bytes) {
        string[] units = { "B", "KB", "MB", "GB", "TB" };
        double size = bytes;
        int unit = 0;
        while (size >= 1024 && unit < units.length - 1) {
            size /= 1024;
            unit++;
        }
        return unit == 0 ? "%d %s".printf ((int) size, units[unit]) : "%.1f %s".printf (size, units[unit]);
    }
    private static string season_label (string value) {
        switch (value) {
        case "winter": return _("Winter");
        case "spring": return _("Spring");
        case "summer": return _("Summer");
        case "autumn": return _("Autumn");
        default: return value;
        }
    }

}
