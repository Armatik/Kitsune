// SPDX-License-Identifier: GPL-3.0-or-later

[GtkTemplate (ui = "/net/armatik/Kitsune/tag_card.ui")]
public class Kitsune.TagCard : Gtk.FlowBoxChild {
    private const string TAG_CARD_CSS = """
        .tag-card-emoji-bg { font-size: 140px; opacity: 0.35; filter: blur(20px); margin: -30px; }
        .tag-card-bg-emoji { background: alpha(@accent_bg_color, 0.12); border-radius: 12px; }
        .tag-card-icon { font-size: 36px; }
        .tag-card-color-circle { min-width: 36px; min-height: 36px; border-radius: 50%; border: 1.5px solid alpha(currentColor, 0.2); }
        .tag-card-rounded { border-radius: 12px; }
        .tag-card-sync-badge { color: alpha(currentColor, 0.65); }
        .tag-card-delete-badge { min-width: 0; min-height: 0; padding: 5px; color: alpha(currentColor, 0.7); }
        .tag-card-delete-badge image { -gtk-icon-size: 18px; }
        .tag-card-delete-badge:hover { background: alpha(@error_color, 0.9); color: white; }
    """;
    private static bool css_registered = false;

    [GtkChild] private unowned Gtk.Overlay card_overlay;
    [GtkChild] private unowned Gtk.Box card_bg;
    [GtkChild] private unowned Gtk.Label icon_label;
    [GtkChild] private unowned Gtk.Label title_label;
    [GtkChild] private unowned Gtk.Label count_label;
    [GtkChild] private unowned Gtk.Image sync_badge;
    [GtkChild] private unowned Gtk.Button delete_badge;

    public Tag tag { get; construct; }
    public signal void delete_requested (Tag tag);

    // Live session state for the cloud badge. TagsView builds cards without
    // session context, so the window flips this flag on login/logout/sync
    // completion and refreshes the grid; only builtin tags ever show it.
    public static bool synced = false;

    public TagCard (Tag tag) {
        Object (tag: tag);
    }

    construct {
        if (!css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (TAG_CARD_CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }
        card_overlay.add_css_class ("tag-card-rounded");
        // Glow on the overlay (it clips children); cell highlight suppressed.
        add_css_class ("card-hover-cell");
        card_overlay.add_css_class ("card-hover-glow");

        title_label.label = TagStyle.display_name (tag);
        int count = tag.get_releases ().length;
        if (count > 0) {
            count_label.label = count.to_string ();
        } else {
            count_label.visible = false;
        }
        // Cloud badge only for synced builtin tags (favorites + five
        // collections); custom tags never carry it.
        sync_badge.visible = tag.builtin && synced;
        delete_badge.visible = !tag.builtin;
        if (!tag.builtin) {
            delete_badge.clicked.connect (() => { delete_requested (tag); });
        }

        if (tag.icon_type == "emoji") {
            setup_emoji (tag.icon_value);
        } else if (tag.icon_type == "symbolic") {
            setup_symbolic (tag.icon_value);
        } else {
            setup_color (tag.icon_value);
        }
    }

    private void setup_emoji (string emoji) {
        icon_label.label = emoji;
        icon_label.add_css_class ("tag-card-icon");
        card_bg.add_css_class ("tag-card-bg-emoji");
        var bg_label = new Gtk.Label (emoji) {
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.FILL,
            hexpand = true,
            css_classes = { "tag-card-emoji-bg" },
            can_target = false
        };
        card_bg.append (bg_label);
    }

    private void setup_symbolic (string icon_name) {
        icon_label.visible = false;
        var image = new Gtk.Image.from_icon_name (icon_name) {
            pixel_size = 36,
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER
        };
        var color = TagStyle.resolved_color (tag);
        if (color != null) {
            var css = new Gtk.CssProvider ();
            css.load_from_string ("image { color: %s; }".printf (color));
            image.get_style_context ().add_provider (css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        }
        (icon_label.get_parent () as Gtk.Box).prepend (image);
        card_bg.add_css_class ("tag-card-bg-emoji");
    }

    private void setup_color (string color_name) {
        var circle = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            halign = Gtk.Align.CENTER,
            css_classes = { "tag-card-color-circle" }
        };
        var css = new Gtk.CssProvider ();
        css.load_from_string (".tag-card-color-circle { background: %s; }".printf (TagStyle.color_hex (color_name)));
        circle.get_style_context ().add_provider (css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        icon_label.visible = false;
        (icon_label.get_parent () as Gtk.Box).prepend (circle);

        var bg_css = new Gtk.CssProvider ();
        bg_css.load_from_string (
            ".tag-card-bg-colored { background-color: alpha(%s, 0.4); background-image: radial-gradient(circle at center, alpha(white, 0.18) 0%%, alpha(white, 0.06) 35%%, transparent 60%%); border-radius: 12px; }"
                .printf (TagStyle.color_hex (color_name)));
        card_bg.add_css_class ("tag-card-bg-colored");
        card_bg.get_style_context ().add_provider (bg_css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
    }
}
