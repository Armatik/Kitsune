// SPDX-License-Identifier: GPL-3.0-or-later

// Typed card for the genres grid. Port of
// src/kitsune/ui/widgets/genre_card.py: the genre is a construct property
// (no dynamic widget attributes), the poster loads through the shared
// ImageLoader and a missing image falls back to the placeholder.

[GtkTemplate (ui = "/net/armatik/Kitsune/genre_card.ui")]
public class Kitsune.GenreCard : Gtk.FlowBoxChild, Kitsune.PosterCard {
    [GtkChild] private unowned Gtk.Box card_box;
    [GtkChild] private unowned Adw.Clamp poster_clamp;
    [GtkChild] private unowned Adw.Clamp text_clamp;
    [GtkChild] private unowned Gtk.Overlay poster_overlay;
    [GtkChild] private unowned Gtk.Picture picture;
    [GtkChild] private unowned Gtk.Image placeholder;
    [GtkChild] private unowned Adw.Spinner spinner;
    [GtkChild] private unowned Gtk.Label title_label;
    [GtkChild] private unowned Gtk.Label subtitle_label;

    public Kitsune.Genre genre { get; construct; }
    private Kitsune.ImageLoader image_loader;
    private Kitsune.CardAmbilight card_ambilight;

    public void set_compact (bool compact) {
        PosterCard.size_poster (compact, card_box, poster_clamp, text_clamp,
                                poster_overlay, picture, card_ambilight.picture);
    }

    public GenreCard (Kitsune.Genre genre, Kitsune.ImageLoader image_loader) {
        Object (genre: genre);
        this.image_loader = image_loader;

        title_label.set_label (genre.name);
        if (genre.total_releases > 0) {
            subtitle_label.set_label (GLib.ngettext ("%d title", "%d titles", genre.total_releases)
                .printf (genre.total_releases));
            subtitle_label.set_visible (true);
        }

        // Cell highlight suppressed; the glow lives on the picture clipper
        // like ReleaseCard.
        add_css_class ("card-hover-cell");
        picture.add_css_class ("card-hover-glow");
        card_ambilight = new Kitsune.CardAmbilight (poster_overlay, picture);

        string? image = genre.image;
        if (image != null) {
            load_image.begin (image);
        } else {
            spinner.set_visible (false);
            placeholder.set_visible (true);
        }
    }

    private async void load_image (string url) {
        var texture = yield image_loader.load (url);
        spinner.set_visible (false);
        if (texture != null) {
            card_ambilight.set_paintable (texture);
        } else {
            placeholder.set_visible (true);
        }
    }
}