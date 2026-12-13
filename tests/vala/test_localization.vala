// SPDX-License-Identifier: GPL-3.0-or-later

using Kitsune;

private bool russian;

[CCode (cname = "g_memory_settings_backend_new", cheader_filename = "gio/gsettingsbackend.h")]
private extern GLib.SettingsBackend new_memory_settings_backend ();

private class LocalizationTokenStore : Object, Kitsune.TokenStore {
    public string? value = null;

    public async string? load () throws Kitsune.TokenStoreError {
        return value;
    }

    public async void save (string token) throws Kitsune.TokenStoreError {
        value = token;
    }

    public async void clear () throws Kitsune.TokenStoreError {
        value = null;
    }
}

private class LocalizationWiper : Object, Kitsune.AccountDataWiper {
    public bool reindex_result = true;
    public int reindex_calls = 0;

    public void pause () {}
    public void resume () {}
    public bool clear_queue_on_logout () { return true; }
    public bool clear_account (int old_user_id) { return true; }
    public bool wipe_local_synced () { return true; }

    public bool invalidate_reindex () {
        reindex_calls++;
        return reindex_result;
    }

    public void set_user_id (int user_id) {}
}

private class AuthLocalizationServer : Object {
    internal Soup.Server server;
    internal string base_url;
    internal uint login_status = 200;

    internal AuthLocalizationServer () throws GLib.Error {
        server = new Soup.Server ("server-header", "Kitsune-Localization-Test");
        server.add_handler (null, handle_request);
        server.listen_local (0, 0);
        var uri = server.get_uris ().data;
        base_url = "http://127.0.0.1:%u".printf (uri.get_port ());
    }

    ~AuthLocalizationServer () {
        server.disconnect ();
    }

    private void handle_request (Soup.Server server, Soup.ServerMessage message,
                                 string path, GLib.HashTable? query) {
        if (path == "/accounts/users/auth/login") {
            message.set_status (login_status, null);
            if (login_status == 200) {
                message.set_response ("application/json", Soup.MemoryUse.COPY,
                    "{\"token\":\"localization-token\"}".data);
            } else {
                message.set_response (null, Soup.MemoryUse.COPY, null);
            }
            return;
        }
        if (path == "/accounts/users/me/profile") {
            message.set_status (200, null);
            message.set_response ("application/json", Soup.MemoryUse.COPY,
                "{\"id\":7,\"login\":\"u\",\"nickname\":\"Fox\"}".data);
            return;
        }
        message.set_status (404, null);
        message.set_response (null, Soup.MemoryUse.COPY, null);
    }
}

private class AuthLocalizationFixture : Object {
    public string directory;
    public AuthLocalizationServer server;
    public LocalizationWiper wiper;
    public Kitsune.SessionManager session;

    public AuthLocalizationFixture (bool fail_reindex) throws GLib.Error {
        directory = GLib.DirUtils.make_tmp ("kitsune-i18n-auth-XXXXXX");
        server = new AuthLocalizationServer ();
        var transport = new Kitsune.ApiTransport (server.base_url, "test");
        var client = new Kitsune.ApiClient (transport);
        var settings = new GLib.Settings.with_backend ("net.armatik.Kitsune",
            new_memory_settings_backend ());
        wiper = new LocalizationWiper ();
        wiper.reindex_result = !fail_reindex;
        session = new Kitsune.SessionManager (client, new LocalizationTokenStore (),
            GLib.File.new_for_path (directory).get_child ("device_id"), settings, wiper);
        session.initialize.begin ();
        assert (localization_spin_until (() => session.device_id != ""));
    }

    ~AuthLocalizationFixture () {
        session.close ();
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    }
}

private delegate bool LocalizationConditionFunc ();

private bool localization_spin_until (owned LocalizationConditionFunc condition,
                                      int timeout_ms = 5000) {
    var timer = new GLib.Timer ();
    timer.start ();
    while (!condition ()) {
        if (timer.elapsed () * 1000 > timeout_ms) {
            return false;
        }
        while (GLib.MainContext.default ().iteration (false)) {}
        GLib.Thread.usleep (2000);
    }
    return true;
}

private Gtk.Widget? find_auth_descendant (Gtk.Widget root, GLib.Type type) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type) {
            return child;
        }
        var found = find_auth_descendant (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? find_auth_login_button (Gtk.Widget root) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var button = child as Gtk.Button;
        if (button != null && button.has_css_class ("suggested-action")) {
            return button;
        }
        var found = find_auth_login_button (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Label? find_mapped_auth_label (Gtk.Widget root, string text) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var label = child as Gtk.Label;
        if (label != null && label.get_label () == text && label.get_mapped ()) {
            return label;
        }
        var found = find_mapped_auth_label (child, text);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private AuthLocalizationFixture make_auth_localization_fixture (bool fail_reindex) {
    try {
        return new AuthLocalizationFixture (fail_reindex);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private Gtk.Window present_auth_localization_dialog (Kitsune.AuthDialog dialog) {
    var window = new Gtk.Window ();
    window.set_default_size (480, 720);
    window.present ();
    dialog.present (window);
    assert (localization_spin_until (() => dialog.get_mapped ()));
    return window;
}

private void submit_auth_localization_credentials (Kitsune.AuthDialog dialog) {
    var login_entry = find_auth_descendant (dialog, typeof (Gtk.Entry)) as Gtk.Entry;
    var password_entry =
        find_auth_descendant (dialog, typeof (Gtk.PasswordEntry)) as Gtk.PasswordEntry;
    var login_button = find_auth_login_button (dialog);
    assert (login_entry != null && password_entry != null && login_button != null);
    login_entry.set_text ("fox");
    password_entry.set_text ("wrong");
    login_button.activate ();
}

private void test_domain_and_plurals () {
    assert (GLib.Intl.textdomain (null) == "kitsune");
    assert (ProfileView.pending_count_text (1) == (russian
        ? "1 операция ждёт синхронизации" : "1 operation waiting to sync"));
    assert (ProfileView.pending_count_text (2) == (russian
        ? "2 операции ждут синхронизации" : "2 operations waiting to sync"));
    assert (ProfileView.pending_count_text (5) == (russian
        ? "5 операций ждут синхронизации" : "5 operations waiting to sync"));
}

private void test_builtin_display_does_not_mutate_identity () {
    var tag = new Tag (
        "favorites", "Favorites", "symbolic", "starred-symbolic",
        true, 0, new int[0]
    );
    assert (TagStyle.display_name (tag) == (russian ? "Избранное" : "Favorites"));
    assert (tag.id == "favorites");
    assert (tag.name == "Favorites");
    assert (TagStyle.collection_name ("watching") == (russian ? "Смотрю" : "Watching"));
    assert (CollectionRegistry.tag_for_type ("WATCHING") == "watching");
}

private void test_secret_label_is_localized () {
    var store = new SecretTokenStore ("temporary-service", "temporary-user");
    assert (store.item_label () == (russian
        ? "Пароль для 'temporary-user' в 'temporary-service'"
        : "Password for 'temporary-user' on 'temporary-service'"));
}

private void test_storage_warning_is_localized () {
    var directory = GLib.DirUtils.make_tmp ("kitsune-i18n-storage-XXXXXX");
    var paths = StoragePaths.for_profile (directory, directory, "kitsune-test");
    if (!paths.data_dir.query_exists ()) {
        paths.data_dir.make_directory_with_parents ();
    }
    if (!paths.cache_dir.query_exists ()) {
        paths.cache_dir.make_directory_with_parents ();
    }
    var library = new Library (paths);
    string? emitted = null;
    library.storage_warning.connect ((warning) => { emitted = warning; });
    GLib.FileUtils.set_contents (paths.data_dir.get_child ("tags.json").get_path (), "{broken json\n");
    library.refresh_status ();
    assert (emitted != null);
    assert (emitted.has_prefix (russian
        ? "Повреждённые теги сохранены как " : "Corrupt tags were preserved as "));
    assert (emitted.contains ("tags.json.corrupt-"));
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_auth_dialog_api_error_toast_is_localized () {
    var fixture = make_auth_localization_fixture (false);
    fixture.server.login_status = 401;
    var dialog = new Kitsune.AuthDialog (fixture.session);
    var window = present_auth_localization_dialog (dialog);
    int authenticated_count = 0;
    dialog.authenticated.connect (() => { authenticated_count++; });
    submit_auth_localization_credentials (dialog);
    var expected = russian ? "Неверный логин или пароль" : "Wrong login or password";
    assert (localization_spin_until (() => find_mapped_auth_label (dialog, expected) != null));
    assert (authenticated_count == 0);
    assert (fixture.wiper.reindex_calls == 0);
    dialog.close ();
    window.destroy ();
}

private void test_auth_dialog_session_error_toast_is_localized () {
    var fixture = make_auth_localization_fixture (true);
    var dialog = new Kitsune.AuthDialog (fixture.session);
    var window = present_auth_localization_dialog (dialog);
    int authenticated_count = 0;
    dialog.authenticated.connect (() => { authenticated_count++; });
    submit_auth_localization_credentials (dialog);
    var expected = russian ? "Нет соединения с сервером" : "No connection to server";
    assert (localization_spin_until (() => find_mapped_auth_label (dialog, expected) != null));
    assert (authenticated_count == 0);
    assert (fixture.wiper.reindex_calls == 1);
    assert (!fixture.session.is_logged_in);
    dialog.close ();
    window.destroy ();
}

public int main (string[] args) {
    assert (args.length == 2);
    Test.init (ref args);
    russian = GLib.Environment.get_variable ("LANGUAGE") == "ru";
    GLib.Intl.setlocale (GLib.LocaleCategory.ALL, "");
    GLib.Intl.bindtextdomain ("kitsune", args[1]);
    GLib.Intl.bind_textdomain_codeset ("kitsune", "UTF-8");
    GLib.Intl.textdomain ("kitsune");
    Gtk.init ();
    Adw.init ();
    ValaApplication.register_resources ();
    Test.add_func ("/localization/domain-and-plurals", test_domain_and_plurals);
    Test.add_func ("/localization/builtin-display-only", test_builtin_display_does_not_mutate_identity);
    Test.add_func ("/localization/secret-label", test_secret_label_is_localized);
    Test.add_func ("/localization/storage-warning", test_storage_warning_is_localized);
    Test.add_func ("/localization/auth-dialog-api-error-toast",
        test_auth_dialog_api_error_toast_is_localized);
    Test.add_func ("/localization/auth-dialog-session-error-toast",
        test_auth_dialog_session_error_toast_is_localized);
    return Test.run ();
}
