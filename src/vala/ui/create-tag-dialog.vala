// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public delegate void CreateTagCallback (Tag? tag);

    private delegate void ColorSelectFunc (string color_name);

    public class CreateTagDialog : Object {
        private const string DIALOG_CSS = """
            .color-ring { border-radius: 50%; border: 2.5px solid transparent; padding: 2px; transition: border-color 150ms ease-in-out; }
            .color-ring-selected { border-color: currentColor; }
            .color-ring:hover { border-color: alpha(currentColor, 0.4); }
        """;
        private static bool css_registered = false;

        public static void show (Gtk.Window? parent, Library library, string prefill_name,
                                 owned CreateTagCallback callback) {
            if (!css_registered) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string (DIALOG_CSS);
                Gtk.StyleContext.add_provider_for_display (
                    Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                css_registered = true;
            }
            var dialog = new Adw.AlertDialog (_("New Tag"), null);
            dialog.add_response ("cancel", _("Cancel"));
            dialog.add_response ("create", _("Create"));
            dialog.set_response_appearance ("create", Adw.ResponseAppearance.SUGGESTED);
            dialog.set_default_response ("create");
            dialog.set_close_response ("cancel");

            var existing_names = new GLib.HashTable<string, bool> (str_hash, str_equal);
            var snapshot = library.tags_snapshot ();
            if (snapshot != null) {
                foreach (var tag in snapshot.get_tags ()) {
                    existing_names.insert (tag.name.down (), true);
                }
            }

            var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 12) {
                margin_start = 12, margin_end = 12
            };
            string icon_type = "emoji";
            string icon_value = "⭐";
            string emoji_value = "⭐";

            var type_toggle = new Adw.ToggleGroup () { homogeneous = true };
            type_toggle.add (new Adw.Toggle () { name = "emoji", label = _("Emoji") });
            type_toggle.add (new Adw.Toggle () { name = "color", label = _("Color") });
            type_toggle.active_name = "emoji";
            content.append (type_toggle);

            var emoji_btn = new Gtk.MenuButton () { label = "⭐", valign = Gtk.Align.CENTER, css_classes = { "flat" } };
            var emoji_chooser = new Gtk.EmojiChooser ();
            emoji_btn.popover = emoji_chooser;
            emoji_chooser.emoji_picked.connect ((emoji) => {
                emoji_value = emoji;
                icon_value = emoji;
                emoji_btn.label = emoji;
            });

            var btn_circle = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                width_request = 22, height_request = 22,
                halign = Gtk.Align.CENTER, valign = Gtk.Align.CENTER
            };
            var btn_circle_css = new Gtk.CssProvider ();
            var btn_inner = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) { halign = Gtk.Align.CENTER };
            btn_inner.append (btn_circle);
            btn_inner.append (new Gtk.Image.from_icon_name ("pan-down-symbolic") {
                pixel_size = 10, valign = Gtk.Align.CENTER
            });
            var color_menu_btn = new Gtk.MenuButton () {
                child = btn_inner, valign = Gtk.Align.CENTER, css_classes = { "flat" }
            };
            var color_popover = new Gtk.Popover ();
            var pop_flow = new Gtk.FlowBox () {
                selection_mode = Gtk.SelectionMode.NONE,
                max_children_per_line = 5, min_children_per_line = 5,
                homogeneous = true, column_spacing = 6, row_spacing = 6,
                halign = Gtk.Align.CENTER,
                margin_top = 8, margin_bottom = 8, margin_start = 8, margin_end = 8
            };
            var rings = new GLib.HashTable<string, Gtk.Box> (str_hash, str_equal);
            foreach (var color_name in TagStyle.color_names ()) {
                var ring = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                    halign = Gtk.Align.CENTER, valign = Gtk.Align.CENTER,
                    css_classes = { "color-ring" }
                };
                ring.append (TagStyle.create_color_circle (color_name, 28));
                rings.insert (color_name, ring);
                var fb_child = new Gtk.FlowBoxChild () { child = ring };
                fb_child.set_data<string> ("color-name", color_name);
                pop_flow.append (fb_child);
            }
            color_popover.child = pop_flow;
            color_menu_btn.popover = color_popover;

            var chooser_stack = new Gtk.Stack () { transition_type = Gtk.StackTransitionType.CROSSFADE };
            chooser_stack.add_named (emoji_btn, "emoji");
            chooser_stack.add_named (color_menu_btn, "color");

            var name_row = new Adw.EntryRow () { title = _("Tag name") };
            if (prefill_name.length > 0) {
                name_row.text = prefill_name;
            }
            name_row.add_prefix (new Gtk.Separator (Gtk.Orientation.VERTICAL) {
                margin_top = 8, margin_bottom = 8
            });
            name_row.add_prefix (chooser_stack);
            var name_group = new Adw.PreferencesGroup ();
            name_group.add (name_row);
            content.append (name_group);

            var dup_label = new Gtk.Label (_("A tag with this name already exists")) {
                css_classes = { "error", "caption" },
                visible = false, wrap = true, max_width_chars = 24, xalign = 0
            };
            content.append (dup_label);

            var ring_provider = new Gtk.CssProvider ();

            // Vala has no nested functions: stateful helpers are closures.
            GLib.SourceFunc validate = () => {
                string name = name_row.text.strip ();
                bool is_emoji = icon_type == "emoji";
                if (is_emoji && name.length == 0) {
                    dialog.set_response_enabled ("create", false);
                    dup_label.visible = false;
                    return false;
                }
                string check_name = name.length > 0 ? name
                    : (is_emoji ? icon_value : TagStyle.color_display_name (icon_value));
                if (existing_names.contains (check_name.down ())) {
                    dialog.set_response_enabled ("create", false);
                    dup_label.visible = true;
                    return false;
                }
                dup_label.visible = false;
                dialog.set_response_enabled ("create", true);
                return false;
            };

            ColorSelectFunc select_color = (color_name) => {
                foreach (var entry in rings.get_keys ()) {
                    var ring = rings.lookup (entry);
                    if (entry == color_name) {
                        ring.add_css_class ("color-ring-selected");
                        ring.get_style_context ().add_provider (ring_provider,
                            Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
                    } else {
                        ring.remove_css_class ("color-ring-selected");
                    }
                }
                ring_provider.load_from_string (
                    ".color-ring-selected { border-color: %s; }".printf (TagStyle.color_hex (color_name)));
                icon_value = color_name;
                update_btn_circle (btn_circle, btn_circle_css, color_name);
                validate ();
            };

            pop_flow.child_activated.connect ((fb_child) => {
                select_color (fb_child.get_data<string> ("color-name"));
                color_popover.popdown ();
            });
            select_color ("blue");

            name_row.changed.connect (() => { validate (); });
            type_toggle.notify["active-name"].connect (() => {
                if (type_toggle.active_name == "emoji") {
                    icon_type = "emoji";
                    icon_value = emoji_value;
                    emoji_btn.label = emoji_value;
                    chooser_stack.visible_child_name = "emoji";
                    name_row.title = _("Tag name");
                } else {
                    icon_type = "color";
                    icon_value = "blue";
                    select_color ("blue");
                    chooser_stack.visible_child_name = "color";
                    name_row.title = _("Tag name (optional)");
                }
                validate ();
            });
            validate ();

            dialog.set_extra_child (content);
            dialog.response.connect ((response) => {
                if (response == "create") {
                    string name = name_row.text.strip ();
                    if (name.length == 0) {
                        name = icon_type == "color"
                            ? TagStyle.color_display_name (icon_value) : icon_value;
                    }
                    var tag = library.create_tag (name, icon_type, icon_value);
                    callback (tag);
                    return;
                }
                callback (null);
            });
            dialog.present (parent);
        }

        private static void update_btn_circle (Gtk.Box circle, Gtk.CssProvider css, string color_name) {
            css.load_from_string (
                "box { background: %s; border-radius: 50%%; min-width: 22px; min-height: 22px; border: 1.5px solid alpha(white, 0.25); }"
                    .printf (TagStyle.color_hex (color_name)));
            circle.get_style_context ().add_provider (css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        }
    }
}
