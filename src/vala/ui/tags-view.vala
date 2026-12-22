// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    private class TagMiniCard : Gtk.Box {
        public signal void activated (Release release);
        public Release release { get; construct; }

        private Gtk.Picture picture;
        private GLib.Cancellable cancellable;
        private AdultContentPolicy? adult_policy = null;
        private ulong adult_policy_handler = 0;
        private bool disposed = false;

        public TagMiniCard (Release release, ImageLoader image_loader) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 4,
                width_request: 120, release: release);
            cancellable = new GLib.Cancellable ();
            set_data<int> ("tag-release-id", release.id);

            var clipper = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                width_request = 120,
                height_request = 170,
                overflow = Gtk.Overflow.HIDDEN,
                css_classes = { "card" }
            };
            picture = new Gtk.Picture () {
                content_fit = Gtk.ContentFit.COVER,
                hexpand = true,
                vexpand = true
            };
            clipper.append (picture);
            append (clipper);
            append (new Gtk.Label (release.name.main) {
                xalign = 0,
                max_width_chars = 14,
                ellipsize = Pango.EllipsizeMode.END,
                css_classes = { "caption" }
            });

            var gesture = new Gtk.GestureClick ();
            gesture.released.connect (on_gesture_released);
            add_controller (gesture);
            realize.connect (() => {
                if (adult_policy == null) {
                    var window = get_root () as Kitsune.Window;
                    if (window != null) {
                        set_adult_policy (window.poster_policy);
                    }
                }
            });
            string? url = release.poster_preview ?? release.poster;
            if (url != null) {
                load_poster (this, image_loader, url);
            }
        }

        private void on_gesture_released (int n_press, double x, double y) {
            activated (release);
        }

        private void set_adult_policy (AdultContentPolicy? policy) {
            if (adult_policy_handler != 0 && adult_policy != null) {
                GLib.SignalHandler.disconnect (adult_policy, adult_policy_handler);
                adult_policy_handler = 0;
            }
            adult_policy = policy;
            if (adult_policy != null) {
                adult_policy_handler = adult_policy.changed.connect (apply_adult_policy);
            }
            apply_adult_policy ();
        }

        private void apply_adult_policy () {
            if (adult_policy != null) {
                adult_policy.apply_poster (picture, release);
            }
        }

        private static void load_poster (TagMiniCard card, ImageLoader loader, string url) {
            var reference = WeakRef (card);
            loader.load_with.begin (url, card.cancellable, (obj, result) => {
                var texture = loader.load_with.end (result);
                var target = reference.get () as TagMiniCard;
                if (target != null && !target.disposed && texture != null) {
                    target.picture.paintable = texture;
                }
            });
        }

        public override void dispose () {
            if (!disposed) {
                disposed = true;
                cancellable.cancel ();
                if (adult_policy_handler != 0 && adult_policy != null) {
                    GLib.SignalHandler.disconnect (adult_policy, adult_policy_handler);
                    adult_policy_handler = 0;
                }
            }
            base.dispose ();
        }
    }

    private class TagPreviewStrip : Gtk.Box {
        internal signal void activated (Release release);

        private Library library;
        private ImageLoader images;
        private int[] ids;
        private TagReleaseLoader? loader;
        private bool loaded;
        private uint64 revision;

        internal TagPreviewStrip (Library library, ImageLoader images, int[] ids) {
            Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 12,
                margin_start: 12, margin_end: 12, margin_top: 8, margin_bottom: 8);
            this.library = library;
            this.images = images;
            this.ids = ids;
            map.connect (load);
            load ();
        }

        private void load () {
            if (loader != null || (loaded && revision == library.search_index.revision)) {
                return;
            }
            revision = library.search_index.revision;
            loaded = false;
            for (var child = get_first_child (); child != null; child = get_first_child ()) {
                remove (child);
            }
            var current = new TagReleaseLoader (library, ids);
            loader = current;
            current.found.connect (append_release);
            current.finished.connect (on_finished);
            current.start ();
        }

        private void append_release (Release release) {
            var card = new TagMiniCard (release, images);
            card.activated.connect ((item) => { activated (item); });
            append (card);
        }

        private void on_finished () {
            loader = null;
            loaded = true;
        }

        private void stop () {
            if (loader != null) {
                loader.stop ();
                loader = null;
            }
        }

        public override void unmap () {
            stop ();
            base.unmap ();
        }

        public override void dispose () {
            stop ();
            base.dispose ();
        }
    }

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
        private Gtk.Stack mode_stack;
        private ContentGrid card_grid;
        private Gtk.ScrolledWindow list_scroll;
        private Gtk.Box list_container;
        private Tag? _current_tag = null;
        private string? expanded_tag_id = null;
        private bool narrow = false;
        private ulong tags_handler = 0;
        private uint refresh_idle;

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
            list_scroll = new Gtk.ScrolledWindow () {
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                vexpand = true
            };
            list_container = new Gtk.Box (Gtk.Orientation.VERTICAL, 12) {
                margin_start = 24,
                margin_end = 24,
                margin_top = 12,
                margin_bottom = 12
            };
            list_scroll.child = list_container;
            mode_stack = new Gtk.Stack () {
                transition_type = Gtk.StackTransitionType.CROSSFADE
            };
            mode_stack.add_named (card_grid, "cards");
            mode_stack.add_named (list_scroll, "list");
            nav_stack.add_named (mode_stack, "main");
            nav_stack.add_named (new Gtk.Box (Gtk.Orientation.VERTICAL, 0), "releases");
            append (nav_stack);
            tags_handler = connect_tags_changed (library, this);
            populate ();
        }

        private static ulong connect_tags_changed (Library library, TagsView view) {
            var weak_view = GLib.WeakRef (view);
            return library.tags_changed.connect ((release_id) => {
                var current = weak_view.get () as TagsView;
                if (current != null && current.refresh_idle == 0) {
                    current.refresh_idle = Idle.add (() => {
                        var target = weak_view.get () as TagsView;
                        if (target != null) {
                            target.refresh_idle = 0;
                            target.refresh ();
                        }
                        return Source.REMOVE;
                    });
                }
            });
        }

        private void cancel_refresh () {
            if (refresh_idle != 0) {
                Source.remove (refresh_idle);
                refresh_idle = 0;
            }
        }

        public override void dispose () {
            cancel_refresh ();
            if (tags_handler != 0) {
                GLib.SignalHandler.disconnect (library, tags_handler);
                tags_handler = 0;
            }
            base.dispose ();
        }

        public void refresh () {
            cancel_refresh ();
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
            mode_stack.visible_child_name = list_mode ? "list" : "cards";
        }

        public void go_back () {
            nav_stack.visible_child_name = "main";
            _current_tag = null;
            navigation_changed ();
        }

        public void set_narrow (bool narrow) {
            this.narrow = narrow;
            card_grid.set_narrow (narrow);
            list_container.margin_bottom = narrow ? 64 : 12;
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
            populate_cards (snapshot);
            populate_list (snapshot);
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
            var adjustment = list_scroll.get_vadjustment ();
            double saved_scroll = adjustment.get_value ();
            string? saved_expanded_tag_id = expanded_tag_id;
            for (var child = list_container.get_first_child (); child != null;
                 child = list_container.get_first_child ()) {
                list_container.remove (child);
            }
            expanded_tag_id = saved_expanded_tag_id;
            if (snapshot != null) {
                foreach (var tag in snapshot.get_tags ()) {
                    var block = new Gtk.ListBox () {
                        selection_mode = Gtk.SelectionMode.NONE,
                        css_classes = { "boxed-list" }
                    };
                    block.append (create_list_row (tag));
                    list_container.append (block);
                }
            }
            schedule_list_restore (this, saved_scroll);
        }

        private Adw.ExpanderRow create_list_row (Tag tag) {
            var row = new Adw.ExpanderRow () { title = TagStyle.display_name (tag) };
            row.add_prefix (TagStyle.create_icon (tag, 24));
            row.add_suffix (new Gtk.Label (tag.get_releases ().length.to_string ()) {
                valign = Gtk.Align.CENTER,
                css_classes = { "dim-label" }
            });
            if (!tag.builtin) {
                var button = new Gtk.Button.from_icon_name ("net.armatik.Kitsune.user-trash-symbolic") {
                    valign = Gtk.Align.CENTER,
                    css_classes = { "flat", "error" }
                };
                connect_delete_button (button, this, tag);
                row.add_suffix (button);
            } else if (TagCard.synced) {
                row.add_suffix (new Gtk.Image.from_icon_name ("net.armatik.Kitsune.cloud-filled-symbolic") {
                    pixel_size = 14,
                    valign = Gtk.Align.CENTER,
                    tooltip_text = _("Synced with your AniLibria account"),
                    css_classes = { "dim-label" }
                });
            }
            row.set_data<Tag> ("tag", tag);
            row.set_data<string> ("tag-id", tag.id);
            row.set_data<bool> ("loaded", false);
            row.notify["expanded"].connect ((object, pspec) => {
                on_row_expanded (object as Adw.ExpanderRow);
            });
            return row;
        }

        private static void connect_delete_button (Gtk.Button button, TagsView view, Tag tag) {
            var reference = GLib.WeakRef (view);
            button.clicked.connect (() => {
                var target = reference.get () as TagsView;
                if (target != null) {
                    target.confirm_delete_tag (tag);
                }
            });
        }

        private void on_row_expanded (Adw.ExpanderRow row) {
            string tag_id = row.get_data<string> ("tag-id");
            if (row.expanded) {
                expanded_tag_id = tag_id;
            } else if (expanded_tag_id == tag_id) {
                expanded_tag_id = null;
            }
            if (!row.expanded || row.get_data<bool> ("loaded")) {
                return;
            }
            row.set_data<bool> ("loaded", true);
            var snapshot = library.tags_snapshot ();
            int[] release_ids = snapshot == null ? new int[0] : snapshot.release_ids_for_tag (tag_id);
            if (release_ids.length == 0) {
                row.add_row (new Adw.ActionRow () { title = _("No releases") });
                return;
            }

            var scroll = new Gtk.ScrolledWindow () {
                hscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
                vscrollbar_policy = Gtk.PolicyType.NEVER,
                height_request = 220
            };
            var strip = new TagPreviewStrip (library, image_loader, release_ids);
            strip.activated.connect ((item) => { release_activated (item); });
            scroll.child = strip;
            row.add_row (scroll);
        }

        private static void schedule_list_restore (TagsView view, double saved_scroll) {
            var reference = GLib.WeakRef (view);
            GLib.Idle.add (() => {
                var target = reference.get () as TagsView;
                if (target == null) {
                    return GLib.Source.REMOVE;
                }
                Gtk.Revealer? revealer = null;
                if (target.expanded_tag_id != null) {
                    var row = find_list_row (target.list_container, target.expanded_tag_id);
                    if (row != null) {
                        revealer = find_list_revealer (row);
                        if (revealer != null && !revealer.child_revealed) {
                            ulong reveal_handler = 0;
                            reveal_handler = revealer.notify["child-revealed"].connect ((obj, spec) => {
                                var current = (Gtk.Revealer) obj;
                                if (!current.child_revealed) {
                                    return;
                                }
                                current.disconnect (reveal_handler);
                                var revealed_target = reference.get () as TagsView;
                                if (revealed_target != null) {
                                    schedule_scroll_restore (revealed_target, saved_scroll);
                                }
                            });
                        }
                        row.expanded = true;
                    }
                }
                var adjustment = target.list_scroll.get_vadjustment ();
                adjustment.set_value (double.min (saved_scroll,
                    double.max (0.0, adjustment.get_upper () - adjustment.get_page_size ())));
                if (revealer == null || revealer.child_revealed) {
                    schedule_scroll_restore (target, saved_scroll);
                }
                return GLib.Source.REMOVE;
            }, GLib.Priority.LOW);
        }

        private static Gtk.Revealer? find_list_revealer (Gtk.Widget root) {
            var revealer = root as Gtk.Revealer;
            if (revealer != null) {
                return revealer;
            }
            for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
                var found = find_list_revealer (child);
                if (found != null) {
                    return found;
                }
            }
            return null;
        }

        private static void schedule_scroll_restore (TagsView view, double saved_scroll) {
            var reference = GLib.WeakRef (view);
            GLib.Idle.add (() => {
                var target = reference.get () as TagsView;
                if (target != null) {
                    var adjustment = target.list_scroll.get_vadjustment ();
                    adjustment.set_value (double.min (saved_scroll,
                        double.max (0.0, adjustment.get_upper () - adjustment.get_page_size ())));
                }
                return GLib.Source.REMOVE;
            }, GLib.Priority.LOW);
        }

        private static Adw.ExpanderRow? find_list_row (Gtk.Widget root, string tag_id) {
            var row = root as Adw.ExpanderRow;
            if (row != null && row.get_data<string> ("tag-id") == tag_id) {
                return row;
            }
            for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
                var found = find_list_row (child, tag_id);
                if (found != null) {
                    return found;
                }
            }
            return null;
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
            ConfirmationDialog.confirm (get_root () as Gtk.Window,
                _("Delete Tag?"),
                _("Tag \"%s\" will be removed. This cannot be undone.").printf (tag.name), () => {
                    if (library.delete_tag (tag.id)) {
                        if (in_releases && _current_tag != null && _current_tag.id == tag.id) {
                            go_back ();
                        }
                        refresh ();
                    }
                });
        }
    }
}
