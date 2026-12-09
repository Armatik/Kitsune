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

private void inspect_profile (GLib.File directory) {
    var positions = Kitsune.WatchPositionsStore.load (directory.get_child ("watch_positions.json"));
    var queue = Kitsune.PendingQueueStore.load (directory.get_child ("pending_ops.json"));
    var root = new Json.Object ();
    root.set_object_member ("positions", positions_state (positions));
    root.set_object_member ("queue", queue_state (queue));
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

public int main (string[] args) {
    if (args.length != 3) {
        stderr.printf ("Usage: %s inspect|migrate-positions|roundtrip-queue PROFILE_DIR\n", args[0]);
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
