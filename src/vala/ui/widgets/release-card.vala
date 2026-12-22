// SPDX-License-Identifier: GPL-3.0-or-later

[GtkTemplate (ui = "/net/armatik/Kitsune/release_card.ui")]
public class Kitsune.ReleaseCard : Gtk.FlowBoxChild {
#if ANDROID
    [GtkChild] private unowned Gtk.Box card_box;
    [GtkChild] private unowned Adw.Clamp poster_clamp;
    [GtkChild] private unowned Adw.Clamp text_clamp;
    [GtkChild] private unowned Gtk.Overlay poster_overlay;
#endif
    [GtkChild] private unowned Gtk.Picture picture;
    [GtkChild] private unowned Gtk.Box picture_clipper;
    [GtkChild] private unowned Gtk.Picture ambilight;
    [GtkChild] private unowned Gtk.Image placeholder;
    [GtkChild] private unowned Adw.Spinner spinner;
    [GtkChild] private unowned Gtk.Label title_label;
    [GtkChild] private unowned Gtk.Label subtitle_label;
    [GtkChild] private unowned Gtk.Box tag_badges;

    public Kitsune.Release release { get; construct; }
    private Cancellable image_cancel = new Cancellable ();
    private uint pending_images;
    private Kitsune.CardAmbilight card_ambilight;
    private Kitsune.Library? library = null;
    private ulong tags_handler = 0;
    private static bool badge_css_registered = false;
    private Kitsune.AdultContentPolicy? adult_policy = null;
    private ulong adult_policy_handler = 0;
    private bool disposed = false;

    public ReleaseCard (Kitsune.Release release, Kitsune.ImageLoader image_loader,
                        Kitsune.AdultContentPolicy? adult_policy = null,
                        Kitsune.Library? library = null) {
        Object (release: release);
#if ANDROID
        const int width = 150;
        const int height = 210;
        card_box.width_request = width;
        poster_clamp.maximum_size = text_clamp.maximum_size = width;
        poster_overlay.set_size_request (width, height);
        ambilight.set_size_request (width, height);
        picture.set_size_request (width, height);
#endif
        this.library = library;
        register_badge_css ();
        refresh_tag_badges ();
        if (library != null) {
            tags_handler = connect_tags_changed (library, this);
        }

        add_css_class ("card-hover-cell");
        picture_clipper.add_css_class ("card-hover-glow");
        picture_clipper.set_overflow (Gtk.Overflow.HIDDEN);
        card_ambilight = new Kitsune.CardAmbilight (
            (Gtk.Overlay) picture_clipper.get_parent (), picture, ambilight);
        set_adult_policy (adult_policy);
        title_label.set_label (release.name.main);

        string[] subtitle_parts = {};
        if (release.year > 0) {
            subtitle_parts += release.year.to_string ();
        }
        if (release.type.length > 0) {
            subtitle_parts += release.type;
        }
        if (subtitle_parts.length > 0) {
            subtitle_label.set_label (string.joinv (" • ", subtitle_parts));
            subtitle_label.set_visible (true);
        }

        if (release.poster != null) {
            if (release.poster_preview != null && release.poster_preview != release.poster) {
                request_image (this, image_loader, release.poster_preview, true);
            }
            request_image (this, image_loader, release.poster, false);
        } else if (release.poster_preview != null) {
            request_image (this, image_loader, release.poster_preview, false);
        } else {
            spinner.set_visible (false);
            placeholder.set_visible (true);
        }
        apply_adult_policy ();
        realize.connect (on_realize);
    }

    private void on_realize () {
        if (adult_policy == null) {
            var window = get_root () as Kitsune.Window;
            if (window != null) {
                set_adult_policy (window.poster_policy);
            }
        }
    }

    private static void register_badge_css () {
        if (badge_css_registered) {
            return;
        }
        var provider = new Gtk.CssProvider ();
        provider.load_from_string (
            ".tag-badge-pill { padding: 5px 8px; border-radius: 9999px;"
            + " background: alpha(black, 0.55); border: 1px solid alpha(white, 0.08); }"
            + " .tag-badge-emoji { font-size: 16px; }"
            + " .tag-badge-fallback-fg image { color: white; }");
        Gtk.StyleContext.add_provider_for_display (
            Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        badge_css_registered = true;
    }

    private static ulong connect_tags_changed (Kitsune.Library library, Kitsune.ReleaseCard card) {
        var reference = GLib.WeakRef (card);
        return library.tags_changed.connect ((release_id) => {
            var target = reference.get () as Kitsune.ReleaseCard;
            if (target != null && (release_id == 0 || release_id == target.release.id)) {
                target.refresh_tag_badges ();
            }
        });
    }

    public void refresh_tag_badges () {
        var snapshot = library == null ? null : library.tags_snapshot ();
        set_tag_badges (snapshot == null ? new Kitsune.Tag[0] : snapshot.tags_for_release (release.id));
    }

    // A view which already watches the library can share one snapshot across
    // all its cards instead of reloading the tag file once per release.
    internal void set_tag_badges (Kitsune.Tag[] tags) {
        for (var child = tag_badges.get_first_child (); child != null;
             child = tag_badges.get_first_child ()) {
            tag_badges.remove (child);
        }
        tag_badges.set_visible (false);
        if (tags.length == 0) {
            return;
        }

        var pill = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER
        };
        pill.add_css_class ("tag-badge-pill");
        int visible_count = int.min (3, tags.length);
        for (int index = 0; index < visible_count; index++) {
            var icon = Kitsune.TagStyle.create_icon (tags[index], 16, true);
            if (tags[index].icon_type == "emoji") {
                icon.add_css_class ("tag-badge-emoji");
            } else if (tags[index].icon_type == "symbolic"
                       && Kitsune.TagStyle.resolved_color (tags[index], true) == null) {
                icon.add_css_class ("tag-badge-fallback-fg");
            }
            pill.append (icon);
        }
        if (tags.length > 3) {
            var more = new Gtk.Image.from_icon_name ("net.armatik.Kitsune.plus-circle-symbolic") {
                pixel_size = 16,
                valign = Gtk.Align.CENTER
            };
            more.add_css_class ("tag-badge-fallback-fg");
            pill.append (more);
        }
        tag_badges.append (pill);
        tag_badges.set_visible (true);
    }

    private void set_adult_policy (Kitsune.AdultContentPolicy? policy) {
        if (adult_policy_handler != 0 && adult_policy != null) {
            GLib.SignalHandler.disconnect (adult_policy, adult_policy_handler);
            adult_policy_handler = 0;
        }
        adult_policy = policy;
        if (adult_policy != null) {
            adult_policy_handler = adult_policy.changed.connect (apply_adult_policy);
        }
        apply_adult_policy ();
    }

    private void apply_adult_policy () {
        if (adult_policy == null) {
            return;
        }
        adult_policy.apply_poster (picture, release);
        adult_policy.apply_poster (card_ambilight.picture, release);
    }

    public override void dispose () {
        if (!disposed) {
            disposed = true;
            image_cancel.cancel ();
            if (tags_handler != 0 && library != null) {
                GLib.SignalHandler.disconnect (library, tags_handler);
                tags_handler = 0;
            }
            if (adult_policy_handler != 0 && adult_policy != null) {
                GLib.SignalHandler.disconnect (adult_policy, adult_policy_handler);
                adult_policy_handler = 0;
            }
        }
        base.dispose ();
    }

    private static void request_image (ReleaseCard card, ImageLoader loader, string url, bool preview) {
        var reference = WeakRef (card);
        card.pending_images++;
        loader.load_with.begin (url, card.image_cancel, (obj, result) => {
            var texture = loader.load_with.end (result);
            var target = reference.get () as ReleaseCard;
            if (target == null || target.disposed) {
                return;
            }
            target.pending_images--;
            if (texture != null) {
                if (preview) {
                    target.card_ambilight.set_paintable_if_empty (texture);
                } else {
                    target.card_ambilight.set_paintable (texture);
                    target.spinner.set_visible (false);
                    target.image_cancel.cancel (); // The preview is no longer needed.
                }
            }
            if (target.pending_images == 0) {
                target.spinner.set_visible (false);
                target.placeholder.set_visible (target.picture.get_paintable () == null);
            }
        });
    }
}
