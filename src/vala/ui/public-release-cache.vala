// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // Public, anonymous pages only. Every hit is revalidated in the background.
    // These lifetimes cap how old a fallback may be when the network fails.
    public class PublicReleaseCache : Object {
        private const int CATALOG_TTL = 24 * 60 * 60;
        private const int SEARCH_TTL = 60 * 60;
        public static uint64 catalog_hits { get; private set; }
        public static uint64 search_hits { get; private set; }

        internal signal void updated (CatalogResponse response, bool cached, bool unchanged);
        internal signal void failed (bool has_fallback);

        private const string DIRECTORY = "public-v1";
        private ReleaseCache? releases;
        private uint64 generation;
        private ApiClient client;
        private CatalogFilters? filters;
        private string? query;
        private File? file;
        private int page;
        private int limit;
        private bool search;
        private string? previous_hash;

        private PublicReleaseCache (Library? library, ApiClient client, bool search,
                                    string key, int page, int limit) {
            this.client = client;
            this.search = search;
            this.page = page;
            this.limit = limit;
            if (library == null || client.transport.token != null) {
                return;
            }
            string kind = search ? "search" : "catalog";
            var digest = Checksum.compute_for_string (ChecksumType.SHA256,
                kind + "\n" + client.transport.base_url + "\n" + key);
            releases = library.release_cache;
            generation = releases.generation;
            file = library.paths.cache_dir.get_child (DIRECTORY)
                .get_child (kind).get_child (digest + ".json");
        }

        private static Regex page_names () {
            return /^[0-9a-f]{64}[.]json\z/;
        }

        internal static int64 page_bytes (File cache_root) {
            var root = cache_root.get_child (DIRECTORY);
            if (!StorageUsage.usable_directory (root)) {
                return 0;
            }
            return StorageUsage.directory_size (root.get_child ("catalog"), page_names ()) +
                StorageUsage.directory_size (root.get_child ("search"), page_names ());
        }

        internal static bool clear_pages (File cache_root) {
            var root = cache_root.get_child (DIRECTORY);
            return StorageUsage.usable_directory (root) &&
                StorageUsage.clear_directory (root.get_child ("catalog"), page_names ()) &&
                StorageUsage.clear_directory (root.get_child ("search"), page_names ());
        }

        internal PublicReleaseCache.catalog (Library? library, ApiClient client,
                                             int page, int limit, CatalogFilters? filters) {
            this (library, client, false, "%d&%d%s".printf (page, limit,
                filters == null ? "" : filters.query_suffix ()), page, limit);
            this.filters = filters;
        }

        internal PublicReleaseCache.for_search (Library? library, ApiClient client, string query) {
            this (library, client, true, query, 1, 100);
            this.query = query;
        }

        // Cancellation detaches this subscriber only. A shared GET may still
        // complete for other views, or a token change may occur during disk I/O.
        internal async void fetch (Cancellable cancel) {
            uint64 session = client.transport.token_generation;
            var cached = yield read (cancel);
            if (cancel.is_cancelled () || session != client.transport.token_generation) {
                return;
            }
            if (cached != null) {
                updated (cached, true, false);
            }
            var api = cached == null ? client : new ApiClient.background (client.transport);
            try {
                CatalogResponse live;
                if (search) {
                    live = new CatalogResponse ();
                    live.releases = yield api.search_releases (query, cancel);
                } else {
                    live = yield api.get_catalog_filtered (page, limit, filters, cancel);
                }
                if (cancel.is_cancelled () || session != client.transport.token_generation) {
                    return;
                }
                if (live.meta.current_page != page) {
                    failed (cached != null);
                    return;
                }
                bool unchanged = yield save (live, session, cancel);
                if (!cancel.is_cancelled () && session == client.transport.token_generation) {
                    updated (live, false, unchanged);
                }
            } catch (ApiError error) {
                if (!cancel.is_cancelled () && session == client.transport.token_generation &&
                    error.code != ApiError.CANCELLED) {
                    failed (cached != null);
                }
            }
        }

        private async CatalogResponse? read (Cancellable cancel) {
            if (file == null) {
                return null;
            }
            var job = new PageJob (file, page, limit, search ? SEARCH_TTL : CATALOG_TTL);
            try {
                yield job.run (cancel);
            } catch (Error error) {
                return null;
            }
            if (generation != releases.generation) {
                return null;
            }
            if (job.result != null) {
                previous_hash = job.hash;
                if (search) {
                    search_hits++;
                } else {
                    catalog_hits++;
                }
            }
            return job.result;
        }

        // Return whether the public page is unchanged, so the view can retain
        // its existing cards, thumbnails, focus and scroll position.
        private async bool save (CatalogResponse response, uint64 session, Cancellable cancel) {
            if (file == null || generation != releases.generation) {
                return false;
            }
            var job = new PageJob (file, page, limit, search ? SEARCH_TTL : CATALOG_TTL,
                response, search ? 32 : 64);
            try {
                yield job.run (cancel);
                if (!cancel.is_cancelled () && generation == releases.generation &&
                    session == client.transport.token_generation) {
                    job.staged.commit (cancel);
                }
            } catch (Error error) {
                // A cache write failure must never turn a valid response into an error.
            } finally {
                job.staged.discard ();
            }
            return previous_hash != null && previous_hash == job.hash && !job.omitted_images;
        }

        private class PageJob : BackgroundJob {
            private const int MAX_BYTES = 512 * 1024;
            private File file;
            private int page;
            private int limit;
            private int ttl;
            private int capacity;
            private CatalogResponse? response;
            internal CatalogResponse? result;
            internal string? hash;
            internal bool omitted_images;
            internal CacheWrite staged;

            internal PageJob (File file, int page, int limit, int ttl,
                              CatalogResponse? response = null, int capacity = 0) {
                this.file = file;
                staged = new CacheWrite (file);
                this.page = page;
                this.limit = limit;
                this.ttl = ttl;
                this.response = response;
                this.capacity = capacity;
            }

            protected override void compute (Cancellable? cancel) throws Error {
                var directory = file.get_parent ();
                if (!StorageUsage.usable_directory (directory.get_parent ()) ||
                    !StorageUsage.usable_directory (directory)) {
                    return;
                }
                if (response == null) {
                    read_page (cancel);
                } else if (valid (response)) {
                    write_page (cancel);
                }
            }

            private bool valid (CatalogResponse data) {
                if (data.meta.current_page != page || data.meta.last_page < page ||
                    data.releases.length > limit || data.meta.total < 0) {
                    return false;
                }
                var seen = new HashTable<int, bool> (direct_hash, null);
                foreach (var release in data.releases) {
                    if (release.id <= 0 || release.name.main.strip () == "" ||
                        seen.contains (release.id)) {
                        return false;
                    }
                    seen[release.id] = true;
                }
                return true;
            }

            private string fingerprint (Json.Node body) {
                return Checksum.compute_for_string (ChecksumType.SHA256,
                    file.get_basename () + "\n" + Json.to_string (body, false));
            }

            private void read_page (Cancellable? cancel) throws Error {
                var info = file.query_info ("standard::type,standard::size,time::modified",
                    FileQueryInfoFlags.NOFOLLOW_SYMLINKS, cancel);
                int64 age = get_real_time () / 1000000 -
                    (int64) info.get_attribute_uint64 (FileAttribute.TIME_MODIFIED);
                if (info.get_file_type () != FileType.REGULAR || info.get_size () <= 0 ||
                    info.get_size () > MAX_BYTES || age < 0 || age > ttl) {
                    return;
                }
                var stream = file.read (cancel);
                var data = new uint8[(int) info.get_size ()];
                size_t count;
                stream.read_all (data, out count, cancel);
                if (count != data.length) {
                    return;
                }
                var document = JsonUtils.parse_document (data, true);
                var envelope = JsonUtils.require_object (document);
                var body = JsonUtils.object_member (envelope, "body");
                if (body == null || JsonUtils.object_member (body, "meta") == null) {
                    return;
                }
                var items = JsonUtils.array_member (body, "data");
                if (items == null || items.get_length () > limit) {
                    return;
                }
                var node = envelope.get_member ("body");
                hash = fingerprint (node);
                if (hash != JsonUtils.string_member (envelope, "hash")) {
                    return;
                }
                var parsed = new CatalogResponse.from_json (node);
                if (parsed.releases.length == items.get_length () && valid (parsed)) {
                    result = parsed;
                }
            }

            private string? public_image (string? url) {
                if (url == null || MediaUrl.cacheable_url (url)) {
                    return url;
                }
                omitted_images = true;
                return null;
            }

            // Serialize only fields used to render a public result. Episode
            // streams, private account extensions and signed media URLs stay out.
            private Json.Node public_release (Release release) {
                var data = new Json.Object ();
                data.set_int_member ("id", release.id);
                data.set_member ("name", release.name.to_json ());
                data.set_string_member ("alias", release.alias);
                JsonUtils.set_nullable_string (data, "description", release.description);
                data.set_string_member ("type", release.type);
                data.set_int_member ("year", release.year);
                JsonUtils.set_nullable_int (data, "episodes_total", release.episodes_total);
                data.set_boolean_member ("is_ongoing", release.is_ongoing);
                var rating = new Json.Object ();
                rating.set_boolean_member ("is_adult", release.is_adult);
                rating.set_string_member ("value", release.age_rating);
                data.set_object_member ("age_rating", rating);
                var poster = new Json.Object ();
                JsonUtils.set_nullable_string (poster, "src", public_image (release.poster));
                JsonUtils.set_nullable_string (poster, "preview", public_image (release.poster_preview));
                data.set_object_member ("poster", poster);
                var genres = new Json.Array ();
                foreach (var genre in release.genres) {
                    var item = new Json.Object ();
                    item.set_int_member ("id", genre.id);
                    item.set_string_member ("name", genre.name);
                    genres.add_object_element (item);
                }
                data.set_array_member ("genres", genres);
                return JsonUtils.node_from_object (data);
            }

            private void write_page (Cancellable? cancel) throws Error {
                var body = new Json.Object ();
                body.set_member ("meta", response.meta.to_json ());
                var releases = new Json.Array ();
                foreach (var release in response.releases) {
                    releases.add_element (public_release (release));
                }
                body.set_array_member ("data", releases);
                var node = JsonUtils.node_from_object (body);
                hash = fingerprint (node);
                var envelope = new Json.Object ();
                envelope.set_member ("body", node);
                envelope.set_string_member ("hash", hash);
                var data = Json.to_string (JsonUtils.node_from_object (envelope), false);
                if (data.length > MAX_BYTES) {
                    return;
                }
                staged.prepare (data.data, cancel);
                prune (file.get_parent (), cancel);
            }

            private void prune (File directory, Cancellable? cancel) throws Error {
                var list = directory.enumerate_children (
                    "standard::name,standard::type,time::modified,time::modified-usec",
                    FileQueryInfoFlags.NOFOLLOW_SYMLINKS, cancel);
                var current = file.get_basename ();
                var entry_name = page_names ();
                var entries = new GenericArray<FileInfo> ();
                FileInfo? info;
                while ((info = list.next_file (cancel)) != null) {
                    var name = info.get_name ();
                    if (info.get_file_type () == FileType.REGULAR && name != current &&
                        entry_name.match (name)) {
                        entries.add (info);
                    }
                }
                if (entries.length < capacity) {
                    return;
                }
                entries.sort ((a, b) => b.get_modification_date_time ().compare (
                    a.get_modification_date_time ()));
                for (uint i = capacity - 1; i < entries.length; i++) {
                    try {
                        directory.get_child (entries.get (i).get_name ()).delete (cancel);
                    } catch (IOError.NOT_FOUND error) {
                    }
                }
            }
        }
    }
}
