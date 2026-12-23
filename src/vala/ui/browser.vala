// SPDX-License-Identifier: GPL-3.0-or-later

internal class Kitsune.Browser : Object {
    internal static async void open (Gtk.Widget source, string uri) {
        var window = source.get_root () as Gtk.Window;
        if (window == null) return;
        bool opened = false;
        try {
            opened = yield new Gtk.UriLauncher (uri).launch (window, null);
        } catch (Error error) {
            if (error is Gtk.DialogError.DISMISSED || error is Gtk.DialogError.CANCELLED ||
                error is IOError.CANCELLED) return;
        }
        if (source.get_root () != window) return;
        var toast = new Adw.Toast (opened ? _("Opened in browser") : _("Could not open link")) {
            timeout = 3
        };
        var overlay = source as Adw.ToastOverlay ?? source.get_ancestor (typeof (Adw.ToastOverlay)) as Adw.ToastOverlay;
        if (overlay != null) overlay.add_toast (toast);
        else if (window is Kitsune.Window) ((Kitsune.Window) window).add_toast (toast);
    }
}
