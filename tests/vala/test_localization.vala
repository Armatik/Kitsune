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

private class LocalizationPlayerBackend : Object, Kitsune.PlayerBackend {
    public Gdk.Paintable? paintable { get { return null; } }
    public bool is_playing { get { return false; } }
    public void play_uri (string uri) {}
    public void play () {}
    public void pause () {}
    public void stop () {}
    public void toggle_play_pause () {}
    public void seek (double position) {}
    public double get_position () { return 0.0; }
    public double get_duration () { return 0.0; }
    public double get_buffered_end () { return -1.0; }
    public double get_volume () { return 1.0; }
    public void set_volume (double volume) {}
    public void set_rate (double rate) {}
    public void reset_pipeline () {}
    public void cleanup () {}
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
        var settings = new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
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

private Gtk.Label? find_localization_label (Gtk.Widget root, string text) {
    var root_label = root as Gtk.Label;
    if (root_label != null && root_label.get_label () == text) {
        return root_label;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_localization_label (child, text);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.Button? find_localization_button (Gtk.Widget root, string text) {
    var root_button = root as Gtk.Button;
    if (root_button != null && root_button.get_label () == text) {
        return root_button;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_localization_button (child, text);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private GLib.Settings localization_memory_settings () {
    return new GLib.Settings.with_backend (Kitsune.ApplicationProfile.ID,
        new_memory_settings_backend ());
}

private Kitsune.Library make_localization_library (string directory) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (
            GLib.Path.build_filename (directory, "data"),
            GLib.Path.build_filename (directory, "cache"), "localization");
        paths.data_dir.make_directory_with_parents ();
        paths.cache_dir.make_directory_with_parents ();
        return new Kitsune.Library (paths);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private Kitsune.Release localization_release () {
    var episode = new Kitsune.Episode () {
        id = "localization-episode",
        name = "First",
        ordinal = 1.0,
        duration = 1200,
        sort_order = 1
    };
    var release = new Kitsune.Release ();
    release.id = 42;
    release.alias = "localization-release";
    release.name.main = "Localization release";
    release.episodes_total = 1;
    release.episodes = { episode };
    return release;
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

private void test_auth_dialog_static_login_is_localized () {
    var fixture = make_auth_localization_fixture (false);
    var dialog = new Kitsune.AuthDialog (fixture.session);
    var window = present_auth_localization_dialog (dialog);
    var login_entry = find_auth_descendant (dialog, typeof (Gtk.Entry)) as Gtk.Entry;
    assert (login_entry != null);
    assert (login_entry.placeholder_text == (russian ? "Войти" : "Login"));
    dialog.close ();
    window.destroy ();
}

private void test_filter_dialog_static_labels_are_localized () {
    var genre = new Kitsune.Genre () { id = 7, name = "Fixture genre" };
    Kitsune.Genre[] genres = { genre };
    var dialog = new Kitsune.FilterDialog (genres, null);
    assert (find_localization_label (dialog, russian ? "Сортировка" : "Sorting") != null);
    assert (find_localization_label (dialog, russian ? "Жанры" : "Genres") != null);
}

private void test_search_dialog_static_controls_are_localized () {
    var directory = GLib.DirUtils.make_tmp ("kitsune-i18n-search-XXXXXX");
    try {
        var server = new AuthLocalizationServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (server.base_url, "test"));
        var images = new Kitsune.ImageLoader (GLib.File.new_for_path (directory).get_child ("images"));
        var library = make_localization_library (directory);
        var dialog = new Kitsune.SearchDialog (client, images, library, localization_memory_settings ());
        var host = new Gtk.Window ();
        host.present ();
        dialog.prepare_for_present ();
        dialog.present (host);
        assert (localization_spin_until (() => dialog.get_mapped ()));
        var entry = find_auth_descendant (dialog, typeof (Gtk.SearchEntry)) as Gtk.SearchEntry;
        assert (entry != null);
        assert (entry.placeholder_text == (russian ? "Поиск аниме..." : "Search anime..."));
        assert (find_localization_button (dialog, russian ? "Отмена" : "Cancel") != null);
        dialog.set_query ("fav");
        assert (find_localization_label (dialog, russian ? "Избранное" : "Favorites") != null);
        dialog.close_for_navigation ();
        host.destroy ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_write_failure_warning_is_localized () {
    var directory = GLib.DirUtils.make_tmp ("kitsune-i18n-write-warning-XXXXXX");
    var paths = StoragePaths.for_profile (directory, directory, "kitsune-test");
    paths.data_dir.make_directory_with_parents ();
    var library = new Library (paths);
    string? emitted = null;
    library.storage_warning.connect ((warning) => { emitted = warning; });
    try {
        paths.data_dir.set_attribute_uint32 ("unix::mode", 0500, GLib.FileQueryInfoFlags.NONE);
        assert (!library.toggle_favorite (42));
        paths.data_dir.set_attribute_uint32 ("unix::mode", 0700, GLib.FileQueryInfoFlags.NONE);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    assert (emitted != null);
    assert (emitted.has_prefix (russian
        ? "Не удалось сохранить данные библиотеки: " : "Could not save library data: "));
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_atomic_writer_errors_are_localized () {
    string expected = russian
        ? "У целевого файла нет родительского каталога" : "Target has no parent directory";
    try {
        new AtomicFileWriter ().write_bytes (GLib.File.new_for_path (""),
            new GLib.Bytes ("data".data));
        assert_not_reached ();
    } catch (GLib.Error error) {
        assert (error.message == expected);
    }
}

private void test_preferences_static_labels_and_native_quality_are_localized () {
    var directory = GLib.DirUtils.make_tmp ("kitsune-i18n-preferences-XXXXXX");
    var library = make_localization_library (directory);
    var posters = new Kitsune.ImageLoader (library.paths.cache_dir.get_child ("posters"));
    var previews = new Kitsune.ImageLoader (library.paths.cache_dir.get_child ("previews"));
    var dialog = new Kitsune.PreferencesWindow (
        localization_memory_settings (), library, posters, previews);
    var host = new Gtk.Window ();
    host.present ();
    dialog.present (host);
    assert (localization_spin_until (() => dialog.get_mapped ()));
    var appearance = find_auth_descendant (dialog, typeof (Adw.PreferencesPage)) as Adw.PreferencesPage;
    assert (appearance != null);
    assert (appearance.title == (russian ? "Внешний вид" : "Appearance"));
    var release_style = find_auth_descendant (dialog, typeof (Adw.PreferencesGroup)) as Adw.PreferencesGroup;
    assert (release_style != null);
    assert (release_style.title == (russian ? "Стиль страницы релиза" : "Release Page Style"));
    var quality = dialog.get_template_child (typeof (Kitsune.PreferencesWindow),
        "quality_row") as Adw.ComboRow;
    assert (quality != null);
    assert (quality.visible);
    assert (quality.title == (russian ? "Предпочтительное качество" : "Preferred Quality"));
    dialog.close ();
    host.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_release_view_static_episode_controls_are_localized () {
    var directory = GLib.DirUtils.make_tmp ("kitsune-i18n-release-XXXXXX");
    try {
        var server = new AuthLocalizationServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (server.base_url, "test"));
        var images = new Kitsune.ImageLoader (GLib.File.new_for_path (directory).get_child ("images"));
        var view = new Kitsune.ReleaseView (localization_release (), client, images,
            null, localization_memory_settings ());
        var tabs = find_auth_descendant (view, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
        assert (tabs != null && tabs.toggles.get_n_items () > 0);
        var episodes = tabs.toggles.get_item (0) as Adw.Toggle;
        assert (episodes != null && episodes.name == "episodes");
        assert (episodes.label == (russian ? "Серии" : "Episodes"));
        var search = find_auth_descendant (view, typeof (Gtk.SearchEntry)) as Gtk.SearchEntry;
        assert (search != null);
        assert (search.placeholder_text == (russian
            ? "Введите название или номер…" : "Enter name or number…"));
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_window_static_navigation_is_localized () {
    var directory = GLib.DirUtils.make_tmp ("kitsune-i18n-window-XXXXXX");
    try {
        var server = new AuthLocalizationServer ();
        var client = new Kitsune.ApiClient (new Kitsune.ApiTransport (server.base_url, "test"));
        var library = make_localization_library (directory);
        var images = new Kitsune.ImageLoader (library.paths.cache_dir.get_child ("images"));
        var window = new Kitsune.Window (client, images, library, localization_memory_settings ());
        window.present ();
        assert (localization_spin_until (() => window.get_mapped ()));
        var sidebar = find_auth_descendant (window, typeof (Gtk.ListBox)) as Gtk.ListBox;
        assert (sidebar != null);
        assert (find_localization_label (sidebar, russian ? "Каталог" : "Catalog") != null);
        assert (find_localization_label (sidebar, russian ? "Жанры" : "Genres") != null);
        window.destroy ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_player_view_static_template_label_is_localized () {
    var release = localization_release ();
    var view = new Kitsune.PlayerView (release, release.episodes[0], null, null,
        localization_memory_settings (), new LocalizationPlayerBackend ());
    assert (find_localization_label (view, russian ? "Пропустить опенинг" : "Skip Intro") != null);
    assert (find_localization_label (view, russian ? "Сейчас смотрят:" : "Watching now:") != null);
}

private void test_episode_viewer_plurals () {
    const string id = "436d35b1-7163-42b9-b20c-4dbccec62e51";
    var badge = new Kitsune.WatchingIndicator (id);
    int[] counts = { 1, 2, 5, 11, 21 };
    string[] russian_labels = {
        "Сейчас эту серию смотрит 1 человек", "Сейчас эту серию смотрят 2 человека",
        "Сейчас эту серию смотрят 5 человек", "Сейчас эту серию смотрят 11 человек",
        "Сейчас эту серию смотрит 21 человек"
    };
    try {
        for (int i = 0; i < counts.length; i++) {
            var parser = new Json.Parser ();
            parser.load_from_data ("""{"page":72,"watching":45,"episodes":{"%s":%d}}""".printf (id, counts[i]));
            badge.update (new Kitsune.WatchingCounts.from_json (parser.get_root ()));
            string english = counts[i] == 1 ? "1 person is watching this episode"
                : "%d people are watching this episode".printf (counts[i]);
            assert (badge.tooltip_text == (russian ? russian_labels[i] : english));
        }
    } catch (Error error) {
        Test.fail_printf ("%s", error.message);
    }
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
    var expected = russian ? "Не удалось завершить вход на этом устройстве" : "Could not finish sign-in on this device";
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
    Test.add_func ("/localization/episode-viewer-plurals", test_episode_viewer_plurals);
    Test.add_func ("/localization/builtin-display-only", test_builtin_display_does_not_mutate_identity);
    Test.add_func ("/localization/secret-label", test_secret_label_is_localized);
    Test.add_func ("/localization/storage-warning", test_storage_warning_is_localized);
    Test.add_func ("/localization/write-failure-warning", test_write_failure_warning_is_localized);
    Test.add_func ("/localization/atomic-writer-errors", test_atomic_writer_errors_are_localized);
    Test.add_func ("/localization/auth-dialog-api-error-toast",
        test_auth_dialog_api_error_toast_is_localized);
    Test.add_func ("/localization/auth-dialog-session-error-toast",
        test_auth_dialog_session_error_toast_is_localized);
    Test.add_func ("/localization/auth-dialog-static-login",
        test_auth_dialog_static_login_is_localized);
    Test.add_func ("/localization/filter-dialog-static-labels",
        test_filter_dialog_static_labels_are_localized);
    Test.add_func ("/localization/search-dialog-static-controls",
        test_search_dialog_static_controls_are_localized);
    Test.add_func ("/localization/preferences-static-labels-native-quality",
        test_preferences_static_labels_and_native_quality_are_localized);
    Test.add_func ("/localization/release-view-static-episode-controls",
        test_release_view_static_episode_controls_are_localized);
    Test.add_func ("/localization/window-static-navigation",
        test_window_static_navigation_is_localized);
    Test.add_func ("/localization/player-view-static-template-label",
        test_player_view_static_template_label_is_localized);
    return Test.run ();
}
