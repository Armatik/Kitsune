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
    [GtkChild] private unowned Gtk.ListBox navbar_desktop_list;
    [GtkChild] private unowned Gtk.ListBox navbar_mobile_list;
    [GtkChild] private unowned Gtk.ListBox search_categories_list;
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
    private Kitsune.SessionManager? session;
    private Kitsune.ImageLoader poster_loader;
    private Kitsune.ImageLoader preview_loader;
    private GLib.Object[] signal_sources = {};
    private ulong[] signal_handlers = {};
    private string[] desktop_order_ids = {};
    private string[] mobile_order_ids = {};
    private string[] search_order_ids = {};
    private bool rebuilding_order = false;
    private ulong desktop_order_generation = 0;
    private ulong mobile_order_generation = 0;
    private ulong search_order_generation = 0;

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
        this.session = sync?.session;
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

        bind_combo (this, "preferred-quality", quality_row, QUALITY_VALUES);
        bind_combo (this, "tags-view-mode", tags_mode_row, TAGS_MODES);
        bind_combo (this, "navbar-sheet-style", navbar_sheet_style_row, SHEET_STYLES);
        track_signal (clear_search_btn,
            clear_search_btn.clicked.connect (() => clear_search_index ()));
        update_mobile_sensitivity ();
        track_signal (navbar_sync_row,
            navbar_sync_row.notify["active"].connect (update_mobile_sensitivity));
        rebuild_all_order_lists ();
        track_signal (settings, settings.changed["navbar-desktop"].connect (() => {
            if (!rebuilding_order) {
                rebuild_navbar_list ("navbar-desktop");
            }
        }));
        track_signal (settings, settings.changed["navbar-mobile"].connect (() => {
            if (!rebuilding_order) {
                rebuild_navbar_list ("navbar-mobile");
            }
        }));
        track_signal (settings, settings.changed["search-category-order"].connect (() => {
            if (!rebuilding_order) {
                rebuild_search_list ();
            }
        }));

#if ANDROID
        rotate_button_row.visible = true;
#else
        var reference = GLib.WeakRef (this);
        Kitsune.DisplayRotator.check_available ((available) => {
            var dialog = (PreferencesWindow?) reference.get ();
            if (dialog != null && available) {
                dialog.rotate_button_row.visible = true;
            }
        });
#endif

        refresh_counts ();
        native_playback_group.visible = true;
        quality_row.visible = true;
        volume_row.visible = true;
        native_tags_group.visible = true;
        tags_mode_row.visible = true;
        native_search_group.visible = true;
        search_size_row.visible = true;
    }

    private static void bind_combo (PreferencesWindow dialog, string key,
                                    Adw.ComboRow row, string[] values) {
        dialog.sync_combo (key, row, values);
        var reference = GLib.WeakRef (dialog);
        dialog.track_signal (row, row.notify["selected"].connect (() => {
            var target = reference.get () as PreferencesWindow;
            uint selected = row.selected;
            if (target == null || selected >= values.length) {
                return;
            }
            string value = values[(int) selected];
            if (target.settings.get_string (key) != value) {
                target.settings.set_string (key, value);
            }
        }));
        dialog.track_signal (dialog.settings, dialog.settings.changed[key].connect (() => {
            var target = reference.get () as PreferencesWindow;
            if (target != null) {
                target.sync_combo (key, row, values);
            }
        }));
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

    private void rebuild_all_order_lists () {
        rebuild_navbar_list ("navbar-desktop");
        rebuild_navbar_list ("navbar-mobile");
        rebuild_search_list ();
    }

    private void rebuild_navbar_list (string key) {
        if (key == "navbar-desktop") {
            rebuild_order_list (PreferenceOrderKind.NAVBAR, key, navbar_desktop_list,
                out desktop_order_ids);
        } else {
            rebuild_order_list (PreferenceOrderKind.NAVBAR, key, navbar_mobile_list,
                out mobile_order_ids);
        }
    }

    private void rebuild_search_list () {
        rebuild_order_list (PreferenceOrderKind.SEARCH_CATEGORIES, "search-category-order",
            search_categories_list, out search_order_ids);
    }

    private string[] current_order_ids (string key) {
        if (key == "navbar-desktop") {
            return desktop_order_ids;
        }
        if (key == "navbar-mobile") {
            return mobile_order_ids;
        }
        return search_order_ids;
    }

    private Gtk.ListBox order_list_for (string key) {
        if (key == "navbar-desktop") {
            return navbar_desktop_list;
        }
        if (key == "navbar-mobile") {
            return navbar_mobile_list;
        }
        return search_categories_list;
    }

    private ulong next_order_generation (string key) {
        if (key == "navbar-desktop") {
            desktop_order_generation++;
            return desktop_order_generation;
        }
        if (key == "navbar-mobile") {
            mobile_order_generation++;
            return mobile_order_generation;
        }
        search_order_generation++;
        return search_order_generation;
    }

    private ulong current_order_generation (string key) {
        if (key == "navbar-desktop") {
            return desktop_order_generation;
        }
        if (key == "navbar-mobile") {
            return mobile_order_generation;
        }
        return search_order_generation;
    }

    private void rebuild_order_list (PreferenceOrderKind kind, string key,
                                     Gtk.ListBox list, out string[] ids) {
        ulong generation = next_order_generation (key);
        clear_list (list);
        var controller = new PreferenceOrderRows (kind, settings.get_string (key));
        ids = controller.ordered_ids;
        for (int index = 0; index < ids.length; index++) {
            string id = ids[index];
            bool visible = false;
            foreach (var visible_id in controller.visible_ids) {
                if (visible_id == id) {
                    visible = true;
                    break;
                }
            }
            var row = new Adw.ActionRow () { title = order_label (kind, id) };
            row.add_prefix (new Gtk.Image.from_icon_name (order_icon (kind, id)));
            var handle = new Gtk.Image.from_icon_name ("list-drag-handle-symbolic") {
                css_classes = { "dim-label" },
                cursor = new Gdk.Cursor.from_name ("grab", null)
            };
            row.add_prefix (handle);
            var drag = new Gtk.DragSource () { actions = Gdk.DragAction.MOVE };
            GLib.Value value = GLib.Value (typeof (string));
            value.set_string (id);
            drag.content = new Gdk.ContentProvider.for_value (value);
            handle.add_controller (drag);
            var drop = new Gtk.DropTarget (typeof (string), Gdk.DragAction.MOVE);
            connect_drop (drop, key, index, id, generation, this);
            row.add_controller (drop);

            var up = new Gtk.Button.from_icon_name ("go-up-symbolic") {
                tooltip_text = _ ("Move Up"), valign = Gtk.Align.CENTER,
                css_classes = { "flat" }, sensitive = index > 0
            };
            var down = new Gtk.Button.from_icon_name ("go-down-symbolic") {
                tooltip_text = _ ("Move Down"), valign = Gtk.Align.CENTER,
                css_classes = { "flat" }, sensitive = index + 1 < ids.length
            };
            connect_move (up, key, id, -1, this);
            connect_move (down, key, id, 1, this);
            row.add_suffix (up);
            row.add_suffix (down);
            var toggle = new Gtk.Switch () { active = visible, valign = Gtk.Align.CENTER };
            connect_visibility (toggle, key, id, this);
            row.add_suffix (toggle);
            list.append (row);
        }
    }

    private static void clear_list (Gtk.ListBox list) {
        Gtk.ListBoxRow? row;
        while ((row = list.get_row_at_index (0)) != null) {
            list.remove (row);
        }
    }

    private static void connect_visibility (Gtk.Switch toggle, string key, string id,
                                            PreferencesWindow dialog) {
        var reference = GLib.WeakRef (dialog);
        toggle.notify["active"].connect ((source, prop) => {
            var target = (PreferencesWindow?) reference.get ();
            if (target != null) {
                target.change_visibility (key, id, ((Gtk.Switch) source).active);
            }
        });
    }

    private static void connect_move (Gtk.Button button, string key, string id, int delta,
                                      PreferencesWindow dialog) {
        var reference = GLib.WeakRef (dialog);
        button.clicked.connect (() => {
            var target = (PreferencesWindow?) reference.get ();
            if (target != null) {
                target.move_order (key, id, delta);
            }
        });
    }

    private static void connect_drop (Gtk.DropTarget drop, string key, int index,
                                      string target_id, ulong generation,
                                      PreferencesWindow dialog) {
        var reference = GLib.WeakRef (dialog);
        drop.drop.connect ((source, value, x, y) => {
            var target = (PreferencesWindow?) reference.get ();
            if (target == null || value.type () != typeof (string)) {
                return false;
            }
            var row = source.get_widget () as Gtk.ListBoxRow;
            if (row == null) {
                return false;
            }
            return target.drop_order (key, value.get_string (), index, target_id,
                generation, y > row.get_height () / 2.0);
        });
    }

    private void change_visibility (string key, string id, bool visible) {
        var controller = current_controller (key);
        bool changed = controller.set_visible (id, visible);
        persist_order (key, controller, changed);
    }

    private void move_order (string key, string id, int delta) {
        var controller = current_controller (key);
        bool changed = controller.move (id, delta);
        persist_order (key, controller, changed);
    }

    private bool drop_order (string key, string source, int target_index,
                             string target_id, ulong generation, bool after) {
        string[] ids = current_order_ids (key);
        if (generation != current_order_generation (key) ||
            target_index < 0 || target_index >= ids.length ||
            ids[target_index] != target_id) {
            return false;
        }
        var row = order_list_for (key).get_row_at_index (target_index) as Adw.ActionRow;
        if (row == null || row.title != order_label (
            key == "search-category-order" ? PreferenceOrderKind.SEARCH_CATEGORIES
                : PreferenceOrderKind.NAVBAR, target_id)) {
            return false;
        }
        var controller = current_controller (key);
        bool changed = controller.drop (source, ids[target_index], after);
        if (changed) {
            persist_order (key, controller, true);
        }
        return changed;
    }

    private PreferenceOrderRows current_controller (string key) {
        PreferenceOrderKind kind = key == "search-category-order"
            ? PreferenceOrderKind.SEARCH_CATEGORIES : PreferenceOrderKind.NAVBAR;
        return new PreferenceOrderRows (kind, settings.get_string (key));
    }

    private void persist_order (string key, PreferenceOrderRows controller, bool changed) {
        if (changed) {
            rebuilding_order = true;
            settings.set_string (key, controller.serialize ());
            rebuilding_order = false;
        }
        if (key == "search-category-order") {
            rebuild_search_list ();
        } else {
            rebuild_navbar_list (key);
        }
    }

    private static string order_label (PreferenceOrderKind kind, string id) {
        if (kind == PreferenceOrderKind.NAVBAR) {
            return NavbarRegistry.label_for (id);
        }
        switch (id) {
            case "anime": return _ ("Anime");
            case "genres": return _ ("Genres");
            case "franchises": return _ ("Franchises");
            case "tags": return _ ("Tags");
            default: return id;
        }
    }

    private static string order_icon (PreferenceOrderKind kind, string id) {
        if (kind == PreferenceOrderKind.NAVBAR) {
            return NavbarRegistry.icon_for (id);
        }
        switch (id) {
            case "genres": return "net.armatik.Kitsune.genres-symbolic";
            case "franchises": return "net.armatik.Kitsune.franchises-symbolic";
            case "tags": return "net.armatik.Kitsune.starred-symbolic";
            default: return "net.armatik.Kitsune.view-grid-symbolic";
        }
    }

    private void refresh_counts () {
        cache_size_row.subtitle = Kitsune.StorageUsage.image_usage (poster_loader.cache_root);
        preview_size_row.subtitle = Kitsune.StorageUsage.image_usage (preview_loader.cache_root);
        release_size_row.subtitle = Kitsune.StorageUsage.release_usage (library.release_cache, library.paths.cache_dir);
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
        bool success = poster_loader.clear_cache ();
        if (success) {
            refresh_counts ();
        }
        report (success, _ ("Posters cleared"), _ ("Failed to clear posters"));
    }

    private void clear_previews () {
        bool success = preview_loader.clear_cache ();
        if (success) {
            refresh_counts ();
        }
        report (success, _ ("Episode previews cleared"), _ ("Failed to clear episode previews"));
    }

    private void clear_releases () {
        bool success = true;
        try {
            library.release_cache.clear_all ();
            success = PublicReleaseCache.clear_pages (library.paths.cache_dir);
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
        Kitsune.ConfirmationDialog.confirm_for_account (get_root () as Gtk.Window, session,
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
        Kitsune.ConfirmationDialog.confirm_for_account (get_root () as Gtk.Window, session,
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
