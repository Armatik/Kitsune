// SPDX-License-Identifier: GPL-3.0-or-later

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

private bool has_label (Gtk.Widget root, string text) {
    var label = root as Gtk.Label;
    if (label != null && label.get_label () == text) {
        return true;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        if (has_label (child, text)) {
            return true;
        }
    }
    return false;
}

private Kitsune.Tag make_tag (string id, string name, string icon_type, string icon_value,
                              bool builtin, int[] releases) {
    return new Kitsune.Tag (id, name, icon_type, icon_value, builtin, 0, releases);
}

private void test_builtin_card_hides_delete_and_shows_count () {
    var tag = make_tag ("favorites", "Favorites", "emoji", "⭐", true, new int[] {1, 2});
    var card = new Kitsune.TagCard (tag);
    assert (has_label (card, "Favorites"));
    assert (has_label (card, "2"));
    var delete_button = find_descendant (card, typeof (Gtk.Button)) as Gtk.Button;
    assert (delete_button != null && !delete_button.visible);
    // Emoji icon and blurred backdrop label both carry the emoji.
    assert (has_label (card, "⭐"));
}

private void test_custom_card_emits_delete_requested () {
    var tag = make_tag ("abcd1234", "My tag", "color", "blue", false, new int[0]);
    var card = new Kitsune.TagCard (tag);
    assert (has_label (card, "My tag"));
    var delete_button = find_descendant (card, typeof (Gtk.Button)) as Gtk.Button;
    assert (delete_button != null && delete_button.visible);
    Kitsune.Tag? deleted = null;
    card.delete_requested.connect ((t) => { deleted = t; });
    delete_button.clicked ();
    assert (deleted != null && deleted.id == "abcd1234");
}

private void test_symbolic_and_color_icons_render () {
    var symbolic = make_tag ("watching", "Watching", "symbolic",
        "net.armatik.Kitsune.starred-symbolic", true, new int[0]);
    var card = new Kitsune.TagCard (symbolic);
    assert (find_descendant (card, typeof (Gtk.Image)) != null);

    var color = make_tag ("abcd1234", "Blue tag", "color", "blue", false, new int[0]);
    var color_card = new Kitsune.TagCard (color);
    assert (find_descendant (color_card, typeof (Gtk.Box)) != null);
    assert (Kitsune.TagStyle.color_hex ("blue") == "#3584e4");
    assert (Kitsune.TagStyle.color_hex ("unknown") == "#6e7781");
    assert (Kitsune.TagStyle.display_name (symbolic) == "Watching");
    assert (Kitsune.TagStyle.collection_name ("watched") == "Watched");
}

public int main (string[] args) {
    Test.init (ref args);
    GLib.Log.set_always_fatal (0);
    Gtk.init ();
    Adw.init ();
    Kitsune.ValaApplication.register_resources ();
    Test.add_func ("/tag-card/builtin", test_builtin_card_hides_delete_and_shows_count);
    Test.add_func ("/tag-card/custom-delete", test_custom_card_emits_delete_requested);
    Test.add_func ("/tag-card/icons", test_symbolic_and_color_icons_render);
    return Test.run ();
}
