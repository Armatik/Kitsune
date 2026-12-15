// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.MobileRatingEditor : Gtk.Box {
    private const string RATING_CSS = """
        .rating-score-selected {
            background: @headerbar_bg_color;
            border-radius: 999px;
            min-width: 80px;
            min-height: 80px;
            font-size: 2rem;
            font-weight: 700;
        }
        .rating-score-neighbor {
            border-radius: 999px;
            min-width: 48px;
            min-height: 48px;
            font-size: 1.25rem;
        }
        .own-rating-low { color: @error_color; }
        .own-rating-medium { color: @warning_color; }
        .own-rating-high { color: @accent_color; }
    """;
    private static bool css_registered = false;

    public signal void score_confirmed (int score);
    public signal void remove_requested ();

    private Release release;
    private ImageLoader image_loader;
    private int selected_score;
    private int? initial_score;
    private Gtk.Box carousel;
    private Gtk.Label response;
    private Gtk.Button remove_button;
    private GLib.Cancellable poster_cancellable = new GLib.Cancellable ();
    private bool disposed = false;

    public MobileRatingEditor (Release release, ImageLoader image_loader, int? own_score) {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 12,
            margin_top: 0, margin_bottom: 16, margin_start: 16, margin_end: 16,
            vexpand: true, height_request: 560, focusable: true);
        this.release = release;
        this.image_loader = image_loader;
        initial_score = own_score;
        selected_score = (own_score ?? 7).clamp (1, 10);
        if (!css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (RATING_CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }
        append (new Gtk.Label (_("Rate release")) {
            xalign = 0,
            css_classes = { "title-2" }
        });
        append (release_summary ());
        carousel = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
            vexpand = true
        };
        append (carousel);
        response = new Gtk.Label ("") { halign = Gtk.Align.CENTER };
        append (response);
        var confirm = new Gtk.Button.with_label (_("Set rating")) {
            css_classes = { "suggested-action", "pill" },
            hexpand = true,
            height_request = 48
        };
        connect_confirm (this, confirm);
        append (confirm);
        remove_button = new Gtk.Button.with_label (_("Remove rating")) {
            css_classes = { "flat" },
            sensitive = own_score != null
        };
        connect_remove (this, remove_button);
        append (remove_button);
        render_selection ();
        install_input ();
        load_poster.begin ();
    }

    private Gtk.Widget release_summary () {
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) { halign = Gtk.Align.CENTER };
        var poster = new Gtk.Picture () {
            width_request = 80,
            height_request = 112,
            content_fit = Gtk.ContentFit.COVER,
            can_shrink = true,
            css_classes = { "card" }
        };
        poster.name = "mobile-rating-poster";
        row.append (poster);
        var details = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
            valign = Gtk.Align.CENTER,
            hexpand = true
        };
        details.append (new Gtk.Label (release.name.main) {
            xalign = 0,
            wrap = true,
            css_classes = { "heading" }
        });
        if (release.year > 0) {
            details.append (new Gtk.Label (release.year.to_string ()) {
                xalign = 0,
                css_classes = { "dim-label" }
            });
        }
        row.append (details);
        return row;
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
        for (var child = carousel.get_first_child (); child != null;) {
            var next = child.get_next_sibling ();
            carousel.remove (child);
            child = next;
        }
        for (int score = int.max (1, selected_score - 1);
                score <= int.min (10, selected_score + 1); score++) {
            bool selected = score == selected_score;
            var button = new Gtk.Button.with_label (score.to_string ()) {
                tooltip_text = _("Rate %d").printf (score),
                css_classes = { "flat", selected ? "rating-score-selected" : "rating-score-neighbor" },
                focusable = true
            };
            add_score_style (button, score);
            connect_score (this, button, score);
            carousel.append (button);
        }
        response.label = "%d/10 · %s".printf (selected_score, response_for_score (selected_score));
    }

    private static void add_score_style (Gtk.Widget widget, int score) {
        widget.add_css_class (score <= 3 ? "own-rating-low" : score <= 6 ? "own-rating-medium" : "own-rating-high");
    }

    private void select_preview (int score) {
        selected_score = score.clamp (1, 10);
        render_selection ();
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
                target.score_confirmed (target.selected_score);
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
        var swipe = new Gtk.GestureSwipe ();
        swipe.swipe.connect ((velocity_x, velocity_y) => {
            if (GLib.Math.fabs (velocity_x) > GLib.Math.fabs (velocity_y)) {
                select_preview (selected_score + (velocity_x < 0 ? 1 : -1));
            }
        });
        carousel.add_controller (swipe);
        var keys = new Gtk.EventControllerKey ();
        keys.key_pressed.connect ((keyval, keycode, state) => {
            if (keyval == 0xff51) {
                select_preview (selected_score - 1);
                return true;
            }
            if (keyval == 0xff53) {
                select_preview (selected_score + 1);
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
