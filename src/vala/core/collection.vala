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
