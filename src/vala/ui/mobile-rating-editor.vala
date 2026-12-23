// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.MobileRatingEditor : Kitsune.RatingEditor {
    public MobileRatingEditor (Release release, ImageLoader image_loader, int? own_score, int? preview = null) {
        base (own_score, preview);
        add_css_class ("mobile-rating-editor");
        var sheet = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        sheet.append (new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            width_request = 36, height_request = 4, margin_top = 8,
            halign = Gtk.Align.CENTER, css_classes = { "rating-drag-handle" }
        });
        sheet.append (editor_column (release, image_loader));
        child = sheet;
    }

    internal override void configure_dialog (Adw.Dialog dialog) {
        dialog.update_property (Gtk.AccessibleProperty.LABEL, _("Rate title"));
        dialog.presentation_mode = Adw.DialogPresentationMode.BOTTOM_SHEET;
        dialog.content_width = -1;
        dialog.content_height = 620;
        dialog.default_widget = confirm;
    }
}
