// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // The transport gives us an immutable JSON array. Decode a large account
    // response away from the main loop, then inspect current intent on return.
    internal class TimecodeBatch : BackgroundJob {
        private Json.Node body;
        private int uid;
        internal ServerTimecodeEntry[] items = {};
        internal bool valid = true;

        private HashTable<string, double?>? advances;
        internal ServerTimecodeEntry[] behind = {};

        internal TimecodeBatch (Json.Node body, int uid, HashTable<string, double?>? advances = null) {
            this.body = body;
            this.uid = uid;
            this.advances = advances;
        }

        internal async void decode (Cancellable? cancel) throws Error {
            if (body.get_array ().get_length () >= 512) {
                yield run (cancel);
            } else {
                compute (cancel);
            }
        }

        private static bool json_number (Json.Node node, out double value) {
            value = 0.0;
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

        // Numeric timestamps pass through; ISO-8601 strings are parsed;
        // anything else degrades to 0.0 (local-wins) instead of throwing.
        private static double coerce_timestamp (Json.Node node) {
            double numeric;
            if (json_number (node, out numeric)) {
                return numeric;
            }
            if (node.get_node_type () == Json.NodeType.VALUE &&
                node.get_value_type () == typeof (string)) {
                GLib.DateTime? parsed = new GLib.DateTime.from_iso8601 (
                    node.get_string ().replace ("Z", "+00:00"), null);
                if (parsed != null) {
                    return (double) parsed.to_unix () + parsed.get_microsecond () / 1000000.0;
                }
            }
            return 0.0;
        }

        // Accepts [episode_id, time, is_watched, updated_at?] tuples and
        // object aliases episode_id/release_episode_id/id. Malformed entries
        // are reported (partial failure) without discarding the valid ones.
        protected override void compute (Cancellable? cancel) throws Error {
            var rows = body.get_array ();
            var seen = new HashTable<string, bool> (str_hash, str_equal);
            for (uint i = 0; i < rows.get_length (); i++) {
                if (cancel != null && i % 256 == 0) {
                    cancel.set_error_if_cancelled ();
                }
                var element = rows.get_element (i);
                ServerTimecodeEntry item;
                if (element.get_node_type () == Json.NodeType.ARRAY) {
                    var array = element.get_array ();
                    double time = 0.0;
                    if (array.get_length () < 3 ||
                        array.get_element (0).get_node_type () != Json.NodeType.VALUE ||
                        array.get_element (0).get_value_type () != typeof (string) ||
                        array.get_element (0).get_string ().strip ().length == 0 ||
                        !json_number (array.get_element (1), out time) || !time.is_finite () || time < 0 ||
                        array.get_element (2).get_node_type () != Json.NodeType.VALUE ||
                        array.get_element (2).get_value_type () != typeof (bool)) {
                        valid = false;
                        continue;
                    }
                    double updated = 0.0;
                    if (array.get_length () >= 4 &&
                        array.get_element (3).get_node_type () != Json.NodeType.NULL) {
                        updated = coerce_timestamp (array.get_element (3));
                    }
                    item = new ServerTimecodeEntry (
                        array.get_element (0).get_string (), time,
                        array.get_element (2).get_boolean (), updated);
                } else if (element.get_node_type () == Json.NodeType.OBJECT) {
                    var object = element.get_object ();
                    // A mixed-owner reply cannot safely establish even a
                    // partial baseline. Reject it before applying any rows.
                    if (object.has_member ("user_id") &&
                        (!JsonUtils.has_type (object, "user_id", typeof (int64)) ||
                         object.get_int_member ("user_id") != uid)) {
                        throw new ApiError.DECODE ("Timecode owner mismatch");
                    }
                    string episode_id = "";
                    string[] aliases = {"episode_id", "release_episode_id", "id"};
                    foreach (var alias in aliases) {
                        if (object.has_member (alias) &&
                            object.get_member (alias).get_node_type () == Json.NodeType.VALUE &&
                            object.get_member (alias).get_value_type () == typeof (string) &&
                            object.get_string_member (alias).length > 0) {
                            episode_id = object.get_string_member (alias);
                            break;
                        }
                    }
                    if (episode_id.strip ().length == 0) {
                        valid = false;
                        continue;
                    }
                    double time = 0.0;
                    if (!object.has_member ("time") || !json_number (object.get_member ("time"), out time) ||
                        time < 0 || !time.is_finite () || !JsonUtils.has_type (object, "is_watched", typeof (bool))) {
                        valid = false;
                        continue;
                    }
                    bool watched = object.get_boolean_member ("is_watched");
                    double updated = 0.0;
                    if (object.has_member ("updated_at") &&
                        object.get_member ("updated_at").get_node_type () != Json.NodeType.NULL) {
                        updated = coerce_timestamp (object.get_member ("updated_at"));
                    }
                    item = new ServerTimecodeEntry (episode_id, time, watched, updated);
                } else {
                    valid = false;
                    continue;
                }
                if (seen.contains (item.episode_id)) {
                    throw new ApiError.DECODE ("Ambiguous episode progress");
                }
                seen[item.episode_id] = true;
                // A preflight is not a full pull. Isolate other episodes
                // and leave a prior receipt intact while sending a later
                // advance within the service's silent-skip window.
                if (advances != null) {
                    double? desired = advances.lookup (item.episode_id);
                    if (desired == null) {
                        continue;
                    }
                    if (!item.is_watched && item.time < desired) {
                        behind += item;
                        continue;
                    }
                }
                items += item;
            }
        }
    }
}
