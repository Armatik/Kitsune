// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // A worker owns either the downloaded bytes or the disk file. GTK receives
    // the decoded pixels only when the task has returned to the main context.
    internal class ImageDecode : BackgroundJob {
        private File? file;
        private Bytes? bytes;
        private Bytes? pixels;
        private int width;
        private int height;
        private int stride;
        private bool alpha;
        private bool oversized;
        private const int64 MAX_PIXELS = 16 * 1024 * 1024;

        private int max_edge;

        internal ImageDecode (File? file, Bytes? bytes, int max_edge = 0) {
            this.max_edge = max_edge;
            this.file = file;
            this.bytes = bytes;
        }

        private static bool valid_size (int width, int height) {
            return width > 0 && height > 0 && (int64) width * height <= MAX_PIXELS;
        }

        private bool scaled_size (int w, int h, out int target_w, out int target_h) {
            int edge = int.max (w, h);
            target_w = w;
            target_h = h;
            if (max_edge <= 0 || edge <= max_edge) {
                return false;
            }
            target_w = int.max (1, (int) Math.round ((double) w * max_edge / edge));
            target_h = int.max (1, (int) Math.round ((double) h * max_edge / edge));
            return true;
        }

        private void check_size (Gdk.PixbufLoader loader, int width, int height) {
            if (!valid_size (width, height)) {
                oversized = true;
                loader.set_size (1, 1);
                return;
            }
            int w, h;
            if (scaled_size (width, height, out w, out h)) {
                loader.set_size (w, h);
            }
        }

        // The API prefers WebP. Some systems ship the decoder without a
        // GdkPixbuf module or development headers. Resolve its stable ABI
        // only for WebP bytes, falling back to the installed pixbuf codecs.
        [CCode (has_target = false)]
        private delegate int WebPGetInfo (uint8* input, size_t length, out int width, out int height);
        [CCode (has_target = false)]
        private delegate uint8* WebPDecodeRGBAInto (uint8* input, size_t length, uint8* output,
                                                    size_t capacity, int stride);

        private bool decode_webp () throws Error {
            unowned uint8[] input = bytes.get_data ();
            if (input.length < 12 || Memory.cmp (input, "RIFF", 4) != 0 ||
                Memory.cmp ((uint8*) input + 8, "WEBP", 4) != 0) {
                return false;
            }
#if ANDROID
            var module = Module.open ("libwebpdecoder.so", ModuleFlags.LOCAL | ModuleFlags.LAZY);
#else
            var module = Module.open ("libwebp.so.7", ModuleFlags.LOCAL | ModuleFlags.LAZY);
            if (module == null) {
                module = Module.open ("libwebp.7.dylib", ModuleFlags.LOCAL | ModuleFlags.LAZY);
            }
#endif
            void* info_symbol = null;
            void* decode_symbol = null;
            if (module == null || !module.symbol ("WebPGetInfo", out info_symbol) ||
                !module.symbol ("WebPDecodeRGBAInto", out decode_symbol)) {
                return false;
            }
            var get_info = (WebPGetInfo) info_symbol;
            var decode_into = (WebPDecodeRGBAInto) decode_symbol;
            if (get_info (input, input.length, out width, out height) == 0 ||
                !valid_size (width, height)) {
                throw new IOError.INVALID_DATA ("Invalid WebP dimensions");
            }
            alpha = true;
            stride = width * 4;
            var decoded = new uint8[stride * height];
            if (decode_into (input, input.length, decoded, decoded.length, stride) == null) {
                throw new IOError.INVALID_DATA ("Invalid WebP image");
            }
            pixels = new Bytes.take ((owned) decoded);
            return true;
        }

        protected override void compute (Cancellable? cancel) throws Error {
            if (file != null) {
                if (!StorageUsage.usable_directory (file.get_parent ())) {
                    throw new IOError.NOT_DIRECTORY ("Invalid image cache directory");
                }
                var info = file.query_info ("standard::type,standard::size",
                    FileQueryInfoFlags.NOFOLLOW_SYMLINKS, cancel);
                if (info.get_file_type () != FileType.REGULAR) {
                    throw new IOError.NOT_REGULAR_FILE ("Invalid image cache entry");
                }
                if (info.get_size () <= 0 || info.get_size () > ImageLoader.MAX_DOWNLOAD_SIZE) {
                    throw new IOError.INVALID_DATA ("Invalid cached image size");
                }
                var stream = file.read (cancel);
                var data = new uint8[(int) info.get_size ()];
                size_t count;
                stream.read_all (data, out count, cancel);
                if (count != data.length) {
                    throw new IOError.INVALID_DATA ("Truncated cached image");
                }
                bytes = new Bytes.take ((owned) data);
            }

            if (cancel != null) {
                cancel.set_error_if_cancelled ();
            }
            if (decode_webp ()) {
                int w, h;
                if (scaled_size (width, height, out w, out h)) {
                    var source = new Gdk.Pixbuf.from_bytes (pixels, Gdk.Colorspace.RGB, true,
                        8, width, height, stride);
                    var scaled = source.scale_simple (w, h, Gdk.InterpType.BILINEAR);
                    width = w;
                    height = h;
                    stride = scaled.rowstride;
                    pixels = scaled.read_pixel_bytes ();
                }
                return;
            }
            var loader = new Gdk.PixbufLoader ();
            loader.size_prepared.connect (check_size);
            try {
                loader.write_bytes (bytes);
            } catch (Error error) {
                try {
                    loader.close ();
                } catch (Error close_error) {
                }
                throw error;
            }
            loader.close ();
            var decoded = loader.get_pixbuf ();
            if (oversized || decoded == null || !valid_size (decoded.width, decoded.height)) {
                throw new IOError.INVALID_DATA ("Invalid image dimensions");
            }
            width = decoded.width;
            height = decoded.height;
            alpha = decoded.has_alpha;
            stride = decoded.rowstride;
            pixels = decoded.read_pixel_bytes ();
        }

        internal async Gdk.Texture decode (Cancellable cancel) throws Error {
            yield run (cancel);
            var format = alpha ? Gdk.MemoryFormat.R8G8B8A8 : Gdk.MemoryFormat.R8G8B8;
            return new Gdk.MemoryTexture (width, height, format, pixels, stride);
        }
    }

    internal class ImageWrite : BackgroundJob {
        internal CacheWrite staged;
        private Bytes bytes;

        internal ImageWrite (File file, Bytes bytes) {
            staged = new CacheWrite (file);
            this.bytes = bytes;
        }

        protected override void compute (Cancellable? cancel) throws Error {
            staged.prepare (bytes.get_data (), cancel);
        }
    }

    internal class ImageRequest : Object {
        internal string url;
        internal string key;
        internal bool cacheable;
        internal Cancellable cancel = new Cancellable ();
        internal uint subscribers;
        internal Gdk.Texture? texture;
        internal signal void finished ();

        internal ImageRequest (string url, string key, bool public_image) {
            this.url = url;
            this.key = key;
            cacheable = public_image && MediaUrl.cacheable_url (url);
        }

        // Soup emits starting for every hop. A signed intermediary still
        // makes the final image transient, even if its URL looks public.
        internal void check_uri (Soup.Message message) {
            if (!MediaUrl.cacheable_uri (message.get_uri ())) {
                cacheable = false;
            }
        }
    }

    public class ImageLoader : Object {
        private const int MAX_MEMORY_CACHE = 300;
        private const int64 MAX_MEMORY_BYTES = 64 * 1024 * 1024;
        internal const int64 MAX_DOWNLOAD_SIZE = 30 * 1024 * 1024;
        private const size_t READ_BUFFER_BYTES = 64 * 1024;
        private const uint MAX_DOWNLOADS = 4;
        private const uint MAX_DISK_READS = 2;

        public File cache_root { get; construct; }
        public uint64 memory_hits { get; private set; }
        public uint64 disk_hits { get; private set; }
        public int64 memory_bytes { get; private set; }
        public uint active { get; private set; }

        private Soup.Session session;
        private HashTable<string, Gdk.Texture> memory =
            new HashTable<string, Gdk.Texture> (str_hash, str_equal);
        private GenericArray<string> lru = new GenericArray<string> ();
        private HashTable<string, ImageRequest> requests =
            new HashTable<string, ImageRequest> (str_hash, str_equal);
        private Queue<ImageRequest> disk_queue = new Queue<ImageRequest> ();
        private Queue<ImageRequest> download_queue = new Queue<ImageRequest> ();
        private uint disk_reads;

        // Each loader serves one display role. Disk entries keep the original
        // encoded image, only in-memory textures are scaled on the worker.
        private int max_edge;

        public ImageLoader (File cache_root, Soup.Session? session = null, int max_edge = 0) {
            Object (cache_root: cache_root);
            this.session = session ?? new Soup.Session ();
            this.max_edge = max_edge;
        }

        internal static Regex cache_names () {
            return /^[0-9a-f]{16}[.](jpg|jpeg|png|webp|avif)\z/;
        }

        public bool clear_cache () {
            // In-flight requests can still satisfy visible widgets. They
            // must not warm either level of the cache after a user clear.
            requests.foreach ((url, request) => { request.cacheable = false; });
            memory.remove_all ();
            lru = new GenericArray<string> ();
            memory_bytes = 0;
            return StorageUsage.clear_directory (cache_root, cache_names ());
        }

        public async Gdk.Texture? load (string url) {
            return yield load_with (url, null);
        }

        public async Gdk.Texture? load_with (string url, Cancellable? cancellable = null) {
            return yield load_scoped (url, null, cancellable);
        }

        // A release can have two independent images. A small row prefers the
        // preview, while a cover prefers the original. Never start the second
        // request after the caller has gone away or the row has been reused.
        internal async Gdk.Texture? load_with_fallback (string? preferred, string? fallback, Cancellable cancel) {
            if (preferred != null && preferred.length > 0) {
                var texture = yield load_with (preferred, cancel);
                if (texture != null) {
                    return texture;
                }
            }
            if (cancel.is_cancelled () || fallback == null || fallback.length == 0 || fallback == preferred) {
                return null;
            }
            return yield load_with (fallback, cancel);
        }

        // All rows for one account may share an active download. Private
        // images never enter the public poster cache, even at unsigned URLs.
        internal async Gdk.Texture? load_profile_avatar (int uid, string url, Cancellable cancel) {
            return yield load_scoped (url, "account-%d".printf (uid), cancel);
        }

        private async Gdk.Texture? load_scoped (string url, string? scope, Cancellable? cancellable) {
            string? resolved = MediaUrl.resolve (url);
            if (resolved == null || (cancellable != null && cancellable.is_cancelled ())) {
                return null;
            }
            string key = scope == null ? resolved : scope + "\n" + resolved;
            var cached = scope == null ? memory.get (resolved) : null;
            if (cached != null) {
                memory_hits++;
                touch (resolved);
                return cached;
            }

            var request = requests.get (key);
            if (request == null) {
                request = new ImageRequest (resolved, key, scope == null);
                requests.set (key, request);
                if (request.cacheable) {
                    disk_queue.push_tail (request);
                } else {
                    download_queue.push_tail (request);
                }
            }
            request.subscribers++;
            CancellableSource? source = null;
            if (cancellable != null) {
                source = new CancellableSource (cancellable);
                source.set_priority (Priority.HIGH);
                source.set_callback (() => {
                    load_scoped.callback ();
                    return Source.REMOVE;
                });
                source.attach (MainContext.ref_thread_default ());
            }
            ulong handler = request.finished.connect (() => { load_scoped.callback (); });
            pump ();
            yield;
            if (source != null) {
                source.destroy ();
            }
            SignalHandler.disconnect (request, handler);
            request.subscribers--;
            if (request.subscribers == 0 && requests.get (key) == request) {
                requests.remove (key);
                disk_queue.remove (request);
                download_queue.remove (request);
                request.cancel.cancel ();
            }
            return cancellable != null && cancellable.is_cancelled () ? null : request.texture;
        }

        // A slow connection must not block already cached posters. Keep the
        // download budget through decode and write to bound buffered bodies.
        private void pump () {
            while (disk_reads < MAX_DISK_READS && !disk_queue.is_empty ()) {
                disk_reads++;
                active++;
                execute.begin (disk_queue.pop_head (), true);
            }
            while (active - disk_reads < MAX_DOWNLOADS && !download_queue.is_empty ()) {
                active++;
                execute.begin (download_queue.pop_head (), false);
            }
        }

        private async void execute (ImageRequest request, bool disk) {
            uint timeout = 0;
            timeout = Timeout.add_seconds (20, () => {
                timeout = 0;
                request.cancel.cancel ();
                return Source.REMOVE;
            });
            Gdk.Texture? texture;
            if (disk) {
                texture = yield read_cache (request);
                disk_reads--;
            } else {
                texture = yield fetch (request);
            }
            if (timeout != 0) {
                Source.remove (timeout);
            }
            if (disk && texture == null && !request.cancel.is_cancelled ()) {
                download_queue.push_tail (request);
                active--;
                pump ();
                return;
            }
            if (requests.get (request.key) == request) {
                requests.remove (request.key);
            }
            if (texture != null && !request.cancel.is_cancelled ()) {
                if (request.cacheable) {
                    remember (request.url, texture);
                }
                request.texture = texture;
            }
            active--;
            request.finished ();
            pump ();
        }

        private async Gdk.Texture? read_cache (ImageRequest request) {
            var cancel = request.cancel;
            if (!request.cacheable) {
                return null;
            }
            var file = cache_root.get_child (disk_name (request.url));
            try {
                var texture = yield new ImageDecode (file, null, max_edge).decode (cancel);
                disk_hits++;
                return texture;
            } catch (Error error) {
                if (cancel.is_cancelled ()) {
                    return null;
                }
                if (request.cacheable && (error is IOError.INVALID_DATA || error is Gdk.PixbufError)) {
                    try {
                        yield file.delete_async (Priority.DEFAULT, cancel);
                    } catch (Error remove_error) {
                    }
                }
            }
            return null;
        }

        private async Gdk.Texture? fetch (ImageRequest request) {
            var cancel = request.cancel;
            var bytes = yield download (request);
            if (bytes == null || cancel.is_cancelled ()) {
                return null;
            }
            Gdk.Texture texture;
            try {
                texture = yield new ImageDecode (null, bytes, max_edge).decode (cancel);
            } catch (Error error) {
                return null;
            }
            if (request.cacheable) {
                var file = cache_root.get_child (disk_name (request.url));
                var write = new ImageWrite (file, bytes);
                try {
                    yield write.run (cancel);
                    if (request.cacheable && !cancel.is_cancelled ()) {
                        write.staged.commit (cancel);
                    }
                } catch (Error error) {
                    // The decoded image is usable even on a read-only cache.
                } finally {
                    write.staged.discard ();
                }
            }
            return texture;
        }

        private async Bytes? download (ImageRequest request) {
            var cancellable = request.cancel;
            InputStream? stream = null;
            try {
                var message = new Soup.Message ("GET", request.url);
                message.starting.connect (request.check_uri);
                stream = yield session.send_async (message, Priority.DEFAULT, cancellable);
                uint status = message.get_status ();
                if (status < 200 || status >= 300 ||
                    message.get_response_headers ().get_content_length () > MAX_DOWNLOAD_SIZE) {
                    return null;
                }
                var raw = new ByteArray ();
                var buffer = new uint8[READ_BUFFER_BYTES];
                while (true) {
                    ssize_t count = yield stream.read_async (buffer, Priority.DEFAULT, cancellable);
                    if (count == 0) {
                        break;
                    }
                    if (raw.len + count > MAX_DOWNLOAD_SIZE) {
                        return null;
                    }
                    raw.append (buffer[0:(int) count]);
                }
                return ByteArray.free_to_bytes ((owned) raw);
            } catch (Error error) {
                return null;
            } finally {
                if (stream != null) {
                    try {
                        yield stream.close_async ();
                    } catch (Error error) {
                    }
                }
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
            int64 cost = (int64) texture.get_width () * texture.get_height () * 4;
            if (cost > MAX_MEMORY_BYTES) {
                return;
            }
            memory.set (url, texture);
            memory_bytes += cost;
            touch (url);
            while (lru.length > MAX_MEMORY_CACHE || memory_bytes > MAX_MEMORY_BYTES) {
                string oldest = lru.get (0);
                var evicted = memory.get (oldest);
                memory_bytes -= (int64) evicted.get_width () * evicted.get_height () * 4;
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
