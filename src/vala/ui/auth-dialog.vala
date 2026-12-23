// SPDX-License-Identifier: GPL-3.0-or-later

// valac 0.56 does not generate [GtkTemplateCallback] bindings, so the shared
// template's handlers are registered on the widget class manually before the
// first instance is initialized.
[CCode (cname = "gtk_widget_class_bind_template_callback_full", cheader_filename = "gtk/gtk.h")]
private extern void auth_bind_template_callback (
    [CCode (type = "GtkWidgetClass*")] GLib.TypeClass widget_class,
    string callback_name, GLib.Callback callback_symbol);

[GtkTemplate (ui = "/net/armatik/Kitsune/auth_dialog.ui")]
public class Kitsune.AuthDialog : Adw.Dialog {
    private const string AUTH_HERO_URL = "https://cdn.anilibria.top/static/login.BNUp9-nA.webp";
    private const string AUTH_CSS = """
        .auth-hero-gradient { background: linear-gradient(to bottom, alpha(@window_bg_color, 0) 60%, @window_bg_color 85%); }
        .auth-form { margin-top: -200px; }
        .monospace { font-family: monospace; letter-spacing: 4px; }
        .auth-form entry {
            background: alpha(mix(@window_bg_color, @window_fg_color, 0.05), 0.92);
            color: @window_fg_color;
            box-shadow: inset 0 0 0 1px alpha(@window_fg_color, 0.18);
        }
        .auth-form entry placeholder, .auth-form entry image { opacity: 0.8; }
        .auth-form entry.auth-error-field { box-shadow: inset 0 0 0 2px @error_color; }
        .auth-dialog .suggested-action { background: #e01b24; color: white; }
        .auth-dialog .suggested-action:hover { background: #c01120; }
        .auth-dialog entry:focus, .auth-dialog password-entry:focus { outline-color: #e01b24; }
        .auth-dialog .flat:hover { color: #e01b24; }
        .auth-dialog linkbutton > label { color: #e01b24; }
        .auth-dialog progressbar > trough > progress { background: #e01b24; }
        .auth-dialog check:checked { background: #e01b24; }
    """;
    private static bool auth_css_registered = false;

    [GtkChild] private unowned Adw.ToastOverlay toast_overlay;
    [GtkChild] private unowned Adw.ToolbarView toolbar;
    [GtkChild] private unowned Adw.HeaderBar header_bar;
    [GtkChild] private unowned Gtk.Picture hero_picture;
    [GtkChild] private unowned Gtk.Entry login_entry;
    [GtkChild] private unowned Gtk.PasswordEntry password_entry;
    [GtkChild] private unowned Gtk.LinkButton register_link;
    [GtkChild] private unowned Gtk.LinkButton forgot_link;
    [GtkChild] private unowned Gtk.Button login_button;
    [GtkChild] private unowned Gtk.Button otp_button;
    [GtkChild] private unowned Gtk.Stack otp_stack;
    [GtkChild] private unowned Gtk.Label otp_code_label;
    [GtkChild] private unowned Gtk.Label otp_timer_label;

    public signal void authenticated (User user);

    private SessionManager session;
    private ImageLoader? image_loader;
    // A code can expire while its approval request is in flight. Its
    // cancellation must leave the rest of the sign-in dialog usable.
    public GLib.Cancellable cancellable { get; private set; }
    private Cancellable? otp_request;
    private ulong otp_cancel_handler;
    private uint otp_timer_id;
    private string? otp_code;
    private int64 otp_deadline;
    private int64 otp_next_poll;
    private bool otp_polling;

    private static bool template_callbacks_bound = false;

    public AuthDialog (SessionManager session, ImageLoader? image_loader = null) {
        if (!template_callbacks_bound) {
            auth_bind_template_callback (typeof (AuthDialog).class_ref (),
                "on_login_clicked", (GLib.Callback) on_login_clicked_cb);
            auth_bind_template_callback (typeof (AuthDialog).class_ref (),
                "on_otp_clicked", (GLib.Callback) on_otp_clicked_cb);
            template_callbacks_bound = true;
        }
        Object ();
        register_link.activate_link.connect (open_link);
        forgot_link.activate_link.connect (open_link);
        this.session = session;
        this.image_loader = image_loader;
        if (session.can_sign_out_locally) {
            // A locked keyring prevents opening the profile. The saved
            // account still owns this library until an explicit sign-out.
            var logout = new Gtk.Button.with_label (_("Log out"));
            logout.add_css_class ("osd");
            header_bar.pack_start (logout);
            login_button.bind_property ("sensitive", logout, "sensitive", BindingFlags.SYNC_CREATE);
            logout.clicked.connect (confirm_local_logout);
            session.logged_out.connect (on_local_logout);
        }
        if (image_loader != null) {
            load_hero ();
        }
    }

    construct {
        cancellable = new GLib.Cancellable ();

        if (!auth_css_registered) {
            var provider = new Gtk.CssProvider ();
            provider.load_from_string (AUTH_CSS);
            Gtk.StyleContext.add_provider_for_display (
                Gdk.Display.get_default (), provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            auth_css_registered = true;
        }
        add_css_class ("auth-dialog");

        toolbar.set_top_bar_style (Adw.ToolbarStyle.FLAT);
        toolbar.set_extend_content_to_top_edge (true);

        password_entry.activate.connect (() => do_login ());
        login_entry.activate.connect (() => password_entry.grab_focus ());

        closed.connect (on_closed);
    }

    private void confirm_local_logout () {
        if (cancellable.is_cancelled () || !login_button.sensitive || !session.can_sign_out_locally) {
            return;
        }
        reset_otp ();
        ConfirmationDialog.confirm_logout (get_root () as Gtk.Window, session);
    }

    private void on_local_logout () {
        if (!cancellable.is_cancelled ()) {
            close ();
        }
    }

    private void load_hero () {
        var loader = image_loader;
        var request_cancellable = cancellable;
        var self_ref = GLib.WeakRef (this);
        loader.load_with.begin (AUTH_HERO_URL, request_cancellable, (source, result) => {
            var texture = loader.load_with.end (result);
            var target = self_ref.get () as AuthDialog;
            if (target != null && texture != null && !request_cancellable.is_cancelled ()) {
                target.hero_picture.paintable = texture;
            }
        });
    }

    public override void dispose () {
        cancel_local ();
        base.dispose ();
    }

    private void on_closed () {
        cancel_local ();
    }

    private void cancel_local () {
        if (!cancellable.is_cancelled ()) {
            cancellable.cancel ();
        }
        stop_otp ();
    }

    private static void on_login_clicked_cb (Gtk.Button button, AuthDialog self) {
        self.do_login ();
    }

    private void do_login () {
        if (cancellable.is_cancelled () || !login_button.get_sensitive ()) {
            return;
        }
        var login = login_entry.get_text ().strip ();
        // The password is a secret, not an identifier: edge spaces are valid.
        var password = password_entry.get_text ();

        clear_error_fields ();
        if (login.length == 0 || password.length == 0) {
            show_toast (_("Fill in all fields"));
            if (login.length == 0) {
                login_entry.add_css_class ("auth-error-field");
            }
            if (password.length == 0) {
                password_entry.add_css_class ("auth-error-field");
            }
            return;
        }

        if (otp_request != null) {
            reset_otp ();
        }
        login_button.set_sensitive (false);
        submit_credentials (this, login, password);
    }

    private static void submit_credentials (AuthDialog owner, string login, string password) {
        var reference = WeakRef (owner);
        var manager = owner.session;
        var cancel = owner.cancellable;
        manager.login_with_credentials.begin (login, password, cancel, (obj, res) => {
            var dialog = reference.get () as AuthDialog;
            if (dialog == null || cancel.is_cancelled ()) {
                return;
            }
            dialog.login_button.set_sensitive (true);
            try {
                dialog.complete_login (manager.login_with_credentials.end (res));
            } catch (GLib.Error error) {
                dialog.show_error (error, true);
            }
        });
    }

    private void complete_login (User user) {
        stop_otp ();
        authenticated (user);
        close ();
    }

    private void show_error (GLib.Error error, bool credentials = false) {
        if (error is ApiError.CANCELLED || error is IOError.CANCELLED) {
            return;
        }
        log_auth_error (credentials ? "Credential login" : "OTP", error);
        if (error is TokenStoreError) {
            show_toast (_("Could not save session securely"));
        } else if (error is SessionError.OTP_EXPIRED) {
            show_toast (_("The sign-in code has expired. Request a new one."));
        } else if (error is SessionError) {
            show_toast (_("Could not finish sign-in on this device"));
        } else if (error is ApiError.RATE_LIMIT) {
            show_toast (_("Too many requests. Try again later."));
        } else if (credentials && ApiErrors.has_status (error, 401)) {
            show_toast (_("Wrong login or password"));
            login_entry.add_css_class ("auth-error-field");
            password_entry.add_css_class ("auth-error-field");
        } else if (credentials && ApiErrors.has_status (error, 422)) {
            show_toast (_("Fill in all fields"));
        } else if (is_network_error (error)) {
            show_toast (_("No connection to server"));
        } else if (error is ApiError.HTTP_SERVER) {
            show_toast (_("The server is temporarily unavailable"));
        } else {
            show_toast (_("Could not sign in. Please try again."));
        }
    }

    private static bool is_network_error (GLib.Error error) {
        if (!(error is ApiError)) {
            return false;
        }
        var code = ((ApiError) error).code;
        return code == ApiError.TRANSPORT || code == ApiError.TIMEOUT ||
            code == ApiError.DNS || code == ApiError.TLS;
    }

    private static void log_auth_error (string operation, GLib.Error error) {
        GLib.debug ("%s failed (%s:%d)", operation, error.domain.to_string (), error.code);
    }

    private void clear_error_fields () {
        login_entry.remove_css_class ("auth-error-field");
        password_entry.remove_css_class ("auth-error-field");
    }

    private static void on_otp_clicked_cb (Gtk.Button button, AuthDialog self) {
        self.start_otp_flow ();
    }

    private void start_otp_flow () {
        if (cancellable.is_cancelled () || otp_request != null) {
            return;
        }
        otp_stack.set_visible_child_name ("loading");
        otp_request = new Cancellable ();
        otp_cancel_handler = cancellable.connect (otp_request.cancel);
        request_code (this, otp_request);
    }

    private static void request_code (AuthDialog owner, Cancellable request) {
        var reference = WeakRef (owner);
        var manager = owner.session;
        manager.start_otp.begin (request, (obj, res) => {
            var dialog = reference.get () as AuthDialog;
            if (dialog == null || request.is_cancelled ()) {
                return;
            }
            try {
                dialog.on_otp_started (manager.start_otp.end (res));
            } catch (GLib.Error error) {
                dialog.reset_otp ();
                dialog.show_error (error);
            }
        });
    }

    private void on_otp_started (OtpChallenge challenge) {
        if (challenge.code.strip ().length == 0 || !challenge.remaining_time.is_finite () ||
            challenge.remaining_time <= 0 || challenge.remaining_time > int.MAX) {
            reset_otp ();
            show_toast (_("The sign-in code has expired. Request a new one."));
            return;
        }
        otp_code = challenge.code;
        int64 now = get_monotonic_time ();
        otp_deadline = now + (int64) (challenge.remaining_time * TimeSpan.SECOND);
        otp_next_poll = now + 3 * TimeSpan.SECOND;

        var code_str = challenge.code;
        if (code_str.char_count () == 6) {
            int split = code_str.index_of_nth_char (3);
            code_str = code_str.substring (0, split) + " " + code_str.substring (split);
        }
        otp_code_label.set_label (code_str);
        otp_stack.set_visible_child_name ("code");
        otp_tick ();
    }

    // One clock drives the display and polling. A delayed main loop cannot
    // extend the code lifetime. No timer or request retains the dialog.
    private void otp_tick () {
        int64 now = get_monotonic_time ();
        int64 left = otp_deadline - now;
        if (left <= 0 || otp_request == null || otp_request.is_cancelled ()) {
            reset_otp ();
            return;
        }
        int secs = (int) ((left + TimeSpan.SECOND - 1) / TimeSpan.SECOND);
        otp_timer_label.set_markup (
            _("Remaining: <span font_family=\"monospace\">%d:%02d</span>").printf (secs / 60, secs % 60));
        schedule_tick (this, (uint) int64.min (1000, (left + 999) / 1000));
        if (!otp_polling && now >= otp_next_poll && login_button.get_sensitive ()) {
            otp_polling = true;
            otp_next_poll = now + 3 * TimeSpan.SECOND;
            poll_otp (this, otp_request, otp_code);
        }
    }

    private static void schedule_tick (AuthDialog owner, uint delay_ms) {
        var reference = WeakRef (owner);
        owner.otp_timer_id = Timeout.add (delay_ms, () => {
            var dialog = reference.get () as AuthDialog;
            if (dialog != null) {
                dialog.otp_timer_id = 0;
                dialog.otp_tick ();
            }
            return Source.REMOVE;
        }, Priority.HIGH);
    }

    private static void poll_otp (AuthDialog owner, Cancellable request, string code) {
        var reference = WeakRef (owner);
        var manager = owner.session;
        manager.login_with_otp.begin (code, request, (obj, res) => {
            var dialog = reference.get () as AuthDialog;
            if (dialog == null || request.is_cancelled ()) {
                return;
            }
            dialog.otp_polling = false;
            try {
                dialog.complete_login (manager.login_with_otp.end (res));
            } catch (SessionError.OTP_PENDING error) {
                // A code awaiting approval is the only retryable response.
            } catch (GLib.Error error) {
                dialog.reset_otp ();
                dialog.show_error (error);
            }
        });
    }

    private void reset_otp () {
        stop_otp ();
        otp_stack.set_visible_child_name ("idle");
        otp_timer_label.set_label ("");
        otp_code_label.set_label ("------");
    }

    private void stop_otp () {
        if (otp_timer_id != 0) {
            Source.remove (otp_timer_id);
            otp_timer_id = 0;
        }
        if (otp_cancel_handler != 0) {
            cancellable.disconnect (otp_cancel_handler);
            otp_cancel_handler = 0;
        }
        if (otp_request != null) {
            otp_request.cancel ();
            otp_request = null;
        }
        otp_polling = false;
        otp_code = null;
    }

    private bool open_link (Gtk.LinkButton link) {
        Browser.open.begin (link, link.uri);
        return true;
    }

    private void show_toast (string message) {
        var toast = new Adw.Toast (message);
        toast.timeout = 3;
        toast_overlay.add_toast (toast);
    }
}