// SPDX-License-Identifier: GPL-3.0-or-later

private void run_bounded (MainLoop loop) throws Error {
    var expired = false;
    var timeout = Timeout.add_seconds (10, () => {
        expired = true;
        loop.quit ();
        return Source.REMOVE;
    });
    loop.run ();
    if (expired) {
        throw new IOError.TIMED_OUT ("native test operation timed out");
    }
    Source.remove (timeout);
}

private string? load_sync (Kitsune.TokenStore store) throws Error {
    string? result = null;
    Error? operation_error = null;
    var loop = new MainLoop ();
    store.load.begin ((object, async_result) => {
        try {
            result = store.load.end (async_result);
        } catch (Error error) {
            operation_error = error;
        }
        loop.quit ();
    });
    run_bounded (loop);
    if (operation_error != null) {
        throw operation_error;
    }
    return result;
}

private void save_sync (Kitsune.TokenStore store, string token) throws Error {
    Error? operation_error = null;
    var loop = new MainLoop ();
    store.save.begin (token, (object, async_result) => {
        try {
            store.save.end (async_result);
        } catch (Error error) {
            operation_error = error;
        }
        loop.quit ();
    });
    run_bounded (loop);
    if (operation_error != null) {
        throw operation_error;
    }
}

private void clear_sync (Kitsune.TokenStore store) throws Error {
    Error? operation_error = null;
    var loop = new MainLoop ();
    store.clear.begin ((object, async_result) => {
        try {
            store.clear.end (async_result);
        } catch (Error error) {
            operation_error = error;
        }
        loop.quit ();
    });
    run_bounded (loop);
    if (operation_error != null) {
        throw operation_error;
    }
}

private bool python_command (string helper,
                             string mode,
                             string service,
                             string input,
                             out string details) throws Error {
    string[] arguments = {
        "python3", helper, mode, service, Kitsune.SecretTokenStore.DEFAULT_USERNAME
    };
    var process = new Subprocess.newv (arguments,
                                       SubprocessFlags.STDIN_PIPE |
                                       SubprocessFlags.STDOUT_PIPE |
                                       SubprocessFlags.STDERR_PIPE);
    string standard_output;
    string standard_error;
    process.communicate_utf8 (input, null, out standard_output, out standard_error);
    details = standard_error;
    return process.get_if_exited () && process.get_exit_status () == 0 && standard_output == "";
}

// Reproduce a keyring containing a Python item and an earlier native item
// for the same account, alongside records belonging to other callers.
private void test_existing_items (Kitsune.SecretTokenStore store) throws Error {
    var service = Secret.Service.get_sync (Secret.ServiceFlags.OPEN_SESSION);
    var collection = Secret.Collection.for_alias_sync (service, Secret.COLLECTION_DEFAULT,
        Secret.CollectionFlags.NONE);
    if (collection == null) {
        throw new IOError.FAILED ("Missing test collection");
    }
    var previous = new Secret.Value ("old", -1, "text/plain");
    var neighbors = new GenericArray<Secret.Item> ();
    try {
        foreach (var key in new string[] {"service", "username", "application"}) {
            var attrs = store.save_attributes ();
            attrs[key] += ".other";
            neighbors.add (Secret.Item.create_sync (collection, store.schema, attrs, "Test neighbor",
                previous, Secret.ItemCreateFlags.NONE));
        }
        var session = Secret.Collection.for_alias_sync (service, Secret.COLLECTION_SESSION,
            Secret.CollectionFlags.NONE);
        if (session != null && session.get_object_path () != collection.get_object_path ()) {
            neighbors.add (Secret.Item.create_sync (session, store.schema, store.save_attributes (),
                "Test session item", previous, Secret.ItemCreateFlags.NONE));
        }
        if (load_sync (store) != null) {
            throw new IOError.FAILED ("Loaded an unrelated item");
        }
        Secret.Item.create_sync (collection, null, store.lookup_attributes (), "Test legacy item",
            previous, Secret.ItemCreateFlags.NONE);
        if (load_sync (store) != "old") {
            throw new IOError.FAILED ("Could not read a legacy item");
        }
        save_sync (store, "updated");
        if (load_sync (store) != "updated") {
            throw new IOError.FAILED ("Could not update a legacy item");
        }
        clear_sync (store);
        Secret.Item.create_sync (collection, null, store.save_attributes (), "Test Python item",
            previous, Secret.ItemCreateFlags.NONE);
        Secret.Item.create_sync (collection, store.schema, store.save_attributes (), "Test native item",
            new Secret.Value ("other", -1, "text/plain"), Secret.ItemCreateFlags.NONE);
        try {
            load_sync (store);
            throw new IOError.FAILED ("Restored an ambiguous account");
        } catch (Kitsune.TokenStoreError.BACKEND error) {
            // An explicit successful login can reconcile these items.
        }
        save_sync (store, "updated");
        var saved = collection.search_sync (store.schema, store.save_attributes (), Secret.SearchFlags.ALL);
        if (saved.length () != 1 || load_sync (store) != "updated") {
            throw new IOError.FAILED ("Replacement left ambiguous credentials");
        }
        clear_sync (store);
        if (load_sync (store) != null) {
            throw new IOError.FAILED ("Cleanup left a matching item");
        }
        foreach (var item in neighbors) {
            item.load_secret_sync ();
            if (item.get_secret ().get_text () != "old") {
                throw new IOError.FAILED ("Modified an unrelated item");
            }
        }
    } finally {
        foreach (var item in neighbors) {
            try {
                item.delete_sync ();
            } catch (Error error) {
                Test.fail_printf ("Test neighbor cleanup failed");
            }
        }
    }
}

private void test_python_vala_interoperability () {
    if (Environment.get_variable ("KITSUNE_SECRET_SERVICE_TEST") != "1") {
        Test.skip ("set KITSUNE_SECRET_SERVICE_TEST=1 to use the real Secret Service");
        return;
    }

    var helper = Environment.get_variable ("KITSUNE_SECRET_TEST_HELPER");
    assert (helper != null);
    var service = Environment.get_variable ("KITSUNE_SECRET_TEST_SERVICE");
    if (service == null) {
        service = "net.armatik.Kitsune.Test." + Uuid.string_random ();
    }
    assert (service.has_prefix ("net.armatik.Kitsune.Test."));
    var store = new Kitsune.SecretTokenStore (service);
    var succeeded = true;
    var failure = "";

    try {
        if (!python_command (helper, "clear", service, "", out failure)) {
            succeeded = false;
        }
        if (succeeded && load_sync (store) != null) {
            succeeded = false;
            failure = "temporary service was not initially empty";
        }
        if (succeeded && !python_command (helper, "save", service, "python-to-vala", out failure)) {
            succeeded = false;
        }
        if (succeeded && load_sync (store) != "python-to-vala") {
            succeeded = false;
            failure = "Vala could not read the Python value";
        }
        if (succeeded) {
            save_sync (store, "vala-to-python");
        }
        if (succeeded && !python_command (helper, "expect-value", service, "vala-to-python", out failure)) {
            succeeded = false;
        }
        if (succeeded) {
            clear_sync (store);
        }
        if (succeeded && !python_command (helper, "expect-absent", service, "", out failure)) {
            succeeded = false;
        }
        if (succeeded) {
            test_existing_items (store);
        }
        if (succeeded && !python_command (helper, "save", service, "python-delete", out failure)) {
            succeeded = false;
        }
        if (succeeded && !python_command (helper, "clear", service, "", out failure)) {
            succeeded = false;
        }
        if (succeeded && load_sync (store) != null) {
            succeeded = false;
            failure = "Vala observed a value after Python deletion";
        }
    } catch (Error error) {
        succeeded = false;
        failure = error.message;
    }

    try {
        clear_sync (store);
    } catch (Error error) {
        succeeded = false;
        failure = "Vala cleanup failed: " + error.message;
    }
    try {
        string cleanup_details;
        if (!python_command (helper, "clear", service, "", out cleanup_details)) {
            succeeded = false;
            failure = "Python cleanup failed: " + cleanup_details;
        }
    } catch (Error error) {
        succeeded = false;
        failure = "Python cleanup failed: " + error.message;
    }

    if (!succeeded) {
        Test.fail_printf ("%s", failure);
    }
}

private void test_file_backend () {
    var path = Environment.get_variable ("SECRET_FILE_TEST_PATH");
    assert (path != null && !FileUtils.test (path, FileTest.EXISTS));
    assert (Environment.get_variable ("SECRET_FILE_TEST_PASSWORD") != null);
    var store = new Kitsune.SecretTokenStore ("net.armatik.Kitsune.Test." + Uuid.string_random ());
    try {
        // Seed an existing vault through the original libsecret password API.
        assert (Secret.password_storev_sync (store.schema, store.save_attributes (), Secret.COLLECTION_DEFAULT,
            store.item_label (), "initial", null));
        assert (FileUtils.test (path, FileTest.IS_REGULAR));
        assert (load_sync (store) == "initial");
        save_sync (store, "updated");
        assert (Secret.password_lookupv_sync (store.schema, store.lookup_attributes (), null) == "updated");
        clear_sync (store);
        assert (Secret.password_lookupv_sync (store.schema, store.lookup_attributes (), null) == null);
    } catch (Error error) {
        Test.fail_printf ("File backend round trip failed (%d)", error.code);
    }
}

public int main (string[] args) {
    if (Environment.get_variable ("KITSUNE_SECRET_TEST_CLEANUP_ONLY") == "1") {
        var service = Environment.get_variable ("KITSUNE_SECRET_TEST_SERVICE");
        if (service == null || !service.has_prefix ("net.armatik.Kitsune.Test.")) {
            return 1;
        }
        try {
            clear_sync (new Kitsune.SecretTokenStore (service));
            return 0;
        } catch (Error error) {
            return 1;
        }
    }

    Test.init (ref args);
    if (Environment.get_variable ("KITSUNE_SECRET_SERVICE_TEST") == "1" &&
        Environment.get_variable ("SECRET_BACKEND") == "file") {
        Test.add_func ("/secret-token-service/file-backend", test_file_backend);
    } else {
        Test.add_func ("/secret-token-service/python-vala-live", test_python_vala_interoperability);
    }
    return Test.run ();
}
