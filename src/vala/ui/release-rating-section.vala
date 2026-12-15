// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.ReleaseRatingSection : Gtk.Box {
    private const string RATING_CSS = """
        .rating-distribution-star { color: @warning_color; }
        .rating-summary-button { padding: 0; min-height: 0; min-width: 0; }
    """;
    private static bool css_registered = false;

    private ReleaseRating? rating = null;
    private Gtk.Button aggregate_button;
    private Gtk.Label average_label;
    private Gtk.Label votes_label;
    private Gtk.Popover? popover = null;
    private Adw.BottomSheet? bottom_sheet = null;
    private Adw.Dialog? bottom_sheet_dialog = null;
    private bool narrow = false;

    public ReleaseRatingSection () {
        Object (orientation: Gtk.Orientation.HORIZONTAL);
        if (!css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (RATING_CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }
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
            css_classes = { "flat", "rating-summary-button" }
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
            var sheet = new Adw.BottomSheet () {
                modal = true,
                full_width = true,
                show_drag_handle = true,
                content = new Gtk.Box (Gtk.Orientation.VERTICAL, 0),
                sheet = distribution_widget (true)
            };
            var dialog = new Adw.Dialog () {
                child = sheet,
                presentation_mode = Adw.DialogPresentationMode.BOTTOM_SHEET
            };
            bottom_sheet = sheet;
            bottom_sheet_dialog = dialog;
            connect_bottom_sheet_closed (dialog, this);
            connect_bottom_sheet_state (sheet, dialog, this);
            sheet.open = true;
            dialog.present (this);
            return;
        }
        if (popover != null) {
            return;
        }
        var opened = new Gtk.Popover () { child = distribution_widget () };
        popover = opened;
        connect_popover_closed (opened, this);
        opened.set_parent (aggregate_button);
        opened.popup ();
    }

    private static void connect_popover_closed (Gtk.Popover popover, ReleaseRatingSection section) {
        var weak_section = GLib.WeakRef (section);
        popover.closed.connect (() => {
            var target = weak_section.get () as ReleaseRatingSection;
            if (target != null) {
                target.on_popover_closed (popover);
            }
        });
    }

    private void on_popover_closed (Gtk.Popover closed) {
        if (popover != closed) {
            return;
        }
        popover = null;
        if (closed.get_parent () != null) {
            closed.unparent ();
        }
    }

    private static void connect_bottom_sheet_closed (Adw.Dialog dialog, ReleaseRatingSection section) {
        var weak_section = GLib.WeakRef (section);
        dialog.closed.connect (() => {
            var target = weak_section.get () as ReleaseRatingSection;
            if (target != null) {
                target.on_bottom_sheet_closed (dialog);
            }
        });
    }

    private static void connect_bottom_sheet_state (Adw.BottomSheet sheet, Adw.Dialog dialog,
            ReleaseRatingSection section) {
        var weak_dialog = GLib.WeakRef (dialog);
        var weak_section = GLib.WeakRef (section);
        sheet.notify["open"].connect (() => {
            var target = weak_section.get () as ReleaseRatingSection;
            var owner = weak_dialog.get () as Adw.Dialog;
            if (target != null && owner != null && !sheet.open && target.bottom_sheet_dialog == owner) {
                if (owner.get_mapped ()) {
                    owner.close ();
                } else {
                    cancel_pending_dialog (owner);
                }
            }
        });
    }

    private void on_bottom_sheet_closed (Adw.Dialog closed) {
        if (bottom_sheet_dialog != closed) {
            return;
        }
        bottom_sheet_dialog = null;
        bottom_sheet = null;
    }

    private static void cancel_pending_dialog (Adw.Dialog dialog) {
        var weak_dialog = GLib.WeakRef (dialog);
        dialog.map.connect (() => {
            var target = weak_dialog.get () as Adw.Dialog;
            if (target != null && target.get_mapped ()) {
                target.close ();
            }
        });
    }

    private Gtk.Widget distribution_widget (bool bottom_sheet = false) {
        var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin_top = bottom_sheet ? 0 : 12,
            margin_bottom = bottom_sheet ? 0 : 12,
            margin_start = bottom_sheet ? 8 : 12,
            margin_end = bottom_sheet ? 8 : 12
        };
        content.append (new Gtk.Label (bottom_sheet ? _("AniLiberty rating").up () : _("AniLiberty rating")) {
            xalign = bottom_sheet ? 0.5f : 0.0f,
            halign = bottom_sheet ? Gtk.Align.CENTER : Gtk.Align.FILL,
            css_classes = { "heading" }
        });
        int maximum = 0;
        foreach (int count in rating.distribution) {
            maximum = int.max (maximum, count);
        }
        var columns = new Gtk.Box (Gtk.Orientation.HORIZONTAL, bottom_sheet ? 2 : 4) {
            homogeneous = true,
            hexpand = true,
            vexpand = true
        };
        content.append (columns);
        for (int score = 1; score <= 10; score++) {
            int count = rating.distribution[score - 1];
            var column = new Gtk.Box (Gtk.Orientation.VERTICAL, 4);
            var count_label = new Gtk.Label (count.to_string ()) { xalign = 0.5f };
            if (bottom_sheet) {
                count_label.add_css_class ("caption");
            }
            column.append (count_label);
            column.append (new Gtk.ProgressBar () {
                orientation = Gtk.Orientation.VERTICAL,
                inverted = true,
                fraction = maximum > 0 ? (double) count / maximum : 0.0,
                height_request = bottom_sheet ? 112 : 96,
                vexpand = true,
                halign = Gtk.Align.CENTER
            });
            var footer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 2) {
                halign = Gtk.Align.CENTER
            };
            var score_label = new Gtk.Label (score.to_string ()) { xalign = 0 };
            var star_label = new Gtk.Label ("★") {
                css_classes = { "rating-distribution-star" }
            };
            if (bottom_sheet) {
                score_label.add_css_class ("caption");
                star_label.add_css_class ("caption");
            }
            footer.append (score_label);
            footer.append (star_label);
            column.append (footer);
            columns.append (column);
        }
        return content;
    }

    private void close_distribution () {
        var opened_popover = popover;
        popover = null;
        if (opened_popover != null) {
            opened_popover.popdown ();
            if (opened_popover.get_parent () != null) {
                opened_popover.unparent ();
            }
        }
        var sheet = bottom_sheet;
        var dialog = bottom_sheet_dialog;
        bottom_sheet = null;
        bottom_sheet_dialog = null;
        if (sheet != null) {
            sheet.open = false;
        }
        if (dialog != null) {
            if (dialog.get_mapped ()) {
                dialog.close ();
            } else {
                cancel_pending_dialog (dialog);
            }
        }
    }

    public override void dispose () {
        close_distribution ();
        base.dispose ();
    }
}
