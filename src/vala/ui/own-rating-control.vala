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
    internal bool initial_load_pending { get; private set; }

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
    private uint layout_idle;
    private bool saving;
    private GLib.Cancellable? request_cancellable = null;
    private Gtk.Button summary_button;
    private Gtk.Image summary_star;
    private Gtk.Label summary_label;
    private Adw.Dialog? editor_dialog = null;
    private Adw.Dialog? suspended_dialog;
    private bool closing_for_navigation;
    private bool returned_while_closing;
    private int match_id;
    private ulong push_handler;
    private WeakRef pending_navigation = WeakRef (null);
    private WeakRef match_focus = WeakRef (null);
    private uint resume_idle;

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
        var editor = editor_dialog?.child as RatingEditor;
        if (editor != null) {
            editor.set_server_actions_available (available);
        }
    }

    public void set_narrow (bool narrow) {
        if (this.narrow == narrow) {
            return;
        }
        this.narrow = narrow;
        // The release breakpoint runs during allocation. Change the dialog
        // afterwards, coalescing any further layout changes in the same frame.
        if (editor_dialog != null && layout_idle == 0) {
            layout_idle = Idle.add (update_editor_layout);
        }
    }

    private bool update_editor_layout () {
        layout_idle = 0;
        var dialog = editor_dialog;
        if (!disposed && dialog != null && (dialog.child is MobileRatingEditor) != narrow) {
            install_editor (dialog);
            update_offline_state ();
        }
        return Source.REMOVE;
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
        control.initial_load_pending = true;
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
        } finally {
            if (generation == request_generation) {
                initial_load_pending = false;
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
        initial_load_pending = false;
    }

    private void render_score (int? score) {
        own_score = score;
        var editor = editor_dialog?.child as RatingEditor;
        if (editor != null) {
            bool focused = editor_dialog.get_focus () == editor.initial_focus ();
            editor.set_confirmed_score (score);
            if (focused && editor_dialog.get_focus () != editor.initial_focus ()) {
                editor_dialog.set_focus (editor.initial_focus ());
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
        if (!verified () || client.transport.offline || saving || editor_dialog != null || suspended_dialog != null) {
            return;
        }
        var dialog = new Adw.Dialog ();
        install_editor (dialog);
        editor_dialog = dialog;
        update_offline_state ();
        connect_dialog_closed (dialog, this);
        dialog.present (this);
    }

    private void install_editor (Adw.Dialog dialog) {
        var previous = dialog.child as RatingEditor;
        int? preview = previous != null ? previous.preview_score () : null;
        editor_generation++;
        RatingEditor editor;
        if (narrow) {
            editor = new MobileRatingEditor (release, image_loader, own_score, preview);
        } else {
            editor = new DesktopRatingEditor (release, image_loader, own_score, rating_history, preview);
        }
        connect_editor (this, editor);
        dialog.child = editor;
        editor.configure_dialog (dialog);
        // Focusing the first carousel page or score would change the preview.
        dialog.set_focus (editor.initial_focus ());
    }

    // A closing dialog can still emit a signal during its animation.
    private bool current_editor (uint generation) {
        return !disposed && editor_dialog != null && editor_generation == generation;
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

    private static void connect_editor (OwnRatingControl control, RatingEditor editor) {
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
        var desktop = editor as DesktopRatingEditor;
        if (desktop == null) {
            return;
        }
        desktop.release_activated.connect ((release) => {
            var target = weak_control.get () as OwnRatingControl;
            if (target != null && target.current_editor (generation)) {
                target.open_match (release);
            }
        });
    }

    private void open_match (Release match) {
        var navigation = get_ancestor (typeof (Adw.NavigationView)) as Adw.NavigationView;
        if (navigation == null) {
            close_editor ();
        } else {
            // The window can ask for confirmation first. Keep the dialog
            // underneath the alert until navigation has actually succeeded.
            stop_waiting_for_match ();
            match_id = match.id;
            match_focus.set (editor_dialog.get_focus ());
            pending_navigation.set (navigation);
            push_handler = navigation.pushed.connect (on_match_pushed);
        }
        release_activated (match);
    }

    private void stop_waiting_for_match () {
        if (push_handler != 0) {
            var navigation = pending_navigation.get () as Adw.NavigationView;
            if (navigation != null) {
                navigation.disconnect (push_handler);
            }
            push_handler = 0;
            pending_navigation.set (null);
        }
    }

    private void on_match_pushed (Adw.NavigationView navigation) {
        stop_waiting_for_match ();
        var destination = navigation.visible_page as ReleaseView;
        var source = get_ancestor (typeof (Adw.NavigationPage)) as Adw.NavigationPage;
        if (destination == null || destination.release.id != match_id || source == null ||
            navigation.get_previous_page (destination) != source || editor_dialog == null) {
            return;
        }
        // Retain the actual list, selection, scroll position and focus.
        // Suspended editors cannot submit changes via current_editor().
        suspended_dialog = (owned) editor_dialog;
        closing_for_navigation = true;
        suspended_dialog.close ();
    }

    internal void resume_editor () {
        if (suspended_dialog == null || disposed || !verified () || resume_idle != 0) {
            return;
        }
        if (closing_for_navigation) {
            returned_while_closing = true;
            return;
        }
        // Navigation completes its own focus restoration after emitting shown.
        // Presenting during that signal would let the page steal dialog focus.
        resume_idle = Idle.add (present_returned_editor);
    }

    private bool present_returned_editor () {
        resume_idle = 0;
        var navigation = get_ancestor (typeof (Adw.NavigationView)) as Adw.NavigationView;
        if (suspended_dialog == null || disposed || !verified () || navigation == null ||
            navigation.visible_page != get_ancestor (typeof (Adw.NavigationPage))) {
            return Source.REMOVE;
        }
        editor_dialog = (owned) suspended_dialog;
        var editor = (RatingEditor) editor_dialog.child;
        editor.set_confirmed_score (own_score);
        if ((editor is MobileRatingEditor) != narrow) {
            install_editor (editor_dialog);
        } else {
            var focus = match_focus.get () as Gtk.Widget;
            restore_match_focus (editor_dialog, focus != null && focus.is_ancestor (editor_dialog)
                ? focus : editor.initial_focus ());
        }
        match_focus.set (null);
        update_offline_state ();
        editor_dialog.present (this);
        return Source.REMOVE;
    }

    private static void restore_match_focus (Adw.Dialog dialog, Gtk.Widget focus) {
        dialog.set_focus (focus);
        // A fast pop can reverse the close animation without a new map.
        // Set the window's keyboard focus once the row is on screen again.
        var saved = WeakRef (focus);
        dialog.add_tick_callback ((widget, clock) => {
            var row = saved.get () as Gtk.Widget;
            if (row != null && row.is_ancestor (widget) && row.get_mapped () && !row.has_focus) {
                row.grab_focus ();
            }
            return Source.REMOVE;
        });
    }

    private static void connect_dialog_closed (Adw.Dialog dialog, OwnRatingControl control) {
        var weak_control = GLib.WeakRef (control);
        var weak_dialog = GLib.WeakRef (dialog);
        dialog.closed.connect (() => {
            var target = weak_control.get () as OwnRatingControl;
            var closed = weak_dialog.get () as Adw.Dialog;
            if (target == null || closed == null) {
                return;
            }
            if (target.editor_dialog == closed) {
                target.stop_waiting_for_match ();
                target.editor_dialog = null;
            } else if (target.suspended_dialog == closed) {
                target.closing_for_navigation = false;
                if (target.returned_while_closing) {
                    target.returned_while_closing = false;
                    target.resume_editor ();
                }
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
        stop_waiting_for_match ();
        suspended_dialog = null;
        match_focus.set (null);
        if (resume_idle != 0) {
            Source.remove (resume_idle);
            resume_idle = 0;
        }
        closing_for_navigation = false;
        returned_while_closing = false;
        if (layout_idle != 0) {
            Source.remove (layout_idle);
            layout_idle = 0;
        }
        var dialog = editor_dialog;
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
