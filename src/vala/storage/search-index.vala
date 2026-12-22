// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public delegate int64 SearchIndexClock ();

    public class IndexedEpisode : Object {
        public double ordinal { get; set; }
        public int? duration;
        public int sort_order { get; set; }
    }

    public class IndexedColor : Object {
        public int[] channels = {};
    }

    public class ReleaseMeta : Object {
        public int id { get; set; }
        public ReleaseName name { get; set; }
        public string? description { get; set; }
        public string? poster_preview { get; set; }
        public string type = "";
        public int year { get; set; }
        public bool is_ongoing { get; set; }
        public bool is_adult { get; set; }
        public int? episodes_total;
        public int[] genre_ids = {};
        public IndexedEpisode[] episodes = {};
        public int64 cached_at { get; set; }
        public GenericArray<IndexedColor>? colors = null;
    }

    public class SearchIndex : Object {
        private const int VERSION = 1;
        private const int64 GENRES_TTL = 604800;
        private const int64 FRANCHISES_TTL = 86400;

        private GLib.File target;
        private AtomicFileWriter writer;
        private SearchIndexClock clock;
        private Json.Object cache;
        private Bytes? contents;
        private bool unsupported;
        internal uint64 revision { get; private set; }

        public SearchIndex (GLib.File file, AtomicFileWriter writer, owned SearchIndexClock? clock = null) {
            target = file;
            this.writer = writer;
            if (clock == null) {
                this.clock = realtime_seconds;
            } else {
                this.clock = (owned) clock;
            }
            cache = load_cache ();
        }

        private static int64 realtime_seconds () {
            return GLib.get_real_time () / 1000000;
        }

        // Copy only the objects on the path to the edited section. Children
        // remain shared and read-only until the atomic write has succeeded.
        private static Json.Object copy_members (Json.Object object) {
            var result = new Json.Object ();
            object.foreach_member ((source, key, value) => {
                result.set_member (key, value.copy ());
            });
            return result;
        }

        private Json.Object editing_releases (out Json.Object releases) {
            var next = copy_members (cache);
            var current = JsonUtils.object_member (cache, "releases");
            releases = current == null ? new Json.Object () : copy_members (current);
            next.set_object_member ("releases", releases);
            return next;
        }

        private static Json.Object empty_cache () {
            var object = new Json.Object ();
            object.set_int_member ("version", VERSION);
            object.set_object_member ("releases", new Json.Object ());
            object.set_object_member ("genres", new Json.Object ());
            object.set_object_member ("franchises", new Json.Object ());
            return object;
        }

        private Json.Object load_cache () {
            try {
                contents = target.load_bytes (null, null);
                var root = JsonUtils.parse_document (contents.get_data ());
                if (root.get_node_type () != Json.NodeType.OBJECT) {
                    return empty_cache ();
                }
                var object = root.get_object ();
                if (!JsonUtils.has_type (object, "version", typeof (int64)) ||
                    object.get_int_member ("version") != VERSION) {
                    unsupported = object.has_member ("version");
                    return empty_cache ();
                }
                return object;
            } catch (GLib.Error error) {
                return empty_cache ();
            }
        }

        private void save_cache (Json.Object next) throws GLib.Error {
            if (unsupported) {
                throw new IOError.NOT_SUPPORTED ("Unsupported search index version");
            }
            var node = JsonUtils.node_from_object (next);
            var generator = new Json.Generator ();
            generator.set_root (node);
            generator.set_pretty (true);
            size_t length;
            var data = generator.to_data (out length);
            var bytes = new GLib.Bytes (data.data[0:length]);
            StorageJson.check_revision (target, contents);
            writer.write_bytes (target, bytes);
            cache = next;
            contents = bytes;
            revision++;
        }

        private static Json.Object? release_entry (Json.Object object, int release_id) {
            var releases = JsonUtils.object_member (object, "releases");
            return releases == null ? null : JsonUtils.object_member (releases, release_id.to_string ());
        }

        private static IndexedEpisode decode_episode (Json.Object object) {
            var episode = new IndexedEpisode ();
            episode.ordinal = JsonUtils.double_member (object, "ordinal");
            episode.duration = JsonUtils.nullable_int_member (object, "duration");
            episode.sort_order = JsonUtils.int_member (object, "sort_order");
            return episode;
        }

        private static ReleaseMeta? decode_release (int release_id, Json.Object? entry) {
            if (entry == null) {
                return null;
            }
            var meta = new ReleaseMeta ();
            meta.id = release_id;
            meta.name = new ReleaseName ();
            meta.name.main = JsonUtils.string_member (entry, "main");
            meta.name.english = JsonUtils.nullable_string_member (entry, "english");
            meta.name.alternative = JsonUtils.nullable_string_member (entry, "alternative");
            meta.description = JsonUtils.nullable_string_member (entry, "description");
            meta.poster_preview = MediaUrl.persistent_url (JsonUtils.nullable_string_member (entry, "poster_preview"));
            meta.type = JsonUtils.string_member (entry, "type");
            meta.year = JsonUtils.int_member (entry, "year");
            meta.is_ongoing = JsonUtils.bool_member (entry, "is_ongoing");
            meta.is_adult = JsonUtils.bool_member (entry, "is_adult");
            meta.episodes_total = JsonUtils.nullable_int_member (entry, "episodes_total");
            meta.cached_at = (int64) JsonUtils.double_member (entry, "cached_at");

            int[] genre_ids = {};
            var genres = JsonUtils.array_member (entry, "genres");
            if (genres != null) {
                for (uint index = 0; index < genres.get_length (); index++) {
                    var element = genres.get_element (index);
                    if (element.get_node_type () == Json.NodeType.VALUE &&
                        element.get_value_type () == typeof (int64)) {
                        genre_ids += (int) genres.get_int_element (index);
                    }
                }
            }
            meta.genre_ids = genre_ids;

            IndexedEpisode[] episodes = {};
            var episode_array = JsonUtils.array_member (entry, "episodes");
            if (episode_array != null) {
                for (uint index = 0; index < episode_array.get_length (); index++) {
                    var element = episode_array.get_element (index);
                    if (element.get_node_type () == Json.NodeType.OBJECT) {
                        episodes += decode_episode (element.get_object ());
                    }
                }
            }
            meta.episodes = episodes;

            var colors = JsonUtils.array_member (entry, "colors");
            if (colors != null) {
                var decoded_colors = new GenericArray<IndexedColor> ();
                for (uint index = 0; index < colors.get_length (); index++) {
                    var element = colors.get_element (index);
                    if (element.get_node_type () != Json.NodeType.ARRAY) {
                        continue;
                    }
                    var color_array = element.get_array ();
                    int[] color = {};
                    for (uint channel = 0; channel < color_array.get_length (); channel++) {
                        var channel_node = color_array.get_element (channel);
                        if (channel_node.get_node_type () == Json.NodeType.VALUE &&
                            channel_node.get_value_type () == typeof (int64)) {
                            color += (int) color_array.get_int_element (channel);
                        }
                    }
                    var decoded_color = new IndexedColor ();
                    decoded_color.channels = color;
                    decoded_colors.add (decoded_color);
                }
                meta.colors = decoded_colors;
            }
            return meta;
        }

        internal static Json.Object build_entry (Release release) {
            var entry = new Json.Object ();
            entry.set_string_member ("main", release.name.main);
            entry.set_string_member ("alias", release.alias);
            JsonUtils.set_nullable_string (entry, "poster", MediaUrl.persistent_url (release.poster));
            JsonUtils.set_nullable_string (entry, "english", release.name.english);
            JsonUtils.set_nullable_string (entry, "alternative", release.name.alternative);
            JsonUtils.set_nullable_string (entry, "description", release.description);
            JsonUtils.set_nullable_string (entry, "poster_preview", MediaUrl.persistent_url (release.poster_preview));
            entry.set_string_member ("type", release.type);
            entry.set_int_member ("year", release.year);
            entry.set_boolean_member ("is_ongoing", release.is_ongoing);
            entry.set_boolean_member ("is_adult", release.is_adult);
            JsonUtils.set_nullable_int (entry, "episodes_total", release.episodes_total);

            var genre_array = new Json.Array ();
            foreach (var genre in release.genres) {
                genre_array.add_int_element (genre.id);
            }
            entry.set_array_member ("genres", genre_array);
            var episode_array = new Json.Array ();
            foreach (var episode in release.episodes) {
                var item = new Json.Object ();
                item.set_double_member ("ordinal", episode.ordinal);
                JsonUtils.set_nullable_int (item, "duration", episode.duration);
                item.set_int_member ("sort_order", episode.sort_order);
                episode_array.add_object_element (item);
            }
            entry.set_array_member ("episodes", episode_array);

            return entry;
        }

        public void index_release (int release_id, Json.Node raw) throws Error {
            var batch = new HashTable<int, Json.Object> (direct_hash, direct_equal);
            batch[release_id] = build_entry (new Release.from_json (raw));
            index_batch (batch);
        }

        internal void index_batch (HashTable<int, Json.Object> batch) throws Error {
            if (batch.size () == 0) {
                return;
            }
            Json.Object releases;
            var next = editing_releases (out releases);
            int64 now = clock ();
            batch.foreach ((id, entry) => {
                var previous = release_entry (cache, id);
                if (previous != null && previous.has_member ("colors")) {
                    entry.set_member ("colors", previous.get_member ("colors").copy ());
                }
                entry.set_int_member ("cached_at", now);
                releases.set_object_member (id.to_string (), entry);
            });
            save_cache (next);
        }

        public void update_colors (int release_id, GenericArray<IndexedColor> colors) throws GLib.Error {
            var entry = release_entry (cache, release_id);
            if (entry == null) {
                throw new GLib.IOError.NOT_SUPPORTED ("Release %d is not indexed".printf (release_id));
            }
            var array = new Json.Array ();
            foreach (var color in colors) {
                var channel_array = new Json.Array ();
                foreach (var channel in color.channels) {
                    channel_array.add_int_element (channel);
                }
                array.add_array_element (channel_array);
            }
            Json.Object releases;
            var next = editing_releases (out releases);
            var target_entry = copy_members (entry);
            target_entry.set_array_member ("colors", array);
            releases.set_object_member (release_id.to_string (), target_entry);
            save_cache (next);
        }

        public void remove_release (int release_id) throws GLib.Error {
            Json.Object releases;
            var next = editing_releases (out releases);
            if (releases.has_member (release_id.to_string ())) {
                releases.remove_member (release_id.to_string ());
            }
            save_cache (next);
        }

        // Cards and background rating checks need a small title summary,
        // never the episode array or the full cached release JSON.
        internal Release? summary (int release_id) {
            var entry = release_entry (cache, release_id);
            if (entry == null) {
                return null;
            }
            var release = new Release () { id = release_id };
            release.name.main = JsonUtils.string_member (entry, "main");
            release.alias = JsonUtils.string_member (entry, "alias");
            release.name.english = JsonUtils.nullable_string_member (entry, "english");
            release.description = JsonUtils.nullable_string_member (entry, "description");
            release.poster_preview = MediaUrl.persistent_url (JsonUtils.nullable_string_member (entry, "poster_preview"));
            // Older version 1 entries only contain poster_preview.
            release.poster = MediaUrl.persistent_url (JsonUtils.nullable_string_member (entry, "poster"))
                ?? release.poster_preview;
            release.year = JsonUtils.int_member (entry, "year");
            release.type = JsonUtils.string_member (entry, "type");
            release.is_ongoing = JsonUtils.bool_member (entry, "is_ongoing");
            release.is_adult = JsonUtils.bool_member (entry, "is_adult");
            release.episodes_total = JsonUtils.nullable_int_member (entry, "episodes_total");
            return release;
        }

        public ReleaseMeta? get_release_meta (int release_id) {
            return decode_release (release_id, release_entry (cache, release_id));
        }

        public IndexedEpisode[]? get_episodes (int release_id) {
            var entry = release_entry (cache, release_id);
            if (entry == null || JsonUtils.array_member (entry, "episodes") == null) {
                return null;
            }
            return decode_release (release_id, entry).episodes;
        }

        public void update_genres (Genre[] items) throws GLib.Error {
            var section = new Json.Object ();
            section.set_int_member ("fetched_at", clock ());
            var array = new Json.Array ();
            foreach (var item in items) {
                var object = new Json.Object ();
                object.set_int_member ("id", item.id);
                object.set_string_member ("name", item.name);
                JsonUtils.set_nullable_string (object, "image", MediaUrl.persistent_url (item.image));
                object.set_int_member ("total_releases", item.total_releases);
                array.add_object_element (object);
            }
            section.set_array_member ("items", array);
            var next = copy_members (cache);
            next.set_object_member ("genres", section);
            save_cache (next);
        }

        public void update_franchises (Franchise[] items) throws GLib.Error {
            var section = new Json.Object ();
            section.set_int_member ("fetched_at", clock ());
            var array = new Json.Array ();
            foreach (var item in items) {
                var object = new Json.Object ();
                object.set_string_member ("id", item.id);
                object.set_string_member ("name", item.name);
                JsonUtils.set_nullable_string (object, "name_english", item.name_english);
                JsonUtils.set_nullable_string (object, "image", MediaUrl.persistent_url (item.image));
                JsonUtils.set_nullable_int (object, "first_year", item.first_year);
                JsonUtils.set_nullable_int (object, "last_year", item.last_year);
                JsonUtils.set_nullable_int (object, "total_releases", item.total_releases);
                array.add_object_element (object);
            }
            section.set_array_member ("items", array);
            var next = copy_members (cache);
            next.set_object_member ("franchises", section);
            save_cache (next);
        }

        private static bool fresh (Json.Object section, int64 now, int64 ttl) {
            double timestamp;
            if (!StorageJson.number_member (section, "fetched_at", out timestamp)) {
                return false;
            }
            return timestamp.is_finite () && timestamp >= 0 && timestamp <= now && now - timestamp <= ttl;
        }

        private static Genre[]? decode_genres (Json.Object object, int64 now, bool check_ttl) {
            var section = JsonUtils.object_member (object, "genres");
            if (section == null) {
                return null;
            }
            if (check_ttl && !fresh (section, now, GENRES_TTL)) {
                return null;
            }
            var items = JsonUtils.array_member (section, "items");
            if (items == null) {
                return null;
            }
            Genre[] result = {};
            for (uint index = 0; index < items.get_length (); index++) {
                var element = items.get_element (index);
                if (element.get_node_type () == Json.NodeType.OBJECT) {
                    try {
                        var genre = new Genre.from_json (element);
                        genre.image = MediaUrl.persistent_url (genre.image);
                        result += genre;
                    } catch (GLib.Error error) {
                    }
                }
            }
            return result;
        }

        private static Franchise[]? decode_franchises (Json.Object object, int64 now, bool check_ttl) {
            var section = JsonUtils.object_member (object, "franchises");
            if (section == null) {
                return null;
            }
            if (check_ttl && !fresh (section, now, FRANCHISES_TTL)) {
                return null;
            }
            var items = JsonUtils.array_member (section, "items");
            if (items == null) {
                return null;
            }
            Franchise[] result = {};
            for (uint index = 0; index < items.get_length (); index++) {
                var element = items.get_element (index);
                if (element.get_node_type () == Json.NodeType.OBJECT) {
                    try {
                        var franchise = new Franchise.from_json (element);
                        franchise.image = MediaUrl.persistent_url (franchise.image);
                        result += franchise;
                    } catch (GLib.Error error) {
                    }
                }
            }
            return result;
        }

        public Genre[]? get_genres (bool check_ttl = true) {
            return decode_genres (cache, clock (), check_ttl);
        }

        public Franchise[]? get_franchises (bool check_ttl = true) {
            return decode_franchises (cache, clock (), check_ttl);
        }

        public ReleaseMeta[] search_releases (string query) {
            ReleaseMeta[] result = {};
            var normalized = query.strip ().casefold ();
            if (normalized.length == 0) {
                return result;
            }
            var releases = JsonUtils.object_member (cache, "releases");
            if (releases == null) {
                return result;
            }
            releases.foreach_member ((object, id, node) => {
                if (node.get_node_type () != Json.NodeType.OBJECT) {
                    return;
                }
                var entry = node.get_object ();
                string[] fields = {
                    JsonUtils.string_member (entry, "main"),
                    JsonUtils.nullable_string_member (entry, "english") ?? "",
                    JsonUtils.nullable_string_member (entry, "alternative") ?? "",
                    JsonUtils.nullable_string_member (entry, "description") ?? ""
                };
                foreach (var field in fields) {
                    if (field.casefold ().contains (normalized)) {
                        result += decode_release (int.parse (id), entry);
                        break;
                    }
                }
            });
            return result;
        }

        public Genre[] search_genres (string query) {
            Genre[] result = {};
            var normalized = query.strip ().casefold ();
            if (normalized.length == 0) {
                return result;
            }
            var items = decode_genres (cache, clock (), false);
            if (items == null) {
                return result;
            }
            foreach (var item in items) {
                if (item.name.casefold ().contains (normalized)) {
                    result += item;
                }
            }
            return result;
        }

        public Franchise[] search_franchises (string query) {
            Franchise[] result = {};
            var normalized = query.strip ().casefold ();
            if (normalized.length == 0) {
                return result;
            }
            var items = decode_franchises (cache, clock (), false);
            if (items == null) {
                return result;
            }
            foreach (var item in items) {
                if (item.name.casefold ().contains (normalized) ||
                    (item.name_english ?? "").casefold ().contains (normalized)) {
                    result += item;
                }
            }
            return result;
        }

        public int get_count () {
            var releases = JsonUtils.object_member (cache, "releases");
            return releases == null ? 0 : (int) releases.get_size ();
        }

        public int64 get_size () {
            try {
                return (int64) target.query_info (GLib.FileAttribute.STANDARD_SIZE,
                    GLib.FileQueryInfoFlags.NONE).get_size ();
            } catch (GLib.Error error) {
                return 0;
            }
        }

        public void clear_releases () throws GLib.Error {
            var next = copy_members (cache);
            next.set_object_member ("releases", new Json.Object ());
            save_cache (next);
        }

        public void clear_all () throws GLib.Error {
            save_cache (empty_cache ());
        }
    }
}
