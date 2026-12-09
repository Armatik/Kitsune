// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class PaginationMeta : Object {
        public int current_page { get; set; default = 1; }
        public int last_page { get; set; default = 1; }
        public int total { get; set; }

        public PaginationMeta () {
        }

        public PaginationMeta.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            var pagination = JsonUtils.object_member (object, "pagination");
            if (pagination == null) {
                pagination = object;
            }
            current_page = JsonUtils.int_member (pagination, "current_page", 1);
            last_page = JsonUtils.int_member (pagination, "total_pages", JsonUtils.int_member (pagination, "last_page", 1));
            total = JsonUtils.int_member (pagination, "total");
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            var pagination = new Json.Object ();
            pagination.set_int_member ("current_page", current_page);
            pagination.set_int_member ("total_pages", last_page);
            pagination.set_int_member ("total", total);
            object.set_object_member ("pagination", pagination);
            return JsonUtils.node_from_object (object);
        }
    }

    public class CatalogResponse : Object {
        public Release[] releases;
        public PaginationMeta meta { get; set; }

        public CatalogResponse () {
            releases = new Release[0];
            meta = new PaginationMeta ();
        }

        public CatalogResponse.from_json (Json.Node root) throws CoreError {
            this ();
            var object = JsonUtils.require_object (root);
            var release_array = JsonUtils.array_member (object, "data");
            Release[] parsed_releases = {};
            if (release_array != null) {
                for (uint index = 0; index < release_array.get_length (); index++) {
                    var element = release_array.get_element (index);
                    if (element.get_node_type () == Json.NodeType.OBJECT) {
                        parsed_releases += new Release.from_json (element);
                    }
                }
            }
            releases = parsed_releases;
            var meta_object = JsonUtils.object_member (object, "meta");
            if (meta_object != null) {
                meta = new PaginationMeta.from_json (JsonUtils.node_from_object (meta_object));
            }
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            var release_array = new Json.Array ();
            foreach (var release in releases) {
                release_array.add_element (release.to_json ());
            }
            object.set_array_member ("data", release_array);
            object.set_member ("meta", meta.to_json ());
            return JsonUtils.node_from_object (object);
        }
    }
}
