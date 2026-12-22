// SPDX-License-Identifier: GPL-3.0-or-later

// Card for one franchise in the discovery grid. Port of
// src/kitsune/ui/widgets/franchise_card.py and its Blueprint template
// src/kitsune/ui/widgets/franchise_card.blp. Central resource registration is
// coordinator-owned, and the card mirrors the template behavior exactly.

[GtkTemplate (ui = "/net/armatik/Kitsune/franchise_card.ui")]
public class Kitsune.FranchiseCard : Gtk.FlowBoxChild, Kitsune.PosterCard {
    [GtkChild] private unowned Gtk.Box card_box;
    [GtkChild] private unowned Adw.Clamp poster_clamp;
    [GtkChild] private unowned Adw.Clamp text_clamp;
    [GtkChild] private unowned Gtk.Overlay poster_overlay;
    [GtkChild] private unowned Gtk.Picture picture;
    [GtkChild] private unowned Gtk.Image placeholder;
    [GtkChild] private unowned Adw.Spinner spinner;
    [GtkChild] private unowned Gtk.Label title_label;
    [GtkChild] private unowned Gtk.Label subtitle_label;

    public Franchise franchise { get; construct; }
    public ImageLoader image_loader { get; construct; }
    private GLib.Cancellable? image_cancellable = null;
    private bool disposed = false;
    private uint image_updates = 0;
    private CardAmbilight card_ambilight;

    public string title_text () {
        return title_label.get_text ();
    }

    public void set_compact (bool compact) {
        PosterCard.size_poster (compact, card_box, poster_clamp, text_clamp,
                                poster_overlay, picture, card_ambilight.picture);
    }

    public FranchiseCard (Franchise franchise, ImageLoader image_loader) {
        Object (franchise: franchise, image_loader: image_loader);
    }

    construct {
        // Cell highlight suppressed; the glow lives on the picture like
        // ReleaseCard and GenreCard.
        add_css_class ("card-hover-cell");
        picture.add_css_class ("card-hover-glow");
        card_ambilight = new CardAmbilight (poster_overlay, picture);

        title_label.set_label (franchise.name);

        string subtitle = subtitle_text ();
        if (subtitle.length > 0) {
            subtitle_label.set_label (subtitle);
            subtitle_label.set_visible (true);
        }

        if (franchise.image != null && franchise.image.length > 0) {
            load_image.begin (franchise.image);
        } else {
            spinner.set_visible (false);
            placeholder.set_visible (true);
        }
    }

    private string subtitle_text () {
        string[] parts = {};
        if (franchise.first_year != null && franchise.first_year > 0) {
            if (franchise.last_year != null
                    && franchise.last_year > 0
                    && franchise.last_year != franchise.first_year) {
                parts += "%d–%d".printf (franchise.first_year, franchise.last_year);
            } else {
                parts += franchise.first_year.to_string ();
            }
        }
        if (franchise.total_releases != null && franchise.total_releases > 0) {
            parts += ngettext ("%u title", "%u titles", (uint) franchise.total_releases)
                .printf ((uint) franchise.total_releases);
        }
        return string.joinv (" / ", parts);
    }

    private async void load_image (string url) {
        ImageLoader loader = image_loader;
        image_cancellable = new GLib.Cancellable ();
        var texture = yield loader.load_with (url, image_cancellable);
        image_cancellable = null;
        if (disposed) {
            return;
        }
        image_updates++;
        spinner.set_visible (false);
        if (texture != null) {
            card_ambilight.set_paintable (texture);
        } else {
            placeholder.set_visible (true);
        }
    }

    public bool poster_loaded () {
        return picture.get_paintable () != null;
    }

    public uint image_update_count () {
        return image_updates;
    }

    public override void dispose () {
        disposed = true;
        if (image_cancellable != null) {
            image_cancellable.cancel ();
            image_cancellable = null;
        }
        base.dispose ();
    }
}