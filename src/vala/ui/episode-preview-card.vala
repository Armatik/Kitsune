// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {

    public class EpisodePreviewCard : Gtk.Box {
        public const int CARD_WIDTH = 240;
        public const int CARD_HEIGHT = 135;

        private const string EPISODE_CARD_CSS = """
            .episode-card { border-radius: 12px; background: alpha(currentColor, 0.08);
                transition: box-shadow 200ms ease; }
            .episode-card:hover { box-shadow: 0 0 14px 2px alpha(currentColor, 0.35),
                0 6px 18px alpha(black, 0.18); }
            .episodes-grid > flowboxchild { background: none; padding: 0; }
            .episodes-grid > flowboxchild:hover { background: none; }
            .episodes-grid > flowboxchild:active { background: none; }
            .episode-overlay { background: linear-gradient(to top,
                alpha(black, 0.7) 0%, transparent 50%); }
            .ep-overlay-text { color: white; text-shadow: 0 1px 3px alpha(black, 0.8); }
            .episode-progress { min-height: 4px; border-radius: 0; }
            .episode-progress trough { min-height: 4px; background: alpha(white, 0.3); }
            .episode-progress progress { min-height: 4px; background: @accent_bg_color; }
            .episode-blur { filter: blur(8px); }
            .episode-check { background: alpha(black, 0.6); border-radius: 50%;
                min-width: 24px; min-height: 24px; padding: 2px;
                color: @accent_color; text-shadow: none; }
            .episode-separator { min-height: 1px;
                background-color: alpha(currentColor, 0.15); padding: 0; margin: 0; }
        """;
        private static bool css_registered = false;

        private Gtk.Picture picture;
        private CardAmbilight card_ambilight;
        private Adw.Spinner spinner;
        private Gtk.Box label_box;
        private Gtk.Label? remaining_label;
        private int seconds_left;
        private Gtk.Box progress_box;
        private Gtk.ProgressBar progress_bar;
        private Gtk.Image watched;
        public WatchingIndicator viewers { get; private set; }
        private Gtk.Widget? fallback_widget = null;

        private GLib.Cancellable? preview_cancellable = null;
        private bool disposed = false;
        private Episode? current_episode = null;
        private ImageLoader? image_loader;

        public signal void episode_activated (Episode episode);

        private Gtk.Overlay overlay;
        private Gtk.Overlay surface;

        public EpisodePreviewCard (ImageLoader? image_loader = null) {
            Object (orientation: Gtk.Orientation.VERTICAL);
            this.image_loader = image_loader;
            overlay = new Gtk.Overlay () {
                width_request = CARD_WIDTH,
                height_request = CARD_HEIGHT,
            };
            overlay.set_overflow (Gtk.Overflow.VISIBLE);
            overlay.add_css_class ("card-hover-cell");
            overlay.set_cursor (new Gdk.Cursor.from_name ("pointer", null));
            var clamp = new Adw.Clamp () {
                maximum_size = CARD_WIDTH,
                child = overlay,
            };
            append (clamp);

            surface = new Gtk.Overlay () {
                width_request = CARD_WIDTH,
                height_request = CARD_HEIGHT,
                css_classes = { "episode-card" },
                overflow = Gtk.Overflow.HIDDEN,
            };
            picture = new Gtk.Picture () {
                content_fit = Gtk.ContentFit.COVER,
                width_request = CARD_WIDTH,
                height_request = CARD_HEIGHT,
                css_classes = { "episode-card" },
                overflow = Gtk.Overflow.HIDDEN,
            };
            surface.set_child (picture);
            var ambilight_picture = new Gtk.Picture () {
                content_fit = Gtk.ContentFit.COVER,
                width_request = CARD_WIDTH,
                height_request = CARD_HEIGHT,
            };
            overlay.set_child (ambilight_picture);
            overlay.add_overlay (surface);
            card_ambilight = new CardAmbilight (overlay, picture, ambilight_picture);

            spinner = new Adw.Spinner () {
                halign = Gtk.Align.CENTER,
                valign = Gtk.Align.CENTER,
                width_request = 32,
                height_request = 32,
                visible = false,
            };
            surface.add_overlay (spinner);

            var gradient = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                css_classes = { "episode-overlay" },
                hexpand = true,
                vexpand = true,
            };
            surface.add_overlay (gradient);

            label_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 1) {
                valign = Gtk.Align.END,
                margin_start = 10,
                margin_end = 10,
                margin_bottom = 8,
            };
            surface.add_overlay (label_box);
            get_settings ().notify["gtk-xft-dpi"].connect (update_remaining);

            progress_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                valign = Gtk.Align.END,
                hexpand = true,
                visible = false,
            };
            progress_box.append (new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                css_classes = { "episode-separator" },
                hexpand = true,
            });
            progress_bar = new Gtk.ProgressBar () {
                css_classes = { "episode-progress" },
            };
            progress_box.append (progress_bar);
            surface.add_overlay (progress_box);

            var status = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
                halign = Gtk.Align.END,
                valign = Gtk.Align.START,
                margin_top = 6,
                margin_end = 6,
            };
            viewers = new WatchingIndicator ("");
            status.append (viewers);
            watched = new Gtk.Image.from_icon_name ("net.armatik.Kitsune.object-select-symbolic") {
                pixel_size = 16,
                visible = false,
                valign = Gtk.Align.CENTER,
                css_classes = { "episode-check" },
            };
            status.append (watched);
            surface.add_overlay (status);

            var gesture = new Gtk.GestureClick ();
            gesture.released.connect ((n, x, y) => {
                if (current_episode != null) {
                    episode_activated (current_episode);
                }
            });
            surface.add_controller (gesture);
        }

        public void set_episode (Episode episode, double position, bool blur_unwatched) {
            register_css ();
            if (preview_cancellable != null) {
                preview_cancellable.cancel ();
                preview_cancellable = null;
            }
            current_episode = episode;
            card_ambilight.set_paintable (null);
            remove_fallback ();
            spinner.visible = episode.preview != null;
            bool completed = WatchPositions.is_completed (position, (double) (episode.duration ?? 0));
            watched.visible = completed;
            viewers.set_episode (episode.id, null);
            if (position != 0.0 && episode.duration != null && episode.duration > 0) {
                double fraction = completed
                    ? 1.0
                    : double.max (0.0, double.min (1.0, position / episode.duration));
                progress_bar.set_fraction (fraction);
                progress_box.visible = true;
            } else {
                progress_box.visible = false;
            }
            bool blurred = position == 0.0 && blur_unwatched;
            if (blurred) {
                picture.add_css_class ("episode-blur");
            } else {
                picture.remove_css_class ("episode-blur");
            }
            populate_labels (episode, position);

            string? url = episode.preview;
            if (url == null || image_loader == null) {
                spinner.visible = false;
                if (url == null) {
                    show_fallback ();
                }
                return;
            }
            var cancellable = new GLib.Cancellable ();
            preview_cancellable = cancellable;
            load_preview (this, image_loader, url, cancellable);
        }

        private static void load_preview (EpisodePreviewCard card, ImageLoader loader,
                                          string url, Cancellable cancel) {
            var reference = WeakRef (card);
            loader.load_with.begin (url, cancel, (source, result) => {
                var texture = loader.load_with.end (result);
                var target = reference.get () as EpisodePreviewCard;
                if (target == null || target.disposed || cancel != target.preview_cancellable ||
                    target.current_episode == null || target.current_episode.preview != url) {
                    return;
                }
                target.preview_cancellable = null;
                target.spinner.visible = false;
                if (texture != null) {
                    target.card_ambilight.set_paintable (texture);
                } else {
                    target.show_fallback ();
                }
            });
        }

        private void populate_labels (Episode episode, double position) {
            var labels = label_box;
            remaining_label = null;
            Gtk.Widget? child = null;
            while ((child = labels.get_first_child ()) != null) {
                labels.remove (child);
            }
            string ordinal = EpisodeFlows.format_ordinal (episode.ordinal);
            var title = new Gtk.Label (_("Episode %s").printf (ordinal)) {
                xalign = 0,
                css_classes = { "heading", "ep-overlay-text" },
            };
            // Share the last line with the time. The episode name may
            // shrink, but a long duration must not overflow the card.
            var line = new Adw.WrapBox () {
                child_spacing = 4, align = 1, wrap_policy = Adw.WrapPolicy.MINIMUM
            };
            if (episode.name != null && episode.name.length > 0) {
                title.ellipsize = Pango.EllipsizeMode.END;
                labels.append (title);
                line.append (new Gtk.Label (episode.name) {
                    xalign = 0, hexpand = true,
                    ellipsize = Pango.EllipsizeMode.END,
                    css_classes = { "caption", "ep-overlay-text" },
                });
            } else {
                title.hexpand = true;
                line.append (title);
            }
            labels.append (line);
            var time = new Gtk.Label (null) {
                valign = Gtk.Align.END,
                css_classes = { "caption", "ep-overlay-text" },
            };
            if (position > 0.0 && episode.duration != null && episode.duration > 0 &&
                !WatchPositions.is_completed (position, episode.duration)) {
                seconds_left = (int) double.max (0.0, episode.duration - position);
                remaining_label = time;
                update_remaining ();
            } else if (episode.duration != null && episode.duration > 0) {
                time.label = "%d:%02d".printf (episode.duration / 60, episode.duration % 60);
            } else {
                return;
            }
            line.append (time);
        }

        private void update_remaining () {
            if (remaining_label == null || disposed) {
                return;
            }
            // At large text sizes a third line would reach the top badges.
            string full = _("Remaining: %d min").printf (seconds_left / 60);
            bool compact = Adw.LengthUnit.SP.from_px (CARD_WIDTH, get_settings ()) < 160;
            remaining_label.label = compact ? "−%d:%02d".printf (seconds_left / 60, seconds_left % 60) : full;
            remaining_label.tooltip_text = compact ? full : null;
            remaining_label.update_property (Gtk.AccessibleProperty.LABEL, full);
        }

        private void show_fallback () {
            remove_fallback ();
            var fallback = new Gtk.Image.from_icon_name ("net.armatik.Kitsune.image-missing-symbolic") {
                pixel_size = 48,
                opacity = 0.4,
                halign = Gtk.Align.CENTER,
                valign = Gtk.Align.CENTER,
            };
            surface.add_overlay (fallback);
            fallback_widget = fallback;
        }

        private void remove_fallback () {
            if (fallback_widget != null) {
                surface.remove_overlay (fallback_widget);
                fallback_widget = null;
            }
        }

        public override void dispose () {
            disposed = true;
            if (preview_cancellable != null) {
                preview_cancellable.cancel ();
                preview_cancellable = null;
            }
            base.dispose ();
        }

        private static void register_css () {
            if (css_registered) {
                return;
            }
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (EPISODE_CARD_CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }
    }
}
