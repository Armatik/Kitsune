// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // Successful JSON mutations return the resulting list in the same
    // format as the IDs endpoint. A 2xx alone cannot acknowledge a change
    // when the response still shows the previous membership.
    internal class MembershipResponse : Object {
        internal static int[] favorites (Json.Node body) throws ApiError {
            if (body.get_node_type () != Json.NodeType.ARRAY) {
                throw new ApiError.DECODE ("Expected favorite ID array");
            }
            int[] ids = {};
            foreach (var element in body.get_array ().get_elements ()) {
                if (element.get_node_type () != Json.NodeType.VALUE ||
                    element.get_value_type () != typeof (int64)) {
                    throw new ApiError.DECODE ("Invalid favorite ID");
                }
                if (element.get_int () <= 0 || element.get_int () > int.MAX) {
                    throw new ApiError.DECODE ("Favorite ID out of range");
                }
                ids += (int) element.get_int ();
            }
            return ids;
        }

        internal static CollectionEntry[] collections (Json.Node body) throws ApiError {
            if (body.get_node_type () != Json.NodeType.ARRAY) {
                throw new ApiError.DECODE ("Expected collection array");
            }
            CollectionEntry[] entries = {};
            foreach (var element in body.get_array ().get_elements ()) {
                var entry = new CollectionEntry ();
                if (element.get_node_type () == Json.NodeType.OBJECT) {
                    var object = element.get_object ();
                    if (!JsonUtils.has_type (object, "release_id", typeof (int64)) ||
                        !JsonUtils.has_type (object, "type_of_collection", typeof (string))) {
                        throw new ApiError.DECODE ("Invalid collection entry");
                    }
                    if (object.get_int_member ("release_id") <= 0 || object.get_int_member ("release_id") > int.MAX) {
                        throw new ApiError.DECODE ("Invalid collection release ID");
                    }
                    entry.release_id = (int) object.get_int_member ("release_id");
                    entry.type_of_collection = object.get_string_member ("type_of_collection");
                } else if (element.get_node_type () == Json.NodeType.ARRAY) {
                    var array = element.get_array ();
                    if (array.get_length () != 2) {
                        throw new ApiError.DECODE ("Invalid collection entry");
                    }
                    var id = array.get_element (0);
                    var type = array.get_element (1);
                    if (id.get_node_type () != Json.NodeType.VALUE ||
                        id.get_value_type () != typeof (int64) ||
                        type.get_node_type () != Json.NodeType.VALUE ||
                        type.get_value_type () != typeof (string)) {
                        throw new ApiError.DECODE ("Invalid collection entry");
                    }
                    if (id.get_int () <= 0 || id.get_int () > int.MAX) {
                        throw new ApiError.DECODE ("Invalid collection release ID");
                    }
                    entry.release_id = (int) id.get_int ();
                    entry.type_of_collection = type.get_string ();
                } else {
                    throw new ApiError.DECODE ("Invalid collection entry");
                }
                entries += entry;
            }
            return entries;
        }

        internal static Json.Object collection_map (CollectionEntry[] entries, out bool unsupported) throws ApiError {
            unsupported = false;
            var map = new Json.Object ();
            var seen = new HashTable<int, string> (direct_hash, direct_equal);
            foreach (var entry in entries) {
                var previous = seen.lookup (entry.release_id);
                if (previous != null) {
                    if (previous != entry.type_of_collection) {
                        throw new ApiError.DECODE ("Ambiguous collection snapshot");
                    }
                    continue;
                }
                seen[entry.release_id] = entry.type_of_collection;
                string? tag = CollectionRegistry.tag_for_type (entry.type_of_collection);
                if (tag == null) {
                    unsupported = true;
                    continue;
                }
                map.set_string_member (entry.release_id.to_string (), tag);
            }
            return map;
        }

        private static bool has_snapshot (ApiResponse response) throws ApiError {
            // Keep compatibility with services returning Created or No Content.
            if (response.body == null && (response.status == 201 || response.status == 204)) {
                return false;
            }
            if (response.body == null || (response.status != 200 && response.status != 201)) {
                throw new ApiError.DECODE ("Incomplete membership receipt");
            }
            return true;
        }

        internal static void check_favorites (ApiResponse response, int[] release_ids,
                                              bool added) throws ApiError {
            if (!has_snapshot (response)) {
                return;
            }
            var present = new GenericSet<int> (direct_hash, direct_equal);
            foreach (int id in favorites (response.body)) {
                present.add (id);
            }
            foreach (int id in release_ids) {
                if (present.contains (id) != added) {
                    throw new ApiError.DECODE ("Favorite change not confirmed");
                }
            }
        }

        internal static Json.Object? check_collections (ApiResponse response, int[] release_ids,
                                                        string? destination) throws ApiError {
            if (!has_snapshot (response)) {
                return null;
            }
            bool unsupported;
            var map = collection_map (collections (response.body), out unsupported);
            string? expected = destination == null ? "" : CollectionRegistry.tag_for_type (destination);
            if (unsupported || expected == null) {
                throw new ApiError.DECODE ("Unknown collection status");
            }
            foreach (int id in release_ids) {
                if (JsonUtils.string_member (map, id.to_string ()) != expected) {
                    throw new ApiError.DECODE ("Collection change not confirmed");
                }
            }
            return map;
        }
    }
}
