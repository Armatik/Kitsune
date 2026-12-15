// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.OwnRatingControl : Gtk.Box {
    private const string RATING_CSS = """
        .own-rating-low { color: @error_color; }
        .own-rating-medium { color: @warning_color; }
        .own-rating-high { color: @accent_color; text-shadow: 0 0 8px alpha(@accent_color, 0.45); }
        .rating-summary-button { padding: 0; min-height: 0; min-width: 0; }
    """;
    private static bool css_registered = false;

    public signal void toast_requested (Adw.Toast toast);
    public signal void login_requested ();

    private ApiClient client;
    private Release release;
    private ImageLoader image_loader;
    private int release_id;
    private int? own_score = null;
    private bool narrow = false;
    private bool disposed = false;
    private uint request_generation = 0;
    private GLib.Cancellable? request_cancellable = null;
    private Gtk.Button summary_button;
    private Gtk.Label summary_label;
    private Gtk.Popover? popover = null;
    private Adw.BottomSheet? bottom_sheet = null;
    private Adw.Dialog? bottom_sheet_dialog = null;

    public OwnRatingControl (Kitsune.ApiClient client, Release release, ImageLoader image_loader) {
        Object (orientation: Gtk.Orientation.HORIZONTAL);
        this.client = client;
        this.release = release;
        this.image_loader = image_loader;
        this.release_id = release.id;
        if (!css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (RATING_CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }
        summary_label = new Gtk.Label ("") { xalign = 0 };
        summary_button = new Gtk.Button () {
            child = summary_label,
            tooltip_text = _("Your rating"),
            css_classes = { "flat", "rating-summary-button" }
        };
        summary_button.clicked.connect (show_editor);
        append (summary_button);
        bool authenticated = client.transport.token != null && client.transport.token.length > 0;
        render_score (null);
        if (authenticated) {
            load_rating ();
        }
    }

    public void set_narrow (bool narrow) {
        if (this.narrow == narrow) {
            return;
        }
        this.narrow = narrow;
        close_editor ();
    }

    private void load_rating () {
        cancel_request ();
        uint generation = request_generation;
        var cancellable = new GLib.Cancellable ();
        request_cancellable = cancellable;
        var weak_control = GLib.WeakRef (this);
        client.get_own_rating.begin (release_id, cancellable, (source, result) => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null) {
                target.on_rating_loaded (result, generation, cancellable);
            }
        });
    }

    private void on_rating_loaded (GLib.AsyncResult result, uint generation, GLib.Cancellable cancellable) {
        if (disposed || generation != request_generation) {
            return;
        }
        request_cancellable = null;
        try {
            var rating = client.get_own_rating.end (result);
            render_score (rating.score);
        } catch (ApiError error) {
            if (error.code != ApiError.CANCELLED) {
                toast_requested (new Adw.Toast (_("Failed to load rating")));
            }
        }
    }

    private void select_score (int score) {
        save_score (score, own_score != null && own_score == score);
    }

    private void save_score (int score, bool deleting) {
        if (disposed || client.transport.token == null || client.transport.token.length == 0) {
            return;
        }
        int? previous = own_score;
        close_editor ();
        cancel_request ();
        uint generation = request_generation;
        var cancellable = new GLib.Cancellable ();
        request_cancellable = cancellable;
        if (deleting) {
            render_score (null);
        } else {
            render_score (score);
        }
        var weak_control = GLib.WeakRef (this);
        if (deleting) {
            client.clear_own_rating.begin (release_id, cancellable, (source, result) => {
                var target = weak_control.get () as OwnRatingControl;
                if (target != null) {
                    target.on_delete_finished (result, generation, previous);
                }
            });
        } else {
            client.set_own_rating.begin (release_id, score, cancellable, (source, result) => {
                var target = weak_control.get () as OwnRatingControl;
                if (target != null) {
                    target.on_set_finished (result, generation, previous);
                }
            });
        }
    }

    private void on_set_finished (GLib.AsyncResult result, uint generation, int? previous) {
        if (disposed || generation != request_generation) {
            return;
        }
        request_cancellable = null;
        try {
            var saved = client.set_own_rating.end (result);
            render_score (saved.score);
        } catch (ApiError error) {
            restore_failed_score (previous, error);
        }
    }

    private void on_delete_finished (GLib.AsyncResult result, uint generation, int? previous) {
        if (disposed || generation != request_generation) {
            return;
        }
        request_cancellable = null;
        try {
            var cleared = client.clear_own_rating.end (result);
            render_score (cleared.score);
        } catch (ApiError error) {
            restore_failed_score (previous, error);
        }
    }

    private void restore_failed_score (int? previous, ApiError error) {
        render_score (previous);
        if (error.code != ApiError.CANCELLED) {
            toast_requested (new Adw.Toast (
                error.code == ApiError.AUTHORIZATION
                    ? _("Sign in to rate releases")
                    : _("Failed to save rating")));
        }
    }

    private void cancel_request () {
        request_generation++;
        if (request_cancellable != null) {
            request_cancellable.cancel ();
            request_cancellable = null;
        }
    }

    private void render_score (int? score) {
        own_score = score;
        summary_label.label = _("Your rating: ★ %s").printf (score == null ? "—" : score.to_string ());
        summary_button.remove_css_class ("own-rating-low");
        summary_button.remove_css_class ("own-rating-medium");
        summary_button.remove_css_class ("own-rating-high");
        if (score == null) {
            return;
        }
        if (score <= 3) {
            summary_button.add_css_class ("own-rating-low");
        } else if (score <= 6) {
            summary_button.add_css_class ("own-rating-medium");
        } else {
            summary_button.add_css_class ("own-rating-high");
        }
    }

    private void show_editor () {
        if (disposed) {
            return;
        }
        if (client.transport.token == null || client.transport.token.length == 0) {
            var toast = new Adw.Toast (_("Sign in to rate releases")) {
                button_label = _("Sign in")
            };
            connect_login_toast (toast, this);
            toast_requested (toast);
            return;
        }
        if (narrow) {
            if (bottom_sheet != null) {
                return;
            }
            var editor = new MobileRatingEditor (release, image_loader, own_score);
            connect_mobile_editor (this, editor);
            var sheet = new Adw.BottomSheet () {
                modal = true,
                full_width = true,
                show_drag_handle = true,
                content = new Gtk.Box (Gtk.Orientation.VERTICAL, 0),
                sheet = editor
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
        var opened = new Gtk.Popover () { child = editor_widget () };
        popover = opened;
        connect_popover_closed (opened, this);
        opened.set_parent (summary_button);
        opened.popup ();
    }

    private static void connect_mobile_editor (OwnRatingControl control, MobileRatingEditor editor) {
        var weak_control = GLib.WeakRef (control);
        editor.score_confirmed.connect ((score) => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null) {
                target.save_score (score, false);
            }
        });
        editor.remove_requested.connect (() => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null && target.own_score != null) {
                target.save_score (target.own_score, true);
            }
        });
    }

    private static void connect_login_toast (Adw.Toast toast, OwnRatingControl control) {
        var weak_control = GLib.WeakRef (control);
        toast.button_clicked.connect (() => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null && !target.disposed) {
                target.login_requested ();
            }
        });
    }

    private Gtk.Widget editor_widget () {
        var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin_top = 12,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12
        };
        var response = new Gtk.Label ("") { halign = Gtk.Align.CENTER };
        content.append (response);
        var stars = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            halign = Gtk.Align.CENTER,
            homogeneous = true
        };
        content.append (stars);
        for (int score = 1; score <= 10; score++) {
            var button = new Gtk.Button.with_label ("★") {
                tooltip_text = _("Rate %d").printf (score),
                css_classes = { "flat" },
                width_request = 24,
                focusable = true
            };
            stars.append (button);
            connect_star (this, button, score, response);
        }
        preview_score (own_score, response);
        return content;
    }

    private static void connect_star (OwnRatingControl control, Gtk.Button button, int score, Gtk.Label response) {
        var weak_control = GLib.WeakRef (control);
        var weak_response = GLib.WeakRef (response);
        button.clicked.connect (() => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null) {
                target.select_score (score);
            }
        });
        var motion = new Gtk.EventControllerMotion ();
        motion.enter.connect (() => {
            var label = weak_response.get () as Gtk.Label;
            if (label != null) {
                preview_score (score, label);
            }
        });
        motion.leave.connect (() => {
            var target = weak_control.get () as OwnRatingControl;
            var label = weak_response.get () as Gtk.Label;
            if (target != null && label != null) {
                preview_score (target.own_score, label);
            }
        });
        button.add_controller (motion);
        var focus = new Gtk.EventControllerFocus ();
        focus.enter.connect (() => {
            var label = weak_response.get () as Gtk.Label;
            if (label != null) {
                preview_score (score, label);
            }
        });
        focus.leave.connect (() => {
            var target = weak_control.get () as OwnRatingControl;
            var label = weak_response.get () as Gtk.Label;
            if (target != null && label != null) {
                preview_score (target.own_score, label);
            }
        });
        button.add_controller (focus);
    }

    private static void preview_score (int? score, Gtk.Label response) {
        response.label = score == null ? "" : "%d/10 · %s".printf (score, response_for_score (score));
    }

    private static string response_for_score (int score) {
        switch (score) {
        case 1: return _("Terrible");
        case 2: return _("Very bad");
        case 3: return _("Bad");
        case 4: return _("Poor");
        case 5: return _("Average");
        case 6: return _("Fair");
        case 7: return _("Good");
        case 8: return _("Very good");
        case 9: return _("Great");
        default: return _("Masterpiece");
        }
    }

    private static void connect_popover_closed (Gtk.Popover popover, OwnRatingControl control) {
        var weak_control = GLib.WeakRef (control);
        popover.closed.connect (() => {
            var target = weak_control.get () as OwnRatingControl;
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

    private static void connect_bottom_sheet_closed (Adw.Dialog dialog, OwnRatingControl control) {
        var weak_control = GLib.WeakRef (control);
        dialog.closed.connect (() => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null) {
                target.on_bottom_sheet_closed (dialog);
            }
        });
    }

    private static void connect_bottom_sheet_state (Adw.BottomSheet sheet, Adw.Dialog dialog,
            OwnRatingControl control) {
        var weak_dialog = GLib.WeakRef (dialog);
        var weak_control = GLib.WeakRef (control);
        sheet.notify["open"].connect (() => {
            var target = weak_control.get () as OwnRatingControl;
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

    private void close_editor () {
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
        if (disposed) {
            return;
        }
        disposed = true;
        cancel_request ();
        close_editor ();
        base.dispose ();
    }
}
