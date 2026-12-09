// SPDX-License-Identifier: GPL-3.0-or-later

private void test_collection_registry_has_exact_server_collections () {
    var collections = Kitsune.CollectionRegistry.all ();
    assert (collections.length == 5);

    string[] types = {"WATCHING", "WATCHED", "PLANNED", "POSTPONED", "ABANDONED"};
    string[] tags = {"watching", "watched", "planned", "postponed", "abandoned"};
    for (int index = 0; index < types.length; index++) {
        assert (collections[index].api_type == types[index]);
        assert (collections[index].tag_id == tags[index]);
        assert (Kitsune.CollectionRegistry.tag_for_type (types[index]) == tags[index]);
        assert (Kitsune.CollectionRegistry.type_for_tag (tags[index]) == types[index]);
        assert (Kitsune.CollectionRegistry.find_by_type (types[index]) == collections[index]);
        assert (Kitsune.CollectionRegistry.find_by_tag (tags[index]) == collections[index]);
    }
}

private void test_collection_registry_excludes_favorites_and_unknown_values () {
    assert (Kitsune.CollectionRegistry.find_by_type ("FAVORITES") == null);
    assert (Kitsune.CollectionRegistry.find_by_tag ("favorites") == null);
    assert (Kitsune.CollectionRegistry.tag_for_type ("FAVORITES") == null);
    assert (Kitsune.CollectionRegistry.type_for_tag ("favorites") == null);
    assert (Kitsune.CollectionRegistry.find_by_type ("UNKNOWN") == null);
    assert (Kitsune.CollectionRegistry.find_by_tag ("unknown") == null);
    assert (Kitsune.CollectionRegistry.tag_for_type ("") == null);
    assert (Kitsune.CollectionRegistry.type_for_tag ("") == null);
}

private void test_collection_registry_identity_is_shared () {
    var first = Kitsune.CollectionRegistry.all ();
    var second = Kitsune.CollectionRegistry.all ();
    for (int index = 0; index < first.length; index++) {
        assert (first[index] == second[index]);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/collection-registry/server-collections", test_collection_registry_has_exact_server_collections);
    Test.add_func ("/collection-registry/excludes-local-favorites", test_collection_registry_excludes_favorites_and_unknown_values);
    Test.add_func ("/collection-registry/shared-identity", test_collection_registry_identity_is_shared);
    return Test.run ();
}
