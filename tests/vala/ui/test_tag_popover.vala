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

    favorites.active = true;
    assert (spin_until (() => library.is_favorited (42)));
    favorites.active = false;
    assert (spin_until (() => !library.is_favorited (42)));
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

private void test_create_dialog_validation_and_create () {
    var directory = StoreTest.make_directory ();
    var library = make_library (directory);
    var parent = new Gtk.Window ();
    parent.present ();
    Kitsune.Tag? created = null;
    bool called = false;
    Kitsune.CreateTagDialog.show (parent, library, "", (tag) => { created = tag; called = true; });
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
    GLib.Signal.emit_by_name (dialog, "response", "create");
    assert (spin_until (() => called));
    assert (created != null && created.name == "My new tag");
    assert (library.tags_snapshot ().find (created.id) != null);
    // Manual response emission does not auto-close; close() is the Adw.Dialog
    // API (destroy() is a no-op on non-toplevel widgets).
    dialog.close ();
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
    Test.add_func ("/tag-popover/search", test_search_filters_rows);
    Test.add_func ("/tag-popover/create-dialog", test_create_dialog_validation_and_create);
    return Test.run ();
}
