// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.MobileRatingEditor : Gtk.Box {
    private const string RATING_CSS = """
        .rating-score-selected {
            background: @headerbar_bg_color;
            border-radius: 999px;
            font-weight: 700;
        }
        .rating-score-neighbor { border-radius: 999px; font-weight: 700; }
        .rating-score-page { min-width: 112px; min-height: 112px; }
        .rating-drag-handle {
            background: alpha(@window_fg_color, 0.3);
            border-radius: 999px;
            min-width: 36px;
            min-height: 4px;
        }
        .rating-confirm-neutral { background: @headerbar_bg_color; }
        .own-rating-low { color: @error_color; }
        .own-rating-neutral { color: alpha(@window_fg_color, 0.6); }
        .own-rating-medium { color: @warning_color; }
        .own-rating-high { color: @success_color; }
        .own-rating-perfect { color: #f5a623; text-shadow: 0 0 14px alpha(#f5a623, 0.65); }
    """;
    private static bool css_registered = false;

    public signal void score_confirmed (int score);
    public signal void remove_requested ();
    public signal void dismiss_requested ();

    private Release release;
    private ImageLoader image_loader;
    private int? selected_score;
    private int programmatic_target = -1;
    private int? initial_score;
    private Adw.Carousel carousel;
    private GLib.GenericArray<Gtk.Button> score_buttons = new GLib.GenericArray<Gtk.Button> ();
    private Gtk.Label response;
    private Gtk.Button confirm;
    private Gtk.Button remove_button;
    private GLib.Cancellable poster_cancellable = new GLib.Cancellable ();
    private bool disposed = false;
    private bool rendering_scale = false;

    public MobileRatingEditor (Release release, ImageLoader image_loader, int? own_score) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 8,
            margin_top: 0, margin_bottom: 16, vexpand: true, focusable: true);
        this.release = release;
        this.image_loader = image_loader;
        initial_score = own_score;
        selected_score = own_score;
        if (!css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (RATING_CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }
        append (new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            width_request = 36,
            height_request = 4,
            margin_top = 8,
            halign = Gtk.Align.CENTER,
            css_classes = { "rating-drag-handle" }
        });
        var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 12) {
            margin_start = 16,
            margin_end = 16
        };
        var clamp = new Adw.Clamp () {
            maximum_size = 420,
            tightening_threshold = 360,
            child = content
        };
        var scroller = new Gtk.ScrolledWindow () {
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            propagate_natural_height = true,
            vexpand = true,
            child = clamp
        };
        append (scroller);
        content.append (release_summary ());
        carousel = new Adw.Carousel () {
            halign = Gtk.Align.FILL,
            valign = Gtk.Align.CENTER,
            hexpand = true,
            vexpand = true,
            spacing = 12,
            interactive = true,
            allow_long_swipes = true
        };
        for (int score = 0; score <= 10; score++) {
            var button = new Gtk.Button.with_label (score == 0 ? "—" : score.to_string ()) {
                tooltip_text = score == 0 ? _("Do not rate") : _("Rate %d").printf (score),
                css_classes = { "flat" },
                focusable = true
            };
            add_score_style (button, score);
            connect_score (this, button, score);
            score_buttons.add (button);
            var page = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                width_request = 112,
                height_request = 112,
                css_classes = { "rating-score-page" }
            };
            button.halign = Gtk.Align.CENTER;
            button.valign = Gtk.Align.CENTER;
            page.append (button);
            carousel.append (page);
        }
        connect_carousel (this, carousel);
        content.append (carousel);
        response = new Gtk.Label ("") { halign = Gtk.Align.CENTER };
        content.append (response);
        confirm = new Gtk.Button.with_label (_("Set rating")) {
            css_classes = { "suggested-action", "pill" },
            hexpand = true,
            height_request = 48
        };
        connect_confirm (this, confirm);
        content.append (confirm);
        remove_button = new Gtk.Button.with_label (_("Remove rating")) {
            css_classes = { "flat" },
            sensitive = own_score != null
        };
        connect_remove (this, remove_button);
        content.append (remove_button);
        render_selection ();
        carousel.scroll_to (score_buttons.get (selected_score ?? 0).get_parent (), false);
        install_input ();
        load_poster.begin ();
    }

    private Gtk.Widget release_summary () {
        var column = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) { halign = Gtk.Align.CENTER };
        var poster = new Gtk.Picture () {
            width_request = 144,
            height_request = 204,
            content_fit = Gtk.ContentFit.COVER,
            can_shrink = true,
            css_classes = { "card" }
        };
        poster.name = "mobile-rating-poster";
        column.append (poster);
        column.append (new Gtk.Label (release.name.main) {
            xalign = 0.5f,
            justify = Gtk.Justification.CENTER,
            wrap = true,
            css_classes = { "heading" }
        });
        if (release.year > 0) {
            column.append (new Gtk.Label (release.year.to_string ()) {
                xalign = 0.5f,
                css_classes = { "dim-label" }
            });
        }
        return column;
    }

    private async void load_poster () {
        string? url = release.poster != null && release.poster.length > 0
            ? release.poster
            : release.poster_preview;
        if (url == null || url.length == 0) {
            return;
        }
        var weak_editor = GLib.WeakRef (this);
        var texture = yield image_loader.load_with (url, poster_cancellable);
        var target = weak_editor.get () as MobileRatingEditor;
        if (target == null || target.disposed || poster_cancellable.is_cancelled ()) {
            return;
        }
        var poster = find_poster (target);
        if (poster != null && texture != null) {
            poster.paintable = texture;
        }
    }

    private static Gtk.Picture? find_poster (Gtk.Widget root) {
        for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
            var picture = child as Gtk.Picture;
            if (picture != null && picture.name == "mobile-rating-poster") {
                return picture;
            }
            var found = find_poster (child);
            if (found != null) {
                return found;
            }
        }
        return null;
    }

    private void render_selection () {
        for (int index = 0; index < score_buttons.length; index++) {
            var button = score_buttons.get (index);
            button.remove_css_class ("rating-score-selected");
            button.remove_css_class ("rating-score-neighbor");
            button.add_css_class (index == (selected_score ?? 0)
                ? "rating-score-selected"
                : "rating-score-neighbor");
        }
        response.label = selected_score == null ? "" : response_for_score (selected_score);
        confirm.label = selected_score == null ? _("Do not rate") : _("Set rating");
        if (selected_score == null) {
            confirm.remove_css_class ("suggested-action");
            confirm.add_css_class ("rating-confirm-neutral");
        } else {
            confirm.remove_css_class ("rating-confirm-neutral");
            confirm.add_css_class ("suggested-action");
        }
        render_scale ();
    }

    private void render_scale () {
        if (rendering_scale) {
            return;
        }
        rendering_scale = true;
        for (int index = 0; index < score_buttons.length; index++) {
            double closeness = 1.0 - double.min (GLib.Math.fabs (carousel.position - index), 1.0);
            int diameter = (int) GLib.Math.lround (56.0 + 48.0 * closeness);
            int font_size = (int) GLib.Math.lround (24.0 + 32.0 * closeness);
            var button = score_buttons.get (index);
            button.width_request = diameter;
            button.height_request = diameter;
            var label = button.child as Gtk.Label;
            var attributes = new Pango.AttrList ();
            attributes.insert (new Pango.AttrSize (font_size * Pango.SCALE));
            label.attributes = attributes;
        }
        rendering_scale = false;
    }

    private static void add_score_style (Gtk.Widget widget, int score) {
        if (score == 0) {
            return;
        }
        widget.add_css_class (score <= 3 ? "own-rating-low"
            : score <= 5 ? "own-rating-neutral"
            : score <= 7 ? "own-rating-medium"
            : score <= 9 ? "own-rating-high"
            : "own-rating-perfect");
    }

    private void select_preview (int score) {
        int target = score.clamp (0, 10);
        programmatic_target = target;
        selected_score = target == 0 ? null : (int?) target;
        render_selection ();
        carousel.scroll_to (score_buttons.get (target).get_parent (), true);
    }

    private void on_page_changed (uint index) {
        if (programmatic_target >= 0) {
            if ((int) index != programmatic_target) {
                return;
            }
            programmatic_target = -1;
        }
        if (index == 0) {
            selected_score = null;
        } else {
            selected_score = (int) index;
        }
        render_selection ();
    }

    private static void connect_carousel (MobileRatingEditor editor, Adw.Carousel carousel) {
        var weak_editor = GLib.WeakRef (editor);
        carousel.page_changed.connect ((index) => {
            var target = weak_editor.get () as MobileRatingEditor;
            if (target != null && !target.disposed) {
                target.on_page_changed (index);
            }
        });
        carousel.notify["position"].connect (() => {
            var target = weak_editor.get () as MobileRatingEditor;
            if (target != null && !target.disposed) {
                target.render_scale ();
            }
        });
    }

    private static void connect_score (MobileRatingEditor editor, Gtk.Button button, int score) {
        var weak_editor = GLib.WeakRef (editor);
        button.clicked.connect (() => {
            var target = weak_editor.get () as MobileRatingEditor;
            if (target != null && !target.disposed) {
                target.select_preview (score);
            }
        });
    }

    private static void connect_confirm (MobileRatingEditor editor, Gtk.Button button) {
        var weak_editor = GLib.WeakRef (editor);
        button.clicked.connect (() => {
            var target = weak_editor.get () as MobileRatingEditor;
            if (target != null && !target.disposed) {
                if (target.selected_score == null) {
                    if (target.initial_score != null) {
                        target.remove_requested ();
                    } else {
                        target.dismiss_requested ();
                    }
                } else {
                    target.score_confirmed (target.selected_score);
                }
            }
        });
    }

    private static void connect_remove (MobileRatingEditor editor, Gtk.Button button) {
        var weak_editor = GLib.WeakRef (editor);
        button.clicked.connect (() => {
            var target = weak_editor.get () as MobileRatingEditor;
            if (target != null && !target.disposed && target.initial_score != null) {
                target.remove_requested ();
            }
        });
    }

    private void install_input () {
        var keys = new Gtk.EventControllerKey () {
            propagation_phase = Gtk.PropagationPhase.CAPTURE
        };
        keys.key_pressed.connect ((keyval, keycode, state) => {
            if (keyval == 0xff51) {
                select_preview ((selected_score ?? 0) - 1);
                return true;
            }
            if (keyval == 0xff53) {
                select_preview ((selected_score ?? 0) + 1);
                return true;
            }
            return false;
        });
        add_controller (keys);
    }

    private static string response_for_score (int score) {
        switch (score) {
        case 1: return _("Terrible");
        case 2: return _("Very bad");
        case 3: return _("Bad");
        case 4: return _("Poor");
        case 5: return _("Average");
        case 6: return _("Fair");
        case 7: return _("Good");
        case 8: return _("Very good");
        case 9: return _("Great");
        default: return _("Masterpiece");
        }
    }

    public override void dispose () {
        if (disposed) {
            return;
        }
        disposed = true;
        poster_cancellable.cancel ();
        base.dispose ();
    }
}
