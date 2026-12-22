// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class WatchingCounts : Object {
        public int page { get; set; }
        public int watching { get; set; }
        public GLib.HashTable<string, int> episodes { get; private set; }

        private WatchingCounts () {
            episodes = new GLib.HashTable<string, int> (GLib.str_hash, GLib.str_equal);
        }

        private static int count_member (Json.Object object, string name) throws CoreError {
            if (!JsonUtils.has_type (object, name, typeof (int64))) {
                throw new CoreError.DECODE ("Invalid watching count");
            }
            int64 value = object.get_int_member (name);
            if (value < 0 || value > int.MAX) {
                throw new CoreError.DECODE ("Invalid watching count");
            }
            return (int) value;
        }

        public WatchingCounts.from_json (Json.Node root) throws CoreError {
            this ();
            var object = JsonUtils.require_object (root);
            page = count_member (object, "page");
            watching = count_member (object, "watching");
            var episode_object = JsonUtils.object_member (object, "episodes");
            if (episode_object == null) {
                throw new CoreError.DECODE ("Invalid episode watching counts");
            }
            foreach (var key in episode_object.get_members ()) {
                var value = episode_object.get_member (key);
                if (!GLib.Uuid.string_is_valid (key) ||
                    value.get_node_type () != Json.NodeType.VALUE ||
                    value.get_value_type () != typeof (int64)) {
                    throw new CoreError.DECODE ("Invalid episode watching count");
                }
                int64 count = value.get_int ();
                if (count < 0 || count > int.MAX) {
                    throw new CoreError.DECODE ("Invalid episode watching count");
                }
                if (count > 0) {
                    episodes[key.ascii_down ()] = (int) count;
                }
            }
        }
    }
}
