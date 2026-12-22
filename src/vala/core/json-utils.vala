// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public errordomain CoreError {
        DECODE
    }

    internal class JsonUtils : Object {
        // Accept exactly one document. The permissive parser can accept two
        // adjacent documents and abort when retrieving an immutable root.
        // Seal only after parsing and validating the complete value.
        internal static Json.Node parse_document (uint8[] data, bool immutable = false) throws Error {
            if (data.length == 0 || !((string) data).validate (data.length)) {
                throw new CoreError.DECODE ("Missing or invalid UTF-8 data");
            }
            var parser = new Json.Parser ();
            Json.Node? root;
            if (parser.get_class ().find_property ("strict") != null) {
                // JSON-GLib 1.10 exposes this setting before the Vala binding.
                parser.set ("strict", true);
                parser.load_from_data ((string) data, data.length);
                root = parser.steal_root ();
            } else {
                // Earlier versions enforce element boundaries inside arrays.
                var framed = new ByteArray.sized (data.length + 2);
                framed.append ("[".data);
                framed.append (data);
                framed.append ("]".data);
                parser.load_from_data ((string) framed.data, framed.len);
                var outer = parser.get_root ();
                if (outer == null || outer.get_node_type () != Json.NodeType.ARRAY ||
                    outer.get_array ().get_length () != 1) {
                    throw new CoreError.DECODE ("Expected one JSON document");
                }
                root = outer.get_array ().get_element (0).copy ();
            }
            if (root == null) {
                throw new CoreError.DECODE ("Missing JSON value");
            }
            if (immutable) {
                root.seal ();
            }
            return (owned) root;
        }

        internal static unowned Json.Object require_object (Json.Node? root) throws CoreError {
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                throw new CoreError.DECODE ("Expected a JSON object");
            }
            return root.get_object ();
        }

        internal static unowned Json.Object? object_member (Json.Object object, string name) {
            if (!object.has_member (name)) {
                return null;
            }
            var node = object.get_member (name);
            if (node.get_node_type () != Json.NodeType.OBJECT) {
                return null;
            }
            return node.get_object ();
        }

        internal static unowned Json.Array? array_member (Json.Object object, string name) {
            if (!object.has_member (name)) {
                return null;
            }
            var node = object.get_member (name);
            if (node.get_node_type () != Json.NodeType.ARRAY) {
                return null;
            }
            return node.get_array ();
        }

        internal static bool has_type (Json.Object object, string name, Type type) {
            if (!object.has_member (name)) {
                return false;
            }
            var node = object.get_member (name);
            return node.get_node_type () == Json.NodeType.VALUE && node.get_value_type () == type;
        }

        internal static string string_member (Json.Object object, string name, string fallback = "") {
            return has_type (object, name, typeof (string)) ? object.get_string_member (name) : fallback;
        }

        internal static string? nullable_string_member (Json.Object object, string name) {
            return has_type (object, name, typeof (string)) ? object.get_string_member (name) : null;
        }

        internal static int int_member (Json.Object object, string name, int fallback = 0) {
            return has_type (object, name, typeof (int64)) ? (int) object.get_int_member (name) : fallback;
        }

        internal static int? nullable_int_member (Json.Object object, string name) {
            if (!has_type (object, name, typeof (int64))) {
                return null;
            }
            return (int) object.get_int_member (name);
        }

        internal static double double_member (Json.Object object, string name, double fallback = 0.0) {
            if (!object.has_member (name)) {
                return fallback;
            }
            var node = object.get_member (name);
            if (node.get_node_type () != Json.NodeType.VALUE) {
                return fallback;
            }
            var type = node.get_value_type ();
            if (type == typeof (double)) {
                return object.get_double_member (name);
            }
            if (type == typeof (int64)) {
                return (double) object.get_int_member (name);
            }
            return fallback;
        }

        internal static double? nullable_double_member (Json.Object object, string name) {
            if (!object.has_member (name)) {
                return null;
            }
            var node = object.get_member (name);
            if (node.get_node_type () != Json.NodeType.VALUE) {
                return null;
            }
            var type = node.get_value_type ();
            if (type == typeof (double)) {
                return object.get_double_member (name);
            }
            if (type == typeof (int64)) {
                return (double) object.get_int_member (name);
            }
            return null;
        }

        internal static bool bool_member (Json.Object object, string name, bool fallback = false) {
            return has_type (object, name, typeof (bool)) ? object.get_boolean_member (name) : fallback;
        }

        internal static Json.Node node_from_object (Json.Object object) {
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (object);
            return node;
        }

        internal static void set_nullable_string (Json.Object object, string name, string? value) {
            if (value == null) {
                object.set_null_member (name);
            } else {
                object.set_string_member (name, value);
            }
        }

        internal static void set_nullable_int (Json.Object object, string name, int? value) {
            if (value == null) {
                object.set_null_member (name);
            } else {
                object.set_int_member (name, value);
            }
        }
    }
}
