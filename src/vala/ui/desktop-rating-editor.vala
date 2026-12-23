// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.DesktopRatingEditor : Kitsune.RatingEditor {
    public signal void release_activated (Release release);

    private RatingMatches matches;
    private Adw.NavigationSplitView split;
    private Gtk.Button compare;
    private Gtk.Button back;

    public DesktopRatingEditor (Release release, ImageLoader image_loader, int? own_score,
                                RatingHistoryStore? history = null, int? preview = null) {
        base (own_score, preview);
        var toolbar = new Adw.ToolbarView () {
            top_bar_style = Adw.ToolbarStyle.FLAT,
            extend_content_to_top_edge = true
        };
        toolbar.add_top_bar (header_bar ());
        compare = new Gtk.Button () {
            name = "rating-compare", visible = false,
            css_classes = { "flat" }
        };
        var link = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) { halign = Gtk.Align.CENTER };
        link.append (new Gtk.Label (_("With the same rating")) {
            wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR, justify = Gtk.Justification.CENTER
        });
        link.append (new Gtk.Image.from_icon_name ("go-next-symbolic"));
        compare.child = link;
        compare.update_property (Gtk.AccessibleProperty.LABEL, _("With the same rating"));
        compare.clicked.connect (show_history);
        matches = new RatingMatches (image_loader, history, release.id);
        matches.margin_top = 40;
        matches.release_activated.connect (on_release_activated);
        split = new Adw.NavigationSplitView () {
            min_sidebar_width = 264,
            max_sidebar_width = 380,
            sidebar_width_fraction = 0.44,
            sidebar = new Adw.NavigationPage (editor_column (release, image_loader, compare), _("Your rating")),
            content = new Adw.NavigationPage (matches, _("With the same rating"))
        };
        split.notify["show-content"].connect (update_navigation);
        split.notify["collapsed"].connect (update_navigation);
        toolbar.content = split;
        child = toolbar;

        add_narrow_layout ("max-width: 574sp", false);
        add_narrow_layout ("max-width: 460sp", true);
        notify["current-breakpoint"].connect (on_layout_changed);
        var navigation = new Gtk.EventControllerKey () { propagation_phase = Gtk.PropagationPhase.CAPTURE };
        navigation.key_pressed.connect (on_navigation_key);
        add_controller (navigation);
    }

    protected override void score_changed (int score) {
        matches.set_score (score);
    }

    private void add_narrow_layout (string condition, bool compact) {
        var breakpoint = new Adw.Breakpoint (Adw.BreakpointCondition.parse (condition));
        breakpoint.add_setter (split, "collapsed", true);
        breakpoint.add_setter (split.sidebar, "margin-top", 40);
        breakpoint.add_setter (compare, "visible", true);
        if (compact) {
            breakpoint.add_setter (release_title, "lines", 2);
            breakpoint.add_setter (confirm, "label", _("Rate"));
        }
        add_breakpoint ((owned) breakpoint);
    }

    internal override void configure_dialog (Adw.Dialog dialog) {
        dialog.update_property (Gtk.AccessibleProperty.LABEL, _("Rate title"));
        dialog.presentation_mode = Adw.DialogPresentationMode.FLOATING;
        dialog.content_width = 850;
        dialog.content_height = 600;
        dialog.default_widget = confirm;
        // Replacing a sheet can move focus to the scroller during the first
        // allocation, even when the new editor starts in its wide layout.
        add_tick_callback (restore_layout_focus);
    }

    private Adw.HeaderBar header_bar () {
        var bar = new Adw.HeaderBar () {
            show_title = false,
            show_back_button = false,
            show_start_title_buttons = false,
            show_end_title_buttons = true,
            decoration_layout = ":close"
        };
        back = new Gtk.Button.from_icon_name ("go-previous-symbolic") {
            name = "rating-back", tooltip_text = _("Back"), visible = false
        };
        back.clicked.connect (show_scores);
        bar.pack_start (back);
        return bar;
    }

    private void update_navigation () {
        bool browsing = split.collapsed && split.show_content;
        back.visible = browsing;
        confirm.visible = !browsing;
        var dialog = get_ancestor (typeof (Adw.Dialog)) as Adw.Dialog;
        if (dialog != null) {
            dialog.default_widget = browsing ? null : confirm;
        }
    }

    private void on_layout_changed () {
        // A breakpoint can hide the focused button or reparent a whole
        // navigation page. Wait for the new layout before repairing focus.
        if (get_mapped ()) {
            add_tick_callback (restore_layout_focus);
        }
    }

    private static bool restore_layout_focus (Gtk.Widget widget, Gdk.FrameClock clock) {
        var editor = (DesktopRatingEditor) widget;
        var dialog = widget.get_ancestor (typeof (Adw.Dialog)) as Adw.Dialog;
        if (dialog != null && dialog.get_mapped ()) {
            if (widget.get_width () == 0) {
                return Source.CONTINUE;
            }
            var focus = dialog.get_focus ();
            if (focus == null || !focus.get_mapped () || focus is Gtk.ScrolledWindow) {
                var target = editor.back.visible ? editor.back : editor.initial_focus ();
                if (!target.get_mapped ()) {
                    return Source.CONTINUE;
                }
                target.grab_focus ();
            }
        }
        return Source.REMOVE;
    }

    // The header isn't a descendant of the split view. Its Back button
    // must use the same shortcuts as a focused row in the history.
    private bool on_navigation_key (uint keyval, uint keycode, Gdk.ModifierType state) {
        if (!split.collapsed || !split.show_content) {
            return false;
        }
        var modifiers = state & Gtk.accelerator_get_default_mod_mask ();
        var previous = get_direction () == Gtk.TextDirection.RTL ? Gdk.Key.Right : Gdk.Key.Left;
        if ((modifiers == 0 && (keyval == Gdk.Key.Escape || keyval == Gdk.Key.Back)) ||
            (modifiers == Gdk.ModifierType.ALT_MASK && keyval == previous)) {
            show_scores ();
            return true;
        }
        return false;
    }

    private void show_history () {
        split.show_content = true;
        if (matches.is_empty) {
            back.grab_focus ();
        }
    }

    private void show_scores () {
        split.show_content = false;
        // The header's back button lives outside the navigation pages, so
        // hiding it doesn't restore focus like a native pop gesture does.
        compare.grab_focus ();
    }

    private void on_release_activated (Release release) {
        release_activated (release);
    }
}
