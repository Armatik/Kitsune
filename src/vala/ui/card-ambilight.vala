// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.CardAmbilight : Object {
    public Gtk.Picture picture { get; private set; }
    private Gtk.Picture content;

    public CardAmbilight (Gtk.Overlay overlay, Gtk.Picture content,
                          Gtk.Picture? existing = null) {
        this.content = content;
        if (existing != null) {
            picture = existing;
        } else {
            picture = new Gtk.Picture () {
                width_request = content.width_request,
                height_request = content.height_request,
                content_fit = content.content_fit,
                can_target = false,
            };
            overlay.set_child (null);
            overlay.set_child (picture);
            overlay.add_overlay (content);
            content.insert_after (overlay, picture);
        }
        picture.add_css_class ("card-ambilight");
        picture.can_target = false;
    }

    public void set_paintable (Gdk.Paintable? paintable) {
        content.set_paintable (paintable);
        picture.set_paintable (paintable);
    }

    public void set_paintable_if_empty (Gdk.Paintable paintable) {
        if (content.get_paintable () == null) {
            set_paintable (paintable);
        }
    }
}
