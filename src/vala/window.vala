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
    [GtkChild] private unowned Adw.MultiLayoutView multi;
    [GtkChild] private unowned Gtk.Button filter_btn;
    [GtkChild] private unowned Gtk.Button refresh_btn;
    [GtkChild] private unowned Adw.WindowTitle sidebar_title;
    [GtkChild] private unowned Adw.Banner session_expired_banner;
    [GtkChild] private unowned Adw.ToastOverlay toast_overlay;
    [GtkChild] private unowned Gtk.Button mode_btn;
    [GtkChild] private unowned Gtk.Button add_tag_btn;
    [GtkChild] private unowned Gtk.Button delete_tag_btn;
    [GtkChild] private unowned Gtk.Box narrow_tabs_box;

    public ApiClient client { get; construct; }
    public ImageLoader image_loader { get; construct; }
    public Library? library { get; construct; }
    public GLib.Settings? settings { get; construct; }

    private CatalogView catalog_view;
    private TagsView? tags_view = null;
    private string[] sidebar_tab_ids = {};
    private string[] narrow_tab_ids = {};
    private Gtk.Button[] narrow_tab_buttons = {};
    private Adw.Banner? storage_banner = null;
    private ulong warning_handler = 0;
    private ulong suggest_handler = 0;
    private string[] shown_suggestions = {};
    private int pending_warnings = 0;
    private bool suppress_sidebar_callback = false;
    private bool narrow = false;

    public Window (ApiClient client, ImageLoader image_loader,
                   Library? library = null, GLib.Settings? settings = null) {
        Object (client: client, image_loader: image_loader, library: library, settings: settings);
    }

    construct {
        string? width_override = GLib.Environment.get_variable ("KITSUNE_WINDOW_WIDTH");
        if (width_override != null && width_override.length > 0) {
            default_width = int.parse (width_override);
        }

        var provider = new Gtk.CssProvider ();
        provider.load_from_string (NAV_CSS);
        Gtk.StyleContext.add_provider_for_display (
            Gdk.Display.get_default (), provider,
            Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        );

        var preferences = new GLib.SimpleAction ("preferences", null);
        preferences.activate.connect (() => {});
        add_action (preferences);

        sidebar_title.title = "Kitsune";
        auth_sidebar_list.visible = false;
        session_expired_banner.revealed = false;
        filter_btn.visible = false;
        refresh_btn.visible = true;
        back_btn.visible = false;
        narrow_back_btn.visible = false;
        wide_content_title.title = "Catalog";
        narrow_content_title.title = "Catalog";

        sidebar_tab_ids = visible_tab_ids (false);
        foreach (var tab_id in sidebar_tab_ids) {
            var row = new Adw.ActionRow () {
                title = tab_id == "tags" ? "Favorites and Tags" : "Catalog",
                icon_name = tab_id == "tags"
                    ? "net.armatik.Kitsune.starred-symbolic"
                    : "net.armatik.Kitsune.view-grid-symbolic",
                activatable = true
            };
            sidebar_list.append (row);
        }
        suppress_sidebar_callback = true;
        sidebar_list.select_row (sidebar_list.get_row_at_index (0));
        suppress_sidebar_callback = false;
        build_bottom_bar ();
        mode_btn.visible = false;
        add_tag_btn.visible = false;
        delete_tag_btn.visible = false;

        client.transport.network_error.connect (() => { offline_banner.revealed = true; });
        client.transport.network_ok.connect (() => { offline_banner.revealed = false; });
        offline_banner.revealed = client.transport.offline;

        catalog_view = new CatalogView (client, image_loader);
        catalog_view.release_activated.connect (show_release);
        content_stack.add_named (catalog_view, "catalog");
        content_stack.visible_child_name = "catalog";
        nav_view.pushed.connect (() => update_content_header ());
        nav_view.popped.connect (() => update_content_header ());
        update_nav_tabs ("catalog");
        if (library != null) {
            setup_storage_banner ();
        }
    }

    private string[] visible_tab_ids (bool narrow) {
        string raw = "[\"catalog\",\"tags\"]";
        if (settings != null) {
            bool sync = settings.get_boolean ("navbar-sync");
            raw = settings.get_string (narrow && !sync ? "navbar-mobile" : "navbar-desktop");
        }
        string[] result = {};
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (raw, -1);
            var root = parser.get_root ();
            if (root != null && root.get_node_type () == Json.NodeType.ARRAY) {
                var array = root.get_array ();
                for (uint index = 0; index < array.get_length (); index++) {
                    var element = array.get_element (index);
                    if (element.get_node_type () != Json.NodeType.VALUE ||
                        element.get_value_type () != typeof (string)) {
                        continue;
                    }
                    string tab_id = element.get_string ();
                    if (tab_id != "catalog" && tab_id != "tags") {
                        continue;
                    }
                    if (tab_id == "tags" && library == null) {
                        continue;
                    }
                    bool duplicate = false;
                    foreach (var existing in result) {
                        if (existing == tab_id) {
                            duplicate = true;
                        }
                    }
                    if (!duplicate) {
                        result += tab_id;
                    }
                }
            }
        } catch (GLib.Error error) {
            result = {};
        }
        if (result.length == 0) {
            result = { "catalog" };
        }
        return result;
    }

    private void build_bottom_bar () {
        var child = narrow_tabs_box.get_first_child ();
        while (child != null) {
            var next = child.get_next_sibling ();
            narrow_tabs_box.remove (child);
            child = next;
        }
        narrow_tab_ids = {};
        narrow_tab_buttons = {};
        foreach (var tab_id in visible_tab_ids (narrow)) {
            if (narrow_tab_ids.length >= 3) {
                break;
            }
            var button = new Gtk.Button () { css_classes = { "flat", "nav-tab" } };
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) { halign = Gtk.Align.CENTER };
            box.append (new Gtk.Image.from_icon_name (tab_id == "tags"
                ? "net.armatik.Kitsune.starred-symbolic"
                : "net.armatik.Kitsune.view-grid-symbolic"));
            box.append (new Gtk.Label (tab_id == "tags" ? "Favorites" : "Catalog") {
                css_classes = { "caption" }
            });
            button.child = box;
            string captured = tab_id;
            button.clicked.connect (() => { switch_tab (captured); });
            narrow_tabs_box.append (button);
            narrow_tab_ids += tab_id;
            narrow_tab_buttons += button;
        }
    }

    private void ensure_tags_view () {
        if (tags_view != null || library == null) {
            return;
        }
        tags_view = new TagsView (library, client, image_loader);
        tags_view.release_activated.connect (show_release);
        tags_view.navigation_changed.connect (() => { update_content_header (); });
        tags_view.set_narrow (narrow);
        content_stack.add_named (tags_view, "tags");
    }

    private void switch_tab (string name) {
        nav_view.pop_to_tag ("main");
        if (tags_view != null && tags_view.in_releases) {
            tags_view.go_back ();
        }
        if (name == "tags") {
            ensure_tags_view ();
            tags_view.refresh ();
        }
        content_stack.visible_child_name = name;
        sync_sidebar_selection (name);
        update_content_header ();
        update_nav_tabs (name);
    }

    private void sync_sidebar_selection (string name) {
        int index = 0;
        foreach (var tab_id in sidebar_tab_ids) {
            if (tab_id == name) {
                suppress_sidebar_callback = true;
                sidebar_list.select_row (sidebar_list.get_row_at_index (index));
                suppress_sidebar_callback = false;
                return;
            }
            index++;
        }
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

    private void update_content_header () {
        string tab = content_stack.visible_child_name;
        bool at_main = nav_view.visible_page.tag == "main";
        bool tags_in_releases = tab == "tags" && tags_view != null && tags_view.in_releases;
        string title = tab == "tags" ? "Favorites and Tags" : "Catalog";
        if (at_main && tags_in_releases) {
            title = tags_view.current_tag_name;
        }
        var pushed_tag_page = nav_view.visible_page.child as TagReleasesView;
        if (!at_main && pushed_tag_page != null) {
            title = TagStyle.display_name (pushed_tag_page.tag);
        }
        wide_content_title.title = title;
        narrow_content_title.title = title;
        back_btn.visible = !at_main || tags_in_releases;
        narrow_back_btn.visible = !at_main || tags_in_releases;
        filter_btn.visible = tab == "catalog";
        refresh_btn.visible = tab == "catalog" || pushed_tag_page != null;
        add_tag_btn.visible = at_main && tab == "tags" && tags_view != null && !tags_in_releases && library != null;
        delete_tag_btn.visible = at_main && tags_in_releases
            && tags_view.current_tag != null && !tags_view.current_tag.builtin;
    }

    private void show_release (Release release) {
        var view = new ReleaseView (release, client, image_loader, library);
        view.related_activated.connect (show_release);
        view.home_requested.connect (() => {
            nav_view.pop_to_tag ("main");
            update_content_header ();
        });
        view.tag_pill_clicked.connect (navigate_to_tag);
        view.toast_requested.connect (add_toast);
        nav_view.push (view);
    }

    private void navigate_to_tag (Tag tag) {
        if (library == null) {
            return;
        }
        var releases_view = new TagReleasesView (tag, library, client, image_loader);
        releases_view.release_activated.connect (show_release);
        releases_view.set_narrow (narrow);
        var page = new Adw.NavigationPage (releases_view, TagStyle.display_name (tag));
        nav_view.push (page);
    }

    public void add_toast (Adw.Toast toast) {
        toast_overlay.add_toast (toast);
    }

    private void setup_storage_banner () {
        storage_banner = new Adw.Banner ("") { revealed = false, button_label = "Recover" };
        storage_banner.button_clicked.connect (on_storage_recover_clicked);
        var box = nav_view.get_parent () as Gtk.Box;
        box.insert_child_after (storage_banner, nav_view);
        warning_handler = connect_storage_warning (library, this);
        suggest_handler = connect_collection_suggested (library, this);
        library.refresh_status ();
        if (library.writes_blocked && !storage_banner.revealed) {
            storage_banner.title = "Library storage is read-only";
            storage_banner.revealed = true;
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
        var dialog = new Adw.AlertDialog (null, null) {
            heading = "Reset Library Storage?",
            body = "Corrupted library files were preserved as .corrupt backups. Resetting starts with empty favorites and watch progress. This cannot be undone."
        };
        dialog.add_response ("cancel", "Cancel");
        dialog.add_response ("reset", "Reset");
        dialog.set_response_appearance ("reset", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.set_default_response ("cancel");
        dialog.set_close_response ("cancel");
        dialog.response.connect ((response) => {
            if (response == "reset") {
                bool failed = false;
                try {
                    if (!library.tags_store.load_store ().can_write) {
                        library.recover_tags ();
                    }
                } catch (GLib.Error error) {
                    failed = true;
                    GLib.warning ("Tag storage recovery failed: %s", error.message);
                }
                try {
                    if (!library.positions.load ().can_write) {
                        library.recover_positions ();
                    }
                } catch (GLib.Error error) {
                    failed = true;
                    GLib.warning ("Watch-position recovery failed: %s", error.message);
                }
                pending_warnings = 0;
                library.refresh_status ();
                if (!failed && pending_warnings == 0 && !library.writes_blocked) {
                    storage_banner.revealed = false;
                }
                if (failed) {
                    add_toast (new Adw.Toast ("Recovery failed; the storage warning stays visible"));
                }
                if (tags_view != null) {
                    tags_view.refresh ();
                }
            }
        });
        dialog.present (this);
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
        var raw = library.release_cache.get (action.release_id);
        if (raw != null) {
            try {
                title = new Release.from_json (raw).name.main;
            } catch (CoreError error) {
            }
        }
        string text = title.length > 0
            ? "«%s» — move to %s?".printf (title, target)
            : "Move to %s?".printf (target);
        var toast = new Adw.Toast (text) { button_label = "Move", timeout = 15 };
        toast.button_clicked.connect (() => {
            if (action.from_tag == null) {
                library.set_membership (action.to_tag, action.release_id, true);
            } else {
                library.move_collection (action.release_id, action.from_tag, action.to_tag);
            }
        });
        add_toast (toast);
    }

    [GtkCallback]
    private void on_retry () {
        var release_view = nav_view.visible_page as ReleaseView;
        if (release_view != null) {
            release_view.retry ();
            return;
        }
        var pushed_tag_page = nav_view.visible_page.child as TagReleasesView;
        if (pushed_tag_page != null) {
            pushed_tag_page.refresh ();
        } else {
            catalog_view.retry ();
        }
    }

    [GtkCallback]
    private void on_sidebar_row_selected (Gtk.ListBoxRow? row) {
        if (suppress_sidebar_callback || row == null) {
            return;
        }
        int index = row.get_index ();
        if (index >= 0 && index < sidebar_tab_ids.length) {
            switch_tab (sidebar_tab_ids[index]);
        }
    }

    [GtkCallback]
    private void on_refresh_clicked () {
        var release_view = nav_view.visible_page as ReleaseView;
        if (release_view != null) {
            release_view.refresh ();
            return;
        }
        var pushed_tag_page = nav_view.visible_page.child as TagReleasesView;
        if (pushed_tag_page != null) {
            pushed_tag_page.refresh ();
        } else if (content_stack.visible_child_name == "tags" && tags_view != null) {
            tags_view.refresh ();
        } else {
            catalog_view.refresh ();
        }
    }

    [GtkCallback]
    private void on_back_clicked () {
        if (nav_view.visible_page.tag != "main") {
            nav_view.pop ();
        } else if (content_stack.visible_child_name == "tags" && tags_view != null && tags_view.in_releases) {
            tags_view.go_back ();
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
        build_bottom_bar ();
        update_nav_tabs (content_stack.visible_child_name);
        catalog_view.set_narrow (true);
        if (tags_view != null) {
            tags_view.set_narrow (true);
        }
        var pushed_tag_page = nav_view.visible_page.child as TagReleasesView;
        if (pushed_tag_page != null) {
            pushed_tag_page.set_narrow (true);
        }
    }

    [GtkCallback]
    private void on_narrow_unapply () {
        narrow = false;
        build_bottom_bar ();
        update_nav_tabs (content_stack.visible_child_name);
        catalog_view.set_narrow (false);
        if (tags_view != null) {
            tags_view.set_narrow (false);
        }
        var pushed_tag_page = nav_view.visible_page.child as TagReleasesView;
        if (pushed_tag_page != null) {
            pushed_tag_page.set_narrow (false);
        }
    }

    public override void dispose () {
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
        base.dispose ();
    }

    [GtkCallback] private void on_filter_clicked () {}
    [GtkCallback] private void on_search_clicked () {}
    [GtkCallback] private void on_mode_toggled () {}
    [GtkCallback] private void on_session_banner_login () {}
}
