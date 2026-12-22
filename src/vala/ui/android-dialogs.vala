// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune.AndroidDialogs {
    internal void configure (Adw.Dialog dialog) {
        if (dialog is Adw.AlertDialog || dialog.get_data<bool> ("kitsune-android-dialog")) {
            return;
        }
        dialog.set_data<bool> ("kitsune-android-dialog", true);
        dialog.notify["css-classes"].connect (update_sheet);
        dialog.notify["child"].connect (update_sheet);
        update_sheet (dialog);

        // AdwDialogHost consumes Android Back before the window close handler.
        // On a subpage, turn that close attempt into one navigation step.
        var overlay = dialog.get_child () as Adw.ToastOverlay;
        var navigation = overlay != null ? overlay.child as Adw.NavigationView : null;
        if (navigation != null) {
            navigation.notify["visible-page"].connect (page_changed);
            dialog.close_attempt.connect (on_close_attempt);
        }
    }

    private void page_changed (Object sender, ParamSpec property) {
        var navigation = (Adw.NavigationView) sender;
        var dialog = navigation.get_ancestor (typeof (Adw.Dialog)) as Adw.Dialog;
        if (dialog != null) {
            dialog.can_close = navigation.navigation_stack.get_n_items () <= 1;
            update_sheet (dialog);
        }
    }

    private void on_close_attempt (Adw.Dialog dialog) {
        var overlay = dialog.get_child () as Adw.ToastOverlay;
        var navigation = overlay != null ? overlay.child as Adw.NavigationView : null;
        if (navigation != null && navigation.navigation_stack.get_n_items () > 1) {
            navigation.pop ();
        }
    }

    private void update_sheet (Object sender, ParamSpec? property = null) {
        var dialog = (Adw.Dialog) sender;
        var content = dialog.get_child ();
        if (content == null) {
            return;
        }
        // Breakpoints replace the sheet while retaining the dialog content.
        var sheet = content.get_ancestor (typeof (Adw.BottomSheet)) as Adw.BottomSheet;
        if (sheet != null && dialog.presentation_mode != Adw.DialogPresentationMode.BOTTOM_SHEET) {
            // Rating sheets have a custom handle. Preferences use a full header.
            sheet.show_drag_handle = dialog.can_close && !(dialog is Adw.PreferencesDialog);
        }
        if (dialog is SearchDialog) {
            content.margin_top = sheet == null ? 0 : 20;
        }
        hide_close_buttons (content);
    }

    private void hide_close_buttons (Gtk.Widget widget) {
        if (widget is Adw.HeaderBar) {
            var bar = (Adw.HeaderBar) widget;
            bar.show_start_title_buttons = false;
            bar.show_end_title_buttons = false;
            return;
        }
        for (var child = widget.get_first_child (); child != null; child = child.get_next_sibling ()) {
            hide_close_buttons (child);
        }
    }

    // The Android build host ships Vala bindings older than the target GTK.
    [CCode (cname = "gtk_im_context_activate_osk", cheader_filename = "gtk/gtk.h")]
    private extern bool activate_keyboard (Gtk.IMContext context, Gdk.Event? event);

    internal void show_keyboard (Gtk.SearchEntry entry) {
        // Android GTK attaches the input connection on focus, but only shows
        // the keyboard when the focused text controller requests it.
        var text = entry.get_delegate () as Gtk.Text;
        if (text == null || !text.has_focus) {
            return;
        }
        var controllers = text.observe_controllers ();
        for (uint i = 0; i < controllers.get_n_items (); i++) {
            var keys = controllers.get_item (i) as Gtk.EventControllerKey;
            if (keys != null && keys.get_im_context () != null) {
                activate_keyboard (keys.get_im_context (), null);
                return;
            }
        }
    }
}
