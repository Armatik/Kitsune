// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class ProjectMember : Object {
        public string nickname { get; private set; }
        public string league { get; private set; }
        private int league_order;
        private int member_order;

        private ProjectMember (Json.Object entry, Json.Object team) {
            nickname = JsonUtils.string_member (entry, "nickname").strip ();
            league = JsonUtils.string_member (team, "title").strip ();
            league_order = JsonUtils.int_member (team, "sort_order", int.MAX);
            member_order = JsonUtils.int_member (entry, "sort_order", int.MAX);
        }

        private static int compare (ProjectMember a, ProjectMember b) {
            if (a.league_order != b.league_order) {
                return a.league_order < b.league_order ? -1 : 1;
            }
            if (a.league != b.league) {
                return strcmp (a.league, b.league);
            }
            if (a.member_order != b.member_order) {
                return a.member_order < b.member_order ? -1 : 1;
            }
            return strcmp (a.nickname, b.nickname);
        }

        public static GLib.List<ProjectMember> from_json (Json.Node root) throws CoreError {
            if (root.get_node_type () != Json.NodeType.ARRAY) {
                throw new CoreError.DECODE ("Expected a team roster");
            }
            var members = new GLib.List<ProjectMember> ();
            foreach (var node in root.get_array ().get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT) {
                    continue;
                }
                var entry = node.get_object ();
                var team = JsonUtils.object_member (entry, "team");
                if (team != null) {
                    var member = new ProjectMember (entry, team);
                    if (member.nickname != "" && member.league != "") {
                        members.prepend (member);
                    }
                }
            }
            members.sort (compare);
            return members;
        }
    }
}
