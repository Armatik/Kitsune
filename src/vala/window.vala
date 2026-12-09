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

    public ApiClient client { get; construct; }
    public ImageLoader image_loader { get; construct; }

    private CatalogView catalog_view;
    private bool suppress_sidebar_callback = false;
    private bool narrow = false;

    public Window (ApiClient client, ImageLoader image_loader) {
        Object (client: client, image_loader: image_loader);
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

        var row = new Adw.ActionRow () {
            title = "Catalog",
            icon_name = "net.armatik.Kitsune.view-grid-symbolic",
            activatable = true
        };
        sidebar_list.append (row);
        suppress_sidebar_callback = true;
        sidebar_list.select_row (row);
        suppress_sidebar_callback = false;

        client.transport.network_error.connect (() => { offline_banner.revealed = true; });
        client.transport.network_ok.connect (() => { offline_banner.revealed = false; });
        offline_banner.revealed = client.transport.offline;

        catalog_view = new CatalogView (client, image_loader);
        catalog_view.release_activated.connect (show_release);
        content_stack.add_named (catalog_view, "catalog");
        content_stack.visible_child_name = "catalog";
        nav_view.pushed.connect (() => update_main_header ());
        nav_view.popped.connect (() => update_main_header ());
    }

    private void show_release (Release release) {
        var view = new ReleaseView (release, client, image_loader);
        view.related_activated.connect (show_release);
        view.home_requested.connect (() => {
            nav_view.pop_to_tag ("main");
            update_main_header ();
        });
        nav_view.push (view);
    }

    private void update_main_header () {
        bool at_main = nav_view.visible_page.tag == "main";
        back_btn.visible = !at_main;
        narrow_back_btn.visible = !at_main;
    }

    [GtkCallback]
    private void on_retry () {
        var release_view = nav_view.visible_page as ReleaseView;
        if (release_view != null) {
            release_view.retry ();
        } else {
            catalog_view.retry ();
        }
    }

    [GtkCallback]
    private void on_sidebar_row_selected (Gtk.ListBoxRow? row) {
        if (suppress_sidebar_callback || row == null) {
            return;
        }
        nav_view.pop_to_tag ("main");
        content_stack.visible_child_name = "catalog";
        update_main_header ();
    }

    [GtkCallback]
    private void on_refresh_clicked () {
        var release_view = nav_view.visible_page as ReleaseView;
        if (release_view != null) {
            release_view.refresh ();
        } else {
            catalog_view.refresh ();
        }
    }

    [GtkCallback]
    private void on_back_clicked () {
        nav_view.pop ();
        update_main_header ();
    }

    [GtkCallback]
    private void on_narrow_apply () {
        narrow = true;
        catalog_view.set_narrow (true);
    }

    [GtkCallback]
    private void on_narrow_unapply () {
        narrow = false;
        catalog_view.set_narrow (false);
    }

    [GtkCallback] private void on_filter_clicked () {}
    [GtkCallback] private void on_search_clicked () {}
    [GtkCallback] private void on_mode_toggled () {}
    [GtkCallback] private void on_add_tag_clicked () {}
    [GtkCallback] private void on_delete_tag_clicked () {}
    [GtkCallback] private void on_session_banner_login () {}
}
