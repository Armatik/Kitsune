// SPDX-License-Identifier: GPL-3.0-or-later

private Kitsune.TagsLoadResult load_tags (string directory) {
    return Kitsune.TagsStore.load (StoreTest.data_file (directory, "tags.json"));
}

private void test_tags_missing_defaults () {
    var directory = StoreTest.make_directory ();
    var result = load_tags (directory);
    assert (result.status == Kitsune.StorageStatus.MISSING);
    assert (result.can_write && !result.sync_blocked);
    var tags = result.snapshot.get_tags ();
    assert (tags.length == 6);
    string[] ids = {"favorites", "watching", "watched", "planned", "postponed", "abandoned"};
    string[] icons = {"⭐", "🎬", "🏁", "📋", "⏳", "🪦"};
    string[] colors = {"#e5a50a", "#dc8add", "#26a269", "#1c71d8", "#c64600", "#c01c28"};
    for (int index = 0; index < 6; index++) {
        assert (tags[index].id == ids[index]);
        assert (tags[index].order == index);
        assert (tags[index].icon_value == icons[index]);
        assert (tags[index].color == colors[index]);
        assert (tags[index].builtin);
        assert (tags[index].get_releases ().length == 0);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_tags_current_fixture_migration_and_preservation () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "tags.json");
    StoreTest.copy_fixture ("tags-current.json", target);
    var result = load_tags (directory);
    assert (result.status == Kitsune.StorageStatus.MIGRATED);
    assert (result.can_write);
    var favorites = result.snapshot.find ("favorites");
    assert (favorites.name == "Favorites");
    assert (favorites.icon_type == "emoji");
    assert (favorites.icon_value == "⭐");
    assert (favorites.color == "#e5a50a");
    assert (favorites.get_releases ().length == 1 && favorites.get_releases ()[0] == 42);
    var user = result.snapshot.find ("a1b2c3d4");
    assert (user.name == "Мой тег");
    assert (!user.builtin);
    assert (user.extra_fields.get_object ().has_member ("future_field"));
    assert (result.snapshot.extra_fields.get_object ().has_member ("schema_note"));

    try {
        new Kitsune.TagsStore (target).save (result.snapshot);
        var reloaded = load_tags (directory);
        assert (reloaded.status == Kitsune.StorageStatus.READY);
        var raw = StoreTest.parse_file (target).get_object ();
        assert (raw.has_member ("schema_note"));
        var raw_user = raw.get_array_member ("tags").get_object_element (6);
        assert (raw_user.get_object_member ("future_field").get_boolean_member ("keep"));
        assert (reloaded.snapshot.find ("a1b2c3d4").get_releases ().length == 2);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_tags_legacy_inserts_builtins_at_order () {
    var directory = StoreTest.make_directory ();
    StoreTest.copy_fixture ("tags-legacy-minimal.json", StoreTest.data_file (directory, "tags.json"));
    var result = load_tags (directory);
    assert (result.status == Kitsune.StorageStatus.MIGRATED);
    var tags = result.snapshot.get_tags ();
    assert (tags.length == 6);
    assert (tags[0].id == "favorites");
    assert (tags[1].id == "watching");
    assert (tags[5].id == "abandoned");
    assert (result.snapshot.release_ids_for_tag ("favorites").length == 1);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_tags_crud () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "tags.json");
    var store = new Kitsune.TagsStore (target);
    try {
        var snapshot = load_tags (directory).snapshot;
        var created = snapshot.create_tag ("Fox", "emoji", "🦊");
        var tag = created.get_tags ()[6];
        assert (tag.id.length == 8);
        for (int index = 0; index < tag.id.length; index++) {
            char c = tag.id[index];
            assert ((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'));
        }
        assert (!tag.builtin);
        assert (tag.order == 6);
        assert (tag.color == null);
        assert (!tag.extra_fields.get_object ().has_member ("color"));
        assert (created.create_tag ("Fox2", "emoji", "🦊").get_tags ()[7].id != tag.id);

        assert (created.delete_tag ("favorites") == null);
        assert (created.delete_tag ("nope") == null);
        assert (created.delete_tag (tag.id).size == 6);

        var added = created.add_release (tag.id, 42);
        assert (added.add_release (tag.id, 42) == null);
        assert (added.is_favorited (42) == false);
        assert (added.tags_for_release (42).length == 1);
        var removed = added.remove_release (tag.id, 42);
        assert (removed.remove_release (tag.id, 42) == null);

        bool state;
        var favorited = snapshot.toggle_favorite (42, out state);
        assert (state && favorited.is_favorited (42));
        var unfavorited = favorited.toggle_favorite (42, out state);
        assert (!state && !unfavorited.is_favorited (42));

        store.save (favorited);
        assert (load_tags (directory).snapshot.is_favorited (42));
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_tags_corrupt_and_unknown_shape_quarantine () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "tags.json");
    StoreTest.write_sentinels (directory);
    StoreTest.write_file (target, "{broken json\n");
    var corrupt_bytes = StoreTest.read_file (target);

    var result = load_tags (directory);
    assert (result.status == Kitsune.StorageStatus.CORRUPT);
    assert (!result.can_write && result.sync_blocked);
    var quarantined = StoreTest.children_with_prefix (directory, "tags.json.corrupt-");
    assert (quarantined.length == 1);
    assert (StoreTest.read_file (StoreTest.data_file (directory, quarantined[0])) == corrupt_bytes);
    // Restart stays blocked; no second quarantine.
    var again = load_tags (directory);
    assert (again.status == Kitsune.StorageStatus.CORRUPT && !again.can_write);
    assert (StoreTest.children_with_prefix (directory, "tags.json.corrupt-").length == 1);
    try {
        new Kitsune.TagsStore (target).save (Kitsune.TagsStore.builtin_defaults_snapshot ());
        assert_not_reached ();
    } catch (GLib.Error error) {
        assert (error is GLib.IOError.PERMISSION_DENIED);
    }
    // Explicit recovery: fresh builtins, quarantine preserved.
    try {
        new Kitsune.TagsStore (target).recover_empty ();
        var recovered = load_tags (directory);
        assert (recovered.can_write && !recovered.sync_blocked);
        assert (recovered.snapshot.size == 6);
        assert (StoreTest.children_with_prefix (directory, "tags.json.corrupt-").length == 1);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    assert (StoreTest.read_file (StoreTest.data_file (directory, "device_id")) == "device-sentinel\n");
    assert (StoreTest.read_file (StoreTest.data_file (directory, "settings.ini")) == "[sentinel]\nvalue=unchanged\n");

    // Unknown root shape is CORRUPT too (tags.json has no version field).
    try {
        target.delete ();
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }
    StoreTest.copy_fixture ("tags-unknown-shape.json", target);
    var shaped = load_tags (directory);
    assert (shaped.status == Kitsune.StorageStatus.CORRUPT && shaped.sync_blocked);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/tags/missing-defaults", test_tags_missing_defaults);
    Test.add_func ("/tags/current-fixture", test_tags_current_fixture_migration_and_preservation);
    Test.add_func ("/tags/legacy-insertion", test_tags_legacy_inserts_builtins_at_order);
    Test.add_func ("/tags/crud", test_tags_crud);
    Test.add_func ("/tags/corrupt-recovery", test_tags_corrupt_and_unknown_shape_quarantine);
    return Test.run ();
}
