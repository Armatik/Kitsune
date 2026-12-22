// SPDX-License-Identifier: GPL-3.0-or-later

private async int main (string[] args) {
    bool history_only = args.length == 3 && args[2] == "--history-only";
    if ((args.length != 2 && !history_only) || args[1] != "--read-only") {
        stderr.printf ("Manual check only. See tests/vala/NET.md before using --read-only.\n");
        return 2;
    }
    // Never honor a base URL override, follow a redirect or accept a credential
    // on the command line. The selected build profile determines the service.
    var transport = new Kitsune.ApiTransport (Kitsune.ApiClient.BASE_URL, "contract-check");
    var contract = new AccountContract (transport);
    try {
        var store = new Kitsune.SecretTokenStore (Kitsune.ApplicationProfile.ID);
        transport.token = yield store.load ();
        if (transport.token == null || transport.token.length == 0) {
            stderr.printf ("No saved session for this profile.\n");
            return 77;
        }
        yield contract.inspect (history_only);
        var names = contract.results.get_keys ();
        names.sort (strcmp);
        foreach (var name in names) {
            stdout.printf ("%s=%s\n", name, contract.results[name].to_string ());
        }
        return 0;
    } catch (Kitsune.TokenStoreError error) {
        stderr.printf ("Secret Service unavailable.\n");
        return 77;
    } catch (Error error) {
        stderr.printf ("Check stopped at %s (last HTTP status %u).\n", contract.step, transport.last_http_status);
        return 1;
    } finally {
        transport.token = null;
        transport.close ();
    }
}
