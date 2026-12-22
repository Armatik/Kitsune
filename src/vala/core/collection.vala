// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class CollectionEntry : Object {
        public int release_id { get; set; }
        public string type_of_collection { get; set; default = ""; }

        public CollectionEntry () {
        }

        public CollectionEntry.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            release_id = JsonUtils.int_member (object, "release_id");
            type_of_collection = JsonUtils.string_member (object, "type_of_collection");
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            object.set_int_member ("release_id", release_id);
            object.set_string_member ("type_of_collection", type_of_collection);
            return JsonUtils.node_from_object (object);
        }
    }

    public class Timecode : Object {
        public string episode_id { get; set; default = ""; }
        public double time { get; set; }
        public bool is_watched { get; set; }

        public Timecode () {
        }

        public Timecode.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            episode_id = JsonUtils.string_member (object, "episode_id");
            time = JsonUtils.double_member (object, "time");
            is_watched = JsonUtils.bool_member (object, "is_watched");
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            object.set_string_member ("episode_id", episode_id);
            object.set_double_member ("time", time);
            object.set_boolean_member ("is_watched", is_watched);
            return JsonUtils.node_from_object (object);
        }
    }

    public class ViewHistoryEpisode : Episode {
        public Release? release { get; set; }
        public int release_id { get; set; }

        public ViewHistoryEpisode () {
        }

        public ViewHistoryEpisode.from_json (Json.Node root) throws CoreError {
            base.from_json (root);
            if (id.strip ().length == 0) {
                throw new CoreError.DECODE ("Missing episode ID");
            }
            var object = JsonUtils.require_object (root);
            if (object.has_member ("release_id") && (!JsonUtils.has_type (object, "release_id", typeof (int64)) ||
                object.get_int_member ("release_id") <= 0 || object.get_int_member ("release_id") > int.MAX)) {
                throw new CoreError.DECODE ("Invalid history release ID");
            }
            release_id = JsonUtils.int_member (object, "release_id");
            var release_object = JsonUtils.object_member (object, "release");
            if (release_object != null) {
                if (!JsonUtils.has_type (release_object, "id", typeof (int64)) ||
                    release_object.get_int_member ("id") <= 0 || release_object.get_int_member ("id") > int.MAX) {
                    throw new CoreError.DECODE ("Invalid nested history release ID");
                }
                release = new Release.from_json (JsonUtils.node_from_object (release_object));
                if (release.id <= 0 || (release_id > 0 && release_id != release.id)) {
                    throw new CoreError.DECODE ("History release mismatch");
                }
                release_id = release.id;
            }
        }
    }

    public class ViewHistoryEntry : Object {
        public int id { get; set; }
        public double time { get; set; }
        public int user_id { get; set; }
        public bool is_watched { get; set; }
        public string updated_at { get; set; default = ""; }
        public string release_episode_id { get; set; default = ""; }
        public ViewHistoryEpisode? release_episode { get; set; }
        public bool has_progress { get; private set; }

        public ViewHistoryEntry () {
        }

        public ViewHistoryEntry.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            id = JsonUtils.int_member (object, "id");
            time = JsonUtils.double_member (object, "time");
            if (object.has_member ("user_id") && (!JsonUtils.has_type (object, "user_id", typeof (int64)) ||
                object.get_int_member ("user_id") <= 0 || object.get_int_member ("user_id") > int.MAX)) {
                throw new CoreError.DECODE ("Invalid history owner");
            }
            user_id = JsonUtils.int_member (object, "user_id");
            is_watched = JsonUtils.bool_member (object, "is_watched");
            updated_at = JsonUtils.string_member (object, "updated_at");
            release_episode_id = JsonUtils.string_member (object, "release_episode_id");
            if (time < 0 || !time.is_finite () || (object.has_member ("time") &&
                !JsonUtils.has_type (object, "time", typeof (int64)) &&
                !JsonUtils.has_type (object, "time", typeof (double))) ||
                (object.has_member ("is_watched") && !JsonUtils.has_type (object, "is_watched", typeof (bool)))) {
                throw new CoreError.DECODE ("Invalid watch progress");
            }
            has_progress = object.has_member ("time") && object.has_member ("is_watched");
            var episode_object = JsonUtils.object_member (object, "release_episode");
            if (episode_object != null) {
                release_episode = new ViewHistoryEpisode.from_json (JsonUtils.node_from_object (episode_object));
                if (release_episode_id.length > 0 && release_episode_id != release_episode.id) {
                    throw new CoreError.DECODE ("History episode mismatch");
                }
                release_episode_id = release_episode.id;
            }
        }
    }

    public class ViewHistoryCounts : Object {
        public int today { get; set; }
        public int yesterday { get; set; }
        public int week { get; set; }
        public int month { get; set; }
        public int unwatched { get; set; }
        public int watched { get; set; }

        public ViewHistoryCounts () {
        }

        public ViewHistoryCounts.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            today = JsonUtils.int_member (object, "today");
            yesterday = JsonUtils.int_member (object, "yesterday");
            week = JsonUtils.int_member (object, "week");
            month = JsonUtils.int_member (object, "month");
            unwatched = JsonUtils.int_member (object, "unwatched");
            watched = JsonUtils.int_member (object, "watched");
        }
    }

    public class ViewHistoryPage : Object {
        public ViewHistoryEntry[] entries { get; set; }
        public PaginationMeta meta { get; set; }
        public ViewHistoryCounts counts { get; set; }
        public bool has_total { get; private set; }

        public ViewHistoryPage () {
            entries = new ViewHistoryEntry[0];
            meta = new PaginationMeta ();
            counts = new ViewHistoryCounts ();
        }

        public ViewHistoryPage.from_json (Json.Node root) throws CoreError {
            this ();
            var object = JsonUtils.require_object (root);
            var data = JsonUtils.array_member (object, "data");
            ViewHistoryEntry[] parsed_entries = {};
            if (data == null) {
                throw new CoreError.DECODE ("Missing history data");
            }
            foreach (var element in data.get_elements ()) {
                parsed_entries += new ViewHistoryEntry.from_json (element);
            }
            entries = parsed_entries;
            var meta_object = JsonUtils.object_member (object, "meta");
            if (meta_object != null) {
                var pagination = JsonUtils.object_member (meta_object, "pagination");
                has_total = pagination != null && pagination.has_member ("total");
                meta = new PaginationMeta.from_json (JsonUtils.node_from_object (meta_object));
                var counts_object = JsonUtils.object_member (meta_object, "counts");
                if (counts_object != null) {
                    counts = new ViewHistoryCounts.from_json (JsonUtils.node_from_object (counts_object));
                }
            }
        }
    }

    public class CollectionDefinition : Object {
        public string api_type { get; construct; }
        public string tag_id { get; construct; }

        public CollectionDefinition (string api_type, string tag_id) {
            Object (api_type: api_type, tag_id: tag_id);
        }
    }

    public class CollectionRegistry : Object {
        private static CollectionDefinition[]? collections;

        private static void ensure_initialized () {
            if (collections != null) {
                return;
            }
            collections = new CollectionDefinition[] {
                new CollectionDefinition ("WATCHING", "watching"),
                new CollectionDefinition ("WATCHED", "watched"),
                new CollectionDefinition ("PLANNED", "planned"),
                new CollectionDefinition ("POSTPONED", "postponed"),
                new CollectionDefinition ("ABANDONED", "abandoned")
            };
        }

        public static CollectionDefinition[] all () {
            ensure_initialized ();
            return collections;
        }

        public static unowned CollectionDefinition? find_by_type (string api_type) {
            ensure_initialized ();
            foreach (unowned var collection in collections) {
                if (collection.api_type == api_type) {
                    return collection;
                }
            }
            return null;
        }

        public static unowned CollectionDefinition? find_by_tag (string tag_id) {
            ensure_initialized ();
            foreach (unowned var collection in collections) {
                if (collection.tag_id == tag_id) {
                    return collection;
                }
            }
            return null;
        }

        public static unowned string? tag_for_type (string api_type) {
            var collection = find_by_type (api_type);
            return collection == null ? null : collection.tag_id;
        }

        public static unowned string? type_for_tag (string tag_id) {
            var collection = find_by_tag (tag_id);
            return collection == null ? null : collection.api_type;
        }
    }
}
