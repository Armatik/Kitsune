// SPDX-License-Identifier: GPL-3.0-or-later

// Referencing the registration function pulls the resources out of the static archive.
[CCode (cname = "kitsune_vala_resources_register_resource")]
extern void kitsune_vala_resources_register_resource ();

public class Kitsune.ValaApplication : Adw.Application {
    public const string STATIC_CSS = """
        flowboxchild { transition: background 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94), outline-color 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94), outline-width 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94), outline-offset 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94); }
        .navigation-sidebar row { transition: background 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94), outline-color 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94), outline-width 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94), outline-offset 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94); }
        .card-hover-glow { transition: box-shadow 200ms ease; }
        .card-hover-glow:hover { box-shadow: 0 6px 18px alpha(black, 0.18); }
        .card-hover-glow:active { box-shadow: none; }
        flowbox > flowboxchild.card-hover-cell, flowbox > flowboxchild.card-hover-cell:hover, flowbox > flowboxchild.card-hover-cell:active { background: none; }
        .card-ambilight { filter: blur(12px) saturate(1.6) brightness(1.1); transform: translateY(5px) scale(1.034); opacity: 0; transition: opacity 200ms ease; }
        .card-hover-cell:hover .card-ambilight { opacity: 0.85; }
        .release-chip { padding: 4px 10px; border-radius: 9999px; background: alpha(currentColor, 0.1); transition: background 150ms ease-in-out; }
        .release-chip:hover { background: alpha(currentColor, 0.18); }
        .release-chip-compact { padding: 8px; border-radius: 50%; background: alpha(currentColor, 0.1); min-width: 0; min-height: 0; transition: background 150ms ease-in-out; }
        .release-chip-compact:hover { background: alpha(currentColor, 0.18); }
        .poster-fade { background: linear-gradient(to bottom, transparent 40%, @window_bg_color 100%); }
        button.favorite-active > image, splitbutton.favorite-active > button > image { color: #f5c211; }
    """;

    private const string LIGHT_CAPTIONS = """
        label.dim-label:not(:disabled), row:not(:disabled) label.subtitle:not(:disabled) {
            opacity: 0.70;
        }
    """;

    private Gtk.CssProvider styles = new Gtk.CssProvider ();

    private void update_styles () {
        var theme = Adw.StyleManager.get_default ();
        styles.load_from_string (theme.dark || theme.high_contrast
            ? STATIC_CSS : STATIC_CSS + LIGHT_CAPTIONS);
    }

    private static bool resources_registered = false;
    private Kitsune.ApiTransport? api_transport;

    protected override void shutdown () {
        if (api_transport != null) {
            api_transport.close ();
        }
        var theme = Adw.StyleManager.get_default ();
        theme.notify["dark"].disconnect (update_styles);
        theme.notify["high-contrast"].disconnect (update_styles);
        Gtk.StyleContext.remove_provider_for_display (Gdk.Display.get_default (), styles);
        base.shutdown ();
    }

    private Kitsune.Window? main_window = null;
    private Adw.AboutDialog? active_about_dialog = null;

    private GLib.List<ProjectMember> project_members;
    private bool loading_members;

    public ValaApplication () {
        Object (application_id: Kitsune.ApplicationProfile.ID);
    }

    // Idempotent so native tests can register the embedded templates without
    // running the application main loop.
    public static void register_resources () {
        if (resources_registered) {
            return;
        }
        kitsune_vala_resources_register_resource ();
        Gtk.IconTheme.get_for_display (Gdk.Display.get_default ())
            .add_resource_path ("/net/armatik/Kitsune/icons");
        resources_registered = true;
    }

    protected override void startup () {
        base.startup ();
        register_resources ();

        var theme = Adw.StyleManager.get_default ();
        theme.notify["dark"].connect (update_styles);
        theme.notify["high-contrast"].connect (update_styles);
        update_styles ();
        Gtk.StyleContext.add_provider_for_display (
            Gdk.Display.get_default (), styles,
            Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        );

        var preferences = new GLib.SimpleAction ("preferences", null);
        preferences.activate.connect (() => {
            if (main_window != null) {
                main_window.show_preferences ();
            }
        });
        add_action (preferences);

        var about = new GLib.SimpleAction ("about", null);
        about.activate.connect (show_about);
        add_action (about);

        var quit = new GLib.SimpleAction ("quit", null);
        quit.activate.connect (() => {
            if (main_window != null) {
                main_window.close ();
            }
        });
        add_action (quit);
        set_accels_for_action ("app.quit", { "<primary>q" });
    }

    private void show_about () {
        if (active_about_dialog != null) {
            active_about_dialog.present (active_window ?? main_window);
            return;
        }
        var dialog = new Adw.AboutDialog () {
            application_name = "Kitsune",
            application_icon = Kitsune.ApplicationProfile.ID,
            version = "2.0.0",
            developer_name = "Armatik",
            license_type = Gtk.License.GPL_3_0,
            website = "https://altlinux.space/armatik/Kitsune",
            support_url = "https://t.me/kitsune_linux_chat",
            issue_url = "https://altlinux.space/armatik/Kitsune/issues",
            comments = _("Libadwaita client for watching anime from AniLiberty")
        };
        dialog.activate_link.connect (on_about_link);
        dialog.add_link (_("Telegram Channel"), "https://t.me/kitsune_linux");
        dialog.add_acknowledgement_section ("AniLiberty", {
            _("AniLiberty Website") + " https://aniliberty.top",
            "Telegram https://t.me/aniliberty_tv",
            "VK https://vk.com/aniliberty",
            _("Support AniLiberty") + " https://aniliberty.top/support",
            _("Technical support") + " https://t.me/Libria911Bot",
            "AniLiberty API https://aniliberty.top/api/docs/v1"
        });
        dialog.add_acknowledgement_section (_("AniLiberty team"), {
            _("More about the team") + " https://anilibria.tv/pages/team.php"
        });
        dialog.add_legal_section (_("AniLiberty content"), null, Gtk.License.CUSTOM,
            _("Kitsune is an unofficial client. Its software license does not cover the videos, artwork or descriptions provided through AniLiberty. AniLiberty makes these materials available for private viewing at home only."));
        active_about_dialog = dialog;
        if (project_members != null) {
            add_project_members (dialog);
        } else if (!loading_members && api_transport != null && !api_transport.offline) {
            load_project_members.begin ();
        }
        dialog.closed.connect (on_about_closed);
        dialog.present (active_window ?? main_window);
    }

    private bool on_about_link (Adw.AboutDialog dialog, string uri) {
        if (!uri.has_prefix ("https://") && !uri.has_prefix ("http://")) return false;
        Browser.open.begin (dialog.child ?? dialog, uri);
        return true;
    }

    private async void load_project_members () {
        loading_members = true;
        try {
            var client = new ApiClient.background (api_transport);
            project_members = yield client.get_project_members ();
            if (active_about_dialog != null) {
                add_project_members (active_about_dialog);
            }
        } catch (ApiError error) {
            debug ("Unable to load AniLiberty acknowledgements: %s", error.message);
        } finally {
            loading_members = false;
        }
    }

    private void add_project_members (Adw.AboutDialog dialog) {
        string? league = null;
        string[] names = {};
        foreach (var member in project_members) {
            // AdwAboutDialog interprets URLs and angle brackets as contact links.
            string name = member.nickname;
            if (member.roles.length > 0) {
                name += " — " + string.joinv (", ", member.roles);
            }
            if (name.contains ("http://") || name.contains ("https://") || name.contains ("<")) {
                continue;
            }
            string heading = member.league;
            if (member.description != "") {
                heading += " — " + member.description;
            }
            if (league != null && league != heading) {
                dialog.add_acknowledgement_section (league, names);
                names = {};
            }
            league = heading;
            names += name;
        }
        if (league != null) {
            dialog.add_acknowledgement_section (league, names);
        }
    }

    private void on_about_closed (Adw.Dialog dialog) {
        if (active_about_dialog == dialog) {
            active_about_dialog = null;
        }
    }

    public override void window_removed (Gtk.Window window) {
        if (window == main_window) {
            active_about_dialog = null;
            main_window = null;
        }
        base.window_removed (window);
    }

    protected override void activate () {
        if (main_window == null) {
            string base_url = GLib.Environment.get_variable ("KITSUNE_API_BASE_URL") ?? Kitsune.ApiClient.BASE_URL;
            var transport = new Kitsune.ApiTransport (base_url, "2.0.0");
            api_transport = transport;
            transport.start_monitoring ();
            var client = new Kitsune.ApiClient (transport);
            var cache_base = GLib.File.new_build_filename (
                GLib.Environment.get_user_cache_dir (), Kitsune.ApplicationProfile.STORAGE
            );
            GLib.Settings? preferences = null;
            Kitsune.Library? library = null;
            try {
                preferences = new GLib.Settings (Kitsune.ApplicationProfile.ID);
                var paths = Kitsune.StoragePaths.for_profile (
                    GLib.Environment.get_user_data_dir (),
                    GLib.Environment.get_user_cache_dir (),
                    Kitsune.ApplicationProfile.STORAGE);
                library = new Kitsune.Library (paths, null, preferences);
            } catch (GLib.Error error) {
                GLib.warning ("Local library unavailable (%s:%d)", error.domain.to_string (), error.code);
            }
            Kitsune.SessionManager? session = null;
            Kitsune.SyncEngine? sync = null;
            if (library != null && preferences != null) {
                var queue = new Kitsune.PendingQueue (
                    library.paths.data_dir.get_child ("pending_ops.json"));
                sync = new Kitsune.SyncEngine (client, library, queue);
                library.writer = sync;
#if ANDROID
                var tokens = new Kitsune.AndroidTokenStore ();
#elif !macos
                var tokens = new Kitsune.SecretTokenStore (Kitsune.ApplicationProfile.ID, "session");
#else
                var tokens = new Kitsune.KeychainTokenStore (Kitsune.ApplicationProfile.ID, "session");
#endif
                session = new Kitsune.SessionManager (client, tokens,
                    library.paths.data_dir.get_child ("device_id"), preferences, sync);
                sync.set_session (session);
                // Start initialize BEFORE constructing/showing the window so
                // its synchronous wiper UID restore precedes any UI or await.
                // A token backend failure leaves the session logged out and
                // the library fully usable for local-only flows.
                session.initialize.begin ((obj, res) => {
                    session.initialize.end (res);
                    if (main_window != null) {
                        if (preferences.get_int ("cleanup-user-id") != 0) {
                            main_window.add_toast (new Adw.Toast (_("Local account cleanup is incomplete. Check your storage.")));
                        } else if (session.credentials_unavailable && preferences.get_int ("last-user-id") != 0) {
                            main_window.add_toast (new Adw.Toast (_("Could not unlock the saved session. Sign in again to sync.")));
                        } else if (!session.is_logged_in && transport.account_pending) {
                            main_window.add_toast (new Adw.Toast (_("Sign in again to access your saved library.")));
                        }
                        main_window.restore_session ();
                    }
                });
            }
            // Keep at least 2x detail for fractional scaling. Size the shared
            // texture cache for the densest display available at startup.
            int scale = 2;
            var monitors = Gdk.Display.get_default ().get_monitors ();
            for (uint i = 0; i < monitors.get_n_items (); i++) {
                var monitor = monitors.get_item (i) as Gdk.Monitor;
                if (monitor != null) {
                    scale = int.max (scale, monitor.scale_factor);
                }
            }
            main_window = new Kitsune.Window (client,
                new Kitsune.ImageLoader (cache_base.get_child ("posters"), null, 350 * scale),
                library, preferences, session, sync,
                new Kitsune.ImageLoader (cache_base.get_child ("previews"), null, Kitsune.EpisodePreviewCard.CARD_WIDTH * scale)) {
                application = this
            };
        }
        main_window.present ();
    }
}
