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

public int main (string[] args) {
    if (args.length != 3) {
        stderr.printf ("Usage: %s inspect|migrate-positions|roundtrip-queue|migrate-tags|roundtrip-tags|roundtrip-index|mutate-positions|mutate-library|roundtrip-scan|recover-tags|recover-positions|recover-index PROFILE_DIR\n", args[0]);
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
        } else if (args[1] == "roundtrip-scan") {
            roundtrip_scan (directory);
        } else if (args[1] == "recover-tags") {
            recover_tags (directory);
        } else if (args[1] == "recover-positions") {
            recover_positions (directory);
        } else if (args[1] == "recover-index") {
            recover_index (directory);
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
