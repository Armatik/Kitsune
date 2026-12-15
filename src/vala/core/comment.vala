// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class CommentAuthor : Object {
        public int? id { get; set; }
        public string nickname { get; set; default = ""; }
        public string? avatar_thumbnail { get; set; }

        public CommentAuthor () {
        }

        public CommentAuthor.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            id = JsonUtils.nullable_int_member (object, "id");
            nickname = JsonUtils.string_member (object, "nickname");

            var avatar = JsonUtils.object_member (object, "avatar");
            if (avatar == null) {
                return;
            }
            var optimized = JsonUtils.object_member (avatar, "optimized");
            if (optimized != null) {
                avatar_thumbnail = MediaUrl.resolve (JsonUtils.nullable_string_member (optimized, "thumbnail"));
                if (avatar_thumbnail != null) {
                    return;
                }
            }
            avatar_thumbnail = MediaUrl.resolve (JsonUtils.nullable_string_member (avatar, "thumbnail"));
            if (avatar_thumbnail != null) {
                return;
            }
            if (optimized != null) {
                avatar_thumbnail = MediaUrl.resolve (JsonUtils.nullable_string_member (optimized, "preview"));
                if (avatar_thumbnail != null) {
                    return;
                }
            }
            avatar_thumbnail = MediaUrl.resolve (JsonUtils.nullable_string_member (avatar, "preview"));
        }
    }

    public class Comment : Object {
        public string id { get; set; default = ""; }
        public string? parent_id { get; set; }
        public string message { get; set; default = ""; }
        public bool is_spoiler { get; set; }
        public bool is_spoiler_by_moderator { get; set; }
        public string? status { get; set; }
        public int likes_count { get; set; }
        public int replies_count { get; set; }
        public bool is_liked { get; set; }
        public bool is_editable { get; set; }
        public string? edited_at { get; set; }
        public string created_at { get; set; default = ""; }
        public CommentAuthor author { get; set; }
        public Comment[] replies { get; set; }
        public bool is_tombstone { get { return status != null; } }

        public Comment () {
            author = new CommentAuthor ();
            replies = {};
        }

        private static int count_member (Json.Object object, string name) throws CoreError {
            if (!JsonUtils.has_type (object, name, typeof (int64))) {
                return 0;
            }
            int64 value = object.get_int_member (name);
            if (value < 0 || value > int.MAX) {
                throw new CoreError.DECODE ("Invalid comment count");
            }
            return (int) value;
        }

        public Comment.from_json (Json.Node root) throws CoreError {
            this ();
            var object = JsonUtils.require_object (root);
            id = JsonUtils.string_member (object, "id");
            parent_id = JsonUtils.nullable_string_member (object, "parent_id");
            message = JsonUtils.string_member (object, "message");
            is_spoiler = JsonUtils.bool_member (object, "is_spoiler");
            is_spoiler_by_moderator = JsonUtils.bool_member (object, "is_spoiler_by_moderator");
            status = JsonUtils.nullable_string_member (object, "status");
            likes_count = count_member (object, "likes_count");
            replies_count = count_member (object, "replies_count");
            is_liked = JsonUtils.bool_member (object, "is_liked");
            is_editable = JsonUtils.bool_member (object, "is_editable");
            edited_at = JsonUtils.nullable_string_member (object, "edited_at");
            created_at = JsonUtils.string_member (object, "created_at");

            var author_object = JsonUtils.object_member (object, "author");
            if (author_object != null) {
                author = new CommentAuthor.from_json (JsonUtils.node_from_object (author_object));
            }

            if (!object.has_member ("replies") ||
                object.get_member ("replies").get_node_type () == Json.NodeType.NULL) {
                return;
            }
            var source = JsonUtils.array_member (object, "replies");
            if (source == null) {
                throw new CoreError.DECODE ("Invalid comment replies");
            }
            Comment[] parsed_replies = {};
            foreach (var element in source.get_elements ()) {
                parsed_replies += new Comment.from_json (element);
            }
            replies = parsed_replies;
        }
    }

    public class CommentPage : Object {
        public Comment[] comments { get; set; }
        public string? next_cursor { get; set; }
        public bool has_more { get; set; }
        public int comments_count { get; set; }

        public CommentPage () {
            comments = {};
        }

        public CommentPage.from_json (Json.Node root) throws CoreError {
            this ();
            var object = JsonUtils.require_object (root);
            var data = JsonUtils.array_member (object, "data");
            var meta = JsonUtils.object_member (object, "meta");
            var pagination = meta == null ? null : JsonUtils.object_member (meta, "cursor") ?? meta;
            if (data == null || meta == null ||
                !pagination.has_member ("next") ||
                !JsonUtils.has_type (pagination, "has_more", typeof (bool)) ||
                !JsonUtils.has_type (meta, "comments_count", typeof (int64))) {
                throw new CoreError.DECODE ("Invalid comment page");
            }
            var next = pagination.get_member ("next");
            if (next.get_node_type () == Json.NodeType.VALUE &&
                next.get_value_type () == typeof (string)) {
                next_cursor = next.get_string ();
            } else if (next.get_node_type () != Json.NodeType.NULL) {
                throw new CoreError.DECODE ("Invalid comment cursor");
            }
            has_more = pagination.get_boolean_member ("has_more");
            int64 total = meta.get_int_member ("comments_count");
            if (total < 0 || total > int.MAX) {
                throw new CoreError.DECODE ("Invalid comments count");
            }
            comments_count = (int) total;
            Comment[] parsed_comments = {};
            foreach (var element in data.get_elements ()) {
                parsed_comments += new Comment.from_json (element);
            }
            comments = parsed_comments;
        }
    }
}
