// SPDX-License-Identifier: GPL-3.0-or-later

private const string VERSION = "@VERSION@";

public int main (string[] args) {
    if (args.length > 1 && args[1] == "--version") {
        stdout.printf ("%s\n", VERSION);
        return 0;
    }

    Adw.init ();
    var application = new Kitsune.ValaApplication ();
    return application.run (args);
}
