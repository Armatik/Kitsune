// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class TagsView : Gtk.Box, RefreshableView {
        private const string TAGS_CSS =
            ".tag-add-card { border: 2px dashed alpha(currentColor, 0.15); border-radius: 12px; background: none; }";
        private static bool css_registered = false;

        public signal void release_activated (Release release);
        public signal void navigation_changed ();
        public bool is_list_mode { get; private set; }

        private Library library;
        private ApiClient client;
        private ImageLoader image_loader;
        private Gtk.Stack nav_stack;
        private ContentGrid card_grid;
        private Tag? _current_tag = null;
        private bool narrow = false;
        private ulong tags_handler = 0;

        public bool in_releases {
            get { return nav_stack.visible_child_name == "releases"; }
        }

        public Tag? current_tag {
            get { return _current_tag; }
        }

        public string current_tag_name {
            owned get { return _current_tag == null ? "" : TagStyle.display_name (_current_tag); }
        }

        public TagsView (Library library, ApiClient client, ImageLoader image_loader) {
            Object (orientation: Gtk.Orientation.VERTICAL);
            this.library = library;
            this.client = client;
            this.image_loader = image_loader;
            if (!css_registered) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string (TAGS_CSS);
                Gtk.StyleContext.add_provider_for_display (
                    Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                css_registered = true;
            }
            nav_stack = new Gtk.Stack () {
                transition_type = Gtk.StackTransitionType.SLIDE_LEFT_RIGHT
            };
            card_grid = new ContentGrid ();
            card_grid.child_activated.connect (on_card_activated);
            nav_stack.add_named (card_grid, "main");
            nav_stack.add_named (new Gtk.Box (Gtk.Orientation.VERTICAL, 0), "releases");
            append (nav_stack);
            tags_handler = connect_tags_changed (library, this);
            populate ();
        }

        private static ulong connect_tags_changed (Library library, TagsView view) {
            var weak_view = GLib.WeakRef (view);
            return library.tags_changed.connect ((release_id) => {
                var current = weak_view.get () as TagsView;
                if (current != null) {
                    current.refresh ();
                }
            });
        }

        public override void dispose () {
            if (tags_handler != 0) {
                GLib.SignalHandler.disconnect (library, tags_handler);
                tags_handler = 0;
            }
            base.dispose ();
        }

        public void refresh () {
            populate ();
        }

        public void toggle_mode () {
            set_view_mode (!is_list_mode);
        }

        public void set_view_mode (bool list_mode) {
            if (is_list_mode == list_mode) {
                return;
            }
            is_list_mode = list_mode;
            populate ();
        }

        public void go_back () {
            nav_stack.visible_child_name = "main";
            _current_tag = null;
            navigation_changed ();
        }

        public void set_narrow (bool narrow) {
            this.narrow = narrow;
            card_grid.set_narrow (narrow);
            var releases = nav_stack.get_child_by_name ("releases") as TagReleasesView;
            if (releases != null) {
                releases.set_narrow (narrow);
            }
        }

        public void delete_current_tag () {
            if (_current_tag != null) {
                confirm_delete_tag (_current_tag);
            }
        }

        private void populate () {
            card_grid.clear (true);
            var snapshot = library.tags_snapshot ();
            if (is_list_mode) {
                populate_list (snapshot);
            } else {
                populate_cards (snapshot);
            }
            card_grid.append_child (make_add_card ());
        }

        private void populate_cards (TagsSnapshot? snapshot) {
            if (snapshot != null) {
                foreach (var tag in snapshot.get_tags ()) {
                    var card = new TagCard (tag);
                    card.delete_requested.connect ((t) => { confirm_delete_tag (t); });
                    card_grid.append_child (card);
                }
            }
        }

        private void populate_list (TagsSnapshot? snapshot) {
            if (snapshot == null) {
                return;
            }
            foreach (var tag in snapshot.get_tags ()) {
                var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
                    margin_start = 12, margin_end = 12, margin_top = 10, margin_bottom = 10
                };
                row.append (TagStyle.create_icon (tag, 24));
                row.append (new Gtk.Label (TagStyle.display_name (tag)) {
                    xalign = 0, hexpand = true
                });
                var button = new Gtk.Button.from_icon_name ("net.armatik.Kitsune.user-trash-symbolic") {
                    tooltip_text = _("Delete Tag"),
                    valign = Gtk.Align.CENTER
                };
                button.add_css_class ("flat");
                button.clicked.connect (() => { confirm_delete_tag (tag); });
                row.append (button);
                var child = new Gtk.FlowBoxChild () { child = row };
                child.set_data<Tag> ("tag", tag);
                card_grid.append_child (child);
            }
        }

        private Gtk.FlowBoxChild make_add_card () {
            var outer = new Adw.WrapBox () {
                orientation = Gtk.Orientation.VERTICAL,
                child_spacing = 6,
                width_request = 180,
                margin_start = 6, margin_end = 6, margin_top = 6, margin_bottom = 6
            };
            var clamp = new Adw.Clamp () { maximum_size = 180 };
            var frame = new Gtk.Frame (null) {
                width_request = 180, height_request = 140,
                css_classes = { "tag-add-card" }
            };
            frame.child = new Gtk.Label ("+") {
                css_classes = { "title-1" },
                halign = Gtk.Align.CENTER, valign = Gtk.Align.CENTER
            };
            clamp.child = frame;
            outer.append (clamp);
            outer.append (new Gtk.Label (_("New tag")) {
                css_classes = { "dim-label" }, halign = Gtk.Align.CENTER
            });
            var child = new Gtk.FlowBoxChild () { child = outer };
            child.set_data<bool> ("add-card", true);
            return child;
        }

        private void on_card_activated (Gtk.FlowBoxChild child) {
            if (child.get_data<bool> ("add-card")) {
                CreateTagDialog.show (get_root () as Gtk.Window, library, "", (tag) => {
                    if (tag != null) {
                        refresh ();
                    }
                });
                return;
            }
            var card = child as TagCard;
            if (card != null) {
                show_tag_releases (card.tag);
                return;
            }
            var tag = child.get_data<Tag> ("tag");
            if (tag != null) {
                show_tag_releases (tag);
            }
        }

        private void show_tag_releases (Tag tag) {
            _current_tag = tag;
            var old = nav_stack.get_child_by_name ("releases");
            if (old != null) {
                nav_stack.remove (old);
            }
            var releases_view = new TagReleasesView (tag, library, client, image_loader);
            releases_view.release_activated.connect ((release) => { release_activated (release); });
            releases_view.set_narrow (narrow);
            nav_stack.add_named (releases_view, "releases");
            nav_stack.visible_child_name = "releases";
            navigation_changed ();
        }

        private void confirm_delete_tag (Tag tag) {
            var dialog = new Adw.AlertDialog (null, null) {
                heading = _("Delete Tag?"),
                body = _("Tag \"%s\" will be removed. This cannot be undone.").printf (tag.name)
            };
            dialog.add_response ("cancel", _("Cancel"));
            dialog.add_response ("delete", _("Delete"));
            dialog.set_response_appearance ("delete", Adw.ResponseAppearance.DESTRUCTIVE);
            dialog.set_default_response ("cancel");
            dialog.set_close_response ("cancel");
            dialog.response.connect ((response) => {
                if (response == "delete" && library.delete_tag (tag.id)) {
                    if (in_releases && _current_tag != null && _current_tag.id == tag.id) {
                        go_back ();
                    }
                    refresh ();
                }
            });
            dialog.present (get_root () as Gtk.Window);
        }
    }
}
