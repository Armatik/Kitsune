// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.DesktopRatingEditor : Adw.BreakpointBin, Kitsune.RatingEditor {
    private const string CSS = """
        .desktop-rating-poster {
            border-radius: 12px;
            background: alpha(currentColor, 0.06);
            box-shadow: 0 2px 6px alpha(black, 0.14);
        }
        .desktop-rating-match-poster {
            border-radius: 8px;
            background: alpha(currentColor, 0.06);
        }
        .desktop-rating-current {
            background-color: alpha(currentColor, 0.11);
            border-radius: 999px;
            font-size: 2.5em;
            font-weight: 800;
            min-width: max(68px, 1.72em);
            min-height: max(68px, 1.72em);
            transition: background-color 150ms ease;
        }
        .desktop-rating-summary.horizontal .title-3 { font-size: max(1em, 18px); }
        .desktop-rating-summary.horizontal + .desktop-rating-current { font-size: max(2em, 36px); }
        .desktop-rating-score {
            min-height: 40px;
            padding: 0;
            font-weight: 700;
            font-size: 1.1em;
        }
        .desktop-rating-score:not(:checked):not(:hover):not(:active) {
            background-color: alpha(@window_fg_color, 0.065);
        }
        .desktop-rating-editor .dim-label { opacity: 0.75; }
        .desktop-rating-editor .own-rating-neutral { color: alpha(@window_fg_color, 0.75); }
        .desktop-rating-editor .own-rating-perfect { color: @warning_color; }
        .desktop-rating-editor .desktop-rating-score.own-rating-low {
            color: mix(@error_color, @window_fg_color, 0.12);
        }
        .desktop-rating-editor .desktop-rating-score.own-rating-high {
            color: mix(@success_color, @window_fg_color, 0.25);
        }
        .desktop-rating-editor .desktop-rating-score.own-rating-perfect {
            color: mix(@warning_color, @window_fg_color, 0.12);
        }
        .desktop-rating-score.own-rating-perfect { text-shadow: none; }
        .desktop-rating-matches listview { background: transparent; border-radius: inherit; }
        .desktop-rating-matches listview > row { padding: 13px 16px; }
        .desktop-rating-matches listview > row + row { border-top: 1px solid var(--card-shade-color); }
        .desktop-rating-matches listview > row:first-child {
            border-top-left-radius: inherit;
            border-top-right-radius: inherit;
        }
        .desktop-rating-matches listview > row:last-child {
            border-bottom-left-radius: inherit;
            border-bottom-right-radius: inherit;
        }
        .desktop-rating-score:checked {
            background-color: alpha(currentColor, 0.14);
            box-shadow: inset 0 0 0 2px currentColor;
        }
        .desktop-rating-score:checked:hover { background-color: alpha(currentColor, 0.10); }
    """;
    private static bool css_registered;

    public signal void release_activated (Release release);

    private int selected_score;
    private bool has_rating;
    private bool previewing;
    private RatingGrid grid;
    private RatingMatches matches;
    private Adw.NavigationSplitView split;
    private Gtk.Label release_title;
    private Gtk.Label current_label;
    private Gtk.Button remove_button;
    private Gtk.Button confirm;
    private Gtk.Button compare;
    private Gtk.Button back;
    private Adw.Banner offline;
    private CardAmbilight ambilight;
    private Gtk.Image placeholder;
    private Cancellable poster_cancellable = new Cancellable ();

    public DesktopRatingEditor (Release release, ImageLoader image_loader, int? own_score,
                                RatingHistoryStore? history = null, int? preview = null) {
        Object (width_request: 300, height_request: 240);
        RatingStyle.ensure ();
        if (!css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }
        add_css_class ("desktop-rating-editor");
        previewing = preview != null;
        selected_score = preview ?? own_score ?? 5;
        var toolbar = new Adw.ToolbarView () {
            top_bar_style = Adw.ToolbarStyle.FLAT,
            extend_content_to_top_edge = true
        };
        toolbar.add_top_bar (header_bar ());
        offline = new Adw.Banner (_("Connect to the internet to save your rating."));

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
            sidebar = new Adw.NavigationPage (editor_column (release), _("Your rating")),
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
        set_confirmed_score (own_score);
        render_selection ();
        load_poster (image_loader, release, this, poster_cancellable);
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

    internal void configure_dialog (Adw.Dialog dialog) {
        dialog.update_property (Gtk.AccessibleProperty.LABEL, _("Rate title"));
        dialog.presentation_mode = Adw.DialogPresentationMode.FLOATING;
        dialog.content_width = 850;
        dialog.content_height = 600;
        dialog.default_widget = confirm;
        // Replacing a sheet can move focus to the scroller during the first
        // allocation, even when the new editor starts in its wide layout.
        add_tick_callback (restore_layout_focus);
    }

    internal Gtk.Widget initial_focus () {
        return grid.selected_button ();
    }

    internal int? preview_score () {
        return previewing ? (int?) selected_score : null;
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
                var target = editor.back.visible ? editor.back : editor.grid.selected_button ();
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

    private void on_confirm () {
        if (confirm.visible && confirm.sensitive) {
            score_confirmed (selected_score);
        }
    }

    private void on_remove () {
        if (!confirm.visible || !remove_button.sensitive) {
            return;
        }
        if (has_rating) {
            remove_requested ();
        } else {
            dismiss_requested ();
        }
    }

    private Gtk.Widget editor_column (Release release) {
        var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin_top = 12, margin_start = 18, margin_end = 18
        };
        var preview = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            vexpand = true, valign = Gtk.Align.CENTER
        };
        var summary = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
        summary.add_css_class ("desktop-rating-summary");
        var cover = poster_widget ();
        summary.append (cover);
        var details = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
            valign = Gtk.Align.CENTER, hexpand = true
        };
        release_title = new Gtk.Label (release.name.main) {
            justify = Gtk.Justification.CENTER,
            xalign = 0.5f,
            wrap = true, wrap_mode = Pango.WrapMode.WORD_CHAR,
            lines = 3, ellipsize = Pango.EllipsizeMode.END,
            tooltip_text = release.name.main,
            css_classes = { "title-3" }
        };
        var year = new Gtk.Label (release.year.to_string ()) {
            visible = release.year > 0, css_classes = { "dim-label" }
        };
        details.append (release_title);
        details.append (year);
        summary.append (details);
        preview.append (summary);
        current_label = new Gtk.Label (null) {
            name = "desktop-rating-current",
            halign = Gtk.Align.CENTER,
            css_classes = { "desktop-rating-current", "numeric" }
        };
        preview.append (current_label);
        preview.append (compare);
        content.append (preview);
        grid = new RatingGrid ();
        grid.preview_changed.connect (select_preview);
        content.append (grid);
        remove_button = new Gtk.Button.with_label (_("Do not rate")) {
            css_classes = { "desktop-rating-remove" }
        };
        remove_button.clicked.connect (on_remove);
        content.append (remove_button);
        var clamp = new Adw.Clamp () { maximum_size = 338, tightening_threshold = 300, child = content };
        var scroll = new Gtk.ScrolledWindow () {
            hscrollbar_policy = Gtk.PolicyType.NEVER, child = clamp
        };
        // A short window should still fit the score grid without hiding
        // the dialog's actions. Only the form scrolls at larger text scales.
        var column = new Adw.BreakpointBin () {
            width_request = 240, height_request = 120, child = scroll, vexpand = true
        };
        var short_window = new Adw.Breakpoint (Adw.BreakpointCondition.parse ("max-height: 524sp"));
        short_window.add_setter (cover, "width-request", 96);
        short_window.add_setter (cover, "height-request", 134);
        column.add_breakpoint ((owned) short_window);
        var compact = new Adw.Breakpoint (Adw.BreakpointCondition.parse ("max-height: 460px or max-height: 420sp"));
        compact.add_setter (summary, "orientation", Gtk.Orientation.HORIZONTAL);
        compact.add_setter (release_title, "justify", Gtk.Justification.LEFT);
        compact.add_setter (release_title, "xalign", 0.0f);
        compact.add_setter (year, "xalign", 0.0f);
        compact.add_setter (cover, "width-request", 72);
        compact.add_setter (cover, "height-request", 100);
        column.add_breakpoint ((owned) compact);

        // Keep the primary action pinned below the scrollable form.
        confirm = new Gtk.Button.with_label (_("Set rating")) {
            css_classes = { "suggested-action", "pill" },
            height_request = 44, margin_top = 12, margin_bottom = 16,
            margin_start = 18, margin_end = 18
        };
        confirm.clicked.connect (on_confirm);
        var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        page.append (offline);
        page.append (column);
        page.append (new Adw.Clamp () { maximum_size = 374, tightening_threshold = 338, child = confirm });
        return page;
    }

    private Gtk.Widget poster_widget () {
        var cover = new Gtk.Overlay () {
            width_request = 142, height_request = 198,
            halign = Gtk.Align.CENTER, valign = Gtk.Align.CENTER, can_target = false
        };
        // Only the placeholder contributes to measurement. Full-resolution
        // textures must not resize either the poster or the dialog.
        cover.child = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        var glow = new Gtk.Picture () { content_fit = Gtk.ContentFit.COVER, can_shrink = true };
        cover.add_overlay (glow);
        var surface = new Gtk.Overlay () {
            overflow = Gtk.Overflow.HIDDEN, css_classes = { "desktop-rating-poster" }
        };
        placeholder = new Gtk.Image.from_icon_name ("video-x-generic-symbolic") {
            name = "desktop-poster-placeholder", pixel_size = 48, css_classes = { "dim-label" }
        };
        surface.child = placeholder;
        var image = new Gtk.Picture () {
            name = "desktop-rating-poster", content_fit = Gtk.ContentFit.COVER, can_shrink = true
        };
        surface.add_overlay (image);
        cover.add_overlay (surface);
        ambilight = new CardAmbilight (cover, image, glow);
        return cover;
    }

    private static void load_poster (ImageLoader loader, Release release,
                                     DesktopRatingEditor editor, Cancellable cancel) {
        var reference = WeakRef (editor);
        loader.load_with_fallback.begin (release.poster, release.poster_preview, cancel, (source, result) => {
            var texture = loader.load_with_fallback.end (result);
            var target = reference.get () as DesktopRatingEditor;
            if (target != null && texture != null && !cancel.is_cancelled ()) {
                target.ambilight.set_paintable (texture);
                target.placeholder.visible = false;
            }
        });
    }

    private void render_selection () {
        grid.select_score (selected_score);
        current_label.label = selected_score.to_string ();
        RatingStyle.apply (current_label, selected_score);
        current_label.remove_css_class ("rating-number-glow-8");
        current_label.remove_css_class ("rating-number-glow-9");
        if (selected_score == 8 || selected_score == 9) {
            current_label.add_css_class ("rating-number-glow-%d".printf (selected_score));
        }
        RatingStyle.update_ambilight (ambilight, selected_score);
        matches.set_score (selected_score);
    }

    private void select_preview (int score) {
        previewing = true;
        selected_score = score;
        render_selection ();
    }

    internal void set_confirmed_score (int? score) {
        has_rating = score != null;
        remove_button.sensitive = !has_rating || confirm.sensitive;
        remove_button.tooltip_text = has_rating ? _("Remove rating") : _("Close");
        if (!previewing && selected_score != (score ?? 5)) {
            selected_score = score ?? 5;
            render_selection ();
        }
    }

    public void set_server_actions_available (bool available) {
        remove_button.sensitive = available || !has_rating;
        confirm.sensitive = available;
        offline.revealed = !available;
    }

    public override void dispose () {
        poster_cancellable.cancel ();
        base.dispose ();
    }
}
