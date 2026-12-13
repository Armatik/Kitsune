// SPDX-License-Identifier: GPL-3.0-or-later

private const string VERSION = "@VERSION@";
private const string GETTEXT_PACKAGE = "kitsune";
private const string LOCALEDIR = "@LOCALEDIR@";

public int main (string[] args) {
    if (args.length > 1 && args[1] == "--version") {
        stdout.printf ("%s\n", VERSION);
        return 0;
    }

    GLib.Intl.setlocale (GLib.LocaleCategory.ALL, "");
    GLib.Intl.bindtextdomain (GETTEXT_PACKAGE, LOCALEDIR);
    GLib.Intl.bind_textdomain_codeset (GETTEXT_PACKAGE, "UTF-8");
    GLib.Intl.textdomain (GETTEXT_PACKAGE);

    Adw.init ();
    var application = new Kitsune.ValaApplication ();
    return application.run (args);
}
