// SPDX-License-Identifier: GPL-3.0-or-later

[GtkTemplate (ui = "/net/armatik/Kitsune/release_card.ui")]
public class Kitsune.ReleaseCard : Gtk.FlowBoxChild {
    [GtkChild] private unowned Gtk.Picture picture;
    [GtkChild] private unowned Gtk.Box picture_clipper;
    [GtkChild] private unowned Gtk.Picture ambilight;
    [GtkChild] private unowned Gtk.Image placeholder;
    [GtkChild] private unowned Adw.Spinner spinner;
    [GtkChild] private unowned Gtk.Label title_label;
    [GtkChild] private unowned Gtk.Label subtitle_label;
    [GtkChild] private unowned Gtk.Box tag_badges;

    public Kitsune.Release release { get; construct; }
    private Kitsune.ImageLoader image_loader;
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
        this.image_loader = image_loader;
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
            if (release.poster_preview != null) {
                load_preview.begin (release.poster_preview);
            }
            load_poster.begin (release.poster);
        } else if (release.poster_preview != null) {
            load_poster.begin (release.poster_preview);
        } else {
            spinner.set_visible (false);
            placeholder.set_visible (true);
        }
        apply_adult_policy ();
        realize.connect (() => {
            if (adult_policy == null) {
                var window = get_root () as Kitsune.Window;
                if (window != null) {
                    set_adult_policy (window.poster_policy);
                }
            }
        });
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
        for (var child = tag_badges.get_first_child (); child != null;
             child = tag_badges.get_first_child ()) {
            tag_badges.remove (child);
        }
        tag_badges.set_visible (false);
        if (library == null) {
            return;
        }
        var snapshot = library.tags_snapshot ();
        if (snapshot == null) {
            return;
        }
        var tags = snapshot.tags_for_release (release.id);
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

    private async void load_preview (string url) {
        var texture = yield image_loader.load (url);
        if (texture != null) {
            card_ambilight.set_paintable_if_empty (texture);
        }
    }

    private async void load_poster (string url) {
        var texture = yield image_loader.load (url);
        spinner.set_visible (false);
        if (texture != null) {
            card_ambilight.set_paintable (texture);
        } else if (picture.get_paintable () == null) {
            placeholder.set_visible (true);
        }
    }
}
