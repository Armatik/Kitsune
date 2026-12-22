// SPDX-License-Identifier: GPL-3.0-or-later

private const string VERSION = "@VERSION@";
private const string GETTEXT_PACKAGE = "kitsune";
private const string LOCALEDIR = "@LOCALEDIR@";

public int main (string[] args) {
    if (args.length > 1 && args[1] == "--version") {
        stdout.printf ("%s\n", VERSION);
        return 0;
    }

#if ANDROID
    Kitsune.android_setup ();
#endif
    GLib.Intl.setlocale (GLib.LocaleCategory.ALL, "");
    var locale_dir = GLib.Environment.get_variable ("KITSUNE_LOCALEDIR");
    if (locale_dir == null || locale_dir == "") {
        locale_dir = LOCALEDIR;
    }
    GLib.Intl.bindtextdomain (GETTEXT_PACKAGE, locale_dir);
    GLib.Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
    GLib.Intl.textdomain (GETTEXT_PACKAGE);

    Adw.init ();
    var application = new Kitsune.ValaApplication ();
#if ANDROID
    Intl.bindtextdomain ("libadwaita", locale_dir);
    Intl.bindtextdomain ("gtk40", locale_dir);
    application.flags |= ApplicationFlags.NON_UNIQUE;
#endif
    return application.run (args);
}
