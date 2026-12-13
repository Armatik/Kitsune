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
    private const string AUTH_CSS = """
        .auth-hero-gradient { background: linear-gradient(to bottom, alpha(@window_bg_color, 0), @window_bg_color); }
        .auth-logo-circle { background: @card_bg_color; border-radius: 999px; padding: 4px; border: 2px solid alpha(currentColor, 0.15); }
        .auth-form { margin-top: -200px; }
        .auth-error-field { border-color: @error_color; }
        .monospace { font-family: monospace; letter-spacing: 4px; }
        .auth-title { color: #e01b24; }
        .auth-dialog entry, .auth-dialog password-entry { background: alpha(@window_fg_color, 0.08); }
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
    [GtkChild] private unowned Gtk.Box logo_block;
    [GtkChild] private unowned Gtk.Image logo_image;
    [GtkChild] private unowned Gtk.Entry login_entry;
    [GtkChild] private unowned Gtk.PasswordEntry password_entry;
    [GtkChild] private unowned Gtk.Button login_button;
    [GtkChild] private unowned Gtk.Grid social_grid;
    [GtkChild] private unowned Gtk.Box links_box;
    [GtkChild] private unowned Gtk.LinkButton register_link;
    [GtkChild] private unowned Gtk.LinkButton forgot_link;
    [GtkChild] private unowned Gtk.Button vk_button;
    [GtkChild] private unowned Gtk.Button google_button;
    [GtkChild] private unowned Gtk.Button discord_button;
    [GtkChild] private unowned Gtk.Button patreon_button;
    [GtkChild] private unowned Gtk.Button otp_button;
    [GtkChild] private unowned Gtk.Stack otp_stack;
    [GtkChild] private unowned Gtk.Label otp_code_label;
    [GtkChild] private unowned Gtk.Label otp_timer_label;

    public signal void authenticated (User user);

    private SessionManager session;
    // One dialog-owned cancellable backs every credentials/OTP session call.
    // Closing or disposing cancels only this cancellable and the local timers;
    // the global session is never closed from the dialog.
    public GLib.Cancellable cancellable { get; private set; }
    private uint otp_timer_id = 0;
    private uint otp_poll_id = 0;
    private string? otp_code = null;
    private double otp_remaining = 0;

    private static bool template_callbacks_bound = false;

    public AuthDialog (SessionManager session) {
        if (!template_callbacks_bound) {
            auth_bind_template_callback (typeof (AuthDialog).class_ref (),
                "on_login_clicked", (GLib.Callback) on_login_clicked_cb);
            auth_bind_template_callback (typeof (AuthDialog).class_ref (),
                "on_otp_clicked", (GLib.Callback) on_otp_clicked_cb);
            template_callbacks_bound = true;
        }
        Object ();
        this.session = session;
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

        // Narrow: social buttons 2x2, links vertical. Wide: one row, horizontal.
        var breakpoint = new Adw.Breakpoint (Adw.BreakpointCondition.parse ("max-width: 450sp"));
        breakpoint.apply.connect (on_narrow_apply);
        breakpoint.unapply.connect (on_narrow_unapply);
        add_breakpoint (breakpoint);

        // Logo from the embedded GResource only; the hero picture stays a
        // transparent placeholder so the dialog never contacts the CDN.
        logo_image.set_from_resource ("/net/armatik/Kitsune/aniliberty-logo.svg");

        password_entry.activate.connect (() => do_login ());
        login_entry.activate.connect (() => password_entry.grab_focus ());

        closed.connect (on_closed);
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
        stop_otp_timers ();
    }

    private static void on_login_clicked_cb (Gtk.Button button, AuthDialog self) {
        self.do_login ();
    }

    private void do_login () {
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

        login_button.set_sensitive (false);
        session.login_with_credentials.begin (login, password, cancellable, (obj, res) => {
            if (cancellable.is_cancelled ()) {
                return;
            }
            login_button.set_sensitive (true);
            try {
                var user = session.login_with_credentials.end (res);
                authenticated (user);
                close ();
            } catch (GLib.Error error) {
                show_error (error.message);
            }
        });
    }

    private void show_error (string message) {
        var err = message.down ();
        if (err.contains ("unauthorized") || err.contains ("401")) {
            show_toast (_("Wrong login or password"));
            login_entry.add_css_class ("auth-error-field");
            password_entry.add_css_class ("auth-error-field");
        } else if (err.contains ("unprocessable") || err.contains ("422")) {
            show_toast (_("Fill in all fields"));
        } else {
            show_toast (_("No connection to server"));
        }
    }

    private void clear_error_fields () {
        login_entry.remove_css_class ("auth-error-field");
        password_entry.remove_css_class ("auth-error-field");
    }

    private static void on_otp_clicked_cb (Gtk.Button button, AuthDialog self) {
        self.start_otp_flow ();
    }

    private void start_otp_flow () {
        if (otp_stack.get_visible_child_name () != "idle") {
            return;
        }
        otp_stack.set_visible_child_name ("loading");
        session.start_otp.begin (cancellable, (obj, res) => {
            if (cancellable.is_cancelled ()) {
                return;
            }
            try {
                var challenge = session.start_otp.end (res);
                on_otp_started (challenge);
            } catch (GLib.Error error) {
                otp_stack.set_visible_child_name ("idle");
                show_toast (_("No connection to server"));
            }
        });
    }

    private void on_otp_started (OtpChallenge challenge) {
        otp_code = challenge.code;
        otp_remaining = challenge.remaining_time;

        var code_str = challenge.code;
        if (code_str.length == 6) {
            code_str = code_str.substring (0, 3) + " " + code_str.substring (3);
        }
        otp_code_label.set_label (code_str);
        otp_stack.set_visible_child_name ("code");
        update_otp_timer_label ();

        otp_timer_id = GLib.Timeout.add (1000, otp_tick);
        otp_poll_id = GLib.Timeout.add (3000, poll_otp);
    }

    private bool otp_tick () {
        otp_remaining -= 1;
        if (otp_remaining <= 0) {
            reset_otp ();
            return GLib.Source.REMOVE;
        }
        update_otp_timer_label ();
        return GLib.Source.CONTINUE;
    }

    private void update_otp_timer_label () {
        var secs = (int) otp_remaining;
        otp_timer_label.set_markup (
            _("Remaining: <span font_family=\"monospace\">%d:%02d</span>").printf (secs / 60, secs % 60));
    }

    private bool poll_otp () {
        if (otp_code == null) {
            otp_poll_id = 0;
            return GLib.Source.REMOVE;
        }
        // The session supplies its own stable device ID to the API.
        session.login_with_otp.begin (otp_code, cancellable, (obj, res) => {
            if (cancellable.is_cancelled ()) {
                return;
            }
            try {
                var user = session.login_with_otp.end (res);
                stop_otp_timers ();
                authenticated (user);
                close ();
            } catch (GLib.Error error) {
                // Not approved yet: keep polling until the code expires.
            }
        });
        return GLib.Source.CONTINUE;
    }

    private void reset_otp () {
        stop_otp_timers ();
        otp_stack.set_visible_child_name ("idle");
        otp_timer_label.set_label ("");
        otp_code_label.set_label ("------");
    }

    private void stop_otp_timers () {
        if (otp_timer_id != 0) {
            GLib.Source.remove (otp_timer_id);
            otp_timer_id = 0;
        }
        if (otp_poll_id != 0) {
            GLib.Source.remove (otp_poll_id);
            otp_poll_id = 0;
        }
        otp_code = null;
    }

    private void on_narrow_apply () {
        var layout = social_grid.get_layout_manager () as Gtk.GridLayout;
        var discord_child = layout.get_layout_child (discord_button) as Gtk.GridLayoutChild;
        discord_child.row = 1;
        discord_child.column = 0;
        var patreon_child = layout.get_layout_child (patreon_button) as Gtk.GridLayoutChild;
        patreon_child.row = 1;
        patreon_child.column = 1;
        links_box.set_orientation (Gtk.Orientation.VERTICAL);
    }

    private void on_narrow_unapply () {
        var layout = social_grid.get_layout_manager () as Gtk.GridLayout;
        var discord_child = layout.get_layout_child (discord_button) as Gtk.GridLayoutChild;
        discord_child.row = 0;
        discord_child.column = 2;
        var patreon_child = layout.get_layout_child (patreon_button) as Gtk.GridLayoutChild;
        patreon_child.row = 0;
        patreon_child.column = 3;
        links_box.set_orientation (Gtk.Orientation.HORIZONTAL);
    }

    private void show_toast (string message) {
        var toast = new Adw.Toast (message);
        toast.timeout = 3;
        toast_overlay.add_toast (toast);
    }
}