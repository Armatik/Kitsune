// SPDX-License-Identifier: GPL-3.0-or-later

// Card for one franchise in the discovery grid. Port of
// src/kitsune/ui/widgets/franchise_card.py. Central resource registration is
// coordinator-owned, so the card builds its widget tree in code instead of a
// .blp template.

public class Kitsune.FranchiseCard : Gtk.FlowBoxChild {
    public Franchise franchise { get; construct; }
    public ImageLoader image_loader { get; construct; }
    private GLib.Cancellable? image_cancellable = null;
    private bool disposed = false;
    private uint image_updates = 0;

    private Gtk.Picture picture;
    private Gtk.Image placeholder;
    private Adw.Spinner spinner;
    private Gtk.Label title_label;

    public string title_text () {
        return title_label.get_text ();
    }
    private Gtk.Label subtitle_label;

    public FranchiseCard (Franchise franchise, ImageLoader image_loader) {
        Object (franchise: franchise, image_loader: image_loader);
    }

    construct {
        add_css_class ("card-hover-cell");

        picture = new Gtk.Picture () {
            can_shrink = true,
            content_fit = Gtk.ContentFit.COVER,
            hexpand = true,
        };
        placeholder = new Gtk.Image.from_icon_name ("image-x-generic-symbolic") {
            pixel_size = 48,
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
            hexpand = true,
            visible = false,
        };
        spinner = new Adw.Spinner () {
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
            hexpand = true,
        };
        var media_overlay = new Gtk.Overlay () {
            hexpand = true,
        };
        media_overlay.set_child (picture);
        media_overlay.add_overlay (placeholder);
        media_overlay.add_overlay (spinner);

        title_label = new Gtk.Label (franchise.name) {
            halign = Gtk.Align.START,
            ellipsize = Pango.EllipsizeMode.END,
            wrap = true,
            xalign = 0,
        };
        subtitle_label = new Gtk.Label (subtitle_text ()) {
            halign = Gtk.Align.START,
            visible = subtitle_text ().length > 0,
            css_classes = { "dim-label" },
            ellipsize = Pango.EllipsizeMode.END,
        };

        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
            margin_start = 6,
            margin_end = 6,
            margin_top = 6,
            margin_bottom = 6,
        };
        box.append (title_label);
        box.append (subtitle_label);
        var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        root.append (media_overlay);
        root.append (box);
        set_child (root);
        add_css_class ("card-hover-glow");

        if (franchise.image != null && franchise.image.length > 0) {
            load_image.begin (franchise.image);
        } else {
            spinner.visible = false;
            placeholder.visible = true;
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
        spinner.visible = false;
        if (texture != null) {
            picture.set_paintable (texture);
        } else {
            placeholder.visible = true;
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