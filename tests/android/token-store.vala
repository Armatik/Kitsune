// SPDX-License-Identifier: GPL-3.0-or-later
// Built only into the isolated vault smoke APK. Each launch runs one phase.
public class Kitsune.ValaApplication : Adw.Application {
    public ValaApplication () {
        Object (application_id: "net.armatik.kitsune.vaulttest");
    }

    protected override void activate () {
        if (active_window != null) { return; }
        var window = new Adw.ApplicationWindow (this);
        window.present ();
        test_android_vault.begin ();
    }
}

private async void test_android_vault () {
    var store = new Kitsune.AndroidTokenStore ();
    var dir = GLib.Environment.get_user_data_dir ();
    var stage = GLib.Path.build_filename (dir, "vault-test-phase");
    var file = GLib.Path.build_filename (dir, "..", "no_backup", "session.bin");
    var transport = new Kitsune.ApiTransport ("https://example.invalid", "test");
    var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
    var session = new Kitsune.SessionManager (new Kitsune.ApiClient (transport), store,
        GLib.File.new_build_filename (dir, "device_id"), settings);
    const string SAMPLE = "test-only-credential-Ж🦊";
    string phase = "create";
    try {
        GLib.DirUtils.create_with_parents (dir, 0700);
        if (GLib.FileUtils.test (stage, GLib.FileTest.EXISTS)) {
            GLib.FileUtils.get_contents (stage, out phase);
        }
        switch (phase) {
            case "create":
                assert ((yield store.load ()) == null);
                yield store.save ("first");
                yield store.save (SAMPLE);
                // Simulate a refused staging write without modifying the current record.
                string pending = GLib.Path.build_filename (dir, "..", "no_backup", "session.tmp");
                assert (GLib.DirUtils.create (pending, 0700) == 0);
                bool refused = false;
                try {
                    yield store.save ("replacement");
                } catch (Kitsune.TokenStoreError.BACKEND e) {
                    refused = true;
                }
                assert (refused && GLib.DirUtils.remove (pending) == 0);
                assert ((yield store.load ()) == SAMPLE);
                GLib.FileUtils.set_contents (stage, "restore");
                break;
            case "restore":
                yield session.initialize ();
                assert (session.is_logged_in && transport.token == SAMPLE);
                uint8[] record;
                GLib.FileUtils.get_data (file, out record);
                assert (record.length == SAMPLE.length + 29);
                for (int i = 0; i <= record.length - SAMPLE.length; i++) {
                    assert (GLib.Memory.cmp (&record[i], SAMPLE, SAMPLE.length) != 0);
                }
                record[record.length - 1] ^= 1;
                GLib.FileUtils.set_data (file, record);
                bool rejected = false;
                try {
                    yield store.load ();
                } catch (Kitsune.TokenStoreError.BACKEND e) {
                    rejected = true;
                }
                assert (rejected);
                yield store.save (SAMPLE);
                assert ((yield store.load ()) == SAMPLE);
                GLib.FileUtils.set_contents (stage, "logout");
                break;
            case "logout":
                yield session.initialize ();
                assert (session.is_logged_in && transport.token == SAMPLE);
                var cancel = new GLib.Cancellable ();
                cancel.cancel ();
                yield session.logout (cancel);
                assert (!session.is_logged_in && transport.token == null);
                assert ((yield store.load ()) == null);
                yield store.clear ();
                GLib.Settings.sync ();
                GLib.FileUtils.set_contents (stage, "empty");
                break;
            case "empty":
                assert (settings.get_boolean ("session-logged-out"));
                yield session.initialize ();
                assert (!session.is_logged_in && (yield store.load ()) == null);
                assert (!GLib.FileUtils.test (file, GLib.FileTest.EXISTS));
                yield store.save ("new-session");
                assert ((yield store.load ()) == "new-session");
                yield store.clear ();
                assert ((yield store.load ()) == null);
                break;
            default:
                assert_not_reached ();
        }
        message ("VaultSmoke PASS %s", phase);
    } catch (GLib.Error e) {
        warning ("VaultSmoke FAIL %s (%d)", phase, e.code);
    } finally {
        session.close ();
        transport.close ();
    }
}
