// SPDX-License-Identifier: GPL-3.0-or-later

public abstract class Kitsune.RatingEditor : Adw.BreakpointBin {
    public signal void score_confirmed (int score);
    public signal void remove_requested ();
    public signal void dismiss_requested ();

    internal abstract void configure_dialog (Adw.Dialog dialog);
    protected virtual void score_changed (int score) {}

    private const string CSS = """
        .rating-drag-handle {
            background: alpha(@window_fg_color, 0.3);
            border-radius: 999px;
        }
        .mobile-rating-editor .rating-score,
        .mobile-rating-editor .rating-remove { min-height: 44px; padding: 0; }
        .rating-poster {
            border-radius: 12px;
            background: alpha(currentColor, 0.06);
            box-shadow: 0 2px 6px alpha(black, 0.14);
        }
        .desktop-rating-match-poster {
            border-radius: 8px;
            background: alpha(currentColor, 0.06);
        }
        .rating-current {
            background-color: alpha(currentColor, 0.11);
            border-radius: 999px;
            font-size: 2.5em;
            font-weight: 800;
            min-width: max(68px, 1.72em);
            min-height: max(68px, 1.72em);
            transition: background-color 150ms ease;
        }
        .rating-summary.horizontal .title-3 { font-size: max(1em, 18px); }
        .rating-summary.horizontal + .rating-current { font-size: max(2em, 36px); }
        .rating-score {
            min-height: 40px;
            padding: 0;
            font-weight: 700;
            font-size: 1.1em;
        }
        .rating-score:not(:checked):not(:hover):not(:active) {
            background-color: alpha(@window_fg_color, 0.065);
        }
        .rating-editor .dim-label { opacity: 0.75; }
        .rating-editor .own-rating-neutral { color: alpha(@window_fg_color, 0.75); }
        .rating-editor .own-rating-perfect { color: @warning_color; }
        .rating-editor .rating-score.own-rating-low {
            color: mix(@error_color, @window_fg_color, 0.12);
        }
        .rating-editor .rating-score.own-rating-high {
            color: mix(@success_color, @window_fg_color, 0.25);
        }
        .rating-editor .rating-score.own-rating-perfect {
            color: mix(@warning_color, @window_fg_color, 0.12);
        }
        .rating-score.own-rating-perfect { text-shadow: none; }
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
        .rating-score:checked {
            background-color: alpha(currentColor, 0.14);
            box-shadow: inset 0 0 0 2px currentColor;
        }
        .rating-score:checked:hover { background-color: alpha(currentColor, 0.10); }
    """;
    private static bool css_registered;

    private int selected_score;
    private bool has_rating;
    private bool previewing;
    private RatingGrid grid;
    protected Gtk.Label release_title;
    private Gtk.Label current_label;
    private Gtk.Button remove_button;
    protected Gtk.Button confirm;
    private Adw.Banner offline;
    private CardAmbilight ambilight;
    private Gtk.Image placeholder;
    private Cancellable poster_cancellable = new Cancellable ();

    protected RatingEditor (int? own_score, int? preview) {
        Object (width_request: 300, height_request: 240);
        RatingStyle.ensure ();
        if (!css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }
        add_css_class ("rating-editor");
        previewing = preview != null;
        selected_score = preview ?? own_score ?? 5;
        has_rating = own_score != null;
    }

    internal Gtk.Widget initial_focus () {
        return grid.selected_button ();
    }

    internal int? preview_score () {
        return previewing ? (int?) selected_score : null;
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

    protected Gtk.Widget editor_column (Release release, ImageLoader image_loader,
                                        Gtk.Widget? compare = null) {
        offline = new Adw.Banner (_("Connect to the internet to save your rating."));
        var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin_top = 12, margin_start = 18, margin_end = 18
        };
        var preview = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            vexpand = true, valign = Gtk.Align.CENTER
        };
        var summary = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
        summary.add_css_class ("rating-summary");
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
            name = "rating-current",
            halign = Gtk.Align.CENTER,
            css_classes = { "rating-current", "numeric" }
        };
        preview.append (current_label);
        if (compare != null) {
            preview.append (compare);
        }
        content.append (preview);
        grid = new RatingGrid ();
        grid.preview_changed.connect (select_preview);
        content.append (grid);
        remove_button = new Gtk.Button.with_label (_("Do not rate")) {
            css_classes = { "rating-remove" }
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
        update_remove_button ();
        render_selection ();
        load_poster (image_loader, release, this, poster_cancellable);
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
            overflow = Gtk.Overflow.HIDDEN, css_classes = { "rating-poster" }
        };
        placeholder = new Gtk.Image.from_icon_name ("video-x-generic-symbolic") {
            name = "rating-poster-placeholder", pixel_size = 48, css_classes = { "dim-label" }
        };
        surface.child = placeholder;
        var image = new Gtk.Picture () {
            name = "rating-poster", content_fit = Gtk.ContentFit.COVER, can_shrink = true
        };
        surface.add_overlay (image);
        cover.add_overlay (surface);
        ambilight = new CardAmbilight (cover, image, glow);
        return cover;
    }

    private static void load_poster (ImageLoader loader, Release release,
                                     RatingEditor editor, Cancellable cancel) {
        var reference = WeakRef (editor);
        loader.load_with_fallback.begin (release.poster, release.poster_preview, cancel, (source, result) => {
            var texture = loader.load_with_fallback.end (result);
            var target = reference.get () as RatingEditor;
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
        score_changed (selected_score);
    }

    private void select_preview (int score) {
        previewing = true;
        selected_score = score;
        render_selection ();
    }

    internal void set_confirmed_score (int? score) {
        has_rating = score != null;
        update_remove_button ();
        if (!previewing && selected_score != (score ?? 5)) {
            selected_score = score ?? 5;
            render_selection ();
        }
    }

    private void update_remove_button () {
        remove_button.sensitive = !has_rating || confirm.sensitive;
        remove_button.tooltip_text = has_rating ? _("Remove rating") : _("Close");
    }

    public void set_server_actions_available (bool available) {
        confirm.sensitive = available;
        update_remove_button ();
        offline.revealed = !available;
    }

    public override void dispose () {
        poster_cancellable.cancel ();
        base.dispose ();
    }
}
