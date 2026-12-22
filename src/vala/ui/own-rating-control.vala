// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.OwnRatingControl : Gtk.Box {
    private const string RATING_CSS = """
        .rating-summary-low { color: @error_color; }
        .rating-summary-neutral { color: alpha(@window_fg_color, 0.6); }
        .rating-summary-high { color: @success_color; }
        .rating-summary-perfect { color: #ffb21c; }
        .rating-summary-button {
            padding: 6px 10px;
            border-radius: 10px;
            background: alpha(currentColor, 0.06);
            transition: background 200ms ease;
        }
        .rating-summary-button:hover { background: alpha(currentColor, 0.18); }
    """;
    private static bool css_registered = false;

    public signal void toast_requested (Adw.Toast toast);
    public signal void login_requested ();
    public signal void release_activated (Release release);

    private ApiClient client;
    private Release release;
    private ImageLoader image_loader;
    private RatingHistoryStore? rating_history;
    private int release_id;
    private int? own_score = null;
    private bool narrow = false;
    private bool disposed = false;
    private uint request_generation = 0;
    private ulong history_handler;
    private ulong token_handler;
    private ulong account_handler;
    private ulong offline_handler;
    private uint editor_generation;
    private bool saving;
    private GLib.Cancellable? request_cancellable = null;
    private Gtk.Button summary_button;
    private Gtk.Image summary_star;
    private Gtk.Label summary_label;
    private Adw.Dialog? editor_dialog = null;
    private DesktopRatingEditor? active_desktop;

    public OwnRatingControl (Kitsune.ApiClient client, Release release, ImageLoader image_loader,
                             RatingHistoryStore? rating_history = null) {
        Object (orientation: Gtk.Orientation.HORIZONTAL);
        this.client = client;
        this.release = release;
        this.image_loader = image_loader;
        this.rating_history = rating_history;
        this.release_id = release.id;
        if (!css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (RATING_CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            css_registered = true;
        }
        summary_label = new Gtk.Label ("") { xalign = 0 };
        var summary = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        summary_star = new Gtk.Image.from_icon_name ("net.armatik.Kitsune.starred-symbolic") {
            name = "own-rating-star"
        };
        summary.append (summary_star);
        summary.append (summary_label);
        summary_button = new Gtk.Button () {
            child = summary,
            tooltip_text = _("Your rating"),
            css_classes = { "flat", "rating-summary-button" }
        };
        summary_button.clicked.connect (show_editor);
        append (summary_button);
        if (rating_history != null) {
            history_handler = rating_history.changed.connect (on_history_changed);
        }
        token_handler = client.transport.notify["token"].connect (on_session_changed);
        account_handler = client.transport.notify["account-pending"].connect (on_session_changed);
        offline_handler = client.transport.notify["offline"].connect (update_offline_state);
        on_session_changed ();
    }

    private bool signed_in () {
        return client.transport.token != null && client.transport.token.length > 0;
    }

    private bool verified () {
        return signed_in () && !client.transport.account_pending;
    }

    private void reset_session () {
        cancel_request ();
        saving = false;
        close_editor ();
        render_score (null);
        update_offline_state ();
    }

    private void on_session_changed () {
        reset_session ();
        if (verified ()) {
            if (rating_history != null) {
                render_score (rating_history.score_for (release_id));
            }
            load_rating (this);
        }
    }

    private void on_history_changed (int id, int previous, int current) {
        if (id == 0) {
            // The account owner may still be changing. Do not fetch until
            // SessionManager has published the verified token.
            reset_session ();
        } else if (id == release_id && verified () && !rating_history.is_writing (id)) {
            render_score (rating_history.score_for (id));
        }
    }

    private void update_offline_state () {
        bool available = verified () && !client.transport.offline && !saving;
        summary_button.sensitive = !signed_in () || available;
        var dialog = editor_dialog;
        if (dialog == null) {
            return;
        }
        var mobile = dialog.child as MobileRatingEditor;
        if (mobile != null) {
            mobile.set_server_actions_available (available);
        } else if (active_desktop != null) {
            active_desktop.set_server_actions_available (available);
        }
    }

    public void set_narrow (bool narrow) {
        if (this.narrow == narrow) {
            return;
        }
        this.narrow = narrow;
        close_editor ();
    }

    private static void load_rating (OwnRatingControl control) {
        var history = control.rating_history;
        int id = control.release_id;
        if (history != null && history.is_writing (id)) {
            return;
        }
        uint generation = control.request_generation;
        uint64 token_generation = control.client.transport.token_generation;
        uint64 revision = history == null ? 0 : history.revision_for (id);
        var cancellable = new Cancellable ();
        control.request_cancellable = cancellable;
        var weak_control = WeakRef (control);
        control.client.get_own_rating.begin (id, cancellable, (source, result) => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null) {
                target.on_rating_loaded (result, generation, token_generation, revision);
            }
        });
    }

    private void on_rating_loaded (AsyncResult result, uint generation, uint64 token_generation, uint64 revision) {
        if (disposed || !verified () || generation != request_generation ||
            client.transport.token_generation != token_generation) {
            return;
        }
        request_cancellable = null;
        try {
            var rating = client.get_own_rating.end (result);
            try {
                if (rating_history != null && !rating_history.apply_remote (release, rating.score, revision)) {
                    return;
                }
            } catch (Error error) {
                // A read-only local cache does not invalidate a server reply.
                debug ("Could not update local rating history (%s:%d)", error.domain.to_string (), error.code);
            }
            render_score (rating.score);
        } catch (ApiError error) {
            if (error.code != ApiError.CANCELLED) {
                toast_requested (new Adw.Toast (_("Failed to load rating")));
            }
        }
    }

    private void save_score (int score, bool deleting) {
        if (disposed || saving || !verified () || client.transport.offline ||
            (rating_history != null && rating_history.is_writing (release_id))) {
            return;
        }
        int? previous = own_score;
        int? desired = deleting ? null : (int?) score;
        close_editor ();
        cancel_request ();
        saving = true;
        update_offline_state ();
        render_score (desired);
        submit (this, previous, desired);
    }

    // A confirmed action outlives the page that initiated it. The callback
    // owns the request and its store, but does not keep a GTK tree alive.
    private static void submit (OwnRatingControl control, int? previous, int? desired) {
        var weak_control = WeakRef (control);
        var client = control.client;
        var release = control.release;
        var history = control.rating_history;
        uint generation = control.request_generation;
        uint64 token_generation = client.transport.token_generation;
        uint64 revision = 0;
        if (history != null) {
            try {
                revision = history.begin_write (release, desired);
            } catch (Error error) {
                debug ("Could not checkpoint local rating (%s:%d)", error.domain.to_string (), error.code);
                // A failed checkpoint can invalidate the store synchronously.
                // Never send an untracked change or restore a different session.
                if (!control.disposed && control.verified () && client.transport.token_generation == token_generation) {
                    control.saving = false;
                    control.update_offline_state ();
                    control.render_score (previous);
                    control.toast_requested (new Adw.Toast (_("Failed to save rating")));
                }
                return;
            }
        }
        write_rating.begin (client, release.id, desired, (source, result) => {
            OwnRating? saved = null;
            ApiError? failure = null;
            try {
                saved = write_rating.end (result);
            } catch (ApiError error) {
                failure = (owned) error;
            }
            if (client.transport.account_pending || client.transport.token_generation != token_generation) {
                if (history != null) {
                    history.abandon_write (release.id, revision);
                }
                return;
            }
            bool applied = true;
            if (history != null && (failure is ApiError.TIMEOUT || failure is ApiError.TRANSPORT ||
                                    failure is ApiError.CANCELLED || failure is ApiError.DECODE ||
                                    failure is ApiError.SIZE || failure is ApiError.HTTP_SERVER)) {
                // The server might have accepted a request whose reply was
                // lost. Keep the intent for a GET, without repeating a POST.
                history.abandon_write (release.id, revision);
            } else if (history != null) {
                try {
                    applied = history.finish_write (release, revision, saved != null,
                        saved == null ? null : saved.score);
                } catch (Error error) {
                    debug ("Could not update local rating history (%s:%d)", error.domain.to_string (), error.code);
                }
            }
            var target = weak_control.get () as OwnRatingControl;
            if (target == null || target.disposed || generation != target.request_generation) {
                return;
            }
            target.saving = false;
            target.update_offline_state ();
            if (!applied) {
                return;
            }
            if (failure != null) {
                target.restore_failed_score (previous, failure);
            } else {
                target.render_score (saved.score);
            }
        });
    }

    private static async OwnRating write_rating (ApiClient client, int id, int? desired) throws ApiError {
        if (desired == null) {
            return yield client.clear_own_rating (id);
        }
        return yield client.set_own_rating (id, desired);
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
        if (active_desktop != null) {
            active_desktop.set_confirmed_score (score);
        } else if (editor_dialog != null && editor_dialog.child is MobileRatingEditor) {
            var mobile = (MobileRatingEditor) editor_dialog.child;
            bool focused = editor_dialog.get_focus () == mobile.initial_focus ();
            mobile.set_confirmed_score (score);
            if (focused && editor_dialog.get_focus () != mobile.initial_focus ()) {
                editor_dialog.set_focus (mobile.initial_focus ());
            }
        }
        summary_label.label = score == null ? "—" : score.to_string ();
        summary_button.remove_css_class ("rating-summary-low");
        summary_button.remove_css_class ("rating-summary-neutral");
        summary_button.remove_css_class ("rating-summary-high");
        summary_button.remove_css_class ("rating-summary-perfect");
        summary_star.remove_css_class ("rating-summary-low");
        summary_star.remove_css_class ("rating-summary-neutral");
        summary_star.remove_css_class ("rating-summary-high");
        summary_star.remove_css_class ("rating-summary-perfect");
        if (score == null || score <= 6) {
            summary_button.add_css_class (score == null || score >= 5
                ? "rating-summary-neutral"
                : "rating-summary-low");
            summary_star.add_css_class (score == null || score >= 5
                ? "rating-summary-neutral"
                : "rating-summary-low");
        } else if (score <= 9) {
            summary_button.add_css_class ("rating-summary-high");
            summary_star.add_css_class ("rating-summary-high");
        } else {
            summary_button.add_css_class ("rating-summary-perfect");
            summary_star.add_css_class ("rating-summary-perfect");
        }
    }

    private void show_editor () {
        if (disposed) {
            return;
        }
        if (!signed_in ()) {
            var toast = new Adw.Toast (_("Sign in to rate releases")) {
                button_label = _("Sign in")
            };
            connect_login_toast (toast, this);
            toast_requested (toast);
            return;
        }
        if (!verified () || client.transport.offline || saving || editor_dialog != null) {
            return;
        }
        editor_generation++;
        Gtk.Widget editor;
        if (narrow) {
            var mobile_editor = new MobileRatingEditor (release, image_loader, own_score);
            connect_mobile_editor (this, mobile_editor);
            editor = mobile_editor;
        } else {
            var desktop_editor = new DesktopRatingEditor (release, image_loader, own_score, rating_history);
            active_desktop = desktop_editor;
            connect_desktop_editor (this, desktop_editor);
            editor = new Gtk.ScrolledWindow () {
                child = desktop_editor,
                propagate_natural_width = true,
                propagate_natural_height = true
            };
        }
        var dialog = new Adw.Dialog () {
            child = editor,
            presentation_mode = narrow
                ? Adw.DialogPresentationMode.BOTTOM_SHEET
                : Adw.DialogPresentationMode.FLOATING
        };
        if (narrow) {
            // Adw.Dialog otherwise focuses the first carousel page (no
            // rating), which also changes the initial selection.
            dialog.set_focus (((MobileRatingEditor) editor).initial_focus ());
        } else {
            dialog.content_width = 900;
            dialog.content_height = 610;
        }
        editor_dialog = dialog;
        update_offline_state ();
        connect_dialog_closed (dialog, this);
        dialog.present (this);
    }

    // A closing dialog can still emit a signal during its animation.
    private bool current_editor (uint generation) {
        return !disposed && editor_dialog != null && editor_generation == generation;
    }

    private static void connect_mobile_editor (OwnRatingControl control, MobileRatingEditor editor) {
        var weak_control = WeakRef (control);
        uint generation = control.editor_generation;
        editor.score_confirmed.connect ((score) => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null && target.current_editor (generation)) {
                target.save_score (score, false);
            }
        });
        editor.remove_requested.connect (() => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null && target.current_editor (generation) && target.own_score != null) {
                target.save_score (target.own_score, true);
            }
        });
        editor.dismiss_requested.connect (() => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null && target.current_editor (generation)) {
                target.close_editor ();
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

    private static void connect_desktop_editor (OwnRatingControl control, DesktopRatingEditor editor) {
        var weak_control = WeakRef (control);
        uint generation = control.editor_generation;
        editor.score_confirmed.connect ((score) => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null && target.current_editor (generation)) {
                target.save_score (score, false);
            }
        });
        editor.remove_requested.connect (() => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null && target.current_editor (generation) && target.own_score != null) {
                target.save_score (target.own_score, true);
            }
        });
        editor.release_activated.connect ((release) => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null && target.current_editor (generation)) {
                target.close_editor ();
                target.release_activated (release);
            }
        });
    }

    private static void connect_dialog_closed (Adw.Dialog dialog, OwnRatingControl control) {
        var weak_control = GLib.WeakRef (control);
        var weak_dialog = GLib.WeakRef (dialog);
        dialog.closed.connect (() => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null && target.editor_dialog == weak_dialog.get ()) {
                target.active_desktop = null;
                target.editor_dialog = null;
            }
        });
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
        var dialog = editor_dialog;
        active_desktop = null;
        editor_dialog = null;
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
        if (history_handler != 0) {
            SignalHandler.disconnect (rating_history, history_handler);
            history_handler = 0;
        }
        if (token_handler != 0) {
            SignalHandler.disconnect (client.transport, token_handler);
            token_handler = 0;
        }
        if (account_handler != 0) {
            SignalHandler.disconnect (client.transport, account_handler);
            account_handler = 0;
        }
        if (offline_handler != 0) {
            GLib.SignalHandler.disconnect (client.transport, offline_handler);
            offline_handler = 0;
        }
        cancel_request ();
        close_editor ();
        base.dispose ();
    }
}
