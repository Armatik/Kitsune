// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // Presentation port of widgets/tag_card.py (COLOR_MAP, create_color_circle)
    // and ui/__init__.py (resolved_tag_color HIG palettes). Storage stays UI-free.
    public class TagStyle : Object {
        public static string color_hex (string color_name) {
            switch (color_name) {
                case "blue": return "#3584e4";
                case "teal": return "#2190a4";
                case "green": return "#3a944a";
                case "yellow": return "#c88800";
                case "orange": return "#e66100";
                case "red": return "#c01c28";
                case "pink": return "#d56199";
                case "purple": return "#9141ac";
                default: return "#6e7781";
            }
        }

        public static string[] color_names () {
            return { "blue", "teal", "green", "yellow", "orange", "red", "pink", "purple", "slate" };
        }

        public static string color_display_name (string color_name) {
            switch (color_name) {
                case "blue": return "Blue";
                case "teal": return "Teal";
                case "green": return "Green";
                case "yellow": return "Yellow";
                case "orange": return "Orange";
                case "red": return "Red";
                case "pink": return "Pink";
                case "purple": return "Purple";
                case "slate": return "Slate";
                default: return color_name;
            }
        }

        public static string display_name (Tag tag) {
            // Builtin names are stored in English; gettext lands in Phase 6.
            return tag.name;
        }

        public static string? resolved_color (Tag tag) {
            bool dark = Adw.StyleManager.get_default ().dark;
            switch (tag.id) {
                case "favorites": return dark ? "#f6d32d" : "#e5a50a";
                case "watching": return "#dc8add";
                case "watched": return dark ? "#57e389" : "#26a269";
                case "planned": return dark ? "#62a0ea" : "#1c71d8";
                case "postponed": return dark ? "#ffa348" : "#c64600";
                case "abandoned": return dark ? "#f66151" : "#c01c28";
                default: return tag.color;
            }
        }

        public static string collection_name (string tag_id) {
            switch (tag_id) {
                case "watching": return "Watching";
                case "watched": return "Watched";
                case "planned": return "Planned";
                case "postponed": return "Postponed";
                case "abandoned": return "Abandoned";
                default: return tag_id;
            }
        }

        public static Gtk.Box create_color_circle (string color_name, int size = 28) {
            var circle = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                width_request = size,
                height_request = size,
                halign = Gtk.Align.CENTER,
                valign = Gtk.Align.CENTER
            };
            var css = new Gtk.CssProvider ();
            css.load_from_string (
                "box { background: %s; border-radius: 50%%; min-width: %dpx; min-height: %dpx; border: 1.5px solid alpha(currentColor, 0.2); }"
                    .printf (color_hex (color_name), size, size));
            circle.get_style_context ().add_provider (css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            return circle;
        }

        public static Gtk.Widget create_icon (Tag tag, int pixel_size) {
            if (tag.icon_type == "emoji") {
                return new Gtk.Label (tag.icon_value);
            }
            if (tag.icon_type == "symbolic") {
                var image = new Gtk.Image.from_icon_name (tag.icon_value) {
                    pixel_size = pixel_size,
                    valign = Gtk.Align.CENTER
                };
                var color = resolved_color (tag);
                if (color != null) {
                    var css = new Gtk.CssProvider ();
                    css.load_from_string ("image { color: %s; }".printf (color));
                    image.get_style_context ().add_provider (css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                }
                return image;
            }
            return create_color_circle (tag.icon_value, pixel_size);
        }
    }
}
