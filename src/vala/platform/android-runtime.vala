// SPDX-License-Identifier: GPL-3.0-or-later

[CCode (cname = "g_io_openssl_load")]
private extern void g_io_openssl_load (GLib.IOModule? module);

[CCode (cname = "g_set_user_dirs")]
private extern void set_user_dirs (string key, ...);

namespace Kitsune {
    public void android_setup () {
        var share = Environment.get_system_data_dirs ()[0];
        // GLib caches these paths before Application.onCreate on some runtimes.
        var home = Path.get_dirname (Path.get_dirname (share));
        var cache = Path.build_filename (home, "cache");
        var data = Path.build_filename (home, "app_kitsune");
        set_user_dirs ("HOME", home, "XDG_CACHE_HOME", cache, "XDG_DATA_HOME", data,
                       "XDG_CONFIG_HOME", Path.build_filename (data, "config"), null);
        try {
            string language;
            FileUtils.get_contents (Path.build_filename (cache, "language"), out language);
            Environment.set_variable ("LANGUAGE", language, true);
        } catch (FileError error) {
            warning ("Android locale unavailable: %s", error.message);
        }
        Environment.set_variable ("GSETTINGS_BACKEND", "keyfile", true);
        Environment.set_variable ("KITSUNE_LOCALEDIR", Path.build_filename (share, "locale"), true);
        Environment.set_variable ("GSETTINGS_SCHEMA_DIR",
            Path.build_filename (share, "glib-2.0", "schemas"), true);
        var fonts = Path.build_filename (Environment.get_system_config_dirs ()[0], "fonts");
        Environment.set_variable ("XDG_CACHE_HOME", cache, true);
        Environment.set_variable ("FONTCONFIG_PATH", fonts, true);
        Environment.set_variable ("FONTCONFIG_FILE", Path.build_filename (fonts, "fonts.conf"), true);
        // All pixbuf loaders are built in. Avoid repeatedly probing for a module cache.
        Environment.set_variable ("GDK_PIXBUF_MODULE_FILE", "/dev/null", true);

        g_io_openssl_load (null);
        // Android indexes CA files with a different name hash than OpenSSL 3.
        var cert_dir = "/apex/com.android.conscrypt/cacerts";
        if (!FileUtils.test (cert_dir, FileTest.IS_DIR)) {
            cert_dir = "/system/etc/security/cacerts";
        }
        try {
            var directory = Dir.open (cert_dir);
            var bundle = new StringBuilder ();
            string? name;
            while ((name = directory.read_name ()) != null) {
                string pem;
                FileUtils.get_contents (Path.build_filename (cert_dir, name), out pem);
                bundle.append (pem).append_c ('\n');
            }
            var path = Path.build_filename (Environment.get_user_cache_dir (), "system-ca.pem");
            FileUtils.set_contents (path, bundle.str);
            // Android may ignore OpenSSL's SSL_CERT_FILE environment override.
            var database = TlsFileDatabase.new (path);
            TlsBackend.get_default ().set_default_database (database);
        } catch (Error error) {
            warning ("Could not load Android CA certificates (%s:%d)", error.domain.to_string (), error.code);
        }
    }
}
