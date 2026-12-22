// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // The local fields from_collection and attempted_collections travel
    // with an operation in the v1 queue. The API sees only the target.
    internal class CollectionIntent : Object {
        private static string? known_status (string? value) {
            if (value == null) {
                return null;
            }
            string canonical = value.ascii_up ();
            return CollectionRegistry.find_by_type (canonical) == null ? null : canonical;
        }

        private static string[] attempts (Json.Object data) {
            string[] attempted = {};
            var history = JsonUtils.array_member (data, "attempted_collections");
            if (history != null) {
                foreach (var item in history.get_elements ()) {
                    if (item.get_node_type () == Json.NodeType.VALUE && item.get_value_type () == typeof (string)) {
                        string? status = known_status (item.get_string ());
                        if (status != null && !(status in attempted)) {
                            attempted += status;
                        }
                    }
                }
            }
            return attempted;
        }

        internal static bool automatic (PendingOperation op) {
            return op.operation == "add_collection" && JsonUtils.bool_member (op.read_payload ().get_object (), "automatic");
        }

        internal static bool requires_check (PendingOperation op) {
            return op.operation == "remove_collection" || automatic (op);
        }

        // A DELETE targets the status that was removed. An automatic
        // transition can only advance its original source. Both may follow
        // a real POST whose result was lost.
        internal static bool applies_to (PendingOperation op, string remote) {
            unowned var data = op.read_payload ().get_object ();
            if (remote == "") {
                return automatic (op) && !data.has_member ("from_collection");
            }
            string? type = CollectionRegistry.type_for_tag (remote);
            if (type == null) {
                return false;
            }
            if (type == known_status (JsonUtils.nullable_string_member (data, "collection_type"))) {
                return op.operation == "remove_collection";
            }
            return type == known_status (JsonUtils.nullable_string_member (data, "from_collection")) ||
                type in attempts (data);
        }

        // A DELETE removes any status. Retain the original server value
        // and the bounded set of POSTs whose outcome is still uncertain.
        // Never promote unsent local moves to possible server statuses.
        internal static bool carry (PendingOperation previous, Json.Node next, bool include_attempt) {
            unowned var source = previous.read_payload ();
            string? type = known_status (JsonUtils.nullable_string_member (source.get_object (), "collection_type"));
            string? original = known_status (JsonUtils.nullable_string_member (source.get_object (), "from_collection"));
            if (original == null && previous.operation == "remove_collection") {
                original = type;
            }
            var data = next.get_object ();
            if (original != null) {
                data.set_string_member ("from_collection", original);
            } else if (data.has_member ("from_collection")) {
                data.remove_member ("from_collection");
            }
            string[] attempted = attempts (source.get_object ());
            if (previous.operation == "add_collection" && include_attempt &&
                type != null && !(type in attempted)) {
                attempted += type;
            }
            if (attempted.length > 0) {
                var values = new Json.Array ();
                foreach (string value in attempted) {
                    values.add_string_element (value);
                }
                data.set_array_member ("attempted_collections", values);
            } else if (data.has_member ("attempted_collections")) {
                data.remove_member ("attempted_collections");
            }
            return original != null || attempted.length > 0;
        }

        internal enum Outcome {
            CONFIRMED,
            REJECTED,
            UNCERTAIN
        }

        // A successor is saved while the original request is in flight.
        // Narrow its possible sources atomically with the receipt. A
        // rejected POST cannot introduce a new source for a later DELETE.
        internal static PendingOperation after_request (PendingOperation op, PendingOperation sent,
                                                        Outcome result) {
            var payload = op.payload;
            if (result == Outcome.CONFIRMED) {
                var data = payload.get_object ();
                if (data.has_member ("attempted_collections")) {
                    data.remove_member ("attempted_collections");
                }
                if (sent.operation == "add_collection") {
                    string type = JsonUtils.string_member (sent.read_payload ().get_object (), "collection_type");
                    data.set_string_member ("from_collection", type);
                } else if (data.has_member ("from_collection")) {
                    data.remove_member ("from_collection");
                }
            } else {
                carry (sent, payload, result == Outcome.UNCERTAIN);
            }
            return new PendingOperation.take (op.id, op.operation, op.release_id, op.user_id,
                (owned) payload, op.created_at, op.attempt_count, op.next_retry_at, op.last_error, op.extra_fields);
        }
    }
}
