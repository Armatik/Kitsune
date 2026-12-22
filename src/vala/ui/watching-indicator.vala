// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // A view of one episode in a shared release snapshot. Never start a
    // request from a card or substitute the release total for an episode.
    public class WatchingIndicator : Gtk.Box {
        private const string CSS = """
            .episode-viewers {
                min-height: 26px;
                padding: 0 9px;
                border-radius: 999px;
                background-color: alpha(currentColor, 0.075);
            }
            .episode-viewers .viewers-dot {
                min-width: 7px;
                min-height: 7px;
                border-radius: 50%;
                background-color: @error_color;
            }
            .episode-card .episode-viewers, .player-shade .episode-viewers {
                min-height: 28px;
                background-color: alpha(black, 0.65);
                color: white;
            }
            .episode-card .viewers-dot, .player-shade .viewers-dot {
                background-color: #ff6268;
            }
        """;
        private static bool css_registered;
        private Gtk.Label number;
        public string episode_id { get; private set; }
        public int viewer_count { get; private set; }

        public WatchingIndicator (string episode_id) {
            Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 6, valign: Gtk.Align.CENTER,
                accessible_role: Gtk.AccessibleRole.LABEL, visible: false);
            if (!css_registered) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string (CSS);
                Gtk.StyleContext.add_provider_for_display (
                    Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                css_registered = true;
            }
            this.episode_id = episode_id.ascii_down ();
            add_css_class ("episode-viewers");
            append (new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                valign = Gtk.Align.CENTER, css_classes = { "viewers-dot" },
                accessible_role = Gtk.AccessibleRole.PRESENTATION
            });
            number = new Gtk.Label (null) { css_classes = { "numeric", "caption-heading" } };
            append (number);
        }

        public void set_episode (string id, WatchingCounts? counts) {
            episode_id = id.ascii_down ();
            update (counts);
        }

        public void update (WatchingCounts? counts) {
            int value = counts != null ? counts.episodes.lookup (episode_id) : 0;
            if (value == viewer_count) {
                return;
            }
            viewer_count = value;
            visible = value > 0;
            if (!visible) {
                number.label = "";
                tooltip_text = null;
                reset_property (Gtk.AccessibleProperty.LABEL);
                return;
            }
            number.label = value.to_string ();
            tooltip_text = GLib.ngettext ("%d person is watching this episode",
                "%d people are watching this episode", value).printf (value);
            update_property (Gtk.AccessibleProperty.LABEL, tooltip_text);
        }
    }
}
