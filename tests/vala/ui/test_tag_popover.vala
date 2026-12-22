// SPDX-License-Identifier: GPL-3.0-or-later

private Kitsune.Library make_library (string directory) {
    try {
        var paths = Kitsune.StoragePaths.for_profile (directory, directory, "kitsune-test");
        paths.data_dir.make_directory_with_parents ();
        return new Kitsune.Library (paths);
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
        assert_not_reached ();
    }
}

private Gtk.Widget? find_descendant (Gtk.Widget root, GLib.Type type) {
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (child.get_type () == type) {
            return child;
        }
        var found = find_descendant (child, type);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Gtk.CheckButton? check_for_row (Kitsune.TagPopover popover, string title) {
    var list = find_descendant (popover, typeof (Gtk.ListBox)) as Gtk.ListBox;
    for (var row = list.get_first_child (); row != null; row = row.get_next_sibling ()) {
        var action_row = row as Adw.ActionRow;
        if (action_row != null && action_row.title == title) {
            return find_descendant (action_row, typeof (Gtk.CheckButton)) as Gtk.CheckButton;
        }
    }
    return null;
}

private bool spin_until (owned GLib.SourceFunc condition, int timeout_ms = 5000) {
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

private void test_tag_row_lifetime () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    Kitsune.TagPopover? popover = new Kitsune.TagPopover (42, library);
    var menu = WeakRef (popover);
    var old_check = WeakRef (check_for_row (popover, "Favorites"));
    library.tags_changed (42);
    assert (old_check.get () == null);
    popover = null;
    assert (menu.get () == null);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_membership_toggle_and_collection_exclusion () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    assert (library.set_membership ("watching", 42, true));
    var popover = new Kitsune.TagPopover (42, library);

    var watching = check_for_row (popover, "Watching");
    var watched = check_for_row (popover, "Watched");
    var favorites = check_for_row (popover, "Favorites");
    assert (watching != null && watching.active);
    assert (watched != null && !watched.active);
    assert (favorites != null && !favorites.active);

    string? moved_from = null;
    string? moved_to = null;
    popover.collection_moved.connect ((from_tag, to_tag) => { moved_from = from_tag; moved_to = to_tag; });
    watched.active = true;
    assert (spin_until (() => moved_from == "watching" && moved_to == "watched"));
    var snapshot = library.tags_snapshot ();
    assert (snapshot.release_ids_for_tag ("watching").length == 0);
    assert (snapshot.release_ids_for_tag ("watched").length == 1);
    // Repopulated checkboxes reflect the new state.
    assert (!check_for_row (popover, "Watching").active);
    assert (check_for_row (popover, "Watched").active);

    favorites = check_for_row (popover, "Favorites");
    assert (favorites != null && !favorites.active);
    favorites.active = true;
    assert (spin_until (() => library.is_favorited (42)));
    favorites = check_for_row (popover, "Favorites");
    assert (favorites != null && favorites.active);
    favorites.active = false;
    assert (spin_until (() => !library.is_favorited (42)));
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_restricted_popover () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var custom = library.create_tag ("Local", "emoji", "x");
    var popover = new Kitsune.TagPopover (42, library);
    var stale = check_for_row (popover, "Favorites");
    popover.set_server_actions_available (false);
    assert (!check_for_row (popover, "Favorites").sensitive);
    assert (!check_for_row (popover, "Watching").sensitive);
    stale.active = true;
    assert (!library.is_favorited (42));
    check_for_row (popover, "Local").active = true;
    assert (library.tags_snapshot ().release_ids_for_tag (custom.id).length == 1);
    popover.set_server_actions_available (true);
    check_for_row (popover, "Favorites").active = true;
    assert (library.is_favorited (42));
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_failed_collection_move_does_not_emit_or_mutate () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    assert (library.set_membership ("watching", 42, true));
    var popover = new Kitsune.TagPopover (42, library);
    var watched = check_for_row (popover, "Watched");
    assert (watched != null && !watched.active);

    int moved_signals = 0;
    popover.collection_moved.connect (() => { moved_signals++; });
    var data_directory = library.paths.data_dir.get_path ();
    assert (Posix.chmod (data_directory, 0555) == 0);
    assert (Posix.access (data_directory, Posix.W_OK) != 0);
    watched.active = true;
    assert (Posix.chmod (data_directory, 0755) == 0);

    var snapshot = library.tags_snapshot ();
    assert (moved_signals == 0);
    assert (snapshot.release_ids_for_tag ("watching").length == 1);
    assert (snapshot.release_ids_for_tag ("watched").length == 0);
    var watching = check_for_row (popover, "Watching");
    watched = check_for_row (popover, "Watched");
    assert (watching != null && watching.active);
    assert (watched != null && !watched.active);
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private int visible_rows (Gtk.ListBox list) {
    int visible = 0;
    for (var row = list.get_first_child (); row != null; row = row.get_next_sibling ()) {
        if (row.visible) {
            visible++;
        }
    }
    return visible;
}

private void test_search_filters_rows () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var popover = new Kitsune.TagPopover (42, library);
    var search = find_descendant (popover, typeof (Gtk.SearchEntry)) as Gtk.SearchEntry;
    assert (search != null);
    var list = find_descendant (popover, typeof (Gtk.ListBox)) as Gtk.ListBox;
    // search-changed is debounced by Gtk.SearchEntry; spin for the filter.
    search.text = "watch";
    assert (spin_until (() => visible_rows (list) == 2)); // Watching + Watched
    search.text = "zzzz";
    assert (spin_until (() => visible_rows (list) == 0));
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

// Adw.AlertDialog is an Adw.Dialog widget hosted inside its parent window,
// not a Gtk.Window toplevel: search the host's widget tree first, then any
// toplevel trees (covers present_as_window-style presentation).
private Adw.AlertDialog? find_alert_dialog_in (Gtk.Widget root) {
    var dialog = root as Adw.AlertDialog;
    if (dialog != null) {
        return dialog;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find_alert_dialog_in (child);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private Adw.AlertDialog? find_alert_dialog (Gtk.Widget host) {
    var found = find_alert_dialog_in (host);
    if (found != null) {
        return found;
    }
    foreach (var toplevel in Gtk.Window.list_toplevels ()) {
        found = find_alert_dialog_in (toplevel);
        if (found != null) {
            return found;
        }
    }
    return null;
}

private void choose_response (Adw.AlertDialog dialog, Gtk.Window parent, string response) {
    string? chosen = null;
    dialog.choose.begin (parent, null, (obj, result) => {
        try {
            chosen = dialog.choose.end (result);
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("%s", error.message);
        }
    });
    GLib.Signal.emit_by_name (dialog, "response", response);
    assert (spin_until (() => chosen != null));
    assert (chosen == response);
}

private void test_create_dialog_validation_and_create () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var parent = new Gtk.Window ();
    parent.present ();
    Kitsune.Tag? created = null;
    int callback_count = 0;
    Kitsune.CreateTagDialog.show (parent, library, "", (tag) => { created = tag; callback_count++; });
    var dialog = find_alert_dialog (parent);
    assert (dialog != null);
    var entry = find_descendant (dialog, typeof (Adw.EntryRow)) as Adw.EntryRow;
    assert (entry != null);
    // Empty name disables create.
    assert (!dialog.get_response_enabled ("create"));
    entry.text = "Favorites";
    assert (!dialog.get_response_enabled ("create")); // duplicate (case-insensitive)
    entry.text = "My new tag";
    assert (dialog.get_response_enabled ("create"));
    choose_response (dialog, parent, "create");
    assert (callback_count == 1);
    assert (created != null && created.name == "My new tag");
    assert (library.tags_snapshot ().find (created.id) != null);
    parent.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_create_dialog_cancel_calls_back_once () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var parent = new Gtk.Window ();
    parent.present ();
    int callback_count = 0;
    bool cancelled = false;
    Kitsune.CreateTagDialog.show (parent, library, "", (tag) => {
        callback_count++;
        cancelled = tag == null;
    });
    var dialog = find_alert_dialog (parent);
    assert (dialog != null);
    choose_response (dialog, parent, "cancel");
    assert (callback_count == 1);
    assert (cancelled);
    parent.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_create_dialog_preserves_selected_emoji_across_type_toggles () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var parent = new Gtk.Window ();
    parent.present ();
    Kitsune.Tag? created = null;
    int callback_count = 0;
    Kitsune.CreateTagDialog.show (parent, library, "", (tag) => { created = tag; callback_count++; });
    var dialog = find_alert_dialog (parent);
    assert (dialog != null);
    var chooser = find_descendant (dialog, typeof (Gtk.EmojiChooser)) as Gtk.EmojiChooser;
    assert (chooser != null);
    GLib.Signal.emit_by_name (chooser, "emoji_picked", "🦊");
    var type_toggle = find_descendant (dialog, typeof (Adw.ToggleGroup)) as Adw.ToggleGroup;
    assert (type_toggle != null);
    type_toggle.active_name = "color";
    type_toggle.active_name = "emoji";
    var emoji_button = find_descendant (dialog, typeof (Gtk.MenuButton)) as Gtk.MenuButton;
    assert (emoji_button != null && emoji_button.label == "🦊");
    choose_response (dialog, parent, "create");
    assert (callback_count == 1);
    assert (created != null && created.icon_type == "emoji" && created.icon_value == "🦊");
    parent.destroy ();
    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();
    Test.add_func ("/tag-popover/membership-exclusion", test_membership_toggle_and_collection_exclusion);
    Test.add_func ("/tag-popover/failed-collection-move", test_failed_collection_move_does_not_emit_or_mutate);
    Test.add_func ("/tag-popover/restricted", test_restricted_popover);
    Test.add_func ("/tag-popover/row-lifetime", test_tag_row_lifetime);
    Test.add_func ("/tag-popover/search", test_search_filters_rows);
    Test.add_func ("/tag-popover/create-dialog", test_create_dialog_validation_and_create);
    Test.add_func ("/tag-popover/create-dialog-cancel", test_create_dialog_cancel_calls_back_once);
    Test.add_func ("/tag-popover/create-dialog-emoji-toggle", test_create_dialog_preserves_selected_emoji_across_type_toggles);
    return Test.run ();
}
