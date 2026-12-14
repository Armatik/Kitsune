// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class ImageLoader : Object {
        private const int MAX_MEMORY_CACHE = 300;
        private const int64 MAX_DOWNLOAD_SIZE = 30 * 1024 * 1024;
        private const size_t READ_BUFFER_BYTES = 64 * 1024;

        public GLib.File cache_root { get; construct; }

        private Soup.Session session;
        private GLib.HashTable<string, Gdk.Texture> memory;
        private GLib.GenericArray<string> lru;

        public ImageLoader (GLib.File cache_root, Soup.Session? session = null) {
            Object (cache_root: cache_root);
            this.session = session ?? new Soup.Session ();
        }

        construct {
            memory = new GLib.HashTable<string, Gdk.Texture> (GLib.str_hash, GLib.str_equal);
            lru = new GLib.GenericArray<string> ();
        }

        public async Gdk.Texture? load (string url) {
            return yield load_with (url, null);
        }

        public async Gdk.Texture? load_with (string url, GLib.Cancellable? cancellable = null) {
            string? resolved = MediaUrl.resolve (url);
            if (resolved == null) {
                return null;
            }
            if (cancellable != null && cancellable.is_cancelled ()) {
                return null;
            }

            Gdk.Texture? cached = memory.get (resolved);
            if (cached != null) {
                touch (resolved);
                return cached;
            }

            var file = cache_root.get_child (disk_name (resolved));
            if (file.query_exists (null)) {
                try {
                    var texture = Gdk.Texture.from_file (file);
                    remember (resolved, texture);
                    return texture;
                } catch (GLib.Error error) {
                    try {
                        file.delete (null);
                    } catch (GLib.Error remove_error) {
                    }
                }
            }

            var bytes = yield download (resolved, cancellable);
            if (bytes == null) {
                return null;
            }
            if (cancellable != null && cancellable.is_cancelled ()) {
                return null;
            }

            Gdk.Texture texture;
            try {
                texture = Gdk.Texture.from_bytes (bytes);
            } catch (GLib.Error error) {
                return null;
            }

            try {
                cache_root.make_directory_with_parents (null);
            } catch (GLib.Error error) {
            }
            try {
                file.replace_contents (bytes.get_data (), null, false,
                    GLib.FileCreateFlags.REPLACE_DESTINATION, null, null);
            } catch (GLib.Error error) {
            }

            remember (resolved, texture);
            return texture;
        }

        private async GLib.Bytes? download (string url, GLib.Cancellable? cancellable) {
            try {
                var message = new Soup.Message ("GET", url);
                var stream = yield session.send_async (message, GLib.Priority.DEFAULT, cancellable);
                uint status = message.get_status ();
                if (status < 200 || status >= 300) {
                    close_stream (stream);
                    return null;
                }

                int64 content_length = message.get_response_headers ().get_content_length ();
                if (content_length > MAX_DOWNLOAD_SIZE) {
                    close_stream (stream);
                    return null;
                }

                var raw = new GLib.ByteArray ();
                var buffer = new uint8[READ_BUFFER_BYTES];
                while (true) {
                    ssize_t count = yield stream.read_async (buffer, GLib.Priority.DEFAULT, cancellable);
                    if (count == 0) {
                        break;
                    }
                    if (raw.len + count > MAX_DOWNLOAD_SIZE) {
                        close_stream (stream);
                        return null;
                    }
                    raw.append (buffer[0:(int) count]);
                }
                close_stream (stream);
                return new GLib.Bytes (raw.data);
            } catch (GLib.Error error) {
                return null;
            }
        }

        private static void close_stream (GLib.InputStream stream) {
            try {
                stream.close (null);
            } catch (GLib.Error error) {
            }
        }

        private static string disk_name (string url) {
            string ext = ".jpg";
            try {
                var uri = GLib.Uri.parse (url, GLib.UriFlags.NONE);
                string basename = GLib.Path.get_basename (uri.get_path ());
                int dot = basename.last_index_of (".");
                if (dot > 0) {
                    string candidate = basename.substring (dot).down ();
                    if (candidate == ".jpg" || candidate == ".jpeg" || candidate == ".png" ||
                        candidate == ".webp" || candidate == ".avif") {
                        ext = candidate;
                    }
                }
            } catch (GLib.UriError error) {
            }
            string hash = GLib.Checksum.compute_for_string (GLib.ChecksumType.SHA256, url);
            return hash.substring (0, 16) + ext;
        }

        private void remember (string url, Gdk.Texture texture) {
            memory.set (url, texture);
            touch (url);
            while (lru.length > MAX_MEMORY_CACHE) {
                string oldest = lru.get (0);
                lru.remove_index (0);
                memory.remove (oldest);
            }
        }

        private void touch (string url) {
            for (uint index = 0; index < lru.length; index++) {
                if (lru.get (index) == url) {
                    lru.remove_index (index);
                    break;
                }
            }
            lru.add (url);
        }
    }
}
