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
            .episode-viewers .viewers-dot, .player-shade .viewers-dot {
                min-width: 7px;
                min-height: 7px;
                border-radius: 50%;
                background-color: @error_color;
            }
            .episode-card .episode-viewers {
                min-height: 28px;
                background-color: alpha(black, 0.65);
                color: white;
            }
            .player-shade .episode-viewers {
                min-height: 28px;
                background: transparent;
                padding: 0;
                color: white;
                text-shadow: 0 1px 3px alpha(black, 0.8);
            }
            .player-shade .viewers-dot { box-shadow: 0 1px 3px alpha(black, 0.5); }
            @keyframes viewer-rise {
                from { transform: translateY(3px); }
                to { transform: translateY(0); }
            }
            .viewer-enter { animation: viewer-rise 180ms ease-out; }
            .episode-card .viewers-dot, .player-shade .viewers-dot {
                background-color: #ff6268;
            }
        """;
        private static bool css_registered;
        private Gtk.Label number;
        private WeakRef group;
        private Adw.TimedAnimation? fade;
        private Adw.TimedAnimation? change;
        public string episode_id { get; private set; }
        public int viewer_count { get; private set; }

        public WatchingIndicator (string episode_id, Gtk.Box? group = null) {
            Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 6, valign: Gtk.Align.CENTER,
                accessible_role: Gtk.AccessibleRole.LABEL, visible: false);
            if (!css_registered) {
                var provider = new Gtk.CssProvider ();
                provider.load_from_string (CSS);
                Gtk.StyleContext.add_provider_for_display (
                    Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                css_registered = true;
            }
            this.group = WeakRef (group);
            this.episode_id = episode_id.ascii_down ();
            add_css_class ("episode-viewers");
            (group ?? this).prepend (new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                valign = Gtk.Align.CENTER, css_classes = { "viewers-dot" },
                accessible_role = Gtk.AccessibleRole.PRESENTATION
            });
            number = new Gtk.Label (null) { css_classes = { "numeric", "caption-heading" } };
            append (number);
        }

        public void set_episode (string id, WatchingCounts? counts) {
            string next = id.ascii_down ();
            if (episode_id != next) {
                update (null);
            }
            episode_id = next;
            update (counts);
        }

        private void hide_count () {
            visible = false;
            number.label = "";
            (group.get () as Gtk.Widget ?? this).opacity = 1;
        }

        private void animate_visibility (Gtk.Widget target, bool showing) {
            double from = fade != null ? target.opacity : (showing ? 0.0 : 1.0);
            fade?.pause ();
            fade = new Adw.TimedAnimation (target, from, showing ? 1 : 0, showing ? 180 : 150,
                new Adw.PropertyAnimationTarget (target, "opacity"));
            fade.done.connect (finish_visibility);
            fade.play ();
        }

        private void finish_visibility () {
            fade = null;
            (group.get () as Gtk.Widget ?? this).remove_css_class ("viewer-enter");
            if (viewer_count == 0) {
                hide_count ();
            }
        }

        public void update (WatchingCounts? counts) {
            int value = counts != null ? counts.episodes.lookup (episode_id) : 0;
            if (value == viewer_count && !(counts == null && visible)) {
                return;
            }
            bool entering = viewer_count == 0;
            viewer_count = value;
            var target = group.get () as Gtk.Widget ?? this;
            if (value == 0) {
                tooltip_text = null;
                reset_property (Gtk.AccessibleProperty.LABEL);
                target.remove_css_class ("viewer-enter");
                if (counts == null || !get_mapped ()) {
                    // Never carry an old count across a disconnect or episode switch.
                    fade?.pause ();
                    fade = null;
                    hide_count ();
                } else {
                    animate_visibility (target, false);
                }
                return;
            }
            // Update synchronously even if the previous transition is still playing.
            number.label = value.to_string ();
            if (entering) {
                visible = true;
                if (get_mapped ()) {
                    target.add_css_class ("viewer-enter");
                    animate_visibility (target, true);
                }
            } else if (get_mapped ()) {
                if (change == null) {
                    change = new Adw.TimedAnimation (number, 0.6, 1, 140,
                        new Adw.PropertyAnimationTarget (number, "opacity"));
                }
                change.reset ();
                change.play ();
            }
            tooltip_text = GLib.ngettext ("%d person is watching this episode",
                "%d people are watching this episode", value).printf (value);
            update_property (Gtk.AccessibleProperty.LABEL, tooltip_text);
        }
    }
}
