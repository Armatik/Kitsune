// SPDX-License-Identifier: GPL-3.0-or-later

// Both editors use the same score ranges and poster effects.
internal class Kitsune.RatingStyle : Object {
    private const string CSS = """
        .rating-ambilight-8 {
            opacity: 0.16;
            filter: blur(14px) saturate(1.4) brightness(1.05);
            transform: translateY(4px) scale(1.025);
        }
        .rating-ambilight-9 {
            opacity: 0.3;
            filter: blur(15px) saturate(1.6) brightness(1.1);
            transform: translateY(5px) scale(1.043);
        }
        .rating-ambilight-10 {
            opacity: 0.58;
            filter: blur(19px) saturate(2.0) brightness(1.25);
            transform: translateY(6px) scale(1.076);
        }
        .own-rating-low { color: @error_color; }
        .own-rating-neutral { color: alpha(@window_fg_color, 0.6); }
        .own-rating-high { color: @success_color; text-shadow: none; }
        .rating-number-glow-8 { text-shadow: 0 0 8px alpha(@success_color, 0.22); }
        .rating-number-glow-9 {
            text-shadow: 0 0 16px alpha(@success_color, 0.8), 0 0 30px alpha(@success_color, 0.4);
        }
        .own-rating-perfect { color: #ffb21c; text-shadow: 0 0 26px alpha(#ffb21c, 0.95); }
    """;
    private static bool registered;

    internal static void ensure () {
        if (registered) {
            return;
        }
        var provider = new Gtk.CssProvider ();
        provider.load_from_string (CSS);
        Gtk.StyleContext.add_provider_for_display (
            Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        registered = true;
    }

    internal static void apply (Gtk.Widget widget, int score) {
        widget.remove_css_class ("own-rating-low");
        widget.remove_css_class ("own-rating-neutral");
        widget.remove_css_class ("own-rating-high");
        widget.remove_css_class ("own-rating-perfect");
        if (score > 0) {
            widget.add_css_class (score <= 4 ? "own-rating-low"
                : score <= 6 ? "own-rating-neutral"
                : score <= 9 ? "own-rating-high"
                : "own-rating-perfect");
        }
    }

    internal static void update_ambilight (CardAmbilight ambilight, int score) {
        ambilight.picture.remove_css_class ("rating-ambilight-8");
        ambilight.picture.remove_css_class ("rating-ambilight-9");
        ambilight.picture.remove_css_class ("rating-ambilight-10");
        if (score >= 8) {
            ambilight.picture.add_css_class ("rating-ambilight-%d".printf (score));
        }
    }
}
