// SPDX-License-Identifier: GPL-3.0-or-later

internal class Kitsune.QuickPlayButton : Gtk.Button {
    private const string CSS = """
            .search-episode-bar { background: @accent_bg_color; border-radius: 8px; padding: 6px 10px; margin-top: 4px; }
            .search-episode-bar label { color: @accent_fg_color; }
            .search-episode-bar image { color: @accent_fg_color; }
            .search-episode-btn { margin: 0; padding: 0; background: none; outline: none; border: none; box-shadow: none; }
            .search-episode-btn:hover, .search-episode-btn:focus, .search-episode-btn:active { background: none; outline: none; }
            .search-episode-btn:hover .search-episode-bar { background: alpha(@accent_bg_color, 0.85); }
            .search-episode-btn:active .search-episode-bar { background: alpha(@accent_bg_color, 0.7); }
    """;
    private static bool styled;
    private Gtk.Label time_label;

    internal QuickPlayButton (double ordinal, QuickPlayKind kind) {
        Object (css_classes: new string[] {"flat", "search-episode-btn"}, overflow: Gtk.Overflow.HIDDEN);
        if (!styled) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (CSS);
            Gtk.StyleContext.add_provider_for_display (Gdk.Display.get_default (), provider,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            styled = true;
        }
        var bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            valign = Gtk.Align.CENTER, css_classes = {"search-episode-bar"}
        };
        string title = kind == QuickPlayKind.CONTINUE ? _("Episode %s") : _("New episode %s");
        bar.append (new Gtk.Label (title.printf (EpisodeFlows.format_ordinal (ordinal))) {
            hexpand = true, xalign = 0, css_classes = {"caption"}
        });
        time_label = new Gtk.Label (null) { visible = false, css_classes = {"caption"} };
        bar.append (time_label);
        bar.append (new Gtk.Image.from_icon_name ("go-next-symbolic") { pixel_size = 16 });
        child = bar;
    }

    internal void set_time (string text) {
        time_label.label = text;
        time_label.visible = true;
    }
}
