// SPDX-License-Identifier: GPL-3.0-or-later

// valac 0.56 does not generate [GtkTemplateCallback] bindings, so the shared
// template's handlers are registered on the widget class manually before the
// first instance is initialized (same seam as AuthDialog).
[CCode (cname = "gtk_widget_class_bind_template_callback_full", cheader_filename = "gtk/gtk.h")]
private extern void profile_bind_template_callback (
    [CCode (type = "GtkWidgetClass*")] GLib.TypeClass widget_class,
    string callback_name, GLib.Callback callback_symbol);

[GtkTemplate (ui = "/net/armatik/Kitsune/profile_view.ui")]
public class Kitsune.ProfileView : Gtk.Box {
    // Collection, total and action styling for the flat profile layout.
    private const string PROFILE_CSS = """
        .collection-card { border-radius: 14px; padding: 14px 8px; border: 1px solid alpha(currentColor, 0.06); transition: border-color 200ms, box-shadow 200ms; }
        .collection-card:hover { border-color: alpha(currentColor, 0.15); box-shadow: 0 2px 8px alpha(black, 0.1); }
        .collection-card:active { box-shadow: none; opacity: 0.85; }
        .total-card { border-radius: 14px; padding: 20px 16px; background: alpha(@accent_bg_color, 0.08); border: 1px solid alpha(@accent_bg_color, 0.10); }
        .profile-narrow .collection-card { padding: 9px 8px; }
        .profile-narrow .total-card { padding: 13px 10px; }
        .profile-content flowbox > flowboxchild { padding: 0; background: none; }
        .profile-content flowbox > flowboxchild:hover { background: none; }
        .profile-content flowbox > flowboxchild:active { background: none; }
        .profile-content flowboxchild button.flat { padding: 0; min-width: 0; min-height: 0; background: none; box-shadow: none; }
        .profile-content flowboxchild button.flat:hover { background: none; }
        .profile-content flowboxchild button.flat:active { background: none; }
        button.profile-settings-pill { min-width: 56px; min-height: 40px; padding: 8px 14px; }
        button.profile-settings-pill > image { -gtk-icon-size: 20px; }
    """;
    private static bool css_registered = false;
    private static bool template_callbacks_bound = false;

    [GtkChild] private unowned Adw.Clamp clamp;
    [GtkChild] private unowned Adw.Avatar avatar;
    [GtkChild] private unowned Gtk.Label nickname_label;
    [GtkChild] private unowned Gtk.Label email_label;
    [GtkChild] private unowned Gtk.Label member_since_label;
    [GtkChild] private unowned Gtk.Label sync_time_label;
    [GtkChild] private unowned Gtk.Button sync_button;
    [GtkChild] private unowned Gtk.Box pending_row;
    [GtkChild] private unowned Gtk.Label pending_label;
    [GtkChild] private unowned Gtk.Box error_row;
    [GtkChild] private unowned Gtk.Label error_text_label;
    [GtkChild] private unowned Gtk.Button retry_button;
    [GtkChild] private unowned Gtk.FlowBox collections_flow;
    [GtkChild] private unowned Gtk.Box totals_box;
    [GtkChild] private unowned Gtk.Button logout_button;
    [GtkChild] private unowned Gtk.Button clear_data_button;
    [GtkChild] private unowned Gtk.Label sync_detail_label;
    [GtkChild] private unowned Gtk.Label sync_status_label;
    [GtkChild] private unowned Gtk.Label diagnostics_label;
    [GtkChild] private unowned Gtk.ToggleButton diagnostics_button;
    private ulong scheduler_handler;
    [GtkChild] private unowned Gtk.ProgressBar import_progress;
    private ulong[] transport_handlers = {};
    private ulong start_handler;
    private ulong progress_handler;
    private uint retry_tick;
    private string import_status = "";
    private bool disposed;
    private bool manual_sync;

    public signal void navigate_tag (Tag tag);
    public signal void logged_out ();
    public signal void import_requested ();

    private SessionManager session;
    private SyncEngine sync;
    private Library library;
    private ImageLoader image_loader;
    private uint avatar_generation = 0;
    private GLib.Cancellable? avatar_cancellable = null;
    private HashTable<string, Gtk.Label> count_labels;
    private Gtk.Label total_label;
    private Gtk.Label episodes_label;
    private bool narrow = false;
    private ulong import_handler = 0;
    private ulong collections_handler = 0;
    private ulong queue_handler = 0;
    private ulong complete_handler = 0;
    private ulong logout_handler = 0;

    public ProfileView (SessionManager session, SyncEngine sync, Library library, ImageLoader image_loader) {
        if (!template_callbacks_bound) {
            profile_bind_template_callback (typeof (ProfileView).class_ref (),
                "on_sync_clicked", (GLib.Callback) on_sync_clicked_cb);
            profile_bind_template_callback (typeof (ProfileView).class_ref (),
                "on_retry_clicked", (GLib.Callback) on_retry_clicked_cb);
            profile_bind_template_callback (typeof (ProfileView).class_ref (),
                "on_settings_site_clicked", (GLib.Callback) on_settings_site_clicked_cb);
            profile_bind_template_callback (typeof (ProfileView).class_ref (),
                "on_clear_data_clicked", (GLib.Callback) on_clear_data_clicked_cb);
            profile_bind_template_callback (typeof (ProfileView).class_ref (),
                "on_logout_clicked", (GLib.Callback) on_logout_clicked_cb);
            template_callbacks_bound = true;
        }
        Object ();
        this.session = session;
        this.sync = sync;
        this.library = library;
        this.image_loader = image_loader;

        if (!css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (PROFILE_CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }

        count_labels = new HashTable<string, Gtk.Label> (str_hash, str_equal);
        setup_collection_cards ();
        setup_total_cards ();

        transport_handlers += sync.transport.notify["account-pending"].connect (refresh_indicator);
        transport_handlers += sync.transport.notify["offline"].connect (refresh_indicator);
        transport_handlers += sync.transport.notify["availability"].connect (refresh_indicator);
        transport_handlers += sync.transport.notify["probing"].connect (refresh_indicator);
        if (ApplicationProfile.DEVELOPMENT) {
            diagnostics_button.visible = true;
            diagnostics_button.toggled.connect (refresh_diagnostics);
            scheduler_handler = sync.transport.scheduler.notify["active"].connect (refresh_diagnostics);
        }
        import_handler = sync.notify["awaiting-import"].connect (refresh_indicator);
        collections_handler = sync.notify["collections-paused"].connect (refresh_indicator);
        start_handler = sync.sync_started.connect (on_sync_started);
        progress_handler = sync.import_progress.connect (on_progress);
        queue_handler = sync.queue_changed.connect ((size) => { refresh_indicator (); });
        complete_handler = sync.sync_complete.connect ((success) => { on_sync_complete (success); });
        logout_handler = session.logged_out.connect (() => {
            update_profile (null);
            logged_out ();
        });
        refresh_sync_times ();
        refresh_counts ();
        refresh_indicator ();
    }

    public override void dispose () {
        if (disposed) {
            return;
        }
        disposed = true;
        stop_retry_tick ();
        foreach (var handler in transport_handlers) {
            GLib.SignalHandler.disconnect (sync.transport, handler);
        }
        transport_handlers = {};
        if (scheduler_handler != 0) {
            sync.transport.scheduler.disconnect (scheduler_handler);
            scheduler_handler = 0;
        }
        GLib.SignalHandler.disconnect (sync, import_handler);
        GLib.SignalHandler.disconnect (sync, collections_handler);
        GLib.SignalHandler.disconnect (sync, start_handler);
        GLib.SignalHandler.disconnect (sync, progress_handler);
        avatar_generation++;
        if (avatar_cancellable != null) {
            avatar_cancellable.cancel ();
            avatar_cancellable = null;
        }
        if (queue_handler != 0) {
            GLib.SignalHandler.disconnect (sync, queue_handler);
            queue_handler = 0;
        }
        if (complete_handler != 0) {
            GLib.SignalHandler.disconnect (sync, complete_handler);
            complete_handler = 0;
        }
        if (logout_handler != 0) {
            GLib.SignalHandler.disconnect (session, logout_handler);
            logout_handler = 0;
        }
        base.dispose ();
    }

    private static Tag[] builtin_tags (TagsSnapshot? snapshot) {
        Tag[] builtins = {};
        if (snapshot != null) {
            foreach (var tag in snapshot.get_tags ()) {
                if (tag.builtin) {
                    builtins += tag;
                }
            }
        }
        for (int i = 1; i < builtins.length; i++) {
            var current = builtins[i];
            int j = i - 1;
            while (j >= 0 && builtins[j].order > current.order) {
                builtins[j + 1] = builtins[j];
                j--;
            }
            builtins[j + 1] = current;
        }
        return builtins;
    }

    private void setup_collection_cards () {
        foreach (var tag in builtin_tags (library.tags_snapshot ())) {
            string color = TagStyle.resolved_color (tag) ?? "#6e7781";
            var card_box_inner = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                css_classes = { "collection-card" }
            };
            var css = new Gtk.CssProvider ();
            css.load_from_string (
                ".collection-card { background: linear-gradient(135deg, alpha(%s, 0.10), alpha(%s, 0.03)); border-color: alpha(%s, 0.12); } .collection-card > .collection-icon { color: %s; }"
                    .printf (color, color, color, color));
            card_box_inner.get_style_context ().add_provider (css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);

            Gtk.Widget icon;
            if (tag.icon_type == "emoji") {
                var emoji = new Gtk.Label ("");
                emoji.set_markup ("<span size=\"x-large\">%s</span>".printf (tag.icon_value));
                icon = emoji;
            } else {
                icon = new Gtk.Image.from_icon_name (tag.icon_value) { pixel_size = 28 };
            }
            icon.add_css_class ("collection-icon");
            card_box_inner.append (icon);

            var count_label = new Gtk.Label ("");
            card_box_inner.append (count_label);
            count_labels[tag.id] = count_label;

            card_box_inner.append (new Gtk.Label (TagStyle.display_name (tag)) {
                css_classes = { "caption", "dim-label" },
                wrap = true,
                max_width_chars = 10,
                justify = Gtk.Justification.CENTER
            });

            var button = new Gtk.Button () { css_classes = { "flat" } };
            button.child = card_box_inner;
            bind_collection_button (button, this, tag);
            collections_flow.append (button);
        }
    }

    private static void bind_collection_button (Gtk.Button button, ProfileView view, Tag tag) {
        var reference = WeakRef (view);
        button.clicked.connect (() => {
            var target = reference.get () as ProfileView;
            if (target != null && !target.disposed) {
                target.navigate_tag (tag);
            }
        });
    }

    private void setup_total_cards () {
        var total_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            css_classes = { "total-card" }
        };
        total_label = new Gtk.Label ("");
        total_box.append (total_label);
        total_box.append (new Gtk.Label (_("Total titles")) {
            css_classes = { "caption", "dim-label" },
            wrap = true, max_width_chars = 12, justify = Gtk.Justification.CENTER
        });
        totals_box.append (total_box);

        var episodes_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            css_classes = { "total-card" }
        };
        episodes_label = new Gtk.Label ("");
        episodes_box.append (episodes_label);
        episodes_box.append (new Gtk.Label (_("Episodes watched")) {
            css_classes = { "caption", "dim-label" },
            wrap = true, max_width_chars = 12, justify = Gtk.Justification.CENTER
        });
        totals_box.append (episodes_box);
    }

    public void update_profile (User? user) {
        refresh_sync_times ();
        refresh_indicator ();
        uint generation = ++avatar_generation;
        if (avatar_cancellable != null) {
            avatar_cancellable.cancel ();
        }
        avatar_cancellable = null;
        avatar.custom_image = null;
        if (user == null) {
            nickname_label.label = "";
            email_label.label = "";
            member_since_label.label = "";
            avatar.set_text ("");
            return;
        }
        nickname_label.label = user.nickname;
        avatar.set_text (user.nickname);
        if (user.avatar != null && user.avatar.length > 0) {
            var cancellable = new GLib.Cancellable ();
            avatar_cancellable = cancellable;
            var self_ref = GLib.WeakRef (this);
            var loader = image_loader;
            loader.load_profile_avatar.begin (user.id, user.avatar, cancellable, (source, result) => {
                var texture = loader.load_profile_avatar.end (result);
                var target = self_ref.get () as ProfileView;
                if (texture != null && target != null && generation == target.avatar_generation &&
                    !cancellable.is_cancelled ()) {
                    target.avatar.custom_image = texture;
                }
            });
        }
        email_label.label = user.email;
        member_since_label.label = "";
        if (user.created_at.length > 0) {
            var parsed = new GLib.DateTime.from_iso8601 (
                user.created_at.replace ("Z", "+00:00"), null);
            if (parsed != null) {
                member_since_label.label = _("Member since %s").printf (parsed.format ("%B %Y"));
            }
        }
    }

    public void refresh_counts () {
        var snapshot = library.tags_snapshot ();
        int total = 0;
        if (snapshot != null) {
            foreach (var tag in builtin_tags (snapshot)) {
                int count = tag.get_releases ().length;
                total += count;
                var label = count_labels[tag.id];
                if (label != null) {
                    string color = TagStyle.resolved_color (tag) ?? "#6e7781";
                    label.set_markup (
                        "<span size=\"x-large\" weight=\"bold\" color=\"%s\">%d</span>"
                            .printf (color, count));
                }
            }
        }
        total_label.set_markup ("<span size=\"x-large\" weight=\"bold\">%d</span>".printf (total));
        episodes_label.set_markup ("<span size=\"x-large\" weight=\"bold\">%d</span>"
            .printf (library.positions.get_completed_count ()));
    }

    public void set_narrow (bool narrow) {
        if (this.narrow == narrow) {
            return;
        }
        this.narrow = narrow;
        if (narrow) {
            add_css_class ("profile-narrow");
            avatar.size = 68;
            clamp.margin_start = 0;
            clamp.margin_end = 0;
            clamp.margin_top = 0;
            // Reserve space for the bottom bar so the actions row can scroll
            // fully into view.
            clamp.margin_bottom = 72;
            clamp.maximum_size = int.MAX;
        } else {
            remove_css_class ("profile-narrow");
            avatar.size = 80;
            clamp.margin_start = 16;
            clamp.margin_end = 16;
            clamp.margin_top = 20;
            clamp.margin_bottom = 20;
            clamp.maximum_size = 520;
        }
    }

    public void set_sync_time (string time_str) {
        sync_time_label.label = time_str.length > 0 ? _("Synced at %s").printf (time_str) : "";
    }

    public static string pending_count_text (int count) {
        return GLib.ngettext ("{n} operation waiting to sync",
            "{n} operations waiting to sync", (ulong) count).replace ("{n}", count.to_string ());
    }

    private static string format_time (double epoch, string pattern) {
        if (epoch <= 0 || !epoch.is_finite ()) {
            return "";
        }
        var date = new DateTime.from_unix_local ((int64) epoch);
        return date == null ? "" : date.format (pattern);
    }

    private void refresh_sync_times () {
        set_sync_time (format_time (sync.last_sync,
            ApplicationProfile.DEVELOPMENT ? "%H:%M:%S" : "%H:%M"));
        if (!ApplicationProfile.DEVELOPMENT) {
            return;
        }
        string[] lines = {};
        string full = format_time (sync.last_full, "%x %H:%M:%S");
        string light = format_time (sync.last_light, "%x %H:%M:%S");
        if (full != "") {
            lines += _("Full sync · %s").printf (full);
        }
        if (light != "") {
            lines += _("Quick sync · %s").printf (light);
        }
        sync_detail_label.label = string.joinv ("\n", lines);
        sync_detail_label.visible = lines.length > 0;
    }

    private void on_progress (int page, int total) {
        if (total <= 0 || !sync.is_syncing) {
            return;
        }
        import_progress.fraction = ((double) page / total).clamp (0.0, 1.0);
        import_progress.visible = true;
        import_status = _("Importing · %d of %d").printf (page, total);
        refresh_status ();
    }

    private void on_sync_started () {
        import_progress.visible = false;
        refresh_indicator ();
    }

    private void stop_retry_tick () {
        if (retry_tick != 0) {
            Source.remove (retry_tick);
            retry_tick = 0;
        }
    }

    private static SourceFunc retry_callback (ProfileView owner) {
        var reference = WeakRef (owner);
        return () => {
            var view = reference.get () as ProfileView;
            if (view != null && !view.disposed) {
                view.retry_tick = 0;
                view.refresh_status ();
            }
            return Source.REMOVE;
        };
    }

    private void refresh_status () {
        string status = "";
        var transport = sync.transport;
        uint remaining = transport.retry_after_seconds;
        if (remaining == 0 || transport.offline || session.is_expired) {
            stop_retry_tick ();
        }
        if (transport.offline) {
            status = transport.probing ? _("Checking the connection…") : _("Offline · Sync paused");
        } else if (session.is_expired) {
            status = _("Sign in again to sync");
        } else if (remaining > 0) {
            status = sync.is_syncing
                ? _("Request limit reached. Retrying in %u s.").printf (remaining)
                : _("Request limit reached. Try again in %u s.").printf (remaining);
            if (retry_tick == 0) {
                retry_tick = Timeout.add (1000, retry_callback (this));
            }
        } else if (sync.is_syncing && import_progress.visible) {
            status = import_status;
        } else if (sync.is_syncing) {
            status = sync.recovering ? _("Checking for changes after reconnecting…") : _("Syncing…");
        } else if (sync.awaiting_import) {
            status = _("Select Sync to choose how to import your local library.");
        } else if (sync.collections_paused) {
            status = _("Collection sync paused. The server returned inconsistent data.");
        } else if (transport.availability == ApiAvailability.UNAVAILABLE) {
            status = _("The server is temporarily unavailable");
        } else if (sync.conflicts > 0) {
            status = _("Conflicting changes saved locally");
        }
        sync_status_label.label = status;
        sync_status_label.visible = status != "";
        refresh_diagnostics ();
    }

    private void refresh_diagnostics () {
        if (ApplicationProfile.DEVELOPMENT && !disposed &&
            (diagnostics_button.active || diagnostics_label.label == "")) {
            var transport = sync.transport;
            var scheduler = transport.scheduler;
            uint64 hits = library.release_cache.hits + PublicReleaseCache.catalog_hits +
                PublicReleaseCache.search_hits + image_loader.memory_hits + image_loader.disk_hits;
            string[] diagnostics = {
                _("HTTP requests %s · Shared %s").printf (
                    scheduler.dispatched.to_string (), scheduler.shared.to_string ()),
                _("Active %u · Queued %u").printf (scheduler.active, scheduler.queued),
                _("Cache hits %s").printf (hits.to_string ()),
                _("Last request %s ms · JSON %s ms").printf (scheduler.last_duration_ms.to_string (),
                    "%.1f".printf (transport.last_parse_us / 1000.0))
            };
            diagnostics_label.label = string.joinv ("\n", diagnostics);
        }
    }

    // Older queue files may contain raw library or network errors. Never
    // display arbitrary persisted text, even when it would fit the label.
    private static string queue_error_text (string? error) {
        if (error == "Request timed out") {
            return _("Request timed out");
        }
        if (error == "Connection failed" || error == "Name resolution failed" ||
            error == "Secure connection failed") {
            return _("No connection to server");
        }
        if (error != null && error.length == 8 && error.has_prefix ("HTTP ")) {
            int code;
            if (int.try_parse (error.substring (5), out code) && code >= 100 && code <= 599 &&
                error == "HTTP %d".printf (code)) {
                return error;
            }
        }
        return _("Unknown error");
    }

    private void refresh_indicator () {
        refresh_status ();
        int size = sync.queue_size;
        bool has_errors = sync.queue_has_errors;
        pending_row.visible = size > 0;
        if (size > 0) {
            pending_label.label = pending_count_text (size);
        }
        error_row.visible = has_errors;
        if (has_errors) {
            error_text_label.label = queue_error_text (sync.last_queue_error);
        }
        retry_button.visible = has_errors;
        bool online = !sync.transport.account_pending && !sync.transport.offline && sync.transport.retry_after_seconds == 0 &&
            !manual_sync && !sync.is_syncing && !session.is_expired;
        retry_button.sensitive = online && !sync.awaiting_import;
        sync_button.sensitive = online;
        clear_data_button.sensitive = online;
    }

    private void on_sync_complete (bool success) {
        import_progress.visible = false;
        refresh_sync_times ();
        if (success) {
            refresh_counts ();
        }
        refresh_indicator ();
    }

    private static void on_sync_clicked_cb (Gtk.Button button, ProfileView self) {
        self.do_sync ();
    }

    private void do_sync () {
        if (manual_sync || sync.transport.offline) {
            return;
        }
        if (sync.awaiting_import) {
            import_requested ();
            return;
        }
        manual_sync = true;
        refresh_indicator ();
        sync_button.child = new Adw.Spinner ();
        sync.sync_now.begin ((obj, res) => {
            bool ok = sync.sync_now.end (res);
            if (disposed) {
                return;
            }
            // Restore via set_icon_name: after a custom child, set_child(null)
            // would leave the button empty (GTK does not revive the icon).
            sync_button.set_icon_name ("net.armatik.Kitsune.update-symbolic");
            manual_sync = false;
            refresh_indicator ();
            if (!ok) {
                var root = get_root () as Kitsune.Window;
                if (root != null) {
                    root.add_toast (new Adw.Toast (_("Sync failed")));
                }
            }
            refresh_counts ();
        });
    }

    private static void on_retry_clicked_cb (Gtk.Button button, ProfileView self) {
        self.sync.force_drain ();
    }

    private static void on_settings_site_clicked_cb (Gtk.Button button, ProfileView self) {
        var launcher = new Gtk.UriLauncher ("https://anilibria.top/app/settings/");
        launcher.launch.begin (self.get_root () as Gtk.Window, null, null);
    }

    private static void on_clear_data_clicked_cb (Gtk.Button button, ProfileView self) {
        self.confirm_clear_data ();
    }

    private void confirm_clear_data () {
        ConfirmationDialog.confirm_for_account (get_root () as Gtk.Window, session,
            _("Clear Local Data?"),
            _("Watch progress and list memberships (favorites, collections) will be removed from this device. Custom tags, image cache and your account are kept. Synced data will be downloaded again."), () => {
                sync.reset_local_data.begin ((obj, res) => {
                    sync.reset_local_data.end (res);
                });
            });
    }

    private static void on_logout_clicked_cb (Gtk.Button button, ProfileView self) {
        ConfirmationDialog.confirm_logout (self.get_root () as Gtk.Window, self.session);
    }
}
