// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    internal static string? preview_image_url (Json.Object? image) {
        if (image == null) {
            return null;
        }
        var optimized = JsonUtils.object_member (image, "optimized");
        if (optimized != null) {
            var optimized_url = MediaUrl.resolve (JsonUtils.nullable_string_member (optimized, "preview"));
            if (optimized_url != null) {
                return optimized_url;
            }
        }
        return MediaUrl.resolve (JsonUtils.nullable_string_member (image, "preview"));
    }

    internal static string? poster_url (Json.Object? poster) {
        if (poster == null) {
            return null;
        }
        var optimized = JsonUtils.object_member (poster, "optimized");
        if (optimized != null) {
            var optimized_url = MediaUrl.resolve (JsonUtils.nullable_string_member (optimized, "src"));
            if (optimized_url != null) {
                return optimized_url;
            }
        }
        return MediaUrl.resolve (JsonUtils.nullable_string_member (poster, "src"));
    }

    internal static Json.Object normalized_preview_image (string? image) {
        var object = new Json.Object ();
        JsonUtils.set_nullable_string (object, "preview", image);
        return object;
    }

    internal static string? flat_preview_image (Json.Object object) {
        var member = object.get_member ("image");
        if (member == null) {
            return null;
        }
        if (member.get_node_type () == Json.NodeType.VALUE &&
            member.get_value_type () == typeof (string)) {
            return MediaUrl.resolve (object.get_string_member ("image"));
        }
        return member.get_node_type () == Json.NodeType.OBJECT ? preview_image_url (member.get_object ()) : null;
    }

    public class SkipTimecode : Object {
        public double start { get; set; }
        public double stop { get; set; }

        public SkipTimecode () {
        }

        public SkipTimecode.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            start = JsonUtils.double_member (object, "start");
            stop = JsonUtils.double_member (object, "stop");
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            object.set_double_member ("start", start);
            object.set_double_member ("stop", stop);
            return JsonUtils.node_from_object (object);
        }

        internal static SkipTimecode? from_optional_object (Json.Object? object) {
            if (object == null || JsonUtils.nullable_double_member (object, "start") == null ||
                JsonUtils.nullable_double_member (object, "stop") == null) {
                return null;
            }
            var timecode = new SkipTimecode ();
            timecode.start = JsonUtils.double_member (object, "start");
            timecode.stop = JsonUtils.double_member (object, "stop");
            return timecode;
        }
    }

    // The parsed graph belongs to the main context. Workers that index
    // releases receive only the immutable byte buffer, including for a GET
    // shared by a release page, a search result and a background import.
    internal class ReleaseDocument : Object {
        internal Json.Node root;
        internal Bytes bytes;

        internal ReleaseDocument (Json.Node root, Bytes bytes) {
            this.root = root;
            this.bytes = bytes;
        }
    }

    public class ReleaseName : Object {
        public string main { get; set; default = ""; }
        public string? english { get; set; }
        public string? alternative { get; set; }

        public ReleaseName () {
        }

        public ReleaseName.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            main = JsonUtils.string_member (object, "main");
            english = JsonUtils.nullable_string_member (object, "english");
            alternative = JsonUtils.nullable_string_member (object, "alternative");
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            object.set_string_member ("main", main);
            JsonUtils.set_nullable_string (object, "english", english);
            JsonUtils.set_nullable_string (object, "alternative", alternative);
            return JsonUtils.node_from_object (object);
        }
    }

    public class Genre : Object {
        public int id { get; set; }
        public string name { get; set; default = ""; }
        public string? image { get; set; }
        public int total_releases { get; set; }

        public Genre () {
        }

        public Genre.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            id = JsonUtils.int_member (object, "id");
            name = JsonUtils.string_member (object, "name");
            image = flat_preview_image (object);
            total_releases = JsonUtils.int_member (object, "total_releases");
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            object.set_int_member ("id", id);
            object.set_string_member ("name", name);
            object.set_object_member ("image", normalized_preview_image (image));
            object.set_int_member ("total_releases", total_releases);
            return JsonUtils.node_from_object (object);
        }
    }

    public class Member : Object {
        public string id { get; set; default = ""; }
        public string nickname { get; set; default = ""; }
        public string role { get; set; default = ""; }
        public string role_value { get; set; default = ""; }
        public string? avatar { get; set; }

        public Member () {
        }

        public Member.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            id = JsonUtils.string_member (object, "id");
            nickname = JsonUtils.string_member (object, "nickname");
            var role_object = JsonUtils.object_member (object, "role");
            if (role_object != null) {
                role = JsonUtils.string_member (role_object, "description");
                role_value = JsonUtils.string_member (role_object, "value");
            }
            var user = JsonUtils.object_member (object, "user");
            if (user != null) {
                avatar = preview_image_url (JsonUtils.object_member (user, "avatar"));
            }
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            object.set_string_member ("id", id);
            object.set_string_member ("nickname", nickname);
            var role_object = new Json.Object ();
            role_object.set_string_member ("description", role);
            role_object.set_string_member ("value", role_value);
            object.set_object_member ("role", role_object);
            var user = new Json.Object ();
            user.set_object_member ("avatar", normalized_preview_image (avatar));
            object.set_object_member ("user", user);
            return JsonUtils.node_from_object (object);
        }
    }

    public class Torrent : Object {
        public int id { get; set; }
        public string hash { get; set; default = ""; }
        public int64 size { get; set; }
        public string label { get; set; default = ""; }
        public string codec { get; set; default = ""; }
        public string codec_value { get; set; default = ""; }
        public string quality { get; set; default = ""; }
        public string magnet { get; set; default = ""; }
        public int seeders { get; set; }
        public int leechers { get; set; }
        public int completed_times { get; set; }
        public string episode_range { get; set; default = ""; }
        public bool is_hardsub { get; set; }
        public string created_at { get; set; default = ""; }
        public string updated_at { get; set; default = ""; }

        public Torrent () {
        }

        public Torrent.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            id = JsonUtils.int_member (object, "id");
            hash = JsonUtils.string_member (object, "hash");
            if (JsonUtils.has_type (object, "size", typeof (int64))) {
                size = object.get_int_member ("size");
            }
            label = JsonUtils.string_member (object, "label");
            var codec_object = JsonUtils.object_member (object, "codec");
            if (codec_object != null) {
                codec = JsonUtils.string_member (codec_object, "label");
                codec_value = JsonUtils.string_member (codec_object, "value");
            } else {
                codec = JsonUtils.string_member (object, "codec");
            }
            var quality_object = JsonUtils.object_member (object, "quality");
            if (quality_object != null) {
                quality = JsonUtils.string_member (quality_object, "value");
            } else {
                quality = JsonUtils.string_member (object, "quality");
            }
            magnet = JsonUtils.string_member (object, "magnet");
            seeders = JsonUtils.int_member (object, "seeders");
            leechers = JsonUtils.int_member (object, "leechers");
            completed_times = JsonUtils.int_member (object, "completed_times");
            episode_range = JsonUtils.string_member (object, "description");
            is_hardsub = JsonUtils.bool_member (object, "is_hardsub");
            created_at = JsonUtils.string_member (object, "created_at");
            updated_at = JsonUtils.string_member (object, "updated_at");
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            object.set_int_member ("id", id);
            object.set_string_member ("hash", hash);
            object.set_int_member ("size", size);
            object.set_string_member ("label", label);
            var codec_object = new Json.Object ();
            codec_object.set_string_member ("label", codec);
            codec_object.set_string_member ("value", codec_value);
            object.set_object_member ("codec", codec_object);
            var quality_object = new Json.Object ();
            quality_object.set_string_member ("value", quality);
            object.set_object_member ("quality", quality_object);
            object.set_string_member ("magnet", magnet);
            object.set_int_member ("seeders", seeders);
            object.set_int_member ("leechers", leechers);
            object.set_int_member ("completed_times", completed_times);
            object.set_string_member ("description", episode_range);
            object.set_boolean_member ("is_hardsub", is_hardsub);
            object.set_string_member ("created_at", created_at);
            object.set_string_member ("updated_at", updated_at);
            return JsonUtils.node_from_object (object);
        }
    }

    public class Episode : Object {
        public string id { get; set; default = ""; }
        public string? name { get; set; }
        // Episode zero is a valid coordinate. Sparse history entries may
        // omit the number entirely and must not overwrite that episode.
        private double ordinal_value;
        private bool has_ordinal;
        public double ordinal {
            get { return ordinal_value; }
            set { ordinal_value = value; has_ordinal = true; }
        }
        internal bool has_indexable_ordinal {
            get { return has_ordinal && ordinal.is_finite () && ordinal >= 0; }
        }
        public string? hls_480 { get; set; }
        public string? hls_720 { get; set; }
        public string? hls_1080 { get; set; }
        public int? duration;
        public SkipTimecode? opening { get; set; }
        public SkipTimecode? ending { get; set; }
        public string? preview { get; set; }
        public int sort_order { get; set; }

        public Episode () {
        }

        public Episode.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            id = JsonUtils.string_member (object, "id");
            name = JsonUtils.nullable_string_member (object, "name");
            double? number = JsonUtils.nullable_double_member (object, "ordinal");
            if (number != null) {
                ordinal = number;
            }
            hls_480 = JsonUtils.nullable_string_member (object, "hls_480");
            hls_720 = JsonUtils.nullable_string_member (object, "hls_720");
            hls_1080 = JsonUtils.nullable_string_member (object, "hls_1080");
            duration = JsonUtils.nullable_int_member (object, "duration");
            opening = SkipTimecode.from_optional_object (JsonUtils.object_member (object, "opening"));
            ending = SkipTimecode.from_optional_object (JsonUtils.object_member (object, "ending"));
            preview = poster_url (JsonUtils.object_member (object, "preview"));
            sort_order = JsonUtils.int_member (object, "sort_order");
        }

        public string? hls_url (string quality = "1080") {
            string? requested = null;
            if (quality == "1080") {
                requested = hls_1080;
            } else if (quality == "720") {
                requested = hls_720;
            } else if (quality == "480") {
                requested = hls_480;
            }
            if (requested != null && requested.length > 0) {
                return requested;
            }
            if (hls_1080 != null && hls_1080.length > 0) {
                return hls_1080;
            }
            if (hls_720 != null && hls_720.length > 0) {
                return hls_720;
            }
            if (hls_480 != null && hls_480.length > 0) {
                return hls_480;
            }
            return null;
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            object.set_string_member ("id", id);
            JsonUtils.set_nullable_string (object, "name", name);
            if (has_ordinal) {
                object.set_double_member ("ordinal", ordinal);
            }
            JsonUtils.set_nullable_string (object, "hls_480", hls_480);
            JsonUtils.set_nullable_string (object, "hls_720", hls_720);
            JsonUtils.set_nullable_string (object, "hls_1080", hls_1080);
            JsonUtils.set_nullable_int (object, "duration", duration);
            if (opening == null) {
                object.set_null_member ("opening");
            } else {
                object.set_member ("opening", opening.to_json ());
            }
            if (ending == null) {
                object.set_null_member ("ending");
            } else {
                object.set_member ("ending", ending.to_json ());
            }
            var preview_object = new Json.Object ();
            JsonUtils.set_nullable_string (preview_object, "src", preview);
            object.set_object_member ("preview", preview_object);
            object.set_int_member ("sort_order", sort_order);
            return JsonUtils.node_from_object (object);
        }
    }

    public class Release : Object {
        public int id { get; set; }
        public ReleaseName name { get; set; }
        public string alias { get; set; default = ""; }
        public string? description { get; set; }
        public string? poster { get; set; }
        public string? poster_preview { get; set; }
        public string type = "";
        public int year { get; set; }
        public string? season { get; set; }
        public string age_rating { get; set; default = ""; }
        public bool is_adult { get; set; }
        public int? episodes_total;
        public bool is_ongoing { get; set; }
        public string publish_day { get; set; default = ""; }
        public ReleaseRating? rating { get; set; }
        public int comments_count { get; set; }
        public bool is_comments_closed { get; set; }
        public Genre[] genres;
        public Episode[] episodes;
        public Member[] members;
        public Torrent[] torrents;

        public Release () {
            name = new ReleaseName ();
            genres = new Genre[0];
            episodes = new Episode[0];
            members = new Member[0];
            torrents = new Torrent[0];
        }

        public Release.from_json (Json.Node root) throws CoreError {
            this ();
            var object = JsonUtils.require_object (root);
            id = JsonUtils.int_member (object, "id");
            var name_object = JsonUtils.object_member (object, "name");
            if (name_object != null) {
                name = new ReleaseName.from_json (JsonUtils.node_from_object (name_object));
            }
            alias = JsonUtils.string_member (object, "alias");
            description = JsonUtils.nullable_string_member (object, "description");
            var poster_object = JsonUtils.object_member (object, "poster");
            poster = poster_url (poster_object);
            poster_preview = preview_image_url (poster_object);
            var type_object = JsonUtils.object_member (object, "type");
            type = type_object == null ? JsonUtils.string_member (object, "type") : JsonUtils.string_member (type_object, "value");
            year = JsonUtils.int_member (object, "year");
            var season_object = JsonUtils.object_member (object, "season");
            season = season_object == null ? JsonUtils.nullable_string_member (object, "season") : JsonUtils.nullable_string_member (season_object, "value");
            var age_object = JsonUtils.object_member (object, "age_rating");
            if (age_object == null) {
                age_rating = JsonUtils.string_member (object, "age_rating");
                is_adult = false;
            } else {
                age_rating = JsonUtils.string_member (age_object, "value");
                is_adult = JsonUtils.bool_member (age_object, "is_adult") || age_rating == "R18_PLUS";
            }
            episodes_total = JsonUtils.nullable_int_member (object, "episodes_total");
            is_ongoing = JsonUtils.bool_member (object, "is_ongoing");
            var day_object = JsonUtils.object_member (object, "publish_day");
            publish_day = day_object == null ? JsonUtils.string_member (object, "publish_day") : JsonUtils.string_member (day_object, "description");
            var rating_object = JsonUtils.object_member (object, "rating");
            if (rating_object != null) {
                rating = new ReleaseRating.from_json (JsonUtils.node_from_object (rating_object));
            }
            comments_count = JsonUtils.int_member (object, "comments_count");
            is_comments_closed = JsonUtils.bool_member (object, "is_comments_closed");

            var genre_array = JsonUtils.array_member (object, "genres");
            Genre[] parsed_genres = {};
            if (genre_array != null) {
                for (uint index = 0; index < genre_array.get_length (); index++) {
                    var element = genre_array.get_element (index);
                    if (element.get_node_type () == Json.NodeType.OBJECT) {
                        parsed_genres += new Genre.from_json (element);
                    }
                }
            }
            genres = parsed_genres;
            var episode_array = JsonUtils.array_member (object, "episodes");
            Episode[] parsed_episodes = {};
            if (episode_array != null) {
                for (uint index = 0; index < episode_array.get_length (); index++) {
                    var element = episode_array.get_element (index);
                    if (element.get_node_type () == Json.NodeType.OBJECT) {
                        parsed_episodes += new Episode.from_json (element);
                    }
                }
            }
            episodes = parsed_episodes;
            sort_episodes ();
            var member_array = JsonUtils.array_member (object, "members");
            Member[] parsed_members = {};
            if (member_array != null) {
                for (uint index = 0; index < member_array.get_length (); index++) {
                    var element = member_array.get_element (index);
                    if (element.get_node_type () == Json.NodeType.OBJECT) {
                        parsed_members += new Member.from_json (element);
                    }
                }
            }
            members = parsed_members;
            var torrent_array = JsonUtils.array_member (object, "torrents");
            Torrent[] parsed_torrents = {};
            if (torrent_array != null) {
                for (uint index = 0; index < torrent_array.get_length (); index++) {
                    var element = torrent_array.get_element (index);
                    if (element.get_node_type () == Json.NodeType.OBJECT) {
                        parsed_torrents += new Torrent.from_json (element);
                    }
                }
            }
            torrents = parsed_torrents;
        }

        private void sort_episodes () {
            for (int index = 1; index < episodes.length; index++) {
                var current = episodes[index];
                int position = index;
                while (position > 0 && episodes[position - 1].sort_order > current.sort_order) {
                    episodes[position] = episodes[position - 1];
                    position--;
                }
                episodes[position] = current;
            }
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            object.set_int_member ("id", id);
            object.set_member ("name", name.to_json ());
            object.set_string_member ("alias", alias);
            JsonUtils.set_nullable_string (object, "description", description);
            var poster_object = new Json.Object ();
            JsonUtils.set_nullable_string (poster_object, "src", poster);
            JsonUtils.set_nullable_string (poster_object, "preview", poster_preview);
            object.set_object_member ("poster", poster_object);
            object.set_string_member ("type", type);
            object.set_int_member ("year", year);
            JsonUtils.set_nullable_string (object, "season", season);
            var age_rating_object = new Json.Object ();
            age_rating_object.set_string_member ("value", age_rating);
            age_rating_object.set_boolean_member ("is_adult", is_adult);
            object.set_object_member ("age_rating", age_rating_object);
            JsonUtils.set_nullable_int (object, "episodes_total", episodes_total);
            object.set_boolean_member ("is_ongoing", is_ongoing);
            object.set_string_member ("publish_day", publish_day);
            if (rating == null) {
                object.set_null_member ("rating");
            } else {
                object.set_member ("rating", rating.to_json ());
            }
            object.set_int_member ("comments_count", comments_count);
            object.set_boolean_member ("is_comments_closed", is_comments_closed);
            var genre_array = new Json.Array ();
            foreach (var genre in genres) {
                genre_array.add_element (genre.to_json ());
            }
            object.set_array_member ("genres", genre_array);
            var episode_array = new Json.Array ();
            foreach (var episode in episodes) {
                episode_array.add_element (episode.to_json ());
            }
            object.set_array_member ("episodes", episode_array);
            var member_array = new Json.Array ();
            foreach (var member in members) {
                member_array.add_element (member.to_json ());
            }
            object.set_array_member ("members", member_array);
            var torrent_array = new Json.Array ();
            foreach (var torrent in torrents) {
                torrent_array.add_element (torrent.to_json ());
            }
            object.set_array_member ("torrents", torrent_array);
            return JsonUtils.node_from_object (object);
        }
    }
}
