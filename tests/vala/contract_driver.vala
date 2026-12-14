// SPDX-License-Identifier: GPL-3.0-or-later

private string status_name (Kitsune.StorageStatus status) {
    switch (status) {
    case Kitsune.StorageStatus.MISSING:
        return "missing";
    case Kitsune.StorageStatus.READY:
        return "ready";
    case Kitsune.StorageStatus.MIGRATED:
        return "migrated";
    case Kitsune.StorageStatus.UNKNOWN_VERSION:
        return "unknown-version";
    case Kitsune.StorageStatus.CORRUPT:
        return "corrupt";
    case Kitsune.StorageStatus.IO_ERROR:
        return "io-error";
    default:
        assert_not_reached ();
    }
}

private Json.Object positions_data (Kitsune.WatchPositionsSnapshot snapshot) {
    var root = new Json.Object ();
    root.set_int_member ("version", 2);
    var entries = new Json.Object ();
    foreach (var key in snapshot.keys) {
        var entry = snapshot.get_entry (key);
        var value = new Json.Object ();
        value.set_double_member ("pos", entry.position);
        if (entry.episode_id == null) {
            value.set_null_member ("episode_id");
        } else {
            value.set_string_member ("episode_id", entry.episode_id);
        }
        value.set_double_member ("updated_at", entry.updated_at);
        entries.set_object_member (key, value);
    }
    root.set_object_member ("entries", entries);
    if (snapshot.last_push_at != 0.0) {
        root.set_double_member ("last_push_at", snapshot.last_push_at);
    }
    return root;
}

private Json.Object queue_data (Kitsune.PendingQueueSnapshot snapshot) {
    var root = new Json.Object ();
    root.set_int_member ("version", 1);
    var operations = new Json.Array ();
    foreach (var operation in snapshot.get_operations ()) {
        var value = operation.extra_fields.get_object ();
        value.set_string_member ("id", operation.id);
        value.set_string_member ("op", operation.operation);
        value.set_int_member ("release_id", operation.release_id);
        value.set_int_member ("user_id", operation.user_id);
        value.set_member ("payload", operation.payload);
        value.set_double_member ("created_at", operation.created_at);
        value.set_int_member ("attempt_count", operation.attempt_count);
        value.set_double_member ("next_retry_at", operation.next_retry_at);
        if (operation.last_error == null) {
            value.set_null_member ("last_error");
        } else {
            value.set_string_member ("last_error", operation.last_error);
        }
        operations.add_object_element (value);
    }
    root.set_array_member ("ops", operations);
    return root;
}

private void set_common_fields (Json.Object object, Kitsune.StorageStatus status,
                                bool can_write, bool sync_blocked, string? warning) {
    object.set_string_member ("status", status_name (status));
    object.set_boolean_member ("can_write", can_write);
    object.set_boolean_member ("sync_blocked", sync_blocked);
    if (warning == null) {
        object.set_null_member ("warning");
    } else {
        object.set_string_member ("warning", warning);
    }
}

private Json.Object positions_state (Kitsune.WatchPositionsLoadResult result) {
    var object = new Json.Object ();
    set_common_fields (object, result.status, result.can_write, result.sync_blocked, result.warning);
    if (result.snapshot == null) {
        object.set_null_member ("data");
    } else {
        object.set_object_member ("data", positions_data (result.snapshot));
    }
    return object;
}

private Json.Object queue_state (Kitsune.PendingQueueLoadResult result) {
    var object = new Json.Object ();
    set_common_fields (object, result.status, result.can_write, result.sync_blocked, result.warning);
    if (result.snapshot == null) {
        object.set_null_member ("data");
    } else {
        object.set_object_member ("data", queue_data (result.snapshot));
    }
    return object;
}

private Json.Object tags_data (Kitsune.TagsSnapshot snapshot) {
    var root = snapshot.extra_fields.get_object ();
    var array = new Json.Array ();
    foreach (var tag in snapshot.get_tags ()) {
        var value = tag.extra_fields.get_object ();
        value.set_string_member ("id", tag.id);
        value.set_string_member ("name", tag.name);
        value.set_string_member ("icon_type", tag.icon_type);
        value.set_string_member ("icon_value", tag.icon_value);
        value.set_boolean_member ("builtin", tag.builtin);
        value.set_int_member ("order", tag.order);
        var releases = new Json.Array ();
        foreach (var release_id in tag.get_releases ()) {
            releases.add_int_element (release_id);
        }
        value.set_array_member ("releases", releases);
        if (tag.color != null) {
            value.set_string_member ("color", tag.color);
        }
        array.add_object_element (value);
    }
    root.set_array_member ("tags", array);
    return root;
}

private Json.Object tags_state (Kitsune.TagsLoadResult result) {
    var object = new Json.Object ();
    set_common_fields (object, result.status, result.can_write, result.sync_blocked, result.warning);
    if (result.snapshot == null) {
        object.set_null_member ("data");
    } else {
        object.set_object_member ("data", tags_data (result.snapshot));
    }
    return object;
}

private Json.Object index_data (Kitsune.EpisodeIndexSnapshot snapshot) {
    var root = new Json.Object ();
    root.set_int_member ("version", 1);
    var index = new Json.Object ();
    foreach (var key in snapshot.keys) {
        var entry = snapshot.get_entry (key);
        var value = new Json.Object ();
        value.set_int_member ("release_id", entry.release_id);
        value.set_double_member ("ordinal", entry.ordinal);
        index.set_object_member (key, value);
    }
    root.set_object_member ("index", index);
    return root;
}

private Json.Object index_state (Kitsune.EpisodeIndexLoadResult result) {
    var object = new Json.Object ();
    set_common_fields (object, result.status, result.can_write, result.sync_blocked, result.warning);
    if (result.snapshot == null) {
        object.set_null_member ("data");
    } else {
        object.set_object_member ("data", index_data (result.snapshot));
    }
    return object;
}

private void inspect_profile (GLib.File directory) {
    var positions = Kitsune.WatchPositionsStore.load (directory.get_child ("watch_positions.json"));
    var queue = Kitsune.PendingQueueStore.load (directory.get_child ("pending_ops.json"));
    var root = new Json.Object ();
    root.set_object_member ("positions", positions_state (positions));
    root.set_object_member ("queue", queue_state (queue));
    var tags = Kitsune.TagsStore.load (directory.get_child ("tags.json"));
    var index = Kitsune.EpisodeIndexStore.load (directory.get_child ("episode_index.json"));
    var scan = new Kitsune.AutoScanStore (directory.get_child ("auto_collections.json"));
    root.set_object_member ("tags", tags_state (tags));
    root.set_object_member ("index", index_state (index));
    var scan_object = new Json.Object ();
    scan_object.set_double_member ("last_scan", scan.get_last_scan_time ());
    root.set_object_member ("scan", scan_object);
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (root);
    var generator = new Json.Generator ();
    generator.set_root (node);
    size_t length;
    var data = generator.to_data (out length);
    stdout.write (data.data[0:length]);
    stdout.putc ('\n');
}

private void migrate_positions (GLib.File directory) throws GLib.Error {
    var target = directory.get_child ("watch_positions.json");
    var result = Kitsune.WatchPositionsStore.load (target);
    if (!result.can_write) {
        throw new GLib.IOError.PERMISSION_DENIED (
            result.warning ?? "Watch positions are read-only");
    }
    new Kitsune.WatchPositionsStore (target).save (result.snapshot);
}

private void roundtrip_queue (GLib.File directory) throws GLib.Error {
    var target = directory.get_child ("pending_ops.json");
    var result = Kitsune.PendingQueueStore.load (target);
    if (!result.can_write) {
        throw new GLib.IOError.PERMISSION_DENIED (
            result.warning ?? "Pending queue is read-only");
    }
    new Kitsune.PendingQueueStore (target).save (result.snapshot);
}

private void migrate_tags (GLib.File directory) throws GLib.Error {
    var target = directory.get_child ("tags.json");
    var result = Kitsune.TagsStore.load (target);
    if (!result.can_write) {
        throw new GLib.IOError.PERMISSION_DENIED (result.warning ?? "Tags are read-only");
    }
    new Kitsune.TagsStore (target).save (result.snapshot);
}

private void roundtrip_index (GLib.File directory) throws GLib.Error {
    var target = directory.get_child ("episode_index.json");
    var result = Kitsune.EpisodeIndexStore.load (target);
    if (!result.can_write) {
        throw new GLib.IOError.PERMISSION_DENIED (result.warning ?? "Episode index is read-only");
    }
    new Kitsune.EpisodeIndexStore (target).save (result.snapshot);
}

private void mutate_positions (GLib.File directory) throws GLib.Error {
    var service = new Kitsune.WatchPositions (directory.get_child ("watch_positions.json"));
    service.save_position (42, 2.5, 240.25, "episode-42-2");
    service.mark_completed (42, 3.0, "episode-42-3");
    var marks = new Kitsune.EpisodeMark[] {
        new Kitsune.EpisodeMark (4.0, "episode-42-4"),
        new Kitsune.EpisodeMark (5.0, "episode-42-5"),
        new Kitsune.EpisodeMark (6.0, "episode-42-6")
    };
    service.mark_completed_many (42, marks);
    service.remove_positions (42, new double[] {5.0});
}

private void roundtrip_scan (GLib.File directory) throws GLib.Error {
    var store = new Kitsune.AutoScanStore (directory.get_child ("auto_collections.json"));
    store.record_scan_time (store.get_last_scan_time ());
}

private void recover_tags (GLib.File directory) throws GLib.Error {
    new Kitsune.TagsStore (directory.get_child ("tags.json")).recover_empty ();
}

private void recover_positions (GLib.File directory) throws GLib.Error {
    new Kitsune.WatchPositions (directory.get_child ("watch_positions.json")).recover_fresh ();
}

private void recover_index (GLib.File directory) throws GLib.Error {
    new Kitsune.EpisodeIndexStore (directory.get_child ("episode_index.json")).recover_empty ();
}

private void mutate_library (GLib.File directory) throws GLib.Error {
    var paths = Kitsune.StoragePaths.for_profile (
        directory.get_parent ().get_path (),
        GLib.Environment.get_user_cache_dir (),
        directory.get_basename ());
    var library = new Kitsune.Library (paths);
    if (!library.toggle_favorite (42)) {
        throw new GLib.IOError.FAILED ("favorite toggle failed");
    }
    if (!library.set_membership ("watching", 42, true)) {
        throw new GLib.IOError.FAILED ("watching membership failed");
    }
    var tag = library.create_tag ("Driver tag", "emoji", "🦊");
    if (tag == null) {
        throw new GLib.IOError.FAILED ("tag creation failed");
    }
    if (!library.set_membership (tag.id, 42, true)) {
        throw new GLib.IOError.FAILED ("custom tag membership failed");
    }
    if (!library.delete_tag (tag.id)) {
        throw new GLib.IOError.FAILED ("tag deletion failed");
    }
    var parser = new Json.Parser ();
    parser.load_from_data (
        "{\"id\":42,\"episodes_total\":2,\"is_ongoing\":false," +
        "\"episodes\":[{\"id\":\"e1\",\"ordinal\":1.0},{\"id\":\"e2\",\"ordinal\":2.0}]}");
    var release = new Kitsune.Release.from_json (parser.get_root ());
    if (!library.mark_all_watched (release)) {
        throw new GLib.IOError.FAILED ("mark-all failed");
    }
    if (!library.unmark_all (release)) {
        throw new GLib.IOError.FAILED ("unmark-all failed");
    }
}

private class DriverTokenStore : Object, Kitsune.TokenStore {
    public string? value = null;
    private GLib.File? backing_file;

    public DriverTokenStore (GLib.File? backing_file = null) {
        this.backing_file = backing_file;
    }

    public async string? load () throws Kitsune.TokenStoreError {
        if (backing_file != null) {
            try {
                string contents;
                GLib.FileUtils.get_contents (backing_file.get_path (), out contents);
                value = contents.strip ();
            } catch (GLib.Error error) {
                throw new Kitsune.TokenStoreError.BACKEND (error.message);
            }
        }
        return value;
    }

    public async void save (string token) throws Kitsune.TokenStoreError {
        value = token;
        if (backing_file != null) {
            try {
                GLib.FileUtils.set_contents (backing_file.get_path (), token);
            } catch (GLib.Error error) {
                throw new Kitsune.TokenStoreError.BACKEND (error.message);
            }
        }
    }

    public async void clear () throws Kitsune.TokenStoreError {
        value = null;
        if (backing_file != null && backing_file.query_exists ()) {
            try {
                backing_file.delete ();
            } catch (GLib.Error error) {
                throw new Kitsune.TokenStoreError.BACKEND (error.message);
            }
        }
    }
}

private Json.Node empty_payload () {
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (new Json.Object ());
    return node;
}

private Json.Node collection_payload (string collection_type) {
    var object = new Json.Object ();
    object.set_string_member ("collection_type", collection_type);
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (object);
    return node;
}

private Json.Node timecode_payload (string episode_id, double time, bool is_watched) {
    var object = new Json.Object ();
    object.set_string_member ("episode_id", episode_id);
    object.set_double_member ("time", time);
    object.set_boolean_member ("is_watched", is_watched);
    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (object);
    return node;
}

private void mutate_queue (GLib.File directory) throws GLib.Error {
    var queue = new Kitsune.PendingQueue (directory.get_child ("pending_ops.json"));
    if (queue.sync_blocked) {
        throw new GLib.IOError.PERMISSION_DENIED (
            "Pending queue is blocked pending explicit recovery");
    }
    queue.enqueue ("save_timecode", 42, 7, timecode_payload ("episode-42-1", 240.25, false));
    queue.enqueue ("add_favorite", 44, 7, empty_payload ());
    queue.enqueue ("add_collection", 45, 7, collection_payload ("watching"));
    queue.enqueue ("remove_collection", 46, 7, collection_payload ("planned"));
}

private void recover_queue (GLib.File directory) throws GLib.Error {
    var target = directory.get_child ("pending_ops.json");
    new Kitsune.PendingQueueStore (target).recover_empty ();
    // A PendingQueue constructed before recovery stays blocked: recreate it
    // before any reuse.
    var queue = new Kitsune.PendingQueue (target);
    if (queue.sync_blocked || queue.size != 0 || queue.peek_ready (0.0).length != 0) {
        throw new GLib.IOError.FAILED ("Recovered pending queue is not usable");
    }
}

private void print_device_id (GLib.File directory) {
    // Same production path as the app: SessionManager.initialize() with a
    // fake token store and an unreachable loopback transport performs no
    // network I/O and loads/creates the stable device file.
    var transport = new Kitsune.ApiTransport ("http://127.0.0.1:9/api/v1", "contract-driver");
    var client = new Kitsune.ApiClient (transport);
    var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
    var session = new Kitsune.SessionManager (client, new DriverTokenStore (),
        directory.get_child ("device_id"), settings);
    var loop = new GLib.MainLoop ();
    session.initialize.begin ((obj, res) => {
        session.initialize.end (res);
        loop.quit ();
    });
    loop.run ();
    stdout.printf ("%s\n", session.device_id);
    session.close ();
}

private bool fixture_number (Json.Object object, string name, out double value) {
    value = 0.0;
    if (!object.has_member (name)) {
        return false;
    }
    var node = object.get_member (name);
    if (node.get_node_type () != Json.NodeType.VALUE) {
        return false;
    }
    if (node.get_value_type () == typeof (double)) {
        value = node.get_double ();
        return true;
    }
    if (node.get_value_type () == typeof (int64)) {
        value = (double) node.get_int ();
        return true;
    }
    return false;
}

private void apply_server_timecodes (GLib.File directory, string fixture_path) throws GLib.Error {
    string contents;
    GLib.FileUtils.get_contents (fixture_path, out contents);
    var parser = new Json.Parser ();
    parser.load_from_data (contents);
    var root = parser.get_root ();
    if (root == null || root.get_node_type () != Json.NodeType.ARRAY) {
        throw new GLib.IOError.FAILED ("Timecode fixture must be a JSON array");
    }
    Kitsune.ServerTimecodeEntry[] items = {};
    foreach (var element in root.get_array ().get_elements ()) {
        if (element.get_node_type () != Json.NodeType.OBJECT) {
            throw new GLib.IOError.FAILED ("Timecode fixture entry must be an object");
        }
        var object = element.get_object ();
        double time = 0.0;
        double updated_at = 0.0;
        if (!object.has_member ("episode_id") ||
            object.get_member ("episode_id").get_value_type () != typeof (string) ||
            !fixture_number (object, "time", out time) ||
            !object.has_member ("is_watched") ||
            object.get_member ("is_watched").get_value_type () != typeof (bool) ||
            !fixture_number (object, "updated_at", out updated_at)) {
            throw new GLib.IOError.FAILED ("Malformed timecode fixture entry");
        }
        items += new Kitsune.ServerTimecodeEntry (
            object.get_string_member ("episode_id"), time,
            object.get_boolean_member ("is_watched"), updated_at);
    }
    var paths = Kitsune.StoragePaths.for_profile (
        directory.get_parent ().get_path (),
        GLib.Environment.get_user_cache_dir (),
        directory.get_basename ());
    var library = new Kitsune.Library (paths);
    var summary = library.apply_server_timecodes (items);
    stdout.printf ("{\"applied\":%d,\"skipped\":%d,\"unmapped\":%d,\"blocked\":%d}\n",
        summary.applied, summary.skipped, summary.unmapped, summary.blocked);
    if (summary.blocked > 0) {
        throw new GLib.IOError.PERMISSION_DENIED (
            "Server timecodes were blocked by read-only storage");
    }
}

private void clear_synced (GLib.File directory) throws GLib.Error {
    var paths = Kitsune.StoragePaths.for_profile (
        directory.get_parent ().get_path (),
        GLib.Environment.get_user_cache_dir (),
        directory.get_basename ());
    var library = new Kitsune.Library (paths);
    var queue = new Kitsune.PendingQueue (paths.data_dir.get_child ("pending_ops.json"));
    var transport = new Kitsune.ApiTransport ("http://127.0.0.1:9/api/v1", "contract-driver");
    var engine = new Kitsune.SyncEngine (new Kitsune.ApiClient (transport), library, queue);
    // The exact logout wiper sequence from SessionManager.logout.
    bool ok = engine.clear_queue_on_logout () && engine.wipe_local_synced ();
    engine.close ();
    if (!ok) {
        throw new GLib.IOError.FAILED ("Logout cleanup failed");
    }
}

private void mutate_settings () {
    var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
    settings.set_string ("preferred-quality", "480");
    settings.set_double ("volume", 0.35);
    settings.set_string ("release-page-style", "accent");
    settings.set_int ("accent-fade-duration", 3000);
    settings.set_boolean ("accent-mobile-enabled", true);
    settings.set_boolean ("accent-glass-effect", true);
    settings.set_int ("accent-color-points", 6);
    settings.set_boolean ("player-show-close-button", true);
    settings.set_boolean ("player-show-rotate-button", true);
    settings.set_boolean ("blur-unwatched-episodes", false);
    settings.set_boolean ("auto-collections-watch-events", false);
    settings.set_boolean ("auto-collections-idle-scan", false);
    settings.set_string ("tags-view-mode", "list");
    settings.set_string ("navbar-desktop", "[\"tags\",\"catalog\"]");
    settings.set_string ("navbar-mobile", "[\"genres\",\"catalog\"]");
    settings.set_boolean ("navbar-sync", false);
    settings.set_string ("navbar-sheet-style", "list");
    settings.set_string ("search-category-order", "[\"tags\",\"anime\"]");
    settings.set_boolean ("adult-warning-disabled", true);
    settings.sync ();
}

private void clear_preferences (GLib.File directory) throws GLib.Error {
    var loop = new GLib.MainLoop ();
    GLib.Error? failure = null;
    var server = new ApiTestServer ();
    var transport = new Kitsune.ApiTransport (server.base_url, "contract-driver");
    var client = new Kitsune.ApiClient (transport);
    var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
    var paths = Kitsune.StoragePaths.for_profile (
        directory.get_parent ().get_path (),
        GLib.Environment.get_user_cache_dir (),
        directory.get_basename ());
    var library = new Kitsune.Library (paths, null, settings);
    var queue = new Kitsune.PendingQueue (paths.data_dir.get_child ("pending_ops.json"));
    var sync = new Kitsune.SyncEngine (client, library, queue);
    library.writer = sync;
    var tokens = new DriverTokenStore (directory.get_child ("login_token"));
    var session = new Kitsune.SessionManager (client, tokens,
        directory.get_child ("device_id"), settings, sync);
    sync.set_session (session);
    sync.set_user_id (7);
    session.initialize.begin ((obj, res) => {
        try {
            session.initialize.end (res);
            session.validate_session.begin (null, (validate_obj, validate_res) => {
                try {
                    var profile = session.validate_session.end (validate_res);
                    if (profile == null || profile.id != 7 || !session.is_logged_in) {
                        throw new GLib.IOError.FAILED ("Fixture session was not authenticated as UID 7");
                    }
                    bool positions_ok = library.clear_all_positions ();
                    bool tags_ok = library.clear_all_tags ();
                    string token_contents;
                    GLib.FileUtils.get_contents (directory.get_child ("login_token").get_path (),
                        out token_contents);
                    if (!positions_ok || !tags_ok || !session.is_logged_in ||
                        token_contents != "login-token-sentinel\n") {
                        throw new GLib.IOError.FAILED ("Preferences cleanup failed");
                    }
                } catch (GLib.Error error) {
                    failure = error;
                }
                loop.quit ();
            });
        } catch (GLib.Error error) {
            failure = error;
            loop.quit ();
        }
    });
    loop.run ();
    session.close ();
    sync.close ();
    if (failure != null) {
        throw failure;
    }
}

private void player_session (GLib.File directory) throws GLib.Error {
    var loop = new GLib.MainLoop ();
    GLib.Error? failure = null;
    var server = new ApiTestServer ();
    var transport = new Kitsune.ApiTransport (server.base_url, "1.0.0");
    var client = new Kitsune.ApiClient (transport);
    var settings = new GLib.Settings (Kitsune.ApplicationProfile.ID);
    settings.set_boolean ("auto-collections-watch-events", false);
    var paths = Kitsune.StoragePaths.for_profile (
        directory.get_parent ().get_path (),
        GLib.Environment.get_user_cache_dir (),
        directory.get_basename ());
    var library = new Kitsune.Library (paths, null, settings);
    var queue = new Kitsune.PendingQueue (directory.get_child ("pending_ops.json"));
    var sync = new Kitsune.SyncEngine (client, library, queue);
    library.writer = sync;
    var tokens = new DriverTokenStore ();
    var session = new Kitsune.SessionManager (client, tokens,
        directory.get_child ("device_id"), settings, sync);
    sync.set_session (session);
    session.login_with_credentials.begin ("fox", "pw", null, (obj, res) => {
        try {
            session.login_with_credentials.end (res);
            library.save_position (42, 1.0, 240.25, "episode-42-1", null);
            library.mark_completed (42, 2.0, "episode-42-2", null);
            assert (library.save_position (42, 3.0, 10.0, "episode-42-3", null));
            assert (library.save_position (42, 3.0, 3.0, "episode-42-3", null));
            sync.flush_timecodes (42);
            var queued_ids = new Json.Array ();
            foreach (var op in queue.peek_ready (double.MAX)) {
                queued_ids.add_int_element (op.user_id);
            }
            sync.drain_quiescent.begin ((drain_obj, drain_res) => {
                try {
                    bool flushed = sync.drain_quiescent.end (drain_res);
                    if (!flushed) {
                        throw new GLib.IOError.FAILED ("timecode drain failed");
                    }
                    int posts = 0;
                    foreach (var request in server.requests) {
                        if (request == "POST /accounts/users/me/views/timecodes") { posts++; }
                    }
                    var parser = new Json.Parser ();
                    parser.load_from_data (server.request_body);
                    var summary = new Json.Object ();
                    summary.set_boolean_member ("authenticated",
                        session.is_logged_in && session.user != null && session.user.id == 7);
                    summary.set_string_member ("authorization", server.authorization);
                    summary.set_int_member ("timecode_posts", posts);
                    summary.set_array_member ("queued_user_ids", queued_ids);
                    summary.set_member ("timecode_batch", parser.get_root ().copy ());
                    summary.set_double_member ("last_push_at",
                        library.positions.snapshot ().last_push_at);
                    summary.set_int_member ("queue_size", sync.queue_size);
                    var root = new Json.Node (Json.NodeType.OBJECT);
                    root.set_object (summary);
                    var generator = new Json.Generator ();
                    generator.set_root (root);
                    stdout.printf ("%s\n", generator.to_data (null));
                } catch (GLib.Error error) {
                    failure = error;
                }
                loop.quit ();
            });
        } catch (GLib.Error error) {
            failure = error;
            loop.quit ();
        }
    });
    loop.run ();
    sync.close ();
    session.close ();
    if (failure != null) { throw failure; }
}

public int main (string[] args) {
    if (args.length != 3 && args.length != 4) {
        stderr.printf ("Usage: %s inspect|migrate-positions|roundtrip-queue|migrate-tags|roundtrip-tags|roundtrip-index|mutate-positions|mutate-library|mutate-settings|clear-preferences|roundtrip-scan|recover-tags|recover-positions|recover-index|mutate-queue|recover-queue|device-id|clear-synced|player-session PROFILE_DIR | apply-server-timecodes PROFILE_DIR FIXTURE\n", args[0]);
        return 2;
    }
    var directory = GLib.File.new_for_path (args[2]);
    try {
        if (args[1] == "inspect") {
            inspect_profile (directory);
        } else if (args[1] == "migrate-positions") {
            migrate_positions (directory);
        } else if (args[1] == "roundtrip-queue") {
            roundtrip_queue (directory);
        } else if (args[1] == "migrate-tags" || args[1] == "roundtrip-tags") {
            migrate_tags (directory);
        } else if (args[1] == "roundtrip-index") {
            roundtrip_index (directory);
        } else if (args[1] == "mutate-positions") {
            mutate_positions (directory);
        } else if (args[1] == "mutate-library") {
            mutate_library (directory);
        } else if (args[1] == "mutate-settings") {
            mutate_settings ();
        } else if (args[1] == "clear-preferences") {
            clear_preferences (directory);
        } else if (args[1] == "roundtrip-scan") {
            roundtrip_scan (directory);
        } else if (args[1] == "recover-tags") {
            recover_tags (directory);
        } else if (args[1] == "recover-positions") {
            recover_positions (directory);
        } else if (args[1] == "recover-index") {
            recover_index (directory);
        } else if (args[1] == "mutate-queue") {
            mutate_queue (directory);
        } else if (args[1] == "recover-queue") {
            recover_queue (directory);
        } else if (args[1] == "device-id") {
            print_device_id (directory);
        } else if (args[1] == "apply-server-timecodes") {
            if (args.length != 4) {
                stderr.printf ("apply-server-timecodes requires PROFILE_DIR FIXTURE\n");
                return 2;
            }
            apply_server_timecodes (directory, args[3]);
        } else if (args[1] == "clear-synced") {
            clear_synced (directory);
        } else if (args[1] == "player-session") {
            player_session (directory);
        } else {
            stderr.printf ("Unknown command: %s\n", args[1]);
            return 2;
        }
    } catch (GLib.Error error) {
        stderr.printf ("%s\n", error.message);
        return 1;
    }
    return 0;
}
