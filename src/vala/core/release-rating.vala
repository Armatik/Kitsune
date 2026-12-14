// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class ReleaseRating : Object {
        public double? average { get; set; }
        public int votes { get; set; }
        public int[] distribution { get; private set; }

        public ReleaseRating () {
            distribution = new int[10];
        }

        public ReleaseRating.from_json (Json.Node root) throws CoreError {
            this ();
            var object = JsonUtils.require_object (root);
            average = JsonUtils.nullable_double_member (object, "average");
            votes = JsonUtils.int_member (object, "votes");
            if (votes < 0) {
                throw new CoreError.DECODE ("Negative rating votes");
            }
            var source = JsonUtils.object_member (object, "distribution");
            if (source == null) {
                throw new CoreError.DECODE ("Missing rating distribution");
            }
            for (int score = 1; score <= 10; score++) {
                string key = score.to_string ();
                if (!JsonUtils.has_type (source, key, typeof (int64))) {
                    throw new CoreError.DECODE ("Missing rating score");
                }
                int count = (int) source.get_int_member (key);
                if (count < 0) {
                    throw new CoreError.DECODE ("Negative rating count");
                }
                distribution[score - 1] = count;
            }
        }

        public Json.Node to_json () {
            var object = new Json.Object ();
            if (average == null) {
                object.set_null_member ("average");
            } else {
                object.set_double_member ("average", average);
            }
            object.set_int_member ("votes", votes);
            var distribution_object = new Json.Object ();
            for (int score = 1; score <= 10; score++) {
                distribution_object.set_int_member (score.to_string (), distribution[score - 1]);
            }
            object.set_object_member ("distribution", distribution_object);
            return JsonUtils.node_from_object (object);
        }
    }

    public class OwnRating : Object {
        public int release_id { get; set; }
        public int? score { get; set; }

        public OwnRating.from_json (Json.Node root) throws CoreError {
            var object = JsonUtils.require_object (root);
            if (!JsonUtils.has_type (object, "release_id", typeof (int64)) ||
                !object.has_member ("score")) {
                throw new CoreError.DECODE ("Invalid own rating");
            }
            release_id = (int) object.get_int_member ("release_id");
            var score_node = object.get_member ("score");
            if (score_node.get_node_type () == Json.NodeType.NULL) {
                score = null;
                return;
            }
            if (!JsonUtils.has_type (object, "score", typeof (int64))) {
                throw new CoreError.DECODE ("Invalid own rating score");
            }
            int parsed_score = (int) object.get_int_member ("score");
            if (parsed_score < 1 || parsed_score > 10) {
                throw new CoreError.DECODE ("Own rating score must be between 1 and 10");
            }
            score = parsed_score;
        }
    }
}
