// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public enum StorageStatus {
        MISSING,
        READY,
        MIGRATED,
        UNKNOWN_VERSION,
        CORRUPT,
        IO_ERROR
    }

    internal class StorageJson : Object {
        internal static Json.Node deep_copy (Json.Node source) {
            var generator = new Json.Generator ();
            generator.set_root (source);
            size_t length;
            var data = generator.to_data (out length);
            var parser = new Json.Parser ();
            try {
                parser.load_from_data (data);
            } catch (GLib.Error error) {
                assert_not_reached ();
            }
            return parser.get_root ().copy ();
        }

        internal static bool number_member (Json.Object object, string name, out double value) {
            value = 0.0;
            if (!object.has_member (name)) {
                return false;
            }
            var node = object.get_member (name);
            if (node.get_node_type () != Json.NodeType.VALUE) {
                return false;
            }
            if (node.get_value_type () == typeof (double)) {
                value = object.get_double_member (name);
                return true;
            }
            if (node.get_value_type () == typeof (int64)) {
                value = (double) object.get_int_member (name);
                return true;
            }
            return false;
        }

        internal static bool integer_member (Json.Object object, string name, out int value) {
            double number;
            value = 0;
            if (!number_member (object, name, out number) || !number.is_finite () ||
                number < int.MIN || number > int.MAX) {
                return false;
            }
            value = (int) number;
            return number == (double) value;
        }
    }
}
