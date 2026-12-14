// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.ReleaseRatingSection : Gtk.Box {
    private ReleaseRating? rating = null;
    private Gtk.Button aggregate_button;
    private Gtk.Label average_label;
    private Gtk.Label votes_label;
    private Gtk.Popover? popover = null;
    private Adw.BottomSheet? bottom_sheet = null;
    private Adw.Dialog? bottom_sheet_dialog = null;
    private bool narrow = false;

    public ReleaseRatingSection () {
        Object (orientation: Gtk.Orientation.HORIZONTAL, margin_top: 8);
        average_label = new Gtk.Label ("") { xalign = 0 };
        votes_label = new Gtk.Label ("") {
            xalign = 0,
            css_classes = { "dim-label", "caption" }
        };
        var summary = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        summary.append (average_label);
        summary.append (votes_label);
        aggregate_button = new Gtk.Button () {
            child = summary,
            tooltip_text = _("Rating"),
            css_classes = { "flat" }
        };
        aggregate_button.clicked.connect (show_distribution);
        append (aggregate_button);
        visible = false;
    }

    public void set_rating (Kitsune.ReleaseRating? rating) {
        this.rating = rating;
        visible = rating != null;
        if (rating == null) {
            close_distribution ();
            return;
        }
        if (rating.votes == 0 || rating.average == null) {
            average_label.label = _("No ratings yet");
            votes_label.visible = false;
            return;
        }
        average_label.label = "★ %.1f".printf (rating.average);
        votes_label.label = GLib.ngettext ("%d vote", "%d votes", rating.votes).printf (rating.votes);
        votes_label.visible = true;
    }

    public void set_narrow (bool narrow) {
        if (this.narrow == narrow) {
            return;
        }
        this.narrow = narrow;
        close_distribution ();
    }

    private void show_distribution () {
        if (rating == null) {
            return;
        }
        if (narrow) {
            if (bottom_sheet != null) {
                return;
            }
            bottom_sheet = new Adw.BottomSheet () {
                modal = true,
                content = new Gtk.Box (Gtk.Orientation.VERTICAL, 0),
                sheet = distribution_widget ()
            };
            bottom_sheet.open = true;
            bottom_sheet_dialog = new Adw.Dialog () {
                child = bottom_sheet,
                presentation_mode = Adw.DialogPresentationMode.BOTTOM_SHEET
            };
            bottom_sheet_dialog.present (this);
            return;
        }
        if (popover != null) {
            return;
        }
        popover = new Gtk.Popover () { child = distribution_widget () };
        popover.set_parent (aggregate_button);
        popover.popup ();
    }

    private Gtk.Widget distribution_widget () {
        var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin_top = 12,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12
        };
        content.append (new Gtk.Label (_("Rating distribution")) {
            xalign = 0,
            css_classes = { "heading" }
        });
        int maximum = 0;
        foreach (int count in rating.distribution) {
            maximum = int.max (maximum, count);
        }
        for (int score = 1; score <= 10; score++) {
            int count = rating.distribution[score - 1];
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            row.append (new Gtk.Label (score.to_string ()) { width_chars = 2, xalign = 1 });
            row.append (new Gtk.ProgressBar () {
                fraction = maximum > 0 ? (double) count / maximum : 0.0,
                hexpand = true,
                valign = Gtk.Align.CENTER
            });
            row.append (new Gtk.Label (count.to_string ()) { width_chars = 4, xalign = 1 });
            content.append (row);
        }
        return content;
    }

    private void close_distribution () {
        if (popover != null) {
            popover.popdown ();
            popover.unparent ();
            popover = null;
        }
        if (bottom_sheet != null) {
            bottom_sheet.open = false;
            bottom_sheet = null;
        }
        if (bottom_sheet_dialog != null) {
            if (bottom_sheet_dialog.get_mapped ()) {
                bottom_sheet_dialog.close ();
            }
            bottom_sheet_dialog = null;
        }
    }

    public override void dispose () {
        close_distribution ();
        base.dispose ();
    }
}
