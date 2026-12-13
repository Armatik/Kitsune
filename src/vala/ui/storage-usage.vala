// SPDX-License-Identifier: GPL-3.0-or-later

// Pure usage/count/byte helpers for the native Preferences storage rows.
// Everything here reads existing on-disk state through the same paths the
// stores use; nothing in this file changes persistent behavior.

namespace Kitsune {
    public class StorageUsage : Object {
        // Upstream 1.0.0 ui/__init__.py format_size: B under 1 KiB, then
        // one-decimal KB/MB/GB.
        public static string format_bytes (int64 bytes) {
            if (bytes < 1024) {
                return _("%ld B").printf ((long) bytes);
            }
            if (bytes < 1024 * 1024) {
                return _("%s KB").printf (format_decimal (bytes / 1024.0));
            }
            if (bytes < 1024 * 1024 * 1024) {
                return _("%s MB").printf (format_decimal (bytes / (1024.0 * 1024.0)));
            }
            return _("%s GB").printf (format_decimal (bytes / (1024.0 * 1024.0 * 1024.0)));
        }

        // Locale-independent one-decimal formatting: GLib.Double.format uses
        // the C locale, unlike printf which follows the process locale.
        private static string format_decimal (double value) {
            char buf[64];
            value.format (buf, "%.1f");
            return (string) buf;
        }

        public static string format_usage (int count, int64 bytes) {
            return "%d — %s".printf (count, format_bytes (bytes));
        }

        // Named derived-cache scopes, matching the upstream image_cache
        // categories (posters/previews) plus the library-derived caches.
        public enum CacheScope {
            POSTERS,
            PREVIEWS,
            RELEASES,
            SEARCH_INDEX
        }

        public static string scope_name (CacheScope scope) {
            switch (scope) {
                case CacheScope.POSTERS:
                    return "posters";
                case CacheScope.PREVIEWS:
                    return "previews";
                case CacheScope.RELEASES:
                    return "releases";
                case CacheScope.SEARCH_INDEX:
                    return "search-index";
                default:
                    assert_not_reached ();
            }
        }

        // The named cache directory for a scope under a cache root. The
        // root is the profile cache directory (e.g. .../kitsune-devel);
        // upstream image_cache uses <cache>/kitsune/<category> and the
        // library caches live under <cache>/releases and <cache>/index.json.
        public static GLib.File scope_directory (CacheScope scope, GLib.File cache_root) {
            switch (scope) {
                case CacheScope.POSTERS:
                    return cache_root.get_child ("posters");
                case CacheScope.PREVIEWS:
                    return cache_root.get_child ("previews");
                case CacheScope.RELEASES:
                    return cache_root.get_child ("releases");
                case CacheScope.SEARCH_INDEX:
                    return cache_root.get_child ("index.json");
                default:
                    assert_not_reached ();
            }
        }

        public static int file_count (GLib.File directory) {
            int count = 0;
            foreach_file (directory, (file, info) => { count++; });
            return count;
        }

        public static int64 directory_size (GLib.File directory) {
            int64 total = 0;
            foreach_file (directory, (file, info) => {
                total += (int64) info.get_size ();
            });
            return total;
        }

        public static int64 file_size (GLib.File file) {
            try {
                return (int64) file.query_info (GLib.FileAttribute.STANDARD_SIZE,
                    GLib.FileQueryInfoFlags.NONE).get_size ();
            } catch (GLib.Error error) {
                return 0;
            }
        }

        // Delete only regular files directly inside the named cache
        // directory; never recursive, never user data. Returns false when
        // enumeration or a delete fails; a missing directory is a no-op
        // success.
        public static bool clear_directory (GLib.File directory) {
            GLib.File[] files = {};
            bool ok = foreach_file (directory, (file, info) => { files += file; });
            if (!ok) {
                return false;
            }
            foreach (var file in files) {
                try {
                    file.delete ();
                } catch (GLib.Error error) {
                    return false;
                }
            }
            return true;
        }

        public delegate void FileVisitor (GLib.File file, GLib.FileInfo info);

        // Returns false on enumeration failure or when the path is not a
        // directory (GLib yields an empty enumerator for regular files);
        // a missing directory is not an error and yields true with no visits.
        private static bool foreach_file (GLib.File directory, FileVisitor visitor) {
            try {
                var info = directory.query_info (GLib.FileAttribute.STANDARD_TYPE,
                    GLib.FileQueryInfoFlags.NONE);
                if (info.get_file_type () != GLib.FileType.DIRECTORY) {
                    return false;
                }
            } catch (GLib.Error error) {
                if (!(error is GLib.IOError.NOT_FOUND)) {
                    return false;
                }
            }
            try {
                var enumerator = directory.enumerate_children (
                    GLib.FileAttribute.STANDARD_NAME + "," +
                    GLib.FileAttribute.STANDARD_TYPE + "," +
                    GLib.FileAttribute.STANDARD_SIZE,
                    GLib.FileQueryInfoFlags.NONE);
                GLib.FileInfo info;
                while ((info = enumerator.next_file ()) != null) {
                    if (info.get_file_type () != GLib.FileType.REGULAR) {
                        continue;
                    }
                    visitor (directory.get_child (info.get_name ()), info);
                }
            } catch (GLib.Error error) {
                if (!(error is GLib.IOError.NOT_FOUND)) {
                    return false;
                }
            }
            return true;
        }

        // Upstream 1.0.0 preferences rows, in display order.
        public static string poster_usage (GLib.File cache_root) {
            var directory = scope_directory (CacheScope.POSTERS, cache_root);
            return format_usage (file_count (directory), directory_size (directory));
        }

        public static string preview_usage (GLib.File cache_root) {
            var directory = scope_directory (CacheScope.PREVIEWS, cache_root);
            return format_usage (file_count (directory), directory_size (directory));
        }

        public static string release_usage (ReleaseCache cache) {
            return format_usage (cache.get_count (), cache.get_size ());
        }

        public static string search_index_usage (SearchIndex index) {
            return format_usage (index.get_count (), index.get_size ());
        }

        public static string watch_usage (GLib.File positions_file) {
            var positions = new WatchPositions (positions_file);
            var snapshot = positions.snapshot ();
            return format_usage (snapshot == null ? 0 : snapshot.size,
                file_size (positions_file));
        }

        public static string tags_usage (GLib.File tags_file) {
            var state = TagsStore.load (tags_file);
            return format_usage (state.snapshot == null ? 0 : state.snapshot.size,
                file_size (tags_file));
        }
    }
}
