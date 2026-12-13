// SPDX-License-Identifier: GPL-3.0-or-later
// macOS-only real Keychain gate: SecItem roundtrip through the real bridge
// against the login keychain, using an isolated test service/account so the
// stable Python contract item is never touched.

private void test_real_keychain_roundtrip () {
    var store = new Kitsune.KeychainTokenStore ("net.armatik.Kitsune.Test", "gate");
    var loop = new MainLoop ();
    string? token = null;
    bool failed = false;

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

    store.save.begin ("gate-token", (obj, res) => {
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
    assert (token == "gate-token");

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
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/keychain-real/roundtrip", test_real_keychain_roundtrip);
    return Test.run ();
}
