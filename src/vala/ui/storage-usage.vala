// SPDX-License-Identifier: GPL-3.0-or-later

// Usage and cleanup of disposable files in the native Preferences storage rows.

namespace Kitsune {
    // Prepare disposable cache bytes on a worker. Publish by atomic rename on
    // the main context only after the owner rechecks its invalidation state.
    internal class CacheWrite : Object {
        private File destination;
        private File? staged;

        internal CacheWrite (File destination) {
            this.destination = destination;
        }

        internal void prepare (uint8[] bytes, Cancellable? cancel) throws Error {
            var directory = destination.get_parent ();
            if (!StorageUsage.usable_directory (directory)) {
                throw new IOError.NOT_DIRECTORY ("Invalid cache directory");
            }
            try {
                directory.make_directory_with_parents (cancel);
            } catch (IOError.EXISTS error) {
            }
            var part = directory.get_child ("." + Uuid.string_random () + ".part");
            var stream = part.create (FileCreateFlags.PRIVATE, cancel);
            staged = part;
            stream.write_all (bytes, null, cancel);
            stream.close (cancel);
        }

        internal void commit (Cancellable cancel) throws Error {
            if (staged == null || !StorageUsage.usable_directory (destination.get_parent ())) {
                return;
            }
            try {
                var info = destination.query_info (FileAttribute.STANDARD_TYPE,
                    FileQueryInfoFlags.NOFOLLOW_SYMLINKS, cancel);
                if (info.get_file_type () != FileType.REGULAR) {
                    return;
                }
            } catch (IOError.NOT_FOUND error) {
            }
            staged.move (destination, FileCopyFlags.OVERWRITE | FileCopyFlags.NO_FALLBACK_FOR_MOVE, cancel);
            staged = null;
        }

        internal void discard () {
            if (staged != null) {
                try {
                    staged.delete ();
                } catch (Error error) {
                }
            }
        }
    }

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

        public static int64 directory_size (GLib.File directory, Regex? names = null) {
            int64 total = 0;
            foreach_file (directory, (file, info) => {
                total += (int64) info.get_size ();
            }, names);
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
        public static bool clear_directory (GLib.File directory, Regex? names = null) {
            GLib.File[] files = {};
            bool ok = foreach_file (directory, (file, info) => { files += file; }, names);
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

        // Reject links even if they point to directories. Missing scopes are
        // valid empty caches.
        internal static bool usable_directory (File directory) {
            try {
                var info = directory.query_info (FileAttribute.STANDARD_TYPE,
                    FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
                return info.get_file_type () == FileType.DIRECTORY;
            } catch (Error error) {
                return error is IOError.NOT_FOUND;
            }
        }

        private static bool foreach_file (GLib.File directory, FileVisitor visitor, Regex? names = null) {
            if (!usable_directory (directory)) {
                return false;
            }
            try {
                var enumerator = directory.enumerate_children (
                    GLib.FileAttribute.STANDARD_NAME + "," +
                    GLib.FileAttribute.STANDARD_TYPE + "," +
                    GLib.FileAttribute.STANDARD_SIZE,
                    GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
                GLib.FileInfo info;
                while ((info = enumerator.next_file ()) != null) {
                    if (info.get_file_type () != GLib.FileType.REGULAR ||
                        (names != null && !names.match (info.get_name ()))) {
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

        internal static string image_usage (File directory) {
            int count = 0;
            int64 size = 0;
            foreach_file (directory, (file, info) => {
                count++;
                size += info.get_size ();
            }, ImageLoader.cache_names ());
            return format_usage (count, size);
        }

        public static string release_usage (ReleaseCache cache, File? cache_root = null) {
            // Public result pages consume space but do not represent individual releases.
            int64 pages = cache_root == null ? 0 : PublicReleaseCache.page_bytes (cache_root);
            return format_usage (cache.get_count (), cache.get_size () + pages);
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
