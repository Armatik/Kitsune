// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class Franchise : Object {
        public string id { get; set; default = ""; }
        public string name { get; set; default = ""; }
        public string? name_english { get; set; }
        public string? image { get; set; }
        public int? first_year;
        public int? last_year;
        public int? total_releases;
        public int? total_episodes;
        public string? total_duration { get; set; }
        public Release[] releases;

        public Franchise () {
            releases = new Release[0];
        }

        public Franchise.from_json (Json.Node root) throws CoreError {
            this ();
            var object = JsonUtils.require_object (root);
            id = JsonUtils.string_member (object, "id");
            name = JsonUtils.string_member (object, "name");
            name_english = JsonUtils.nullable_string_member (object, "name_english");
            image = preview_image_url (JsonUtils.object_member (object, "image"));
            first_year = JsonUtils.nullable_int_member (object, "first_year");
            last_year = JsonUtils.nullable_int_member (object, "last_year");
            total_releases = JsonUtils.nullable_int_member (object, "total_releases");
            total_episodes = JsonUtils.nullable_int_member (object, "total_episodes");
            total_duration = JsonUtils.nullable_string_member (object, "total_duration");
            var release_array = JsonUtils.array_member (object, "franchise_releases");
            Release[] parsed_releases = {};
            if (release_array != null) {
                for (uint index = 0; index < release_array.get_length (); index++) {
                    var element = release_array.get_element (index);
                    if (element.get_node_type () != Json.NodeType.OBJECT) {
                        continue;
                    }
                    var release = JsonUtils.object_member (element.get_object (), "release");
                    if (release != null) {
                        parsed_releases += new Release.from_json (JsonUtils.node_from_object (release));
                    }
                }
            }
            releases = parsed_releases;
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            object.set_string_member ("id", id);
            object.set_string_member ("name", name);
            JsonUtils.set_nullable_string (object, "name_english", name_english);
            object.set_object_member ("image", normalized_preview_image (image));
            JsonUtils.set_nullable_int (object, "first_year", first_year);
            JsonUtils.set_nullable_int (object, "last_year", last_year);
            JsonUtils.set_nullable_int (object, "total_releases", total_releases);
            JsonUtils.set_nullable_int (object, "total_episodes", total_episodes);
            JsonUtils.set_nullable_string (object, "total_duration", total_duration);
            var release_array = new Json.Array ();
            foreach (var release in releases) {
                var wrapper = new Json.Object ();
                wrapper.set_member ("release", release.to_json ());
                release_array.add_element (JsonUtils.node_from_object (wrapper));
            }
            object.set_array_member ("franchise_releases", release_array);
            return JsonUtils.node_from_object (object);
        }
    }
}
