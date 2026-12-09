// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    internal class CorruptionQuarantine : Object {
        internal static bool exists (GLib.File target) {
            var parent = target.get_parent ();
            if (parent == null) {
                return false;
            }
            var prefix = target.get_basename () + ".corrupt-";
            try {
                var enumerator = parent.enumerate_children (
                    GLib.FileAttribute.STANDARD_NAME, GLib.FileQueryInfoFlags.NONE);
                GLib.FileInfo info;
                while ((info = enumerator.next_file ()) != null) {
                    if (info.get_name ().has_prefix (prefix)) {
                        return true;
                    }
                }
            } catch (GLib.Error error) {
                return false;
            }
            return false;
        }

        internal static GLib.File preserve (GLib.File target) throws GLib.Error {
            var parent = target.get_parent ();
            if (parent == null) {
                throw new GLib.IOError.FAILED ("Corrupt store has no parent directory");
            }
            var timestamp = new GLib.DateTime.now_utc ().format ("%Y%m%dT%H%M%SZ");
            var base_name = target.get_basename () + ".corrupt-" + timestamp;
            for (int collision = 0; ; collision++) {
                var suffix = collision == 0 ? "" : "-%d".printf (collision);
                var destination = parent.get_child (base_name + suffix);
                try {
                    target.move (destination, GLib.FileCopyFlags.NONE);
                    return destination;
                } catch (GLib.IOError error) {
                    if (error.code != GLib.IOError.EXISTS) {
                        throw error;
                    }
                }
            }
        }
    }
}
