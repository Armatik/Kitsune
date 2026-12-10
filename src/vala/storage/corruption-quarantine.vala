// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    internal class CorruptionQuarantine : Object {
        // Recovery may only write when no live file sits at the target. GLib's
        // query_info()/query_exists() do not surface a symlink's follow error
        // (a broken link and a link loop both report SYMBOLIC_LINK), so resolve
        // the link chain explicitly: a final NOT_FOUND means missing, any other
        // stat error propagates, and a loop is rejected before any write.
        internal static bool target_is_missing (GLib.File target) throws GLib.Error {
            var current = target;
            for (int hop = 0; hop < 40; hop++) {
                GLib.FileInfo info;
                try {
                    info = current.query_info (
                        GLib.FileAttribute.STANDARD_TYPE + "," + GLib.FileAttribute.STANDARD_SYMLINK_TARGET,
                        GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
                } catch (GLib.Error error) {
                    if (error is GLib.IOError && error.code == GLib.IOError.NOT_FOUND) {
                        return true;
                    }
                    throw error;
                }
                if (info.get_file_type () != GLib.FileType.SYMBOLIC_LINK) {
                    return false;
                }
                var link = info.get_symlink_target ();
                if (link == null || link.length == 0) {
                    throw new GLib.IOError.FAILED ("Symbolic link has no target");
                }
                var parent = current.get_parent ();
                if (parent == null) {
                    throw new GLib.IOError.FAILED ("Store path has no parent directory");
                }
                current = parent.resolve_relative_path (link);
            }
            throw new GLib.IOError.FAILED ("Too many levels of symbolic links");
        }

        internal static bool exists (GLib.File target) throws GLib.Error {
            var parent = target.get_parent ();
            if (parent == null) {
                throw new GLib.IOError.FAILED ("Store has no parent directory");
            }
            var prefix = target.get_basename () + ".corrupt-";
            var enumerator = parent.enumerate_children (
                GLib.FileAttribute.STANDARD_NAME, GLib.FileQueryInfoFlags.NONE);
            GLib.FileInfo info;
            while ((info = enumerator.next_file ()) != null) {
                if (info.get_name ().has_prefix (prefix)) {
                    return true;
                }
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
