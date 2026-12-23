// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class HomeEntry : Object {
        public Release release;
        public double published;
        public double duration;
        public double expected;
        public bool complete;
    }

    public class HomeSchedule : Object {
        public HomeEntry[] yesterday = {};
        public HomeEntry[] today = {};
        public HomeEntry[] tomorrow = {};
    }

    public class HomeVideo : Object {
        public string title = "";
        public string url = "";
        public string image = "";
    }

    public class HomePromotion : Object {
        public string title = "";
        public string image = "";
        public Release? release;
        public string url = "";
        public string description = "";
    }

    internal class HomeFeed : Object {
        private static unowned Json.Array items (Json.Node root) throws ApiError {
            if (root.get_node_type () != Json.NodeType.ARRAY) {
                throw new ApiError.DECODE ("Expected home feed array");
            }
            return root.get_array ();
        }

        private static Release decode_release (Json.Node? node, bool latest_only = false) throws ApiError {
            try {
                var object = JsonUtils.require_object (node);
                var release = new Release.from_json (node);
                if (release.id <= 0 || release.name.main.strip () == "") {
                    throw new ApiError.DECODE ("Missing home release details");
                }
                if (latest_only) {
                    var latest = JsonUtils.object_member (object, "latest_episode");
                    Episode? episode = latest != null ? new Episode.from_json (JsonUtils.node_from_object (latest)) : null;
                    if (episode == null || episode.ordinal <= 0) {
                        episode = null;
                        foreach (var candidate in release.episodes) {
                            if (candidate.ordinal > (episode == null ? 0 : episode.ordinal)) episode = candidate;
                        }
                    }
                    release.episodes = episode == null ? new Episode[0] : new Episode[] { episode };
                }
                return release;
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        internal static Release[] releases (Json.Node root, bool latest_only = false) throws ApiError {
            Release[] result = {};
            foreach (var node in items (root).get_elements ()) {
                result += decode_release (node, latest_only);
            }
            return result;
        }

        private static HomeEntry[] day (Json.Object root, string name) throws ApiError, CoreError {
            var entries = JsonUtils.array_member (root, name);
            if (entries == null) {
                throw new ApiError.DECODE ("Expected schedule day array");
            }
            HomeEntry[] result = {};
            foreach (var node in entries.get_elements ()) {
                var object = JsonUtils.require_object (node);
                var episode = JsonUtils.object_member (object, "published_release_episode");
                result += new HomeEntry () {
                    release = decode_release (object.get_member ("release")),
                    published = episode == null ? 0 : JsonUtils.double_member (episode, "ordinal"),
                    duration = episode == null ? 0 : JsonUtils.double_member (episode, "duration"),
                    expected = JsonUtils.double_member (object, "next_release_episode_number"),
                    complete = JsonUtils.bool_member (object, "full_season_is_released")
                };
            }
            return result;
        }

        internal static HomeSchedule schedule (Json.Node root) throws ApiError {
            try {
                var object = JsonUtils.require_object (root);
                return new HomeSchedule () {
                    yesterday = day (object, "yesterday"),
                    today = day (object, "today"),
                    tomorrow = day (object, "tomorrow")
                };
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        private static bool allowed_link (string value, bool promotion) {
            if (!value.has_prefix ("https://") || value.contains ("\\") ||
                MediaUrl.resolve (value) == null) {
                return false;
            }
            try {
                var uri = Uri.parse (value, UriFlags.NONE);
                if (uri.get_userinfo () != null || (uri.get_port () != -1 && uri.get_port () != 443)) {
                    return false;
                }
                string? host = uri.get_host ();
                if (promotion && (host == "t.me" || host == "aniliberty.top" || host == "anilibria.top")) {
                    return true;
                }
                return host == "www.youtube.com" || host == "youtube.com" || host == "youtu.be";
            } catch (UriError error) {
                return false;
            }
        }

        internal static HomeVideo[] videos (Json.Node root) throws ApiError {
            HomeVideo[] result = {};
            foreach (var node in items (root).get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT) {
                    continue;
                }
                var item = node.get_object ();
                string url = JsonUtils.string_member (item, "url");
                string title = JsonUtils.string_member (item, "title").strip ();
                if (title != "" && allowed_link (url, false) && !JsonUtils.bool_member (item, "is_ad")) {
                    result += new HomeVideo () { title = title, url = url, image = flat_preview_image (item) ?? "" };
                }
            }
            return result;
        }

        internal static HomePromotion[] promotions (Json.Node root) throws ApiError {
            HomePromotion[] result = {};
            foreach (var node in items (root).get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT) {
                    continue;
                }
                var item = node.get_object ();
                if (JsonUtils.bool_member (item, "is_ad", true)) {
                    continue;
                }
                string url = JsonUtils.string_member (item, "url");
                if (url != "" && !allowed_link (url, true)) {
                    continue;
                }
                var release = JsonUtils.object_member (item, "release");
                var promotion = new HomePromotion () {
                    title = JsonUtils.string_member (item, "title").strip (),
                    description = JsonUtils.string_member (item, "description").strip (),
                    image = flat_preview_image (item) ?? "",
                    url = url
                };
                if (release != null) {
                    promotion.release = decode_release (item.get_member ("release"));
                    if (promotion.title == "") {
                        promotion.title = promotion.release.name.main;
                    }
                }
                if (promotion.title != "") {
                    result += promotion;
                }
            }
            return result;
        }
    }
}
