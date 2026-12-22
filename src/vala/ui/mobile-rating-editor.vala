// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.MobileRatingEditor : Gtk.Box {
    private const string RATING_CSS = """
        .rating-score-selected {
            background: @headerbar_bg_color;
            border-radius: 999px;
            font-weight: 700;
            padding: 0;
        }
        .rating-score-neighbor { border-radius: 999px; font-weight: 700; padding: 0; }
        .rating-score-page { min-width: 112px; min-height: 112px; }
        .rating-drag-handle {
            background: alpha(@window_fg_color, 0.3);
            border-radius: 999px;
            min-width: 36px;
            min-height: 4px;
        }
        .rating-poster { border-radius: 12px; }
        .rating-ambilight-8 {
            opacity: 0.16;
            filter: blur(16px) saturate(1.4) brightness(1.05);
            transform: translateY(5px) scale(1.03);
        }
        .rating-ambilight-9 {
            opacity: 0.3;
            filter: blur(18px) saturate(1.6) brightness(1.1);
            transform: translateY(6px) scale(1.05);
        }
        .rating-ambilight-10 {
            opacity: 0.58;
            filter: blur(22px) saturate(2.0) brightness(1.25);
            transform: translateY(7px) scale(1.09);
        }
        .rating-confirm-neutral { background: @headerbar_bg_color; }
        .own-rating-low { color: @error_color; }
        .own-rating-neutral { color: alpha(@window_fg_color, 0.6); }
        .own-rating-high { color: @success_color; text-shadow: none; }
        .rating-number-glow-8 { text-shadow: 0 0 8px alpha(@success_color, 0.22); }
        .rating-number-glow-9 {
            text-shadow: 0 0 16px alpha(@success_color, 0.8), 0 0 30px alpha(@success_color, 0.4);
        }
        .own-rating-perfect { color: #ffb21c; text-shadow: 0 0 26px alpha(#ffb21c, 0.95); }
    """;
    private static bool css_registered = false;

    public signal void score_confirmed (int score);
    public signal void remove_requested ();
    public signal void dismiss_requested ();

    private Release release;
    private int? selected_score;
    private int programmatic_target = -1;
    private int? initial_score;
    private bool previewing;
    private bool initial_scroll_pending = true;
    private Adw.Carousel carousel;
    private Gtk.Picture poster;
    private CardAmbilight ambilight;
    private GLib.GenericArray<Gtk.Button> score_buttons = new GLib.GenericArray<Gtk.Button> ();
    private Gtk.Button confirm;
    private GLib.Cancellable poster_cancellable = new GLib.Cancellable ();
    private bool server_actions_available = true;
    private bool disposed = false;

    public MobileRatingEditor (Release release, ImageLoader image_loader, int? own_score) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 8,
            margin_top: 0, margin_bottom: 16, vexpand: true, focusable: true);
        this.release = release;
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
            button.halign = Gtk.Align.CENTER;
            button.valign = Gtk.Align.CENTER;
            var page = new Gtk.CenterBox () {
                width_request = 112,
                height_request = 128,
                center_widget = button,
                css_classes = { "rating-score-page" }
            };
            carousel.append (page);
        }
        connect_carousel (this, carousel);
        content.append (carousel);
        confirm = new Gtk.Button.with_label (_("Set rating")) {
            css_classes = { "suggested-action", "pill" },
            hexpand = true,
            height_request = 48
        };
        connect_confirm (this, confirm);
        content.append (confirm);
        render_selection ();
        carousel.scroll_to (score_buttons.get (selected_score ?? 0).get_parent (), false);
        install_input ();
        load_poster (image_loader, release, ambilight, poster_cancellable);
    }

    private Gtk.Widget release_summary () {
        var column = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            halign = Gtk.Align.CENTER,
            margin_top = 48
        };
        poster = new Gtk.Picture () {
            width_request = 144,
            height_request = 204,
            content_fit = Gtk.ContentFit.CONTAIN,
            can_shrink = true,
            overflow = Gtk.Overflow.HIDDEN,
            css_classes = { "rating-poster" }
        };
        poster.name = "mobile-rating-poster";
        var overlay = new Gtk.Overlay ();
        var surface = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            overflow = Gtk.Overflow.HIDDEN,
            css_classes = { "rating-poster" }
        };
        surface.append (poster);
        var glow = new Gtk.Picture () {
            width_request = poster.width_request,
            height_request = poster.height_request,
            content_fit = poster.content_fit,
            overflow = Gtk.Overflow.HIDDEN,
            css_classes = { "rating-poster" },
            can_target = false
        };
        overlay.set_child (glow);
        overlay.add_overlay (surface);
        ambilight = new CardAmbilight (overlay, poster, glow);
        column.append (overlay);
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

    private static void load_poster (ImageLoader loader, Release release, CardAmbilight lights, Cancellable cancel) {
        string? url = release.poster != null && release.poster.length > 0
            ? release.poster
            : release.poster_preview;
        if (url == null || url.length == 0) {
            return;
        }
        var reference = WeakRef (lights);
        loader.load_with.begin (url, cancel, (source, result) => {
            var texture = loader.load_with.end (result);
            var target = reference.get () as CardAmbilight;
            if (target != null && texture != null && !cancel.is_cancelled ()) {
                target.set_paintable (texture);
            }
        });
    }

    internal void set_confirmed_score (int? score) {
        initial_score = score;
        if (!previewing && selected_score != score) {
            selected_score = score;
            render_selection ();
            if (!initial_scroll_pending) {
                carousel.scroll_to (initial_focus ().get_parent (), false);
            }
        } else {
            update_confirm_sensitivity ();
        }
    }

    public void set_server_actions_available (bool available) {
        server_actions_available = available;
        update_confirm_sensitivity ();
    }

    internal Gtk.Widget initial_focus () {
        return score_buttons.get (selected_score ?? 0);
    }

    private void update_confirm_sensitivity () {
        bool local_dismiss = selected_score == null && initial_score == null;
        confirm.sensitive = server_actions_available || local_dismiss;
    }

    private void render_selection () {
        for (int index = 0; index < score_buttons.length; index++) {
            var button = score_buttons.get (index);
            button.remove_css_class ("rating-score-selected");
            button.remove_css_class ("rating-score-neighbor");
            button.remove_css_class ("rating-number-glow-8");
            button.remove_css_class ("rating-number-glow-9");
            if (index == selected_score && index >= 8 && index <= 9) {
                button.add_css_class ("rating-number-glow-%d".printf (index));
            }
            button.add_css_class (index == (selected_score ?? 0)
                ? "rating-score-selected"
                : "rating-score-neighbor");
        }
        ambilight.picture.remove_css_class ("rating-ambilight-8");
        ambilight.picture.remove_css_class ("rating-ambilight-9");
        ambilight.picture.remove_css_class ("rating-ambilight-10");
        if (selected_score != null && selected_score >= 8) {
            ambilight.picture.add_css_class ("rating-ambilight-%d".printf (selected_score));
        }
        confirm.label = selected_score == null ? _("Do not rate") : _("Set rating");
        if (selected_score == null) {
            confirm.remove_css_class ("suggested-action");
            confirm.add_css_class ("rating-confirm-neutral");
        } else {
            confirm.remove_css_class ("rating-confirm-neutral");
            confirm.add_css_class ("suggested-action");
        }
        render_scale ();
        update_confirm_sensitivity ();
    }

    private void render_scale () {
        for (int index = 0; index < score_buttons.length; index++) {
            double closeness = 1.0 - double.min (GLib.Math.fabs (carousel.position - index), 1.0);
            int diameter = (int) GLib.Math.lround (56.0 + 48.0 * closeness);
            int font_size = (int) GLib.Math.lround (24.0 + 32.0 * closeness);
            var button = score_buttons.get (index);
            button.width_request = diameter;
            button.height_request = diameter;
            var label = button.child as Gtk.Label;
            label.ellipsize = Pango.EllipsizeMode.END;
            label.xalign = 0.5f;
            var attributes = new Pango.AttrList ();
            attributes.insert (new Pango.AttrSize (font_size * Pango.SCALE));
            label.attributes = attributes;
        }
    }

    private static void add_score_style (Gtk.Widget widget, int score) {
        if (score == 0) {
            return;
        }
        widget.add_css_class (score <= 4 ? "own-rating-low"
            : score <= 6 ? "own-rating-neutral"
            : score <= 9 ? "own-rating-high"
            : "own-rating-perfect");
    }

    private void select_preview (int score) {
        previewing = true;
        initial_scroll_pending = false;
        int target = score.clamp (0, 10);
        programmatic_target = target;
        selected_score = target == 0 ? null : (int?) target;
        render_selection ();
        carousel.scroll_to (score_buttons.get (target).get_parent (), true);
    }

    private void on_page_changed (uint index) {
        if (initial_scroll_pending) {
            return;
        }
        if (programmatic_target >= 0) {
            if ((int) index != programmatic_target) {
                return;
            }
            programmatic_target = -1;
        } else if ((int) index != (selected_score ?? 0)) {
            previewing = true;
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
        // Opening a bottom sheet may reset the page during its first
        // allocation. Restore it once the carousel has a size, unless the
        // user has already chosen a different preview.
        carousel.add_tick_callback ((widget, clock) => {
            var target = weak_editor.get () as MobileRatingEditor;
            if (target == null || target.disposed || !target.initial_scroll_pending) {
                return Source.REMOVE;
            }
            if (widget.get_allocated_width () == 0) {
                return Source.CONTINUE;
            }
            target.initial_scroll_pending = false;
            target.carousel.scroll_to (target.initial_focus ().get_parent (), false);
            return Source.REMOVE;
        });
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
                        if (target.server_actions_available) {
                            target.remove_requested ();
                        }
                    } else {
                        target.dismiss_requested ();
                    }
                } else if (target.server_actions_available) {
                    target.score_confirmed (target.selected_score);
                }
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

    public override void dispose () {
        if (disposed) {
            return;
        }
        disposed = true;
        poster_cancellable.cancel ();
        base.dispose ();
    }
}
