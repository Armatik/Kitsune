// SPDX-License-Identifier: GPL-3.0-or-later

// valac 0.56 does not generate [GtkTemplateCallback] bindings, so the shared
// template's handlers are registered on the widget class manually before the
// first instance is initialized.
[CCode (cname = "gtk_widget_class_bind_template_callback_full", cheader_filename = "gtk/gtk.h")]
private extern void preferences_bind_template_callback (
    [CCode (type = "GtkWidgetClass*")] GLib.TypeClass widget_class,
    string callback_name, GLib.Callback callback_symbol);

[GtkTemplate (ui = "/net/armatik/Kitsune/preferences_window.ui")]
public class Kitsune.PreferencesWindow : Adw.PreferencesDialog {
    private const string[] QUALITY_VALUES = { "1080", "720", "480" };
    private const string[] TAGS_MODES = { "cards", "list" };
    private const string[] SHEET_STYLES = { "grid", "list" };

    [GtkChild] private unowned Adw.SwitchRow auto_watch_events_row;
    [GtkChild] private unowned Adw.SwitchRow auto_idle_scan_row;
    [GtkChild] private unowned Adw.SwitchRow adult_warning_row;
    [GtkChild] private unowned Adw.ActionRow cache_size_row;
    [GtkChild] private unowned Adw.ActionRow preview_size_row;
    [GtkChild] private unowned Adw.ActionRow release_size_row;
    [GtkChild] private unowned Adw.ActionRow search_size_row;
    [GtkChild] private unowned Adw.ActionRow watch_size_row;
    [GtkChild] private unowned Adw.ActionRow tags_size_row;
    [GtkChild] private unowned Adw.ToggleGroup style_toggle;
    [GtkChild] private unowned Gtk.Label style_description;
    [GtkChild] private unowned Adw.PreferencesGroup accent_group;
    [GtkChild] private unowned Adw.SwitchRow mobile_enabled_row;
    [GtkChild] private unowned Adw.SwitchRow glass_effect_row;
    [GtkChild] private unowned Adw.SpinRow color_points_row;
    [GtkChild] private unowned Adw.SpinRow fade_duration_row;
    [GtkChild] private unowned Adw.SwitchRow blur_unwatched_row;
    [GtkChild] private unowned Adw.SwitchRow close_button_row;
    [GtkChild] private unowned Adw.SwitchRow rotate_button_row;
    [GtkChild] private unowned Adw.SwitchRow navbar_sync_row;
    [GtkChild] private unowned Adw.ComboRow navbar_sheet_style_row;
    [GtkChild] private unowned Adw.PreferencesGroup navbar_mobile_group;
    [GtkChild] private unowned Adw.PreferencesGroup native_playback_group;
    [GtkChild] private unowned Adw.PreferencesGroup native_tags_group;
    [GtkChild] private unowned Adw.PreferencesGroup native_search_group;
    [GtkChild] private unowned Adw.ComboRow quality_row;
    [GtkChild] private unowned Adw.SpinRow volume_row;
    [GtkChild] private unowned Adw.ComboRow tags_mode_row;
    [GtkChild] private unowned Gtk.Button clear_search_btn;

    public signal void toast_requested (Adw.Toast toast);

    private static bool template_callbacks_bound = false;
    private GLib.Settings settings;
    private Kitsune.Library library;
    private Kitsune.ImageLoader poster_loader;
    private Kitsune.ImageLoader preview_loader;
    private GLib.Object[] signal_sources = {};
    private ulong[] signal_handlers = {};

    public PreferencesWindow (GLib.Settings settings, Kitsune.Library library,
        Kitsune.ImageLoader poster_loader, Kitsune.ImageLoader preview_loader,
        Kitsune.SyncEngine? sync = null) {
        if (!template_callbacks_bound) {
            preferences_bind_template_callback (typeof (PreferencesWindow).class_ref (),
                "on_style_changed", (GLib.Callback) on_style_changed_cb);
            preferences_bind_template_callback (typeof (PreferencesWindow).class_ref (),
                "on_clear_clicked", (GLib.Callback) on_clear_clicked_cb);
            preferences_bind_template_callback (typeof (PreferencesWindow).class_ref (),
                "on_clear_preview_clicked", (GLib.Callback) on_clear_preview_clicked_cb);
            preferences_bind_template_callback (typeof (PreferencesWindow).class_ref (),
                "on_clear_release_clicked", (GLib.Callback) on_clear_release_clicked_cb);
            preferences_bind_template_callback (typeof (PreferencesWindow).class_ref (),
                "on_clear_progress_clicked", (GLib.Callback) on_clear_progress_clicked_cb);
            preferences_bind_template_callback (typeof (PreferencesWindow).class_ref (),
                "on_clear_tags_clicked", (GLib.Callback) on_clear_tags_clicked_cb);
            template_callbacks_bound = true;
        }
        Object ();
        this.settings = settings;
        this.library = library;
        this.poster_loader = poster_loader;
        this.preview_loader = preview_loader;

        settings.bind ("release-page-style", style_toggle, "active-name",
            GLib.SettingsBindFlags.DEFAULT);
        update_style ();
        settings.bind ("accent-mobile-enabled", mobile_enabled_row, "active",
            GLib.SettingsBindFlags.DEFAULT);
        settings.bind ("accent-glass-effect", glass_effect_row, "active",
            GLib.SettingsBindFlags.DEFAULT);
        settings.bind ("accent-color-points", color_points_row, "value",
            GLib.SettingsBindFlags.DEFAULT);
        settings.bind ("accent-fade-duration", fade_duration_row, "value",
            GLib.SettingsBindFlags.DEFAULT);
        settings.bind ("blur-unwatched-episodes", blur_unwatched_row, "active",
            GLib.SettingsBindFlags.DEFAULT);
        settings.bind ("player-show-close-button", close_button_row, "active",
            GLib.SettingsBindFlags.DEFAULT);
        settings.bind ("player-show-rotate-button", rotate_button_row, "active",
            GLib.SettingsBindFlags.DEFAULT);
        settings.bind ("auto-collections-watch-events", auto_watch_events_row, "active",
            GLib.SettingsBindFlags.DEFAULT);
        settings.bind ("auto-collections-idle-scan", auto_idle_scan_row, "active",
            GLib.SettingsBindFlags.DEFAULT);
        settings.bind ("adult-warning-disabled", adult_warning_row, "active",
            GLib.SettingsBindFlags.DEFAULT | GLib.SettingsBindFlags.INVERT_BOOLEAN);
        settings.bind ("navbar-sync", navbar_sync_row, "active",
            GLib.SettingsBindFlags.DEFAULT);
        settings.bind ("volume", volume_row, "value", GLib.SettingsBindFlags.DEFAULT);

        bind_combo ("preferred-quality", quality_row, QUALITY_VALUES);
        bind_combo ("tags-view-mode", tags_mode_row, TAGS_MODES);
        bind_combo ("navbar-sheet-style", navbar_sheet_style_row, SHEET_STYLES);
        track_signal (clear_search_btn,
            clear_search_btn.clicked.connect (() => clear_search_index ()));
        update_mobile_sensitivity ();
        track_signal (navbar_sync_row,
            navbar_sync_row.notify["active"].connect (update_mobile_sensitivity));

        var reference = GLib.WeakRef (this);
        Kitsune.DisplayRotator.check_available ((available) => {
            var dialog = (PreferencesWindow?) reference.get ();
            if (dialog != null && available) {
                dialog.rotate_button_row.visible = true;
            }
        });

        refresh_counts ();
        native_playback_group.visible = true;
        quality_row.visible = true;
        volume_row.visible = true;
        native_tags_group.visible = true;
        tags_mode_row.visible = true;
        native_search_group.visible = true;
        search_size_row.visible = true;
    }

    private void bind_combo (string key, Adw.ComboRow row, string[] values) {
        sync_combo (key, row, values);
        track_signal (row, row.notify["selected"].connect (() => {
            uint selected = row.selected;
            if (selected >= values.length) {
                return;
            }
            string value = values[(int) selected];
            if (settings.get_string (key) != value) {
                settings.set_string (key, value);
            }
        }));
        track_signal (settings,
            settings.changed[key].connect (() => sync_combo (key, row, values)));
    }

    private void track_signal (GLib.Object source, ulong handler) {
        signal_sources += source;
        signal_handlers += handler;
    }

    public override void dispose () {
        for (int i = 0; i < signal_handlers.length; i++) {
            GLib.SignalHandler.disconnect (signal_sources[i], signal_handlers[i]);
        }
        signal_sources = {};
        signal_handlers = {};
        base.dispose ();
    }

    private void sync_combo (string key, Adw.ComboRow row, string[] values) {
        string value = settings.get_string (key);
        uint selected = 0;
        for (int i = 0; i < values.length; i++) {
            if (values[i] == value) {
                selected = i;
                break;
            }
        }
        if (row.selected != selected) {
            row.selected = selected;
        }
    }

    private void update_style () {
        string style = style_toggle.active_name ?? "classic";
        if (style == "accent") {
            style_description.label = _ ("Gradient background from poster accent colors");
            accent_group.visible = true;
        } else {
            style_description.label = _ ("Standard layout without background effects");
            accent_group.visible = false;
        }
    }

    private void update_mobile_sensitivity () {
        navbar_mobile_group.sensitive = !navbar_sync_row.active;
    }

    private void refresh_counts () {
        cache_size_row.subtitle = Kitsune.StorageUsage.format_usage (
            Kitsune.StorageUsage.file_count (poster_loader.cache_root),
            Kitsune.StorageUsage.directory_size (poster_loader.cache_root));
        preview_size_row.subtitle = Kitsune.StorageUsage.format_usage (
            Kitsune.StorageUsage.file_count (preview_loader.cache_root),
            Kitsune.StorageUsage.directory_size (preview_loader.cache_root));
        release_size_row.subtitle = Kitsune.StorageUsage.release_usage (library.release_cache);
        search_size_row.subtitle = Kitsune.StorageUsage.search_index_usage (library.search_index);
        watch_size_row.subtitle = Kitsune.StorageUsage.watch_usage (
            library.paths.data_dir.get_child ("watch_positions.json"));
        tags_size_row.subtitle = Kitsune.StorageUsage.tags_usage (
            library.paths.data_dir.get_child ("tags.json"));
    }

    private void report (bool success, string success_message, string failure_message) {
        toast_requested (new Adw.Toast (success ? success_message : failure_message) { timeout = 4 });
    }

    private void clear_posters () {
        bool success = Kitsune.StorageUsage.clear_directory (poster_loader.cache_root);
        if (success) {
            refresh_counts ();
        }
        report (success, _ ("Posters cleared"), _ ("Failed to clear posters"));
    }

    private void clear_previews () {
        bool success = Kitsune.StorageUsage.clear_directory (preview_loader.cache_root);
        if (success) {
            refresh_counts ();
        }
        report (success, _ ("Episode previews cleared"), _ ("Failed to clear episode previews"));
    }

    private void clear_releases () {
        bool success = true;
        try {
            library.release_cache.clear_all ();
        } catch (GLib.Error error) {
            success = false;
        }
        if (success) {
            refresh_counts ();
        }
        report (success, _ ("Release cache cleared"), _ ("Failed to clear release cache"));
    }

    private void clear_search_index () {
        bool success = true;
        try {
            library.search_index.clear_all ();
        } catch (GLib.Error error) {
            success = false;
        }
        if (success) {
            refresh_counts ();
        }
        report (success, _ ("Search index cleared"), _ ("Failed to clear search index"));
    }

    private void confirm_positions () {
        Kitsune.ConfirmationDialog.confirm (get_root () as Gtk.Window,
            _ ("Clear Watch Progress?"),
            _ ("Watch progress will be removed from this device."), () => {
                bool success = library.clear_all_positions ();
                if (success) {
                    refresh_counts ();
                }
                report (success, _ ("Watch progress cleared"), _ ("Failed to clear watch progress"));
            });
    }

    private void confirm_tags () {
        Kitsune.ConfirmationDialog.confirm (get_root () as Gtk.Window,
            _ ("Clear Tags and Favorites?"),
            _ ("Tags, favorites and collection memberships will be removed from this device."), () => {
                bool success = library.clear_all_tags ();
                if (success) {
                    refresh_counts ();
                }
                report (success, _ ("Tags and favorites cleared"), _ ("Failed to clear tags and favorites"));
            });
    }

    private static void on_style_changed_cb (Adw.ToggleGroup group, GLib.ParamSpec pspec,
                                             PreferencesWindow self) {
        self.update_style ();
    }

    private static void on_clear_clicked_cb (Gtk.Button button, PreferencesWindow self) {
        self.clear_posters ();
    }

    private static void on_clear_preview_clicked_cb (Gtk.Button button, PreferencesWindow self) {
        self.clear_previews ();
    }

    private static void on_clear_release_clicked_cb (Gtk.Button button, PreferencesWindow self) {
        self.clear_releases ();
    }

    private static void on_clear_progress_clicked_cb (Gtk.Button button, PreferencesWindow self) {
        self.confirm_positions ();
    }

    private static void on_clear_tags_clicked_cb (Gtk.Button button, PreferencesWindow self) {
        self.confirm_tags ();
    }
}
