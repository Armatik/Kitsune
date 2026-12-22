// SPDX-License-Identifier: GPL-3.0-or-later

[GtkTemplate (ui = "/net/armatik/Kitsune/window.ui")]
public class Kitsune.Window : Adw.ApplicationWindow {
    public const string NAV_CSS = """
        .nav-tab { background: none; border-radius: 12px; padding: 6px 8px; transition: background 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94); }
        .nav-tab:hover { background: alpha(currentColor, 0.07); }
        .nav-tab-active { background: alpha(currentColor, 0.1); }
        .nav-tab-active:hover { background: alpha(currentColor, 0.14); }
        .drag-handle-pill { background: alpha(currentColor, 0.25); border-radius: 2px; }
        .sheet-grid-item { padding: 8px 6px; border-radius: 12px; }
        .sheet-grid flowboxchild { background: none; }
        .sheet-grid flowboxchild:hover { background: none; }
        .sheet-grid flowboxchild:active { background: none; }
        .auth-row-bold .title { font-weight: bold; }
        headerbar.kitsune-narrow-header { transition: box-shadow 250ms ease; }
        headerbar.kitsune-narrow-header.pull-refresh-elevated { box-shadow: 0 2px 8px alpha(black, 0.18); }
    """;

    [GtkChild] private unowned Adw.NavigationView nav_view;
    [GtkChild] private unowned Gtk.Stack content_stack;
    [GtkChild] private unowned Adw.Banner offline_banner;
    [GtkChild] private unowned Gtk.ListBox sidebar_list;
    [GtkChild] private unowned Gtk.ListBox auth_sidebar_list;
    [GtkChild] private unowned Adw.WindowTitle wide_content_title;
    [GtkChild] private unowned Adw.WindowTitle narrow_content_title;
    [GtkChild] private unowned Gtk.Button back_btn;
    [GtkChild] private unowned Gtk.Button narrow_back_btn;
    [GtkChild] private unowned Adw.OverlaySplitView filter_split;
    [GtkChild] private unowned Adw.BottomSheet narrow_sheet;
    [GtkChild] private unowned Gtk.Box narrow_drag_handle;
    [GtkChild] private unowned Gtk.Button filter_btn;
    [GtkChild] private unowned Gtk.Button refresh_btn;
    [GtkChild] private unowned Adw.WindowTitle sidebar_title;
    [GtkChild] private unowned Adw.Banner session_expired_banner;
    [GtkChild] private unowned Adw.ToastOverlay toast_overlay;
    [GtkChild] private unowned Gtk.Button mode_btn;
    [GtkChild] private unowned Gtk.Button add_tag_btn;
    [GtkChild] private unowned Gtk.Button delete_tag_btn;
    [GtkChild] private unowned Gtk.Box narrow_tabs_box;
    [GtkChild] private unowned Gtk.Box narrow_sheet_box;

    public ApiClient client { get; construct; }
    public ImageLoader image_loader { get; construct; }
    public ImageLoader? preview_image_loader { get; construct; }
    public PlayerBackend? player_backend { get; construct; }
    public Library? library { get; construct; }
    public GLib.Settings? settings { get; construct; }
    public SessionManager? session { get; construct; }
    public SyncEngine? sync { get; construct; }
    public PeriodicSyncScheduler periodic_sync_scheduler { get; construct; }
    public IdleScanScheduler idle_scan_scheduler { get; construct; }
    public PositionClock idle_scan_clock { get; construct; }
    public PositionClock sync_clock { get; construct; }

    private CatalogView catalog_view;
    private FilterDialog? filter_dialog = null;
    private GLib.Cancellable? filter_metadata_cancellable = null;
    private uint filter_metadata_generation = 0;
    private SearchDialog? active_search_dialog = null;
    private PreferencesWindow? active_preferences_dialog = null;
    private ulong[] search_dialog_handlers = {};
    private uint _quick_play_generation = 0;
    private GLib.Cancellable? quick_play_cancellable = null;
    public uint quick_play_generation { get { return _quick_play_generation; } }
    private TagsView? tags_view = null;
    private GenresView? genres_view = null;
    private FranchisesView? franchises_view = null;
    private ProfileView? profile_view = null;
    private TagReleasesView? profile_tag_view = null;
    private AuthRows? auth_rows = null;
    private Adw.ActionRow? auth_row = null;
    private Adw.ActionRow? narrow_auth_row = null;
    private Gtk.ListBox? narrow_auth_list = null;
    private ulong[] session_handlers = {};
    private ulong[] sync_handlers = {};
    private double last_sync_error_toast_at = -1.0;
    private ulong close_handler = 0;
    private ulong narrow_auth_handler = 0;
    [CCode (cheader_filename = "gio/gsettings.h")]
    private delegate void NavbarChangedFunc ();
    [CCode (cheader_filename = "gobject/gsignal.h", cname = "g_signal_connect_data")]
    private static extern ulong g_signal_connect_data (
        GLib.Object instance, string detailed_signal,
        NavbarChangedFunc closure, GLib.DestroyNotify? destroy_data, uint flags);
    private AuthDialog? active_auth_dialog = null;
    private Adw.AlertDialog? active_merge_dialog = null;
    private bool merge_counts_pending = false;
    private bool session_pull_pending;
    private uint merge_generation = 0;
    private SessionRestorer? restorer;
    private bool periodic_sync_active = false;
    private uint periodic_sync_generation = 0;
    private bool periodic_sync_disposed = false;
    private bool idle_scan_active = false;
    private bool idle_scan_running = false;
    private string[] sidebar_tab_ids = {};
    private string[] narrow_tab_ids = {};
    private Gtk.Button[] narrow_tab_buttons = {};
    private ulong[] navbar_handlers = {};
    private ulong tags_mode_handler = 0;
    private Gtk.GestureClick? drag_handle_gesture = null;
    private Adw.Banner? storage_banner = null;
    private ulong warning_handler = 0;
    private ulong suggest_handler = 0;
    private string[] shown_suggestions = {};
    private int pending_warnings = 0;
    private bool suppress_sidebar_callback = false;
    private bool narrow = false;
    private Kitsune.PlayerView? active_player_view = null;
    private WatchingNavigation? watching;
    private Kitsune.PlayerBackend? active_player = null;
    private bool close_flush_running = false;
    private AdultContentPolicy? adult_policy = null;
    internal AdultContentPolicy? poster_policy { get { return adult_policy; } }
    private ulong adult_policy_handler = 0;
    private ulong adult_settings_handler = 0;
    private uint adult_settings_idle = 0;
    private bool adult_warning_disabled = false;

    public Window (ApiClient client, ImageLoader image_loader,
                   Library? library = null, GLib.Settings? settings = null,
                   SessionManager? session = null, SyncEngine? sync = null,
                   ImageLoader? preview_image_loader = null,
                   PlayerBackend? player_backend = null,
                   PeriodicSyncScheduler? periodic_scheduler = null,
                   IdleScanScheduler? idle_scheduler = null,
                   PositionClock? idle_clock = null,
                   PositionClock? sync_clock = null,
                   RealtimeTransport? realtime = null) {
        Object (client: client, image_loader: image_loader, library: library, settings: settings,
                session: session, sync: sync, preview_image_loader: preview_image_loader,
                player_backend: player_backend,
                periodic_sync_scheduler: periodic_scheduler ?? new TimeoutPeriodicSyncScheduler (),
                idle_scan_scheduler: idle_scheduler ?? new TimeoutIdleScanScheduler (),
                idle_scan_clock: idle_clock ?? new PositionClock (),
                sync_clock: sync_clock ?? new PositionClock ());
        var source = realtime ?? SoupRealtimeTransport.for_api (client.transport);
        if (source != null) {
            watching = new WatchingNavigation (nav_view, client.transport, source);
        }
    }

    construct {
        if (Kitsune.ApplicationProfile.DEVELOPMENT) {
            add_css_class ("devel");
        }
        if (settings != null) {
            adult_warning_disabled = settings.get_boolean (AdultContentPolicy.SETTINGS_KEY);
            adult_policy = new AdultContentPolicy (this, settings);
            adult_policy_handler = adult_policy.changed.connect (() => {
                adult_warning_disabled = settings.get_boolean (AdultContentPolicy.SETTINGS_KEY);
            });
            adult_settings_handler = settings.changed[AdultContentPolicy.SETTINGS_KEY].connect (() => {
                if (adult_settings_idle != 0) {
                    return;
                }
                adult_settings_idle = GLib.Idle.add (() => {
                    adult_settings_idle = 0;
                    bool current = settings.get_boolean (AdultContentPolicy.SETTINGS_KEY);
                    if (current != adult_warning_disabled) {
                        adult_warning_disabled = current;
                        adult_policy.changed ();
                    }
                    return GLib.Source.REMOVE;
                });
            });
        }
        string? width_override = GLib.Environment.get_variable ("KITSUNE_WINDOW_WIDTH");
        if (width_override != null && width_override.length > 0) {
            default_width = int.parse (width_override);
        } else if (settings != null) {
            default_width = settings.get_int ("window-width");
            default_height = settings.get_int ("window-height");
        }

        var display = get_display ();
        if (display.get_data<Gtk.CssProvider> ("kitsune-navigation-css") == null) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (NAV_CSS);
            Gtk.StyleContext.add_provider_for_display (display, provider,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            display.set_data ("kitsune-navigation-css", provider);
        }

        var search = new GLib.SimpleAction ("search", null);
        search.activate.connect (() => { on_search_clicked (); });
        add_action (search);
        var preferences = new GLib.SimpleAction ("preferences", null);
        preferences.activate.connect (() => { show_preferences (); });
        add_action (preferences);
        var shortcut_controller = new Gtk.ShortcutController ();
        shortcut_controller.scope = Gtk.ShortcutScope.MANAGED;
        shortcut_controller.add_shortcut (new Gtk.Shortcut (
            Gtk.ShortcutTrigger.parse_string ("<Control>f"),
            new Gtk.NamedAction ("win.search")
        ));
        add_controller (shortcut_controller);

        sidebar_title.title = "Kitsune";
        narrow = width_override != null && width_override.length > 0;
        auth_sidebar_list.visible = false;
        session_expired_banner.revealed = false;
        filter_btn.visible = false;
        refresh_btn.visible = true;
        back_btn.visible = false;
        narrow_back_btn.visible = false;
        wide_content_title.title = _("Catalog");
        narrow_content_title.title = _("Catalog");

        catalog_view = new CatalogView (client, image_loader, library);
        catalog_view.release_activated.connect (show_release);
        content_stack.add_named (catalog_view, "catalog");

        // Lazy discovery placeholders: the concrete views are built on the
        // first tab switch (library-backed), the labels are the fallback for
        // library-less windows.
        content_stack.add_named (new Gtk.Label (_("Genres")) { vexpand = true }, "genres");
        content_stack.add_named (new Gtk.Label (_("Franchises")) { vexpand = true }, "franchises");
        rebuild_navigation ();
        mode_btn.visible = false;
        add_tag_btn.visible = false;
        delete_tag_btn.visible = false;

        client.transport.network_error.connect (() => { offline_banner.revealed = true; });
        client.transport.network_ok.connect (() => { offline_banner.revealed = false; });
        offline_banner.revealed = client.transport.offline;
        if (settings != null) {
            string[] navbar_keys = {
                "navbar-desktop", "navbar-mobile", "navbar-sync", "navbar-sheet-style"
            };
            foreach (var key in navbar_keys) {
                navbar_handlers += g_signal_connect_data (settings, "changed::" + key,
                    on_navbar_settings_changed, null, 0x00000003);
            }
            tags_mode_handler = settings.changed["tags-view-mode"].connect (() => {
                if (tags_view != null) {
                    tags_view.set_view_mode (settings.get_string ("tags-view-mode") == "list");
                    update_mode_button ();
                }
            });
            switch_tab (sidebar_tab_ids[0]);
        }
        nav_view.pushed.connect (() => update_content_header ());
        nav_view.popped.connect (() => update_content_header ());
        nav_view.popped.connect ((page) => {
            if (page == active_player_view) {
                stop_active_player ();
            }
            var dialog = active_search_dialog;
            if (dialog != null && nav_view.visible_page.tag == "main" &&
                dialog.consume_navigation_close ()) {
                present_search_dialog (dialog);
            }
        });
        if (library != null) {
            setup_storage_banner ();
            idle_scan_active = true;
            idle_scan_scheduler.start (30, 3600, idle_scan_callback (this));
        }
        if (session != null && sync != null) {
            setup_auth_sidebar ();
            client.transport.notify["token-generation"].connect (invalidate_merge_choice);
            client.transport.network_ok.connect (resume_session_pull);
            client.transport.rate_limit_ended.connect (resume_session_pull);
            session_handlers += session.logged_in.connect (on_logged_in);
            session_handlers += session.logged_out.connect (on_logged_out);
            session_handlers += session.session_expired.connect (() => {
                invalidate_merge_choice ();
                session_expired_banner.revealed = true;
            });
            session_handlers += session.session_restored.connect (on_session_restored);
            sync_handlers += sync.sync_complete.connect (on_sync_complete);
            sync_handlers += sync.sync_error.connect (on_sync_error);
            restorer = new SessionRestorer (session, client.transport);
            restorer.restored.connect (on_session_restored);
            restore_session ();
        }
#if ANDROID
        notify["visible-dialog"].connect (() => {
            var dialog = get_visible_dialog ();
            if (dialog != null) {
                AndroidDialogs.configure (dialog);
            }
        });
#endif
        close_handler = close_request.connect (() => {
#if ANDROID
            // GDK maps Android Back to a window close request.
            var dialog = get_visible_dialog ();
            if (dialog != null) {
                dialog.close ();
                return true;
            }
            if (filter_split.show_sidebar) {
                filter_split.show_sidebar = false;
                return true;
            }
            if (narrow_sheet.open) {
                narrow_sheet.open = false;
                return true;
            }
            if (back_btn.visible) {
                on_back_clicked ();
                return true;
            }
#endif
            stop_periodic_sync ();
            restorer?.close ();
            invalidate_merge_choice ();
            if (close_flush_running) {
                return true;
            }
            close_flush_running = true;
            watching?.close ();
            stop_active_player ();
            if (settings != null && !is_maximized ()) {
                settings.set_int ("window-width", default_width);
                settings.set_int ("window-height", default_height);
            }
            if (sync == null) {
                if (session != null) { session.close (); }
                destroy ();
                return true;
            }
            sync.cancel_background ();
            sync.flush_timecodes ();
            sync.drain_quiescent.begin ((obj, res) => {
                bool flushed = sync.drain_quiescent.end (res);
                if (!flushed) {
                    GLib.warning ("Close flush incomplete; %d operation(s) remain queued",
                        sync.queue_size);
                }
                if (session != null) { session.close (); }
                sync.close ();
                destroy ();
            });
            return true;
        });
    }

    // Token loading may finish before or after the window is constructed.
    public void restore_session () {
        restorer?.start ();
    }

    private void setup_auth_sidebar () {
        // Seed the synced flag from the live session: a restored token is
        // already logged in before the window exists, so no logged_in signal
        // will fire for it.
        TagCard.synced = session.is_logged_in;
        auth_sidebar_list.visible = true;
        auth_rows = new AuthRows (image_loader);
        auth_row = auth_rows.wide_row;
        narrow_auth_row = auth_rows.narrow_row;
        auth_sidebar_list.append (auth_row);

        // Narrow: the wide sidebar is hidden, so the sheet carries the same
        // login/profile row. ActionRow only activates on real clicks inside a
        // Gtk.ListBox, so host it in a selection-free list (a row parented
        // into the plain sheet Gtk.Box is click-dead).
        var sheet_list = new Gtk.ListBox () { selection_mode = Gtk.SelectionMode.NONE };
        sheet_list.add_css_class ("navigation-sidebar");
        sheet_list.append (narrow_auth_row);
        narrow_auth_list = sheet_list;

        narrow_auth_handler = sheet_list.row_activated.connect ((row) => {
            on_narrow_auth_activated ();
        });
        auth_rows.narrow_grid_button.clicked.connect (on_narrow_auth_activated);
        update_auth_sidebar ();
        build_bottom_bar (narrow_tab_source ());
    }

    private void on_narrow_auth_activated () {
        narrow_sheet.open = false;
        if (session != null && session.is_logged_in) {
            switch_tab ("profile");
        } else {
            show_auth_dialog ();
        }
    }

    private void update_auth_sidebar () {
        if (auth_rows == null) {
            return;
        }
        User? user = null;
        if (session != null && session.is_logged_in) {
            user = session.user ?? new User () { nickname = "..." };
        }
        auth_rows.update (user, format_last_sync ());
    }

    private string format_last_sync () {
        if (sync == null || sync.last_sync <= 0 || !sync.last_sync.is_finite ()) {
            return _("Not synced yet");
        }
        var when = new GLib.DateTime.from_unix_local ((int64) sync.last_sync);
        if (when == null) {
            return _("Not synced yet");
        }
        var now = new GLib.DateTime.now_local ();
        if (when.get_year () == now.get_year () && when.get_day_of_year () == now.get_day_of_year ()) {
            return _("Synced at %s").printf (when.format ("%H:%M"));
        }
        return _("Synced %s").printf (when.format ("%b %d %H:%M"));
    }

    private void show_auth_dialog () {
        if (session == null) {
            return;
        }
        // One live dialog per window: a real sheet-row click fires both the
        // row GestureClick and the ListBox row-activated in the same event
        // cycle, and banner/sidebar requests can overlap an open dialog.
        // The second request in a cycle must not stack a duplicate.
        if (active_auth_dialog != null) {
            return;
        }
        // Fresh dialog per open: AuthDialog's cancellable is single-use and
        // stays cancelled after close.
        var dialog = new AuthDialog (session, image_loader);
        active_auth_dialog = dialog;
        dialog.closed.connect (on_auth_dialog_closed);
        dialog.present (this);
    }

    private void on_auth_dialog_closed (Adw.Dialog dialog) {
        if (active_auth_dialog == dialog) {
            active_auth_dialog = null;
        }
    }

    private void on_logged_in (User user) {
        TagCard.synced = true;
        update_auth_sidebar ();
        if (profile_view != null) {
            profile_view.update_profile (user);
        }
        if (tags_view != null) {
            tags_view.refresh ();
        }
        switch_tab ("profile");
        if (sync.last_full > 0 && !sync.awaiting_import) {
            request_session_pull ();
            return;
        }
        sync.prepare_initial_import ();
        show_merge_dialog ();
    }

    private void show_merge_dialog () {
        if (sync == null || session == null || library == null ||
            merge_counts_pending || active_merge_dialog != null) {
            return;
        }
        merge_counts_pending = true;
        request_merge_counts (this, ++merge_generation);
    }

    private static void request_merge_counts (Window owner, uint generation) {
        var window_reference = GLib.WeakRef (owner);
        var engine = owner.sync;
        engine.fetch_server_counts.begin ((obj, res) => {
            var counts = engine.fetch_server_counts.end (res);
            var window = (Window) window_reference.get ();
            if (window == null || generation != window.merge_generation || !window.session.is_logged_in) {
                return;
            }
            window.merge_counts_pending = false;
            int server_collections = 0;
            if (counts != null) {
                foreach (var count in counts.collections.get_values ()) {
                    server_collections += count;
                }
            }
            var snapshot = window.library.tags_snapshot ();
            var positions = window.library.positions.snapshot ();
            if (snapshot == null || positions == null) {
                window.add_toast (new Adw.Toast (_("Could not read the local library")));
                return;
            }
            int local_favorites = snapshot.release_ids_for_tag ("favorites").length;
            int local_collections = 0;
            string[] collection_ids = { "watching", "watched", "planned", "postponed", "abandoned" };
            foreach (var tag_id in collection_ids) {
                local_collections += snapshot.release_ids_for_tag (tag_id).length;
            }
            if ((counts == null || (counts.favorites == 0 && server_collections == 0)) &&
                !engine.awaiting_import && local_favorites == 0 && local_collections == 0 && positions.size == 0) {
                window.request_session_pull ();
                return;
            }
            string[] details = {
                _("Local: %d favorites, %d in collections").printf (local_favorites, local_collections)
            };
            if (positions.size > 0) {
                details += _("Local watch progress will also be synced.");
            }
            details += counts == null ? _("Server totals are unavailable.") :
                _("Server: %d favorites, %d in collections").printf (counts.favorites, server_collections);
            details += _("\"Keep server\" removes the local data");
            string body = string.joinv ("\n", details);
            var dialog = new Adw.AlertDialog (_("Sync data"), body);
            dialog.add_response ("cancel", _("Cancel"));
            dialog.add_response ("merge", _("Merge"));
            dialog.add_response ("local", _("Keep local"));
            dialog.add_response ("server", _("Keep server"));
            dialog.set_default_response ("merge");
            dialog.set_close_response ("cancel");
            dialog.set_response_appearance ("merge", Adw.ResponseAppearance.SUGGESTED);
            window.active_merge_dialog = dialog;
            var dialog_reference = GLib.WeakRef (dialog);
            bool responded = false;
            dialog.response.connect ((response) => {
                if (responded) {
                    return;
                }
                responded = true;
                var target = (Window) window_reference.get ();
                var current_dialog = (Adw.AlertDialog) dialog_reference.get ();
                if (target == null || current_dialog == null) {
                    return;
                }
                if (target.active_merge_dialog == current_dialog) {
                    target.active_merge_dialog = null;
                }
                if (generation != target.merge_generation || !target.session.is_logged_in) {
                    return;
                }
                MergeStrategy strategy;
                switch (response) {
                    case "merge":
                        strategy = MergeStrategy.MERGE;
                        break;
                    case "local":
                        strategy = MergeStrategy.PREFER_LOCAL;
                        break;
                    case "server":
                        strategy = MergeStrategy.RESET_TO_SERVER;
                        break;
                    default:
                        return;
                }
                target.start_initial_sync (strategy);
            });
            dialog.closed.connect (() => {
                var target = (Window) window_reference.get ();
                var current_dialog = (Adw.AlertDialog) dialog_reference.get ();
                if (target != null && current_dialog != null && target.active_merge_dialog == current_dialog) {
                    target.active_merge_dialog = null;
                }
            });
            dialog.present (window);
        });
    }

    private void invalidate_merge_choice () {
        merge_generation++;
        session_pull_pending = false;
        merge_counts_pending = false;
        var dialog = active_merge_dialog;
        active_merge_dialog = null;
        if (dialog != null) {
            dialog.close ();
        }
    }

    private void start_initial_sync (MergeStrategy strategy) {
        if (sync == null || session == null || !session.is_logged_in) {
            return;
        }
        var engine = sync;
        engine.initial_sync.begin (strategy, null, (obj, res) => {
            engine.initial_sync.end (res);
        });
    }

    private void on_session_restored () {
        session_expired_banner.revealed = false;
        TagCard.synced = true;
        update_auth_sidebar ();
        if (profile_view != null) {
            profile_view.update_profile (session.user);
        }
        if (tags_view != null) {
            tags_view.refresh ();
        }
        if (sync.awaiting_import) {
            show_merge_dialog ();
            return;
        }
        request_session_pull ();
    }

    // A rate limit or connection failure while fetching server counts can
    // prevent the first pull from starting. No sync_complete signal or
    // periodic timer exists yet. Resume only this automatic read, never a
    // destructive choice or a cancelled guest import.
    private void request_session_pull () {
        session_pull_pending = true;
        resume_session_pull ();
    }

    private void resume_session_pull () {
        if (!session_pull_pending || close_flush_running || periodic_sync_disposed ||
            session.user == null || session.is_expired || client.transport.account_pending ||
            client.transport.offline || client.transport.retry_after_seconds > 0 ||
            sync.awaiting_import || sync.is_syncing) {
            return;
        }
        session_pull_pending = false;
        sync.pull_from_server.begin ();
    }

    private void start_periodic_sync () {
        if (close_flush_running || periodic_sync_active || periodic_sync_disposed || session == null || sync == null ||
            !session.is_logged_in) {
            return;
        }
        periodic_sync_active = true;
        periodic_sync_scheduler.start (periodic_sync_callback (this, ++periodic_sync_generation));
    }

    private static PeriodicSyncCallback periodic_sync_callback (Window owner, uint generation) {
        var reference = GLib.WeakRef (owner);
        return () => {
            var window = reference.get () as Window;
            if (window == null || window.periodic_sync_disposed || generation != window.periodic_sync_generation ||
                window.session == null || !window.session.is_logged_in) {
                return GLib.Source.REMOVE;
            }
            var engine = window.sync;
            if (!engine.is_syncing && !window.merge_counts_pending && window.active_merge_dialog == null &&
                !engine.awaiting_import) {
                engine.pull_from_server.begin ((obj, res) => {
                    engine.pull_from_server.end (res);
                });
            }
            return GLib.Source.CONTINUE;
        };
    }

    private void stop_periodic_sync () {
        periodic_sync_generation++;
        if (!periodic_sync_active) {
            return;
        }
        periodic_sync_active = false;
        periodic_sync_scheduler.stop ();
    }

    private static IdleScanCallback idle_scan_callback (Window owner) {
        var reference = GLib.WeakRef (owner);
        return (initial) => {
            var window = reference.get () as Window;
            return window != null && window.auto_collections_tick (initial);
        };
    }

    private bool auto_collections_tick (bool initial) {
        if (periodic_sync_disposed) {
            return GLib.Source.REMOVE;
        }
        if (!idle_scan_running && settings != null &&
            !settings.get_boolean ("auto-collections-idle-scan")) {
            return initial ? GLib.Source.REMOVE : GLib.Source.CONTINUE;
        }
        if (!idle_scan_running) {
            idle_scan_running = true;
            library.run_idle_scan (idle_scan_clock.now ());
            idle_scan_running = false;
        }
        return initial ? GLib.Source.REMOVE : GLib.Source.CONTINUE;
    }

    private void stop_idle_scans () {
        if (!idle_scan_active) {
            return;
        }
        idle_scan_active = false;
        idle_scan_scheduler.stop ();
    }

    private void on_logged_out () {
        stop_periodic_sync ();
        restorer?.close ();
        invalidate_merge_choice ();
        session_expired_banner.revealed = false;
        TagCard.synced = false;
        update_auth_sidebar ();
        if (profile_view != null) {
            profile_view.update_profile (null);
        }
        if (tags_view != null) {
            tags_view.refresh ();
        }
        if (content_stack.visible_child_name == "profile") {
            switch_tab ("catalog");
        }
    }

    private void on_sync_complete (bool success) {
        resume_session_pull ();
        start_periodic_sync ();
        update_auth_sidebar ();
        if (success && tags_view != null) {
            tags_view.refresh ();
        }
        // SyncEngine schedules ready operations once per completed pull.
    }

    private void on_sync_error (string kind, int release_id, string error) {
        double now = sync_clock.now ();
        if (last_sync_error_toast_at >= 0 && now - last_sync_error_toast_at < 5.0) {
            return;
        }
        last_sync_error_toast_at = now;
        add_toast (new Adw.Toast (_("Failed to sync your change with the server")) { timeout = 4 });
    }

    private void ensure_profile_view () {
        if (profile_view != null || session == null || sync == null || library == null) {
            return;
        }
        profile_view = new ProfileView (session, sync, library, image_loader);
        profile_view.navigate_tag.connect (navigate_profile_tag);
        profile_view.import_requested.connect (show_merge_dialog);
        content_stack.add_named (profile_view, "profile");
        profile_view.set_narrow (narrow);
        if (session.user != null) {
            profile_view.update_profile (session.user);
        }
    }

    private void on_navbar_settings_changed () {
        rebuild_navigation ();
    }

    private void rebuild_navigation () {
        string active = content_stack.visible_child_name;
        clear_children (sidebar_list);
        sidebar_tab_ids = NavbarRegistry.visible_tabs (settings, false);
        if (sidebar_tab_ids.length == 0) {
            sidebar_tab_ids = NavbarRegistry.clone_all ();
        }
        string[] all_narrow_tab_ids = NavbarRegistry.visible_tabs (settings, true);
        if (all_narrow_tab_ids.length == 0) {
            all_narrow_tab_ids = NavbarRegistry.clone_all ();
        }
        foreach (var tab_id in sidebar_tab_ids) {
            var row = new Adw.ActionRow () {
                title = NavbarRegistry.label_for (tab_id),
                icon_name = NavbarRegistry.icon_for (tab_id),
                activatable = true
            };
            sidebar_list.append (row);
        }
        suppress_sidebar_callback = true;
        Gtk.ListBoxRow? selected = null;
        for (uint index = 0; index < sidebar_tab_ids.length; index++) {
            if (sidebar_tab_ids[index] == active) {
                selected = sidebar_list.get_row_at_index ((int) index);
                break;
            }
        }

        sidebar_list.select_row (selected ?? sidebar_list.get_row_at_index (0));
        suppress_sidebar_callback = false;













        build_bottom_bar (all_narrow_tab_ids);
        string[] active_ids = narrow ? all_narrow_tab_ids : sidebar_tab_ids;
        if (active == null || !contains_id (active_ids, active)) {
            switch_tab (active_ids[0]);
        }
    }

    private string[] narrow_tab_source () {
        var ids = NavbarRegistry.visible_tabs (settings, true);
        return ids.length == 0 ? NavbarRegistry.clone_all () : ids;
    }

    private void append_narrow_auth_list (bool grid_style) {
        if (narrow_auth_list == null || auth_rows == null) {
            return;
        }
        if (grid_style) {
            narrow_sheet_box.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL) {
                margin_start = 12,
                margin_end = 12
            });
            var flow = make_sheet_flow ();
            flow.append (auth_rows.narrow_grid_button);
            narrow_sheet_box.append (flow);
        } else {
            narrow_sheet_box.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL) {
                margin_top = 4,
                margin_bottom = 4
            });
            narrow_sheet_box.append (narrow_auth_list);
        }
    }

    private Gtk.FlowBox make_sheet_flow () {
        var flow = new Gtk.FlowBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            homogeneous = true,
            max_children_per_line = 4,
            min_children_per_line = 3,
            row_spacing = 8,
            column_spacing = 8,
            margin_top = 12,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12
        };
        flow.add_css_class ("sheet-grid");
        return flow;
    }

    private Gtk.Button make_sheet_button (string title, string icon_name) {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER
        };
        box.append (new Gtk.Image.from_icon_name (icon_name));
        box.append (new Gtk.Label (title) { css_classes = { "caption" } });
        return new Gtk.Button () {
            css_classes = { "flat", "sheet-grid-item" },
            child = box
        };
    }

    private void build_bottom_bar (string[] all_narrow_tab_ids) {
        clear_children (narrow_tabs_box);
        clear_children (narrow_sheet_box);
        narrow_tab_ids = {};
        narrow_tab_buttons = {};
        foreach (var tab_id in all_narrow_tab_ids) {
            if (narrow_tab_ids.length >= 3) {
                break;
            }
            var button = new Gtk.Button () { css_classes = { "flat", "nav-tab" } };
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) { halign = Gtk.Align.CENTER };
            box.append (new Gtk.Image.from_icon_name (NavbarRegistry.icon_for (tab_id)));
            box.append (new Gtk.Label (tab_id == "tags" ? _("Favorites") : NavbarRegistry.label_for (tab_id)) {
                css_classes = { "caption" }
            });
            button.child = box;
            button.set_data<string> ("kitsune-tab", tab_id);
            button.clicked.connect (on_tab_clicked);
            narrow_tabs_box.append (button);
            narrow_tab_ids += tab_id;
            narrow_tab_buttons += button;
        }

        narrow_drag_handle.visible = true;
        var sheet_handle = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            halign = Gtk.Align.CENTER,
            margin_top = 8,
            margin_bottom = 4
        };
        var pill = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            width_request = 32,
            height_request = 4,
            valign = Gtk.Align.CENTER,
            css_classes = { "drag-handle-pill" }
        };
        sheet_handle.append (pill);
        var close_gesture = new Gtk.GestureClick ();
        close_gesture.released.connect (() => { narrow_sheet.open = false; });
        sheet_handle.add_controller (close_gesture);
        narrow_sheet_box.append (sheet_handle);

        bool grid_style = settings == null || settings.get_string ("navbar-sheet-style") != "list";
        if (grid_style) {
            var flow = make_sheet_flow ();
            foreach (var tab_id in all_narrow_tab_ids) {
                var button = make_sheet_button (tab_id == "tags" ? _("Favorites") : NavbarRegistry.label_for (tab_id),
                    NavbarRegistry.icon_for (tab_id));
                button.set_data<string> ("kitsune-tab", tab_id);
                button.clicked.connect (on_sheet_tab_clicked);
                flow.append (button);
            }
            narrow_sheet_box.append (flow);
        } else {
            var list = new Gtk.ListBox () { selection_mode = Gtk.SelectionMode.NONE };
            list.add_css_class ("navigation-sidebar");
            foreach (var tab_id in all_narrow_tab_ids) {
                var row = new Adw.ActionRow () {
                    title = tab_id == "tags" ? _("Favorites") : NavbarRegistry.label_for (tab_id),
                    icon_name = NavbarRegistry.icon_for (tab_id),
                    activatable = true
                };
                list.append (row);
                row.set_data<string> ("kitsune-tab", tab_id);
                row.activated.connect (on_sheet_tab_clicked);
            }
            narrow_sheet_box.append (list);
        }
        append_narrow_auth_list (grid_style);
        append_sheet_menu (grid_style);
        if (drag_handle_gesture != null) {
            narrow_drag_handle.remove_controller (drag_handle_gesture);
        }
        drag_handle_gesture = new Gtk.GestureClick ();
        drag_handle_gesture.released.connect (() => { narrow_sheet.open = true; });
        narrow_drag_handle.add_controller (drag_handle_gesture);
    }

    private void on_tab_clicked (Gtk.Widget tab) {
        switch_tab (tab.get_data<string> ("kitsune-tab"));
    }

    private void on_sheet_tab_clicked (Gtk.Widget tab) {
        narrow_sheet.open = false;
        on_tab_clicked (tab);
    }

    private void append_sheet_menu (bool grid_style) {
        if (grid_style) {
            narrow_sheet_box.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL) {
                margin_start = 12,
                margin_end = 12
            });
            var menu = make_sheet_flow ();
            var preferences = make_sheet_button (_("Preferences"), "preferences-system-symbolic");
            preferences.clicked.connect (() => {
                narrow_sheet.open = false;
                show_preferences ();
            });
            menu.append (preferences);
            var about = make_sheet_button (_("About Kitsune"), "help-about-symbolic");
            about.clicked.connect (() => {
                narrow_sheet.open = false;
                if (application != null) {
                    application.activate_action ("about", null);
                }
            });
            menu.append (about);
            narrow_sheet_box.append (menu);
            return;
        }

        narrow_sheet_box.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL) {
            margin_top = 4,
            margin_bottom = 4
        });
        var menu = new Gtk.ListBox () { selection_mode = Gtk.SelectionMode.NONE };
        menu.add_css_class ("navigation-sidebar");
        var preferences = new Adw.ActionRow () {
            title = _("Preferences"),
            icon_name = "preferences-system-symbolic",
            activatable = true
        };
        preferences.activated.connect (() => {
            narrow_sheet.open = false;
            show_preferences ();
        });
        menu.append (preferences);
        var about = new Adw.ActionRow () {
            title = _("About Kitsune"),
            icon_name = "help-about-symbolic",
            activatable = true
        };
        about.activated.connect (() => {
            narrow_sheet.open = false;
            if (application != null) {
                application.activate_action ("about", null);
            }
        });
        menu.append (about);
        narrow_sheet_box.append (menu);
    }

    private static void clear_children (Gtk.Widget container) {
        var box = container as Gtk.Box;
        var list = container as Gtk.ListBox;
        var child = container.get_first_child ();
        while (child != null) {
            var next = child.get_next_sibling ();
            if (box != null) {
                box.remove (child);
            } else if (list != null) {
                list.remove (child);
            }
            child = next;
        }
    }

    private static bool contains_id (string[] ids, string? id) {
        if (id == null) {
            return false;
        }
        foreach (var candidate in ids) {
            if (candidate == id) {
                return true;
            }
        }
        return false;
    }

    private void ensure_tags_view () {
        if (tags_view != null || library == null) {
            return;
        }
        tags_view = new TagsView (library, client, image_loader);
        tags_view.release_activated.connect (show_release);
        tags_view.navigation_changed.connect (() => { update_content_header (); });
        tags_view.set_narrow (narrow);
        if (settings != null) {
            tags_view.set_view_mode (settings.get_string ("tags-view-mode") == "list");
        }
        content_stack.add_named (tags_view, "tags");
    }

    private void ensure_genres_view () {
        if (genres_view != null || library == null) {
            return;
        }
        genres_view = new GenresView (client, image_loader, library);
        genres_view.release_activated.connect (show_release);
        genres_view.navigation_changed.connect (() => { update_content_header (); });
        genres_view.set_narrow (narrow);
        content_stack.remove (content_stack.get_child_by_name ("genres"));
        content_stack.add_named (genres_view, "genres");
    }

    private void ensure_franchises_view () {
        if (franchises_view != null || library == null) {
            return;
        }
        franchises_view = new FranchisesView (client, image_loader, library);
        franchises_view.release_activated.connect (show_release);
        franchises_view.navigation_changed.connect (() => { update_content_header (); });
        franchises_view.set_narrow (narrow);
        content_stack.remove (content_stack.get_child_by_name ("franchises"));
        content_stack.add_named (franchises_view, "franchises");
    }

    private void switch_tab (string name) {
        filter_split.show_sidebar = false;
        nav_view.pop_to_tag ("main");
        clear_profile_tag ();
        if (tags_view != null && tags_view.in_releases) {
            tags_view.go_back ();
        }
        if (genres_view != null && genres_view.in_releases) {
            genres_view.go_back ();
        }
        if (franchises_view != null && franchises_view.in_releases) {
            franchises_view.go_back ();
        }
        if (name == "tags") {
            ensure_tags_view ();
            tags_view.refresh ();
            update_mode_button ();
        } else if (name == "genres") {
            ensure_genres_view ();
        } else if (name == "franchises") {
            ensure_franchises_view ();
        } else if (name == "profile") {
            ensure_profile_view ();
            if (profile_view == null) {
                return;
            }
            profile_view.refresh_counts ();
        }
        content_stack.visible_child_name = name;
        sync_sidebar_selection (name);
        update_content_header ();
        update_nav_tabs (name);
    }

    private void sync_sidebar_selection (string name) {
        suppress_sidebar_callback = true;
        if (name == "profile") {
            if (auth_row != null) {
                auth_sidebar_list.select_row (auth_row);
            }
            sidebar_list.unselect_all ();
        } else {
            int index = 0;
            foreach (var tab_id in sidebar_tab_ids) {
                if (tab_id == name) {
                    sidebar_list.select_row (sidebar_list.get_row_at_index (index));
                    break;
                }
                index++;
            }
            auth_sidebar_list.unselect_all ();
        }
        suppress_sidebar_callback = false;
    }

    private void update_nav_tabs (string active) {
        for (int index = 0; index < narrow_tab_buttons.length; index++) {
            if (narrow_tab_ids[index] == active) {
                narrow_tab_buttons[index].add_css_class ("nav-tab-active");
            } else {
                narrow_tab_buttons[index].remove_css_class ("nav-tab-active");
            }
        }
    }

    private TagReleasesView? pushed_tag_releases_view () {
        if (nav_view.visible_page.tag == "main") {
            return null;
        }
        var toolbar = nav_view.visible_page.child as Adw.ToolbarView;
        return toolbar == null ? null : toolbar.content as TagReleasesView;
    }

    private void update_content_header () {
        string tab = content_stack.visible_child_name;
        bool at_main = nav_view.visible_page.tag == "main";
        bool tags_in_releases = tab == "tags" && tags_view != null && tags_view.in_releases;
        bool genres_in_releases = tab == "genres" && genres_view != null && genres_view.in_releases;
        bool franchises_in_releases = tab == "franchises" && franchises_view != null && franchises_view.in_releases;
        bool profile_in_releases = at_main && tab == "profile-tag" && profile_tag_view != null;
        string title = tab == "tags" ? _("Favorites and Tags") : _("Catalog");
        if (tab == "profile") {
            title = _("Profile");
        } else if (tab == "genres") {
            title = _("Genres");
        } else if (tab == "franchises") {
            title = _("Franchises");
        }
        if (at_main && tags_in_releases) {
            title = tags_view.current_tag_name;
        }
        if (at_main && genres_in_releases) {
            title = genres_view.current_item_name;
        }
        if (at_main && franchises_in_releases) {
            title = franchises_view.current_item_name;
        }
        if (profile_in_releases) {
            title = TagStyle.display_name (profile_tag_view.tag);
        }
        var pushed_tag_page = pushed_tag_releases_view ();
        if (pushed_tag_page != null) {
            title = TagStyle.display_name (pushed_tag_page.tag);
        }
        wide_content_title.title = title;
        narrow_content_title.title = title;
        back_btn.visible = !at_main || tags_in_releases || genres_in_releases || franchises_in_releases
            || profile_in_releases;
        narrow_back_btn.visible = back_btn.visible;
        filter_btn.visible = tab == "catalog";
        refresh_btn.visible = tab == "catalog" || tab == "genres" || tab == "franchises"
            || pushed_tag_page != null || profile_in_releases;
        mode_btn.visible = at_main && tab == "tags" && tags_view != null && !tags_in_releases;
        if (mode_btn.visible) {
            update_mode_button ();
        }
        add_tag_btn.visible = at_main && tab == "tags" && tags_view != null && !tags_in_releases && library != null;
        delete_tag_btn.visible = at_main && tags_in_releases
            && tags_view.current_tag != null && !tags_view.current_tag.builtin;
    }

    private static void connect_preferences_dialog (Window owner, PreferencesWindow dialog) {
        var owner_reference = GLib.WeakRef (owner);
        var dialog_reference = GLib.WeakRef (dialog);
        dialog.toast_requested.connect ((toast) => {
            var target = (Window?) owner_reference.get ();
            if (target != null) {
                target.add_toast (toast);
            }
        });
        dialog.closed.connect (() => {
            var target = (Window?) owner_reference.get ();
            var closed = (PreferencesWindow?) dialog_reference.get ();
            if (target != null && target.active_preferences_dialog == closed) {
                target.active_preferences_dialog = null;
            }
        });
    }

    public void show_preferences () {
        if (settings == null || library == null) {
            return;
        }
        if (active_preferences_dialog == null) {
            var dialog = new PreferencesWindow (settings, library, image_loader,
                preview_image_loader ?? image_loader, sync);
            active_preferences_dialog = dialog;
            connect_preferences_dialog (this, dialog);
        }
        active_preferences_dialog.present (this);
    }

    private static void request_release_access (Window owner, Release release,
                                                Episode? episode, bool show_release) {
        var reference = GLib.WeakRef (owner);
        AdultAccessCallback open = () => {
            var window = reference.get () as Window;
            if (window == null || window.close_flush_running) {
                return;
            }
            if (show_release) {
                window.do_show_release (release);
            }
            if (episode != null) {
                window.do_play_episode (release, episode);
            }
        };
        if (owner.adult_policy != null) {
            owner.adult_policy.with_release_access (release, (owned) open);
        } else {
            open ();
        }
    }

    public void play_episode (Kitsune.Release release, Kitsune.Episode episode) {
        request_release_access (this, release, episode, false);
    }

    private void do_play_episode (Kitsune.Release release, Kitsune.Episode episode) {
        if (settings == null) { return; }
#if ANDROID
        if (!android_player_open) { play_android.begin (release, episode); }
#else
        var view = new Kitsune.PlayerView (release, episode, library, sync, settings, player_backend);
        view.toast_requested.connect (add_toast);
        active_player_view = view;
        active_player = view.player_backend;
        nav_view.push (view);
#endif
    }

#if ANDROID
    private bool android_player_open;

    [CCode (cname = "kitsune_android_play_async", finish_name = "kitsune_android_play_finish",
            cheader_filename = "player.h")]
    private static extern async int launch_player (Gdk.Surface surface, string url, int seconds)
        throws GLib.Error;

    private async void play_android (Release release, Episode episode) {
        string? url = episode.hls_url (settings.get_string ("preferred-quality"));
        var surface = get_surface ();
        if (url == null || surface == null) {
            add_toast (new Adw.Toast (_("No playable stream for this episode")));
            return;
        }

        uint64 epoch = sync != null ? sync.epoch : 0;
        int uid = sync != null ? sync.current_uid () : 0;
        double saved = library != null ? library.positions.get_position (release.id, episode.ordinal) : 0;
        int result;
        android_player_open = true;
        try {
            result = yield launch_player (surface, url, saved > 5 && saved < int.MAX / 1000 ? (int) saved : 0);
        } catch (GLib.Error e) {
            result = -2;
        } finally {
            android_player_open = false;
        }
        if (result < -1) {
            add_toast (new Adw.Toast (_("Playback error: %s").printf (_("No playable stream for this episode"))));
            return;
        }
        if (library == null || (sync != null && sync.late_completion (epoch, uid))) {
            return;
        }
        if (result == -1 || (episode.duration > 0 && WatchPositions.is_completed (result, episode.duration))) {
            library.mark_completed (release.id, episode.ordinal, episode.id, release);
        } else if (result > 5) {
            double current = library.positions.get_position (release.id, episode.ordinal);
            if (current == saved || (current != -1 && current < result)) {
                library.save_position (release.id, episode.ordinal, result, episode.id, release);
            }
        }
        if (sync != null && result != 0) { sync.flush_timecodes (release.id); }
    }
#endif

    private void stop_active_player () {
        if (active_player == null) { return; }
        var view = active_player_view;
        active_player_view = null;
        if (view != null) { view.save_position_now (); }
        var player = active_player;
        active_player = null;
        player.cleanup ();
    }

    public void show_release (Release release) {
        request_release_access (this, release, null, true);
    }

    private void do_show_release (Release release) {
        var view = new ReleaseView (release, client, image_loader, library,
            settings, preview_image_loader ?? image_loader, null, null, null, adult_policy);
        view.episode_activated.connect (play_episode);
        view.related_activated.connect (show_release);
        view.genre_activated.connect (show_search_genre);
        view.home_requested.connect (() => {
            nav_view.pop_to_tag ("main");
            update_content_header ();
        });
        view.tag_pill_clicked.connect (navigate_to_tag);
        view.toast_requested.connect (add_toast);
        connect_release_login (view, this);
        nav_view.push (view);
    }

    private static void connect_release_login (ReleaseView view, Window window) {
        var weak_window = GLib.WeakRef (window);
        view.login_requested.connect (() => {
            var target = weak_window.get () as Window;
            if (target != null) {
                target.show_auth_dialog ();
            }
        });
    }

    public void show_release_and_play (Release release, Episode episode) {
        request_release_access (this, release, episode, true);
    }

    private void show_search_release (ReleaseMeta meta) {
        var release = new Release ();
        release.id = meta.id;
        release.name = meta.name;
        release.description = meta.description;
        release.poster_preview = meta.poster_preview;
        release.type = meta.type;
        release.year = meta.year;
        release.is_adult = meta.is_adult;
        release.episodes_total = meta.episodes_total;
        release.is_ongoing = meta.is_ongoing;
        show_release (release);
    }

    private void show_search_genre (Genre genre) {
        var view = new GenreReleasesView (genre, client, image_loader);
        view.release_activated.connect (show_release);
        view.set_narrow (narrow);
        nav_view.push (make_nav_page (view, genre.name));
    }

    private void show_search_franchise (Franchise franchise) {
        var view = new FranchiseReleasesView (franchise, client, image_loader);
        view.release_activated.connect (show_release);
        view.set_narrow (narrow);
        nav_view.push (make_nav_page (view, franchise.name));
    }

    private Adw.NavigationPage make_nav_page (Gtk.Widget content, string title) {
        var toolbar = new Adw.ToolbarView () {
            content = content,
            top_bar_style = Adw.ToolbarStyle.FLAT
        };
        toolbar.add_top_bar (make_nav_header ());
        return new Adw.NavigationPage (toolbar, title);
    }

    private Gtk.Widget make_nav_header () {
        var header = new Adw.HeaderBar ();
        var home = new Gtk.Button.from_icon_name ("net.armatik.Kitsune.home-symbolic") {
            tooltip_text = _("Home")
        };
        home.clicked.connect (() => { go_home (); });
        header.pack_start (home);
        return header;
    }

    private void go_home () {
        nav_view.pop_to_tag ("main");
        update_content_header ();
    }

    private void invalidate_quick_play () {
        _quick_play_generation++;
        if (quick_play_cancellable != null) {
            quick_play_cancellable.cancel ();
            quick_play_cancellable = null;
        }
    }

    private async void resolve_quick_play (ReleaseMeta meta, double ordinal) {
        invalidate_quick_play ();
        uint generation = _quick_play_generation;
        var cancellable = new GLib.Cancellable ();
        quick_play_cancellable = cancellable;
        var dialog = active_search_dialog;
        if (library == null) {
            if (dialog != null) {
                dialog.show_quick_play_error ();
            }
            return;
        }

        try {
            uint64 cache_generation = library.release_cache.generation;
            var raw = yield library.release_cache.get_async (meta.id, cancellable);
            if (generation != _quick_play_generation || cancellable.is_cancelled ()) {
                return;
            }
            if (raw == null) {
                var document = yield client.get_release_document (meta.id.to_string (), cancellable);
                raw = document.root;
                if (generation != _quick_play_generation || cancellable.is_cancelled ()) {
                    return;
                }
                try {
                    if (cache_generation == library.release_cache.generation) {
                        yield library.release_cache.save_async (meta.id, document, cancellable);
                    }
                } catch (Error error) {
                    if (cancellable.is_cancelled ()) {
                        return;
                    }
                }
            }
            var release = new Release.from_json (raw);
            if (release.id != meta.id) {
                throw new ApiError.DECODE ("Unexpected quick play release");
            }
            Episode? selected = null;
            foreach (var episode in release.episodes) {
                if (episode.ordinal == ordinal) {
                    selected = episode;
                    break;
                }
            }
            if (generation != _quick_play_generation || cancellable.is_cancelled ()) {
                return;
            }
            quick_play_cancellable = null;
            if (selected == null || dialog == null || dialog != active_search_dialog) {
                if (dialog != null && dialog == active_search_dialog) {
                    dialog.show_quick_play_error ();
                }
                return;
            }
            dialog.close_for_navigation ();
            show_release_and_play (release, selected);
        } catch (GLib.Error error) {
            if (generation != _quick_play_generation || cancellable.is_cancelled () ||
                (error is ApiError && error.code == ApiError.CANCELLED) ||
                error.matches (GLib.IOError.quark (), GLib.IOError.CANCELLED)) {
                return;
            }
            if (quick_play_cancellable == cancellable) {
                quick_play_cancellable = null;
            }
            if (dialog != null && dialog == active_search_dialog) {
                dialog.show_quick_play_error ();
            }
        }
    }

    private void navigate_to_tag (Tag tag) {
        if (library == null) {
            return;
        }
        var releases_view = new TagReleasesView (tag, library, client, image_loader);
        releases_view.release_activated.connect (show_release);
        releases_view.set_narrow (narrow);
        nav_view.push (make_nav_page (releases_view, TagStyle.display_name (tag)));
    }

    private void navigate_profile_tag (Tag tag) {
        if (library == null) {
            return;
        }
        clear_profile_tag ();
        profile_tag_view = new TagReleasesView (tag, library, client, image_loader);
        profile_tag_view.release_activated.connect (show_release);
        profile_tag_view.set_narrow (narrow);
        content_stack.add_named (profile_tag_view, "profile-tag");
        content_stack.visible_child_name = "profile-tag";
        update_content_header ();
        update_nav_tabs ("profile");
    }

    private void clear_profile_tag () {
        if (profile_tag_view != null) {
            content_stack.remove (profile_tag_view);
            profile_tag_view = null;
        }
    }

    public signal void toast_shown (Adw.Toast toast);

    public void add_toast (Adw.Toast toast) {
        toast_shown (toast);
        toast_overlay.add_toast (toast);
    }

    private void setup_storage_banner () {
        storage_banner = new Adw.Banner ("") { revealed = false, button_label = _("Recover") };
        storage_banner.button_clicked.connect (on_storage_recover_clicked);
        var box = nav_view.get_parent () as Gtk.Box;
        box.insert_child_after (storage_banner, nav_view);
        warning_handler = connect_storage_warning (library, this);
        suggest_handler = connect_collection_suggested (library, this);
        library.refresh_status ();
        if (library.writes_blocked && !storage_banner.revealed) {
            storage_banner.title = _("Library storage is read-only");
            storage_banner.revealed = true;
        }
        if (sync != null) {
            var queue_state = sync.queue_status ();
            if (queue_state.warning != null) {
                pending_warnings++;
                storage_banner.title = queue_state.warning;
                storage_banner.revealed = true;
            } else if (queue_state.sync_blocked) {
                storage_banner.title = _("Pending queue is read-only");
                storage_banner.revealed = true;
            }
        }
    }

    private static ulong connect_storage_warning (Library library, Window window) {
        var weak_window = GLib.WeakRef (window);
        return library.storage_warning.connect ((warning) => {
            var target = weak_window.get () as Window;
            if (target != null) {
                target.pending_warnings++;
                target.storage_banner.title = warning;
                target.storage_banner.revealed = true;
            }
        });
    }

    private static ulong connect_collection_suggested (Library library, Window window) {
        var weak_window = GLib.WeakRef (window);
        return library.collection_suggested.connect ((action) => {
            var target = weak_window.get () as Window;
            if (target != null) {
                target.show_collection_suggestion (action);
            }
        });
    }

    private void on_storage_recover_clicked () {
        ConfirmationDialog.confirm_for_account (this, session,
            _("Reset Library Storage?"),
            _("Corrupted library files were preserved as .corrupt backups. Resetting starts with empty favorites, watch progress, and pending sync operations, and rebuilds the episode index. Unknown future versions are left untouched. This cannot be undone."), () => {
                bool failed = false;
                try {
                    if (!library.tags_store.load_store ().can_write) {
                        library.recover_tags ();
                    }
                } catch (GLib.Error error) {
                    failed = true;
                    GLib.warning ("Tag storage recovery failed (%s:%d)", error.domain.to_string (), error.code);
                }
                try {
                    if (!library.positions.load ().can_write) {
                        library.recover_positions ();
                    }
                } catch (GLib.Error error) {
                    failed = true;
                    GLib.warning ("Watch-position recovery failed (%s:%d)", error.domain.to_string (), error.code);
                }
                try {
                    if (library.episode_index.load_store ().status == StorageStatus.CORRUPT) {
                        library.recover_episode_index ();
                    }
                } catch (GLib.Error error) {
                    failed = true;
                    GLib.warning ("Episode-index recovery failed (%s:%d)", error.domain.to_string (), error.code);
                }
                try {
                    if (sync != null && sync.queue_status ().status == StorageStatus.CORRUPT) {
                        sync.recover_queue ();
                    }
                } catch (GLib.Error error) {
                    failed = true;
                    GLib.warning ("Pending-queue recovery failed (%s:%d)", error.domain.to_string (), error.code);
                }
                pending_warnings = 0;
                library.refresh_status ();
                bool queue_blocked = sync != null && sync.queue_status ().sync_blocked;
                if (!failed && pending_warnings == 0 && !library.writes_blocked && !queue_blocked) {
                    storage_banner.revealed = false;
                }
                if (failed) {
                    add_toast (new Adw.Toast (_("Recovery failed; the storage warning stays visible")));
                }
                if (tags_view != null) {
                    tags_view.refresh ();
                }
            });
    }

    private void show_collection_suggestion (CollectionAction action) {
        string key = "%d:%s".printf (action.release_id, action.to_tag);
        foreach (var shown in shown_suggestions) {
            if (shown == key) {
                return;
            }
        }
        shown_suggestions += key;
        string target = TagStyle.collection_name (action.to_tag);
        string title = "";
        var meta = library.search_index.get_release_meta (action.release_id);
        if (meta != null) {
            title = meta.name.main;
        }
        string text = title.length > 0
            ? _("«%s» — move to %s?").printf (title, target)
            : _("Move to %s?").printf (target);
        var toast = new Adw.Toast (text) { button_label = _("Move"), timeout = 15 };
        uint64 generation = client.transport.token_generation;
        toast.button_clicked.connect (() => {
            if (generation != client.transport.token_generation || !library.writer.allows_synced_writes ()) {
                return;
            }
            library.apply_collection_action (action);
        });
        add_toast (toast);
    }

    [GtkCallback]
    private void on_retry () {
        if (client.transport.offline) {
            client.transport.probe.begin ();
        }
        var release_view = nav_view.visible_page as ReleaseView;
        if (release_view != null) {
            release_view.retry ();
            return;
        }
        if (nav_view.visible_page.tag == "main" && content_stack.visible_child_name == "catalog") {
            catalog_view.retry ();
            return;
        }
        refresh_visible_owner ();
    }

    [GtkCallback]
    private void on_sidebar_row_selected (Gtk.ListBoxRow? row) {
        if (suppress_sidebar_callback || row == null) {
            return;
        }
        if (row.get_parent () == auth_sidebar_list) {
            if (session != null && session.is_logged_in) {
                switch_tab ("profile");
            } else {
                show_auth_dialog ();
                // Deselect so clicking the row again re-triggers the signal.
                auth_sidebar_list.unselect_row (row);
            }
            return;
        }
        int index = row.get_index ();
        if (index >= 0 && index < sidebar_tab_ids.length) {
            switch_tab (sidebar_tab_ids[index]);
        }
    }

    [GtkCallback]
    private void on_refresh_clicked () {
        refresh_visible_owner ();
    }

    private void refresh_visible_owner () {
        var pushed = nav_view.visible_page as RefreshableView;
        if (pushed != null) {
            pushed.refresh ();
            return;
        }
        var pushed_child = nav_view.visible_page.child as RefreshableView;
        if (pushed_child != null) {
            pushed_child.refresh ();
            return;
        }
        var pushed_toolbar = nav_view.visible_page.child as Adw.ToolbarView;
        var pushed_toolbar_content = pushed_toolbar == null ? null : pushed_toolbar.content as RefreshableView;
        if (pushed_toolbar_content != null) {
            pushed_toolbar_content.refresh ();
            return;
        }
        if (nav_view.visible_page.tag != "main") {
            return;
        }
        var visible = content_stack.visible_child;
        var discovery = visible as ItemsGridView;
        if (discovery != null) {
            discovery.refresh_visible ();
            return;
        }
        if (visible == catalog_view || visible == tags_view || visible == profile_tag_view) {
            var root = visible as RefreshableView;
            if (root != null) {
                root.refresh ();
            }
        }
    }

    [GtkCallback]
    private void on_back_clicked () {
        if (nav_view.visible_page.tag != "main") {
            nav_view.pop ();
        } else if (content_stack.visible_child_name == "tags" && tags_view != null && tags_view.in_releases) {
            tags_view.go_back ();
        } else if (content_stack.visible_child_name == "genres" && genres_view != null && genres_view.in_releases) {
            genres_view.go_back ();
        } else if (content_stack.visible_child_name == "franchises" && franchises_view != null && franchises_view.in_releases) {
            franchises_view.go_back ();
        } else if (content_stack.visible_child_name == "profile-tag") {
            clear_profile_tag ();
            content_stack.visible_child_name = "profile";
            if (profile_view != null) {
                profile_view.refresh_counts ();
            }
        }
        update_content_header ();
    }

    [GtkCallback]
    private void on_add_tag_clicked () {
        if (library == null) {
            return;
        }
        CreateTagDialog.show (this, library, "", (tag) => {
            if (tag != null && tags_view != null) {
                tags_view.refresh ();
            }
        });
    }

    [GtkCallback]
    private void on_delete_tag_clicked () {
        if (tags_view != null) {
            tags_view.delete_current_tag ();
        }
    }

    [GtkCallback]
    private void on_narrow_apply () {
        narrow = true;
        update_nav_tabs (content_stack.visible_child_name);
        catalog_view.set_narrow (true);
        if (genres_view != null) {
            genres_view.set_narrow (true);
        }
        if (franchises_view != null) {
            franchises_view.set_narrow (true);
        }
        if (tags_view != null) {
            tags_view.set_narrow (true);
        }
        if (profile_view != null) {
            profile_view.set_narrow (true);
        }
        if (profile_tag_view != null) {
            profile_tag_view.set_narrow (true);
        }
        var pushed_tag_page = pushed_tag_releases_view ();
        if (pushed_tag_page != null) {
            pushed_tag_page.set_narrow (true);
        }
    }

    [GtkCallback]
    private void on_narrow_unapply () {
        narrow = false;
        update_nav_tabs (content_stack.visible_child_name);
        catalog_view.set_narrow (false);
        if (genres_view != null) {
            genres_view.set_narrow (false);
        }
        if (franchises_view != null) {
            franchises_view.set_narrow (false);
        }
        if (tags_view != null) {
            tags_view.set_narrow (false);
        }
        if (profile_view != null) {
            profile_view.set_narrow (false);
        }
        if (profile_tag_view != null) {
            profile_tag_view.set_narrow (false);
        }
        var pushed_tag_page = pushed_tag_releases_view ();
        if (pushed_tag_page != null) {
            pushed_tag_page.set_narrow (false);
        }
    }

    public override void dispose () {
        periodic_sync_disposed = true;
        watching?.close ();
        watching = null;
        stop_periodic_sync ();
        stop_idle_scans ();
        restorer?.close ();
        stop_active_player ();
        if (adult_settings_idle != 0) {
            GLib.Source.remove (adult_settings_idle);
            adult_settings_idle = 0;
        }
        if (adult_settings_handler != 0 && settings != null) {
            GLib.SignalHandler.disconnect (settings, adult_settings_handler);
            adult_settings_handler = 0;
        }
        if (adult_policy_handler != 0 && adult_policy != null) {
            GLib.SignalHandler.disconnect (adult_policy, adult_policy_handler);
            adult_policy_handler = 0;
        }
        if (adult_policy != null) {
            adult_policy.close ();
            adult_policy = null;
        }
        if (library != null) {
            if (warning_handler != 0) {
                GLib.SignalHandler.disconnect (library, warning_handler);
                warning_handler = 0;
            }
            if (suggest_handler != 0) {
                GLib.SignalHandler.disconnect (library, suggest_handler);
                suggest_handler = 0;
            }
        }
        if (session != null && sync != null && session_handlers.length > 0) {
            client.transport.notify["token-generation"].disconnect (invalidate_merge_choice);
            client.transport.network_ok.disconnect (resume_session_pull);
            client.transport.rate_limit_ended.disconnect (resume_session_pull);
            foreach (var handler in session_handlers) {
                GLib.SignalHandler.disconnect (session, handler);
            }
        }
        session_handlers = {};
        if (sync != null) {
            foreach (var handler in sync_handlers) {
                GLib.SignalHandler.disconnect (sync, handler);
            }
        }
        sync_handlers = {};
        if (close_handler != 0) {
            GLib.SignalHandler.disconnect (this, close_handler);
            close_handler = 0;
        }
        if (narrow_auth_handler != 0 && narrow_auth_list != null) {
            GLib.SignalHandler.disconnect (narrow_auth_list, narrow_auth_handler);
            narrow_auth_handler = 0;
        }
        if (settings != null) {
            foreach (var handler in navbar_handlers) {
                GLib.SignalHandler.disconnect (settings, handler);
            }
        }
        navbar_handlers = {};
        if (tags_mode_handler != 0 && settings != null) {
            GLib.SignalHandler.disconnect (settings, tags_mode_handler);
            tags_mode_handler = 0;
        }
        filter_metadata_generation++;
        if (filter_metadata_cancellable != null) {
            filter_metadata_cancellable.cancel ();
            filter_metadata_cancellable = null;
        }
        if (drag_handle_gesture != null) {
            narrow_drag_handle.remove_controller (drag_handle_gesture);
            drag_handle_gesture = null;
        }
        if (active_auth_dialog != null) {
            var dialog = active_auth_dialog;
            active_auth_dialog = null;
            dialog.close ();
        }
        if (active_preferences_dialog != null) {
            var dialog = active_preferences_dialog;
            active_preferences_dialog = null;
            dialog.close ();
        }
        invalidate_quick_play ();
        if (active_search_dialog != null) {
            var dialog = active_search_dialog;
            active_search_dialog = null;
            foreach (var handler in search_dialog_handlers) {
                GLib.SignalHandler.disconnect (dialog, handler);
            }
            search_dialog_handlers = {};
            if (dialog.get_root () != null) {
                dialog.close ();
            }
        }
        base.dispose ();
    }

    [GtkCallback]
    private void on_filter_clicked () {
        if (filter_dialog == null) {
            filter_dialog = new FilterDialog ();
            filter_dialog.filters_changed.connect (apply_catalog_filters);
            filter_dialog.close_requested.connect (() => { filter_split.show_sidebar = false; });
        }
        if (filter_split.sidebar == null) {
            filter_split.sidebar = filter_dialog;
        }
        filter_split.show_sidebar = !filter_split.show_sidebar;
        if (filter_split.show_sidebar) {
            if (catalog_view.current_filters != null) {
                filter_dialog.set_filters (catalog_view.current_filters);
            }
            load_filter_metadata ();
        }
    }

    private void load_filter_metadata () {
        filter_metadata_generation++;
        uint generation = filter_metadata_generation;
        if (filter_metadata_cancellable != null) {
            filter_metadata_cancellable.cancel ();
        }
        var cancellable = new GLib.Cancellable ();
        filter_metadata_cancellable = cancellable;
        var dialog = filter_dialog;
        Genre[]? cached_genres = null;
        if (library != null) {
            cached_genres = library.search_index.get_genres (false);
            if (cached_genres != null) {
                dialog.update_genres (cached_genres);
            }
        }
        if (cached_genres == null || library.search_index.get_genres () == null) {
            client.get_genres.begin (cancellable, (obj, result) => {
                if (generation != filter_metadata_generation || dialog != filter_dialog) {
                    return;
                }
                try {
                    var genres = client.get_genres.end (result);
                    if (library != null) {
                        try {
                            library.search_index.update_genres (genres);
                        } catch (GLib.Error error) {
                        }
                    }
                    dialog.update_genres (genres);
                } catch (ApiError error) {
                }
            });
        }
        client.get_year_range.begin (cancellable, (obj, result) => {
            if (generation != filter_metadata_generation || dialog != filter_dialog) {
                return;
            }
            try {
                dialog.update_year_range (client.get_year_range.end (result));
            } catch (ApiError error) {
            }
        });
    }

    private void apply_catalog_filters (CatalogFilters filters) {
        catalog_view.apply_filters (filters);
    }

    private void present_search_dialog (SearchDialog dialog) {
        dialog.prepare_for_present ();
        dialog.present (this);
#if !ANDROID
        dialog.focus_search_entry ();
#endif
    }

    private void connect_search_dialog (SearchDialog dialog) {
        search_dialog_handlers += dialog.request_invalidated.connect (invalidate_quick_play);
        search_dialog_handlers += dialog.release_activated.connect (show_search_release);
        search_dialog_handlers += dialog.genre_activated.connect (show_search_genre);
        search_dialog_handlers += dialog.franchise_activated.connect (show_search_franchise);
        search_dialog_handlers += dialog.tag_activated.connect (navigate_to_tag);
        search_dialog_handlers += dialog.quick_play_requested.connect ((meta, ordinal) => {
            resolve_quick_play.begin (meta, ordinal);
        });
        search_dialog_handlers += dialog.closed.connect (() => {
            invalidate_quick_play ();
        });
    }

    [GtkCallback]
    private void on_search_clicked () {
        if (active_search_dialog == null) {
            if (settings == null) {
                return;
            }
            active_search_dialog = new SearchDialog (client, image_loader, library, settings, adult_policy);
            connect_search_dialog (active_search_dialog);
        }
        present_search_dialog (active_search_dialog);
#if ANDROID
        active_search_dialog.focus_on_open ();
#endif
    }

    [GtkCallback]
    private void on_mode_toggled () {
        if (tags_view == null) {
            return;
        }
        tags_view.toggle_mode ();
        if (settings != null) {
            settings.set_string ("tags-view-mode", tags_view.is_list_mode ? "list" : "cards");
        }
        update_mode_button ();
    }

    private void update_mode_button () {
        if (tags_view == null) {
            return;
        }
        mode_btn.icon_name = tags_view.is_list_mode
            ? "net.armatik.Kitsune.view-grid-symbolic"
            : "net.armatik.Kitsune.view-list-symbolic";
        mode_btn.tooltip_text = tags_view.is_list_mode ? _("Card view") : _("List view");
    }
    [GtkCallback]
    private void on_session_banner_login () {
        show_auth_dialog ();
    }
}
