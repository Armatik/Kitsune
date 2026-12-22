// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class TagPopover : Gtk.Popover {
        private const string POPOVER_CSS = ".tag-popover-emoji { font-size: 22px; }";
        private static bool css_registered = false;

        public signal void collection_moved (string from_tag, string to_tag);

        private int release_id;
        private Library library;
        private Gtk.SearchEntry search;
        private Gtk.ListBox list;
        private Gtk.Box not_found;
        private Gtk.ListBoxRow[] rows = {};
        private string[] row_haystacks = {};
        private ulong tags_handler = 0;
        private bool server_actions_available = true;

        public TagPopover (int release_id, Library library) {
            this.release_id = release_id;
            this.library = library;
            if (!css_registered) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string (POPOVER_CSS);
                Gtk.StyleContext.add_provider_for_display (
                    Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                css_registered = true;
            }
            has_arrow = true;

            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                margin_top = 8, margin_bottom = 8, margin_start = 8, margin_end = 8,
                width_request = 240
            };
            var search_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
            search = new Gtk.SearchEntry () { placeholder_text = _("Search tags…"), hexpand = true };
            search.search_changed.connect (on_search_changed);
            search_row.append (search);
            var add_btn = new Gtk.Button.from_icon_name ("list-add-symbolic") {
                css_classes = { "suggested-action" },
                valign = Gtk.Align.CENTER,
                tooltip_text = _("Create new tag")
            };
            add_btn.clicked.connect (on_create_clicked);
            search_row.append (add_btn);
            box.append (search_row);

            list = new Gtk.ListBox () {
                selection_mode = Gtk.SelectionMode.NONE,
                css_classes = { "boxed-list" },
                margin_top = 4
            };
            box.append (list);

            not_found = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                margin_top = 12, margin_bottom = 8, visible = false
            };
            not_found.append (new Gtk.Label (_("Tag not found")) { css_classes = { "dim-label" } });
            not_found.append (new Gtk.Label (_("Press + to create it")) { css_classes = { "dim-label", "caption" } });
            box.append (not_found);

            child = box;
            populate ();
            tags_handler = library.tags_changed.connect (on_tags_changed);
        }

        public override void dispose () {
            if (tags_handler != 0) {
                GLib.SignalHandler.disconnect (library, tags_handler);
                tags_handler = 0;
            }
            base.dispose ();
        }

        public void set_server_actions_available (bool available) {
            if (server_actions_available == available) {
                return;
            }
            server_actions_available = available;
            populate ();
        }

        private void on_tags_changed (int changed_id) {
            if (changed_id == 0 || changed_id == release_id) {
                populate ();
            }
        }

        private static void bind_toggle (Gtk.CheckButton check, TagPopover popover, string tag_id) {
            var reference = WeakRef (popover);
            check.toggled.connect ((button) => {
                var target = reference.get () as TagPopover;
                if (target != null) {
                    target.on_tag_toggled (tag_id, button.active);
                }
            });
        }

        private void populate () {
            var child = list.get_first_child ();
            while (child != null) {
                var next = child.get_next_sibling ();
                list.remove (child);
                child = next;
            }
            rows = {};
            row_haystacks = {};
            var snapshot = library.tags_snapshot ();
            if (snapshot == null) {
                return;
            }
            var member_ids = new GLib.HashTable<string, bool> (str_hash, str_equal);
            foreach (var tag in snapshot.tags_for_release (release_id)) {
                member_ids.insert (tag.id, true);
            }
            foreach (var tag in snapshot.get_tags ()) {
                var row = new Adw.ActionRow () { title = TagStyle.display_name (tag), use_markup = false };
                if (tag.icon_type == "emoji") {
                    row.add_prefix (new Gtk.Label (tag.icon_value) { css_classes = { "tag-popover-emoji" } });
                } else if (tag.icon_type == "symbolic") {
                    var image = new Gtk.Image.from_icon_name (tag.icon_value) { pixel_size = 20 };
                    if (tag.color != null) {
                        var css = new Gtk.CssProvider ();
                        css.load_from_string ("image { color: %s; }".printf (tag.color));
                        image.get_style_context ().add_provider (css, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                    }
                    row.add_prefix (image);
                } else {
                    row.add_prefix (TagStyle.create_color_circle (tag.icon_value, 22));
                }
                bool synced = tag.id == "favorites" || CollectionRegistry.find_by_tag (tag.id) != null;
                var check = new Gtk.CheckButton () {
                    active = member_ids.contains (tag.id),
                    sensitive = !synced || server_actions_available,
                    valign = Gtk.Align.CENTER
                };
                bind_toggle (check, this, tag.id);
                row.add_suffix (check);
                row.activatable_widget = check;
                list.append (row);
                rows += row;
                row_haystacks += TagStyle.display_name (tag).down () + "\n" + tag.name.down ();
            }
            on_search_changed ();
        }

        private void on_tag_toggled (string tag_id, bool activating) {
            bool synced = tag_id == "favorites" || CollectionRegistry.find_by_tag (tag_id) != null;
            if (synced && !server_actions_available) {
                populate ();
                return;
            }
            if (activating && CollectionRegistry.find_by_tag (tag_id) != null) {
                var snapshot = library.tags_snapshot ();
                string? previous = snapshot == null
                    ? null : AutoCollections.current_user_collection (release_id, snapshot);
                if (previous != null && previous != tag_id) {
                    if (library.move_collection (release_id, previous, tag_id)) {
                        collection_moved (previous, tag_id);
                        populate ();
                        return;
                    }
                    populate ();
                    return;
                }
            }
            library.set_membership (tag_id, release_id, activating);
            populate ();
        }

        private void on_search_changed () {
            string text = search.text.down ();
            bool any_visible = false;
            for (int index = 0; index < rows.length; index++) {
                bool visible = text.length == 0 || row_haystacks[index].contains (text);
                rows[index].visible = visible;
                if (visible) {
                    any_visible = true;
                }
            }
            not_found.visible = text.length > 0 && !any_visible;
        }

        private void on_create_clicked () {
            string prefill = search.text.strip ();
            popdown ();
            CreateTagDialog.show (get_root () as Gtk.Window, library, prefill, (tag) => {
                if (tag != null) {
                    library.set_membership (tag.id, release_id, true);
                }
            });
        }
    }
}
