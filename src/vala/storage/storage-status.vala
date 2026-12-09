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
    }
}
