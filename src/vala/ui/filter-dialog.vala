// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    [GtkTemplate (ui = "/net/armatik/Kitsune/filter_dialog.ui")]
    [CCode (cname = "KitsuneFilterPanel")]
    public class FilterDialog : Gtk.Box {
        public signal void filters_changed (CatalogFilters filters);
        public signal void close_requested ();

        private const string[] TYPES = {
            "TV", "ONA", "WEB", "OVA", "OAD", "MOVIE", "DORAMA", "SPECIAL"
        };
        private const string[] SEASONS = { "winter", "spring", "summer", "autumn" };
        private const string[] AGE_RATINGS = {
            "R0_PLUS", "R6_PLUS", "R12_PLUS", "R16_PLUS", "R18_PLUS"
        };
        private const string[] SORTING = {
            "", "FRESH_AT_DESC", "YEAR_DESC", "YEAR_ASC", "RATING_DESC"
        };
        private const string[] PUBLISH_STATUSES = { "IS_ONGOING", "IS_NOT_ONGOING" };
        private const string[] PRODUCTION_STATUSES = {
            "IS_IN_PRODUCTION", "IS_NOT_IN_PRODUCTION"
        };

        private const string FILTER_CSS = """
            .filter-chip { padding: 4px 10px; min-height: 0; min-width: 0; font-size: 13px; transition: background 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94), color 200ms cubic-bezier(0.25, 0.46, 0.45, 0.94); }
            .filter-chip:checked { background: @accent_bg_color; color: @accent_fg_color; }
            .filter-panel { background: @window_bg_color; border-left: 1px solid alpha(currentColor, 0.15); }
        """;
        private static bool filter_css_registered = false;

        [GtkChild] private unowned Gtk.Box content_box;
        [GtkChild] private unowned Gtk.MenuButton sorting_btn;
        [GtkChild] private unowned Gtk.SpinButton year_from;
        [GtkChild] private unowned Gtk.SpinButton year_to;
        [GtkChild] private unowned Gtk.Button reset_btn;
        private Gtk.ToggleButton[] type_buttons = {};
        private Gtk.ToggleButton[] season_buttons = {};
        private Gtk.ToggleButton[] age_buttons = {};
        private Gtk.ToggleButton[] publish_buttons = {};
        private Gtk.ToggleButton[] production_buttons = {};
        private Gtk.ToggleButton[] genre_buttons = {};
        private int[] genre_selection = {};
        private int? requested_from_year = null;
        private int? requested_to_year = null;
        private Gtk.Widget? genre_label = null;
        private string selected_sorting = "";
        private int minimum_year = 1990;
        private int maximum_year = 2026;
        private uint auto_apply_timer = 0;
        private bool suppressing = false;

        public FilterDialog (Genre[]? genres = null, YearRange? year_range = null) {
            Object ();
            if (!filter_css_registered) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string (FILTER_CSS);
                Gtk.StyleContext.add_provider_for_display (
                    Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                filter_css_registered = true;
            }
            add_css_class ("filter-panel");
            if (year_range != null) {
                minimum_year = year_range.minimum;
                maximum_year = year_range.maximum;
            }
            setup_year_range ();
            setup_sorting ();
            build_chip_sections ();
            if (genres != null && genres.length > 0) {
                update_genres (genres);
            }
        }

        public override void dispose () {
            cancel_auto_apply ();
            base.dispose ();
        }

        public CatalogFilters get_filters () {
            var filters = new CatalogFilters ();
            filters.types = selected_values (type_buttons);
            filters.seasons = selected_values (season_buttons);
            filters.age_ratings = selected_values (age_buttons);
            filters.publish_statuses = selected_values (publish_buttons);
            filters.production_statuses = selected_values (production_buttons);
            filters.genre_ids = genre_buttons.length == 0 ? clone_ints (genre_selection) : selected_genre_ids ();
            filters.sorting = selected_sorting.length > 0 ? selected_sorting : null;
            int from_year = (int) year_from.get_adjustment ().get_value ();
            int to_year = (int) year_to.get_adjustment ().get_value ();
            if (from_year != minimum_year) {
                filters.from_year = from_year;
            }
            if (to_year != maximum_year) {
                filters.to_year = to_year;
            }
            return filters;
        }

        public void set_filters (CatalogFilters filters) {
            suppressing = true;
            genre_selection = clone_ints (filters.genre_ids);
            requested_from_year = filters.from_year;
            requested_to_year = filters.to_year;
            set_values (type_buttons, filters.types);
            set_values (season_buttons, filters.seasons);
            set_values (age_buttons, filters.age_ratings);
            set_values (publish_buttons, filters.publish_statuses);
            set_values (production_buttons, filters.production_statuses);
            foreach (var button in genre_buttons) {
                button.active = contains_int (filters.genre_ids, button_id (button));
            }
            selected_sorting = filters.sorting ?? "";
            update_sorting_label ();
            year_from.set_value (filters.from_year ?? minimum_year);
            year_to.set_value (filters.to_year ?? maximum_year);
            suppressing = false;
            update_reset_sensitivity ();
        }

        public void reset () {
            clear_selection ();
            filters_changed (new CatalogFilters ().copy ());
        }

        public void apply () {
            cancel_auto_apply ();
            filters_changed (get_filters ().copy ());
        }

        public void update_genres (Genre[] genres) {
            if (genre_buttons.length > 0) {
                genre_selection = selected_genre_ids ();
            }
            suppressing = true;
            if (genre_label != null) {
                var old_label = genre_label;
                remove_children_after (old_label);
                content_box.remove (old_label);
            }
            genre_buttons = {};
            if (genres.length == 0) {
                suppressing = false;
                update_reset_sensitivity ();
                return;
            }
            content_box.append (section_label (_("Genres")));
            genre_label = content_box.get_last_child ();
            var wrap = chip_row ();
            foreach (var genre in genres) {
                var button = chip (genre.name);
                button.set_data<int> ("genre-id", genre.id);
                button.active = contains_int (genre_selection, genre.id);
                button.toggled.connect (on_chip_toggled);
                genre_buttons += button;
                ((Adw.WrapBox) wrap).append (button);
            }
            content_box.append (wrap);
            content_box.queue_resize ();
            suppressing = false;
            update_reset_sensitivity ();
        }

        public void update_year_range (YearRange range) {
            int from_value = requested_from_year ?? (int) year_from.get_adjustment ().get_value ();
            int to_value = requested_to_year ?? (int) year_to.get_adjustment ().get_value ();
            suppressing = true;
            minimum_year = range.minimum;
            maximum_year = range.maximum;
            year_from.set_range (minimum_year, maximum_year);
            year_from.set_increments (1, 5);
            year_to.set_range (minimum_year, maximum_year);
            year_to.set_increments (1, 5);
            year_from.get_adjustment ().set_value (int.max (minimum_year, int.min (maximum_year, from_value)));
            year_to.get_adjustment ().set_value (int.max (minimum_year, int.min (maximum_year, to_value)));
            requested_from_year = null;
            requested_to_year = null;
            suppressing = false;
            update_reset_sensitivity ();
        }

        private void setup_year_range () {
            year_from.set_range (minimum_year, maximum_year);
            year_from.set_increments (1, 5);
            year_from.set_value (minimum_year);
            year_to.set_range (minimum_year, maximum_year);
            year_to.set_increments (1, 5);
            year_to.set_value (maximum_year);
        }

        private void setup_sorting () {
            var menu = new GLib.Menu ();
            string[] sorting_labels = {
                N_("By default"), N_("Recently updated"), N_("Year (new ones first)"),
                N_("Year (old ones first)"), N_("By rating")
            };
            for (int index = 0; index < SORTING.length; index++) {
                var item = new GLib.MenuItem (_(sorting_labels[index]), null);
                item.set_action_and_target_value ("filter.set-sorting",
                    new GLib.Variant.string (SORTING[index]));
                menu.append_item (item);
            }
            sorting_btn.menu_model = menu;
            var actions = new GLib.SimpleActionGroup ();
            var sorting_action = new GLib.SimpleAction ("set-sorting", new GLib.VariantType ("s"));
            sorting_action.activate.connect ((value) => {
                selected_sorting = value.get_string ();
                update_sorting_label ();
                update_reset_sensitivity ();
                schedule_auto_apply ();
            });
            actions.add_action (sorting_action);
            sorting_btn.insert_action_group ("filter", actions);
            update_sorting_label ();
        }

        private void build_chip_sections () {
            content_box.append (section_label (_("Type")));
            type_buttons = add_chips (content_box, TYPES,
                { "TV", "ONA", "WEB", "OVA", "OAD", _("Movie"), _("Dorama"), _("Special") });
            content_box.append (section_label (_("Season")));
            season_buttons = add_chips (content_box, SEASONS,
                { _("Winter"), _("Spring"), _("Summer"), _("Autumn") });
            content_box.append (section_label (_("Age Rating")));
            age_buttons = add_chips (content_box, AGE_RATINGS,
                { "0+", "6+", "12+", "16+", "18+" });
            content_box.append (section_label (_("Release status")));
            publish_buttons = add_chips (content_box, PUBLISH_STATUSES,
                { _("Ongoing"), _("Not ongoing") });
            content_box.append (section_label (_("Dubbing status")));
            production_buttons = add_chips (content_box, PRODUCTION_STATUSES,
                { _("Now dubbing"), _("Dubbing completed") });
        }

        [GtkCallback]
        private void on_close_clicked () {
            close_requested ();
        }

        [GtkCallback]
        private void on_reset () {
            reset ();
        }

        private Gtk.ToggleButton[] add_chips (Gtk.Box parent, string[] values, string[] labels) {
            var row = chip_row_with_buttons (values, labels);
            parent.append (row);
            return last_row_buttons ();
        }

        private Gtk.ToggleButton[] last_row_buttons () {
            Gtk.ToggleButton[] result = {};
            var row = content_box.get_last_child ();
            for (var child = row.get_first_child (); child != null; child = child.get_next_sibling ()) {
                var button = child as Gtk.ToggleButton;
                if (button != null) {
                    result += button;
                }
            }
            return result;
        }

        private void remove_children_after (Gtk.Widget? anchor) {
            var child = anchor == null ? content_box.get_first_child () : anchor.get_next_sibling ();
            while (child != null) {
                var next = child.get_next_sibling ();
                content_box.remove (child);
                child = next;
            }
            if (anchor == genre_label) {
                genre_label = null;
            }
        }

        private Gtk.Widget chip_row_with_buttons (string[] values, string[] labels) {
            var row = chip_row ();
            for (int index = 0; index < values.length; index++) {
                var button = chip (labels[index]);
                button.set_data<string> ("filter-value", values[index]);
                button.toggled.connect (on_chip_toggled);
                ((Adw.WrapBox) row).append (button);
            }
            return row;
        }

        private Gtk.Widget chip_row () {
            return new Adw.WrapBox () {
                line_spacing = 6,
                child_spacing = 6
            };
        }

        private static Gtk.Label section_label (string text) {
            return new Gtk.Label (text) { xalign = 0, margin_top = 2, css_classes = { "heading" } };
        }

        private static Gtk.ToggleButton chip (string label) {
            var button = new Gtk.ToggleButton.with_label (label);
            button.add_css_class ("pill");
            button.add_css_class ("filter-chip");
            return button;
        }

        private void on_chip_toggled () {
            if (suppressing) {
                return;
            }
            if (genre_buttons.length > 0) {
                genre_selection = selected_genre_ids ();
            }
            update_reset_sensitivity ();
            schedule_auto_apply ();
        }

        [GtkCallback]
        private void on_year_changed (Gtk.SpinButton source) {
            if (suppressing) {
                return;
            }
            requested_from_year = null;
            requested_to_year = null;
            if (source == year_from && (int) year_from.get_value () > (int) year_to.get_value ()) {
                suppressing = true;
                year_to.set_value (year_from.get_value ());
                suppressing = false;
            } else if (source == year_to && (int) year_to.get_value () < (int) year_from.get_value ()) {
                suppressing = true;
                year_from.set_value (year_to.get_value ());
                suppressing = false;
            }
            update_reset_sensitivity ();
            schedule_auto_apply ();
        }

        private void schedule_auto_apply () {
            if (suppressing) {
                return;
            }
            cancel_auto_apply ();
            auto_apply_timer = GLib.Timeout.add (1000, () => {
                auto_apply_timer = 0;
                filters_changed (get_filters ().copy ());
                return GLib.Source.REMOVE;
            });
        }

        private void cancel_auto_apply () {
            if (auto_apply_timer != 0) {
                GLib.Source.remove (auto_apply_timer);
                auto_apply_timer = 0;
            }
        }

        private void clear_selection () {
            cancel_auto_apply ();
            suppressing = true;
            genre_selection = {};
            requested_from_year = null;
            requested_to_year = null;
            foreach (var button in type_buttons) { button.active = false; }
            foreach (var button in season_buttons) { button.active = false; }
            foreach (var button in age_buttons) { button.active = false; }
            foreach (var button in publish_buttons) { button.active = false; }
            foreach (var button in production_buttons) { button.active = false; }
            foreach (var button in genre_buttons) { button.active = false; }
            selected_sorting = "";
            update_sorting_label ();
            year_from.set_value (minimum_year);
            year_to.set_value (maximum_year);
            suppressing = false;
            update_reset_sensitivity ();
        }

        private void update_sorting_label () {
            string[] labels = {
                N_("By default"), N_("Recently updated"), N_("Year (new ones first)"),
                N_("Year (old ones first)"), N_("By rating")
            };
            sorting_btn.label = _(labels[0]);
            for (int index = 0; index < SORTING.length; index++) {
                if (SORTING[index] == selected_sorting) {
                    sorting_btn.label = _(labels[index]);
                    return;
                }
            }
        }

        private void update_reset_sensitivity () {
            reset_btn.sensitive = !get_filters ().is_empty ();
        }

        private static int[] clone_ints (int[] values) {
            int[] result = {};
            foreach (var value in values) {
                result += value;
            }
            return result;
        }

        private static string[] selected_values (Gtk.ToggleButton[] buttons) {
            string[] result = {};
            foreach (var button in buttons) {
                if (button.active) {
                    result += button.get_data<string> ("filter-value");
                }
            }
            return result;
        }

        private int[] selected_genre_ids () {
            int[] result = {};
            foreach (var button in genre_buttons) {
                if (button.active) {
                    result += button.get_data<int> ("genre-id");
                }
            }
            return result;
        }

        private static int button_id (Gtk.ToggleButton button) {
            return button.get_data<int> ("genre-id");
        }

        private static void set_values (Gtk.ToggleButton[] buttons, string[] values) {
            foreach (var button in buttons) {
                button.active = contains_string (values, button.get_data<string> ("filter-value"));
            }
        }

        private static bool contains_string (string[] values, string value) {
            foreach (var candidate in values) {
                if (candidate == value) {
                    return true;
                }
            }
            return false;
        }

        private static bool contains_int (int[] values, int value) {
            foreach (var candidate in values) {
                if (candidate == value) {
                    return true;
                }
            }
            return false;
        }
    }
}