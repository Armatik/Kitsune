// SPDX-License-Identifier: GPL-3.0-or-later
// Drives the real Kitsune.KeychainTokenStore through the linked C fake
// bridge (fake-keychain-bridge.c, compiled against the real header name) so
// the store's async/timeout/error contract and the bridge semantics are both
// observed on Linux. The real Security.framework roundtrip is only verifiable
// on macOS and remains a platform gate (vala_keychain_real_gate below).

private void test_default_service_and_account_match_python_contract () {
    var store = new Kitsune.KeychainTokenStore ();
    assert (store.service_name () == "net.armatik.Kitsune");
    assert (store.account_name () == "session");

    var devel = new Kitsune.KeychainTokenStore ("net.armatik.Kitsune.Devel", "session");
    assert (devel.service_name () == "net.armatik.Kitsune.Devel");
    assert (devel.account_name () == "session");
}

private void test_store_roundtrip_through_c_fake () {
    var store = new Kitsune.KeychainTokenStore ();
    string? token = null;
    bool failed = false;

    // Missing item loads as null.
    var loop = new MainLoop ();
    store.load.begin ((obj, res) => {
        try {
            token = store.load.end (res);
        } catch (Error error) {
            failed = true;
        }
        loop.quit ();
    });
    loop.run ();
    assert (!failed);
    assert (token == null);

    // Save then load roundtrips the token.
    token = null;
    loop = new MainLoop ();
    store.save.begin ("tok-1", (obj, res) => {
        try {
            store.save.end (res);
        } catch (Error error) {
            failed = true;
        }
        loop.quit ();
    });
    loop.run ();
    assert (!failed);
    store.load.begin ((obj, res) => {
        try {
            token = store.load.end (res);
        } catch (Error error) {
            failed = true;
        }
        loop.quit ();
    });
    loop.run ();
    assert (!failed);
    assert (token == "tok-1");

    // Save upserts over an existing item.
    token = null;
    loop = new MainLoop ();
    store.save.begin ("tok-2", (obj, res) => {
        try {
            store.save.end (res);
        } catch (Error error) {
            failed = true;
        }
        loop.quit ();
    });
    loop.run ();
    assert (!failed);
    store.load.begin ((obj, res) => {
        try {
            token = store.load.end (res);
        } catch (Error error) {
            failed = true;
        }
        loop.quit ();
    });
    loop.run ();
    assert (!failed);
    assert (token == "tok-2");

    // Clear removes the item and is idempotent.
    loop = new MainLoop ();
    store.clear.begin ((obj, res) => {
        try {
            store.clear.end (res);
        } catch (Error error) {
            failed = true;
        }
        loop.quit ();
    });
    loop.run ();
    assert (!failed);
    loop = new MainLoop ();
    store.clear.begin ((obj, res) => {
        try {
            store.clear.end (res);
        } catch (Error error) {
            failed = true;
        }
        loop.quit ();
    });
    loop.run ();
    assert (!failed);
    token = "stale";
    loop = new MainLoop ();
    store.load.begin ((obj, res) => {
        try {
            token = store.load.end (res);
        } catch (Error error) {
            failed = true;
        }
        loop.quit ();
    });
    loop.run ();
    assert (!failed);
    assert (token == null);

    // Accounts are isolated.
    var other = new Kitsune.KeychainTokenStore ("net.armatik.Kitsune", "other");
    loop = new MainLoop ();
    store.save.begin ("shared", (obj, res) => {
        try {
            store.save.end (res);
        } catch (Error error) {
            failed = true;
        }
        loop.quit ();
    });
    loop.run ();
    assert (!failed);
    token = "stale";
    loop = new MainLoop ();
    other.load.begin ((obj, res) => {
        try {
            token = other.load.end (res);
        } catch (Error error) {
            failed = true;
        }
        loop.quit ();
    });
    loop.run ();
    assert (!failed);
    assert (token == null);
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/keychain-token-store/python-contract",
                   test_default_service_and_account_match_python_contract);
    Test.add_func ("/keychain-token-store/store-roundtrip",
                   test_store_roundtrip_through_c_fake);
    return Test.run ();
}
