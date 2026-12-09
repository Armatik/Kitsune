// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class User : Object {
        public int id { get; set; }
        public string login { get; set; default = ""; }
        public string email { get; set; default = ""; }
        public string nickname { get; set; default = ""; }
        public string? avatar { get; set; }
        public bool is_banned { get; set; }
        public string created_at { get; set; default = ""; }

        public User () {
        }

        public User.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            id = JsonUtils.int_member (object, "id");
            login = JsonUtils.string_member (object, "login");
            email = JsonUtils.string_member (object, "email");
            nickname = JsonUtils.string_member (object, "nickname");
            var avatar_object = JsonUtils.object_member (object, "avatar");
            if (avatar_object != null) {
                avatar = MediaUrl.resolve (JsonUtils.nullable_string_member (avatar_object, "preview"));
            } else {
                avatar = MediaUrl.resolve (JsonUtils.nullable_string_member (object, "avatar"));
            }
            is_banned = JsonUtils.bool_member (object, "is_banned");
            created_at = JsonUtils.string_member (object, "created_at");
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            object.set_int_member ("id", id);
            object.set_string_member ("login", login);
            object.set_string_member ("email", email);
            object.set_string_member ("nickname", nickname);
            JsonUtils.set_nullable_string (object, "avatar", avatar);
            object.set_boolean_member ("is_banned", is_banned);
            object.set_string_member ("created_at", created_at);
            return JsonUtils.node_from_object (object);
        }
    }
}
