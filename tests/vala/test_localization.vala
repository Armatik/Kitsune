// SPDX-License-Identifier: GPL-3.0-or-later

using Kitsune;

private bool russian;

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
    return Test.run ();
}
