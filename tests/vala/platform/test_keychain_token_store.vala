// SPDX-License-Identifier: GPL-3.0-or-later
// Linux-side validation of the Keychain token store contract seam: default
// service/account match the Python keyring contract, and the fake backend
// roundtrip behaves like SecItem (upsert save, null load when missing,
// idempotent clear). The real Security.framework roundtrip is only verifiable
// on macOS and remains a platform gate.

public class FakeKeychain : Object {
    private HashTable<string, string> items;

    public FakeKeychain () {
        items = new HashTable<string, string> (str_hash, str_equal);
    }

    public int load (string service, string account, out string? token) {
        var key = "%s\x1f%s".printf (service, account);
        token = items.lookup (key);
        return token == null ? -2 : 0;
    }

    public int save (string service, string account, string token) {
        items.replace ("%s\x1f%s".printf (service, account), token);
        return 0;
    }

    public int delete (string service, string account) {
        items.remove ("%s\x1f%s".printf (service, account));
        return 0;
    }
}

private void test_default_service_and_account_match_python_contract () {
    var store = new Kitsune.KeychainTokenStore ();
    assert (store.service_name () == "net.armatik.Kitsune");
    assert (store.account_name () == "session");

    var devel = new Kitsune.KeychainTokenStore ("net.armatik.Kitsune.Devel", "session");
    assert (devel.service_name () == "net.armatik.Kitsune.Devel");
    assert (devel.account_name () == "session");
}

private void test_fake_backend_roundtrip () {
    var keychain = new FakeKeychain ();

    string? token = null;
    assert (keychain.load ("net.armatik.Kitsune", "session", out token) == -2);
    assert (token == null);

    assert (keychain.save ("net.armatik.Kitsune", "session", "tok-1") == 0);
    assert (keychain.load ("net.armatik.Kitsune", "session", out token) == 0);
    assert (token == "tok-1");

    // Save upserts over an existing item.
    assert (keychain.save ("net.armatik.Kitsune", "session", "tok-2") == 0);
    assert (keychain.load ("net.armatik.Kitsune", "session", out token) == 0);
    assert (token == "tok-2");

    // Clear removes the item and is idempotent.
    assert (keychain.delete ("net.armatik.Kitsune", "session") == 0);
    assert (keychain.load ("net.armatik.Kitsune", "session", out token) == -2);
    assert (keychain.delete ("net.armatik.Kitsune", "session") == 0);

    // Accounts are isolated.
    assert (keychain.save ("net.armatik.Kitsune", "other", "x") == 0);
    assert (keychain.load ("net.armatik.Kitsune", "session", out token) == -2);
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/keychain-token-store/python-contract",
                   test_default_service_and_account_match_python_contract);
    Test.add_func ("/keychain-token-store/fake-backend-roundtrip",
                   test_fake_backend_roundtrip);
    return Test.run ();
}
