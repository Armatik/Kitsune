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
    private Kitsune.AdultContentPolicy? adult_policy = null;
    private ulong adult_policy_handler = 0;
    private bool disposed = false;

    public ReleaseCard (Kitsune.Release release, Kitsune.ImageLoader image_loader,
                        Kitsune.AdultContentPolicy? adult_policy = null) {
        Object (release: release);
        this.image_loader = image_loader;
        set_adult_policy (adult_policy);

        picture_clipper.set_overflow (Gtk.Overflow.HIDDEN);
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

        tag_badges.set_visible (false);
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
        adult_policy.apply_poster (ambilight, release);
    }

    public override void dispose () {
        if (!disposed) {
            disposed = true;
            if (adult_policy_handler != 0 && adult_policy != null) {
                GLib.SignalHandler.disconnect (adult_policy, adult_policy_handler);
                adult_policy_handler = 0;
            }
        }
        base.dispose ();
    }

    private async void load_preview (string url) {
        var texture = yield image_loader.load (url);
        if (texture != null && picture.get_paintable () == null) {
            picture.set_paintable (texture);
            if (ambilight.get_paintable () == null) {
                ambilight.set_paintable (texture);
            }
        }
    }

    private async void load_poster (string url) {
        var texture = yield image_loader.load (url);
        spinner.set_visible (false);
        if (texture != null) {
            picture.set_paintable (texture);
            ambilight.set_paintable (texture);
        } else if (picture.get_paintable () == null) {
            placeholder.set_visible (true);
        }
    }
}
