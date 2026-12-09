// SPDX-License-Identifier: GPL-3.0-or-later

public class Kitsune.ValaApplication : Adw.Application {
    public ValaApplication () {
        Object (application_id: "net.armatik.Kitsune.Devel");
    }

    protected override void activate () {
        var window = new Adw.Window () {
            application = this,
            title = "Kitsune Vala Preview",
            default_width = 960,
            default_height = 640,
            content = new Gtk.Label ("Vala foundation")
        };
        window.present ();
    }
}
