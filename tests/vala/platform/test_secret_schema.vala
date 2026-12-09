// SPDX-License-Identifier: GPL-3.0-or-later

private void test_default_schema_and_lookup_attributes () {
    var store = new Kitsune.SecretTokenStore ();

    assert (store.schema.name == "org.freedesktop.Secret.Generic");
    assert (Secret.SchemaFlags.DONT_MATCH_NAME in store.schema.flags);
    var attributes = store.lookup_attributes ();
    try {
        Secret.attributes_validate (store.schema, attributes);
    } catch (Error error) {
        assert_not_reached ();
    }
    assert (attributes.size () == 2);
    assert (attributes.lookup ("service") == "net.armatik.Kitsune");
    assert (attributes.lookup ("username") == "session");
    assert (!attributes.contains ("application"));
}

private void test_save_metadata_matches_python_keyring () {
    var store = new Kitsune.SecretTokenStore ("temporary-service", "temporary-user");

    var attributes = store.save_attributes ();
    assert (attributes.size () == 3);
    assert (attributes.lookup ("service") == "temporary-service");
    assert (attributes.lookup ("username") == "temporary-user");
    assert (attributes.lookup ("application") == "Python keyring library");
    try {
        Secret.attributes_validate (store.schema, attributes);
    } catch (Error error) {
        assert_not_reached ();
    }
    assert (store.item_label () == "Password for 'temporary-user' on 'temporary-service'");

    var lookup_attributes = store.lookup_attributes ();
    assert (lookup_attributes.size () == 2);
    assert (lookup_attributes.lookup ("service") == "temporary-service");
    assert (lookup_attributes.lookup ("username") == "temporary-user");
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/secret-token-store/schema-and-lookup", test_default_schema_and_lookup_attributes);
    Test.add_func ("/secret-token-store/python-keyring-save-metadata", test_save_metadata_matches_python_keyring);
    return Test.run ();
}
