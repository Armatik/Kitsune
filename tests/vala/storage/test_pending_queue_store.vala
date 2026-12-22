// SPDX-License-Identifier: GPL-3.0-or-later

private Kitsune.PendingQueueLoadResult load_queue (string directory) {
    return Kitsune.PendingQueueStore.load (StoreTest.data_file (directory, "pending_ops.json"));
}

private void assert_fixture_operations (Kitsune.PendingQueueSnapshot snapshot) {
    var operations = snapshot.get_operations ();
    assert (operations.length == 2);
    assert (operations[0].id == "op-save-timecode-1");
    assert (operations[0].operation == "save_timecode");
    assert (operations[0].release_id == 42);
    assert (operations[0].user_id == 7);
    assert (operations[0].created_at == 1700000000.5);
    assert (operations[0].attempt_count == 2);
    assert (operations[0].next_retry_at == 1700000030.5);
    assert (operations[0].last_error == "temporary network error");
    var payload = operations[0].payload.get_object ();
    assert (payload.has_member ("episode_id"));
    assert (payload.get_string_member ("episode_id") == "episode-42-1");
    assert (payload.get_double_member ("time") == 120.5);
    assert (!payload.get_boolean_member ("is_watched"));

    assert (operations[1].id == "op-future-1");
    assert (operations[1].operation == "future_operation");
    assert (operations[1].release_id == 43);
    assert (operations[1].user_id == 7);
    assert (operations[1].created_at == 1700000001.5);
    assert (operations[1].attempt_count == 0);
    assert (operations[1].next_retry_at == 0.0);
    assert (operations[1].last_error == null);
    assert (operations[1].payload.get_object ().has_member ("future_field"));
    assert (operations[1].payload.get_object ().get_string_member ("future_field") == "preserve me");
}

private void test_pending_queue_missing () {
    var directory = StoreTest.make_directory ();
    var result = load_queue (directory);

    assert (result.status == Kitsune.StorageStatus.MISSING);
    assert (result.snapshot != null);
    assert (result.snapshot.size == 0);
    assert (result.can_write);
    assert (!result.sync_blocked);
    assert (result.warning == null);

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_pending_queue_fifo_and_all_fields_survive_roundtrip () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "pending_ops.json");
    StoreTest.copy_fixture ("pending-ops-v1.json", target);

    var result = load_queue (directory);
    assert (result.status == Kitsune.StorageStatus.READY);
    assert_fixture_operations (result.snapshot);

    try {
        new Kitsune.PendingQueueStore (target).save (result.snapshot);
        assert_fixture_operations (load_queue (directory).snapshot);
        var root = StoreTest.parse_file (target).get_object ();
        var operations = root.get_array_member ("ops");
        assert (root.get_int_member ("version") == 1);
        assert (operations.get_length () == 2);
        assert (operations.get_object_element (0).has_member ("id"));
        assert (operations.get_object_element (1).has_member ("id"));
        assert (operations.get_object_element (0).get_string_member ("id") == "op-save-timecode-1");
        assert (operations.get_object_element (1).get_string_member ("id") == "op-future-1");
        assert (operations.get_object_element (1).get_object_member ("payload").has_member ("future_field"));
        assert (operations.get_object_element (1).get_object_member ("payload").get_string_member ("future_field") == "preserve me");
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_pending_queue_preserves_unknown_operation_fields () {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "pending_ops.json");
    StoreTest.copy_fixture ("pending-ops-v1.json", target);
    var contents = StoreTest.read_file (target);
    contents = contents.replace ("\"future_field\": \"preserve me\"", "\"future_field\": \"preserve me\"");
    contents = contents.replace ("\"created_at\": 1700000001.5", "\"future_op_field\": {\"nested\": true},\n      \"created_at\": 1700000001.5");
    StoreTest.write_file (target, contents);

    var result = load_queue (directory);
    try {
        new Kitsune.PendingQueueStore (target).save (result.snapshot);
        var operation = load_queue (directory).snapshot.get_operations ()[1];
        assert (operation.extra_fields.get_object ().get_object_member ("future_op_field").get_boolean_member ("nested"));
    } catch (GLib.Error error) {
        GLib.Test.fail_printf ("%s", error.message);
    }

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_pending_queue_payload_is_deep_copied () {
    var directory = StoreTest.make_directory ();
    StoreTest.copy_fixture ("pending-ops-v1.json", StoreTest.data_file (directory, "pending_ops.json"));
    var snapshot = load_queue (directory).snapshot;

    var operations = snapshot.get_operations ();
    operations[0].payload.get_object ().set_string_member ("episode_id", "mutated");
    operations[1].payload.get_object ().set_string_member ("future_field", "mutated");

    assert (snapshot.get_operations ()[0].payload.get_object ().get_string_member ("episode_id") == "episode-42-1");
    assert (snapshot.get_operations ()[1].payload.get_object ().get_string_member ("future_field") == "preserve me");

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void assert_out_of_range_integer_is_corrupt (string field, string number) {
    var directory = StoreTest.make_directory ();
    var target = StoreTest.data_file (directory, "pending_ops.json");
    var contents = """
{"version":1,"ops":[{"id":"op","op":"save_timecode","release_id":42,"user_id":7,"payload":{},"created_at":1.0,"attempt_count":0,"next_retry_at":0.0,"last_error":null}]}
""";
    StoreTest.write_file (target, contents.replace ("\"%s\":42".printf (field), "\"%s\":%s".printf (field, number))
        .replace ("\"%s\":7".printf (field), "\"%s\":%s".printf (field, number))
        .replace ("\"%s\":0".printf (field), "\"%s\":%s".printf (field, number)));

    var result = Kitsune.PendingQueueStore.load (target);
    assert (result.status == Kitsune.StorageStatus.CORRUPT);
    assert (result.sync_blocked);
    assert (!target.query_exists ());
    assert (StoreTest.children_with_prefix (directory, "pending_ops.json.corrupt-").length == 1);

    StoreTest.remove_tree (GLib.File.new_for_path (directory));
}

private void test_pending_queue_invalid_edit_revision () {
    foreach (var value in new string[] {"null", "0.5", "0.0", "true", "-1", "2147483648", "\"0\""}) {
        var directory = StoreTest.make_directory ();
        var target = StoreTest.data_file (directory, "pending_ops.json");
        var raw = """{"version":1,"ops":[{"id":"op","op":"save_timecode","release_id":42,"user_id":7,
            "payload":{"episode_id":"ep","time":10,"is_watched":false,"edit_revision":%s},
            "created_at":1,"attempt_count":0,"next_retry_at":0,"last_error":null}]}""".printf (value);
        StoreTest.write_file (target, raw);
        var result = Kitsune.PendingQueueStore.load (target);
        assert (result.status == Kitsune.StorageStatus.CORRUPT && result.sync_blocked);
        assert (StoreTest.children_with_prefix (directory, "pending_ops.json.corrupt-").length == 1);
        StoreTest.remove_tree (GLib.File.new_for_path (directory));
    }
}

private void test_pending_queue_rejects_out_of_range_integers_before_cast () {
    assert_out_of_range_integer_is_corrupt ("release_id", "2147483648");
    assert_out_of_range_integer_is_corrupt ("user_id", "-2147483649");
    assert_out_of_range_integer_is_corrupt ("attempt_count", "1e300");
}

private void test_nested_payloads_and_snapshot_are_detached () {
    try {
        var parser = new Json.Parser ();
        parser.load_from_data ("""{"array":[{"int":11,"string":"ok","bool":true,"float":0.5,"null":null}]}""");
        var data = parser.get_root ();
        var op = new Kitsune.PendingOperation ("id", "future", 42, 7, data, 1000, 0, 0, null, data);
        var input = new Kitsune.PendingOperationInput ("future", 42, data);
        Kitsune.PendingOperation[] source = {op};
        var snapshot = new Kitsune.PendingQueueSnapshot (source);
        source[0] = new Kitsune.PendingOperation ("other", "future", 4, 5, data, 20);
        var detached = snapshot.get_operations ();
        detached[0] = source[0];
        assert (snapshot.get_operations ()[0].id == "id");
        Json.Node[] values = {data, op.payload, op.extra_fields, input.payload};
        foreach (var value in values) {
            var object = value.get_object ().get_array_member ("array").get_object_element (0);
            object.get_member ("int").set_int (22);
            object.get_member ("string").set_string ("changed");
            object.set_boolean_member ("bool", false);
            object.set_double_member ("float", 0.1);
            object.remove_member ("null");
        }
        var expected = new Json.Parser ();
        expected.load_from_data ("""{"array":[{"int":11,"string":"ok","bool":true,"float":0.5,"null":null}]}""");
        assert (op.payload.equal (expected.get_root ()));
        assert (op.extra_fields.equal (expected.get_root ()));
        assert (input.payload.equal (expected.get_root ()));
    } catch (GLib.Error error) {
        Test.fail_printf ("%s", error.message);
    }
}

public int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/pending-queue/invalid-edit-revision", test_pending_queue_invalid_edit_revision);
    Test.add_func ("/pending-queue/missing", test_pending_queue_missing);
    Test.add_func ("/pending-queue/fifo-all-fields", test_pending_queue_fifo_and_all_fields_survive_roundtrip);
    Test.add_func ("/pending-queue/unknown-operation-fields", test_pending_queue_preserves_unknown_operation_fields);
    Test.add_func ("/pending-queue/payload-deep-copy", test_pending_queue_payload_is_deep_copied);
    Test.add_func ("/pending-queue/out-of-range-integers", test_pending_queue_rejects_out_of_range_integers_before_cast);
    Test.add_func ("/pending-queue/nested-detached", test_nested_payloads_and_snapshot_are_detached);
    return Test.run ();
}
