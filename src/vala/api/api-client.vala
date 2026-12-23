// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class ApiClient : Object {
        public const string BASE_URL = "https://anilibria.top/api/v1";

        public ApiTransport transport { get; construct; }

        public ApiClient (ApiTransport transport) {
            Object (transport: transport);
        }

        private bool is_background;
        private bool resume_reads;
        private const int MAX_RATE_RETRIES = 3;

        public ApiClient.background (ApiTransport transport) {
            this (transport);
            is_background = true;
        }

        internal ApiClient.sync_reader (ApiTransport transport) {
            this.background (transport);
            resume_reads = true;
        }

        private async ApiResponse read_json (string path, GLib.Object? cancellable,
                                             RequestIdentity identity = RequestIdentity.SESSION) throws ApiError {
            uint64 generation = transport.token_generation;
            for (int attempt = 0; ; attempt++) {
                if (resume_reads) {
                    yield transport.wait_for_rate_limit (generation, cancellable);
                }
                try {
                    return yield read_once (path, cancellable, identity);
                } catch (ApiError error) {
                    if (!resume_reads || !(error is ApiError.RATE_LIMIT) || attempt >= MAX_RATE_RETRIES) {
                        throw error;
                    }
                    message ("Sync GET rate limited. Retrying in %u s (attempt %d of %d)",
                        transport.retry_after_seconds, attempt + 1, MAX_RATE_RETRIES);
                }
            }
        }

        private async ApiResponse read_once (string path, GLib.Object? cancellable,
                                             RequestIdentity identity) throws ApiError {
            ApiResponse response;
            if (identity == RequestIdentity.ANONYMOUS) {
                response = yield transport.read_public (path, cancellable,
                    is_background ? RequestPriority.BACKGROUND : RequestPriority.INTERACTIVE);
            } else {
                response = is_background ? yield transport.request_background (path, cancellable)
                    : yield transport.request_json ("GET", path, null, cancellable);
            }
            // Only a complete response can replace a local snapshot. A 202
            // or 206 can carry valid JSON while omitting existing entries.
            if (response.status != 200) {
                throw new ApiError.DECODE ("Incomplete API response");
            }
            return response;
        }

        // The cancellable is typed GLib.Object? like ApiTransport.request_json:
        // a declared GLib.Cancellable? is handed to g_task_new, and GTask then
        // reports raw G_IO_ERROR_CANCELLED from end() instead of ApiError.CANCELLED.
        public async CatalogResponse get_catalog (int page, int limit,
                                                  GLib.Object? cancellable = null) throws ApiError {
            return yield get_catalog_filtered (page, limit, null, cancellable);
        }

        public async CatalogResponse get_catalog_filtered (int page, int limit,
                                                            CatalogFilters? filters,
                                                            GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/catalog/releases?page=%d&limit=%d%s".printf (
                page, limit, filters == null ? "" : filters.query_suffix ());
            return yield decode_catalog (path, cancellable);
        }

        public async Release[] search_releases (string query,
                                                GLib.Object? cancellable = null) throws ApiError {
            var path = "/app/search/releases?query=%s".printf (GLib.Uri.escape_string (query, null, false));
            var response = yield read_json (path, cancellable);
            var body = require_body (response.body);
            if (body.get_node_type () != Json.NodeType.ARRAY) {
                throw new ApiError.DECODE ("Expected release array");
            }
            Release[] releases = {};
            try {
                foreach (var element in body.get_array ().get_elements ()) {
                    releases += new Release.from_json (element);
                }
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
            return releases;
        }

        private async Json.Node read_home (string path, GLib.Object? cancellable) throws ApiError {
            var response = yield read_json (path, cancellable, RequestIdentity.ANONYMOUS);
            return require_body (response.body);
        }

        public async HomeSchedule get_home_schedule (GLib.Object? cancellable = null) throws ApiError {
            return HomeFeed.schedule (yield read_home ("/anime/schedule/now", cancellable));
        }

        public async HomeVideo[] get_home_videos (GLib.Object? cancellable = null) throws ApiError {
            return HomeFeed.videos (yield read_home ("/media/videos?limit=4", cancellable));
        }

        public async HomePromotion[] get_home_promotions (GLib.Object? cancellable = null) throws ApiError {
            return HomeFeed.promotions (yield read_home ("/media/promotions", cancellable));
        }

        public async Release[] get_home_recommendations (int release_id,
                                                          GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/releases/recommended?limit=8";
            if (release_id > 0) {
                path += "&release_id=%d".printf (release_id);
            }
            return HomeFeed.releases (yield read_home (path, cancellable));
        }

        public async Release[] get_home_latest (GLib.Object? cancellable = null) throws ApiError {
            return HomeFeed.releases (yield read_home ("/anime/releases/latest?limit=12", cancellable), true);
        }

        public async GLib.List<ProjectMember> get_project_members (GLib.Object? cancellable = null) throws ApiError {
            var response = yield read_json ("/teams/users?include=nickname,sort_order,team,roles",
                cancellable, RequestIdentity.ANONYMOUS);
            try {
                return ProjectMember.from_json (require_body (response.body));
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async Genre[] get_genres (GLib.Object? cancellable = null) throws ApiError {
            var response = yield read_json ("/anime/genres", cancellable, RequestIdentity.ANONYMOUS);
            var body = require_body (response.body);
            if (body.get_node_type () != Json.NodeType.ARRAY) {
                throw new ApiError.DECODE ("Expected genre array");
            }
            Genre[] genres = {};
            try {
                foreach (var element in body.get_array ().get_elements ()) {
                    genres += new Genre.from_json (element);
                }
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
            return genres;
        }

        public async Franchise[] get_franchises (GLib.Object? cancellable = null) throws ApiError {
            var response = yield read_json ("/anime/franchises", cancellable, RequestIdentity.ANONYMOUS);
            var body = require_body (response.body);
            if (body.get_node_type () != Json.NodeType.ARRAY) {
                throw new ApiError.DECODE ("Expected franchise array");
            }
            Franchise[] franchises = {};
            try {
                foreach (var element in body.get_array ().get_elements ()) {
                    franchises += new Franchise.from_json (element);
                }
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
            return franchises;
        }

        public async Franchise get_franchise (string franchise_id,
                                              GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/franchises/%s".printf (GLib.Uri.escape_string (franchise_id, null, false));
            var response = yield read_json (path, cancellable);
            try {
                return new Franchise.from_json (require_body (response.body));
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async YearRange get_year_range (GLib.Object? cancellable = null) throws ApiError {
            var ascending = new CatalogFilters ();
            ascending.sorting = "YEAR_ASC";
            var oldest = yield get_catalog_filtered (1, 1, ascending, cancellable);
            int minimum = 2000;
            if (oldest.releases.length > 0 && oldest.releases[0].year > 0) {
                minimum = oldest.releases[0].year;
            }

            var descending = new CatalogFilters ();
            descending.sorting = "YEAR_DESC";
            var newest = yield get_catalog_filtered (1, 1, descending, cancellable);
            int maximum = new DateTime.now_local ().get_year ();
            if (newest.releases.length > 0 && newest.releases[0].year > 0) {
                maximum = newest.releases[0].year;
            }
            return new YearRange (minimum, maximum);
        }

        public async Release get_release (string id_or_alias,
                                          GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/releases/%s".printf (GLib.Uri.escape_string (id_or_alias, "/", false));
            var response = yield read_json (path, cancellable);
            var body = require_body (response.body);
            try {
                return new Release.from_json (body);
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async CommentPage get_release_comments (int release_id, int limit = 5,
                                                        string? cursor = null,
                                                        GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/releases/%d/comments?limit=%d".printf (release_id, limit);
            if (cursor != null) {
                path += "&cursor=%s".printf (GLib.Uri.escape_string (cursor, null, false));
            }
            var response = yield read_json (path, cancellable);
            return decode_comment_page (response.body);
        }

        public async CommentPage get_comment_replies (int release_id, string comment_id,
                                                       int limit = 50, string? cursor = null,
                                                       GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/releases/%d/comments/%s/replies?limit=%d".printf (
                release_id, GLib.Uri.escape_string (comment_id, null, false), limit);
            if (cursor != null) {
                path += "&cursor=%s".printf (GLib.Uri.escape_string (cursor, null, false));
            }
            var response = yield read_json (path, cancellable);
            return decode_comment_page (response.body);
        }

        public async Comment create_comment (int release_id, string message, string? parent_id,
                                              bool is_spoiler,
                                              GLib.Object? cancellable = null) throws ApiError {
            require_online_mutation ();
            if (release_id <= 0 || message.strip ().length == 0) {
                throw new ApiError.HTTP_CLIENT ("Release ID and nonempty message are required");
            }
            var object = new Json.Object ();
            object.set_string_member ("message", message);
            if (parent_id == null) {
                object.set_null_member ("parent_id");
            } else {
                object.set_string_member ("parent_id", parent_id);
            }
            object.set_boolean_member ("is_spoiler", is_spoiler);
            var path = "/anime/releases/%d/comments".printf (release_id);
            var response = yield transport.mutate ("POST", path,
                JsonUtils.node_from_object (object), cancellable);
            try {
                var comment = new Comment.from_json (require_body (response.body));
                if (comment.id.length == 0) {
                    throw new ApiError.DECODE ("Returned comment has no server ID");
                }
                return comment;
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async void set_comment_liked (int release_id, string comment_id, bool liked,
                                              GLib.Object? cancellable = null) throws ApiError {
            require_online_mutation ();
            if (release_id <= 0) {
                throw new ApiError.HTTP_CLIENT ("Valid release ID is required");
            }
            var path = "/anime/releases/%d/comments/%s/like".printf (
                release_id, GLib.Uri.escape_string (comment_id, null, false));
            yield transport.mutate (liked ? "POST" : "DELETE", path, null, cancellable);
        }

        public async OwnRating get_own_rating (int release_id,
                                               GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/releases/%d/rating".printf (release_id);
            var response = yield read_json (path, cancellable);
            return decode_own_rating (response.body, release_id);
        }

        public async OwnRating set_own_rating (int release_id, int score,
                                               GLib.Object? cancellable = null) throws ApiError {
            require_online_mutation ();
            if (score < 1 || score > 10) {
                throw new ApiError.HTTP_CLIENT ("Score must be between 1 and 10");
            }
            var object = new Json.Object ();
            object.set_int_member ("score", score);
            var path = "/anime/releases/%d/rating".printf (release_id);
            var response = yield transport.mutate ("POST", path,
                JsonUtils.node_from_object (object), cancellable);
            return decode_own_rating (response.body, release_id);
        }

        public async OwnRating clear_own_rating (int release_id,
                                                 GLib.Object? cancellable = null) throws ApiError {
            require_online_mutation ();
            var path = "/anime/releases/%d/rating".printf (release_id);
            var response = yield transport.mutate ("DELETE", path, null, cancellable);
            return decode_own_rating (response.body, release_id);
        }

        public async Json.Node get_release_raw (string id_or_alias,
                                                GLib.Object? cancellable = null) throws ApiError {
            var document = yield get_release_document (id_or_alias, cancellable);
            return document.root;
        }

        internal async ReleaseDocument get_release_document (string id_or_alias,
                                                              GLib.Object? cancellable) throws ApiError {
            var path = "/anime/releases/%s".printf (GLib.Uri.escape_string (id_or_alias, "/", false));
            var response = yield read_json (path, cancellable, RequestIdentity.ANONYMOUS);
            return new ReleaseDocument (require_body (response.body), response.public_bytes);
        }

        public async Franchise? get_franchise_for_release (int release_id,
                                                           GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/franchises/release/%d".printf (release_id);
            var response = yield read_json (path, cancellable);
            if (response.body == null || response.body.get_node_type () != Json.NodeType.ARRAY) {
                return null;
            }
            var list = response.body.get_array ();
            if (list.get_length () == 0) {
                return null;
            }
            try {
                return new Franchise.from_json (list.get_element (0));
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async string login (string login, string password,
                                   GLib.Object? cancellable = null) throws ApiError {
            var object = new Json.Object ();
            object.set_string_member ("login", login);
            object.set_string_member ("password", password);
            var response = yield transport.authenticate ("/accounts/users/auth/login",
                JsonUtils.node_from_object (object), cancellable);
            return parse_token (require_body (response.body));
        }

        public async void logout (GLib.Object? cancellable = null) throws ApiError {
            yield transport.request_json ("POST", "/accounts/users/auth/logout", null, cancellable);
        }

        public async Json.Node get_otp (string device_id,
                                        GLib.Object? cancellable = null) throws ApiError {
            var object = new Json.Object ();
            object.set_string_member ("device_id", device_id);
            var response = yield transport.authenticate ("/accounts/otp/get",
                JsonUtils.node_from_object (object), cancellable);
            var body = require_body (response.body);
            if (body.get_node_type () != Json.NodeType.OBJECT) {
                throw new ApiError.DECODE ("Expected OTP object");
            }
            return body;
        }

        public async string login_otp (string code, string device_id,
                                       GLib.Object? cancellable = null) throws ApiError {
            var object = new Json.Object ();
            object.set_string_member ("code", code);
            object.set_string_member ("device_id", device_id);
            var response = yield transport.authenticate ("/accounts/otp/login",
                JsonUtils.node_from_object (object), cancellable);
            return parse_token (require_body (response.body));
        }

        public async User get_profile (GLib.Object? cancellable = null) throws ApiError {
            var response = yield read_json ("/accounts/users/me/profile", cancellable);
            try {
                var body = require_body (response.body);
                var object = JsonUtils.require_object (body);
                if (!JsonUtils.has_type (object, "id", typeof (int64)) ||
                    object.get_int_member ("id") < 1 || object.get_int_member ("id") > int.MAX) {
                    throw new ApiError.DECODE ("Invalid account ID");
                }
                return new User.from_json (body);
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async int[] get_favorite_ids (GLib.Object? cancellable = null) throws ApiError {
            var response = yield read_json ("/accounts/users/me/favorites/ids", cancellable);
            return MembershipResponse.favorites (require_body (response.body));
        }

        public async CollectionEntry[] get_collection_ids (GLib.Object? cancellable = null) throws ApiError {
            var response = yield read_json ("/accounts/users/me/collections/ids", cancellable);
            return MembershipResponse.collections (require_body (response.body));
        }

        public async void add_favorites (int[] release_ids,
                                         GLib.Object? cancellable = null) throws ApiError {
            require_online_mutation ();
            // The caller can free or change the array as soon as begin()
            // returns. Verify the same IDs that went on the wire.
            int[] submitted = release_ids;
            var response = yield transport.mutate ("POST", "/accounts/users/me/favorites",
                release_ids_body (submitted), cancellable);
            MembershipResponse.check_favorites (response, submitted, true);
        }

        public async void remove_favorites (int[] release_ids,
                                            GLib.Object? cancellable = null) throws ApiError {
            require_online_mutation ();
            int[] submitted = release_ids;
            var response = yield transport.mutate ("DELETE", "/accounts/users/me/favorites",
                release_ids_body (submitted), cancellable);
            MembershipResponse.check_favorites (response, submitted, false);
        }

        public async void add_to_collection (int release_id, string collection_type,
                                             GLib.Object? cancellable = null) throws ApiError {
            yield change_collections ({release_id}, collection_type, cancellable);
        }

        public async void remove_from_collection (int[] release_ids,
                                                  GLib.Object? cancellable = null) throws ApiError {
            yield change_collections (release_ids, null, cancellable);
        }

        // Preserve the returned snapshot for the sync dispatcher. It may
        // supersede a previous read of the next release in the queue.
        internal async Json.Object? change_collections (int[] release_ids, string? destination,
                                                       GLib.Object? cancellable = null) throws ApiError {
            require_online_mutation ();
            int[] submitted = release_ids;
            var response = yield transport.mutate (destination == null ? "DELETE" : "POST",
                "/accounts/users/me/collections", release_ids_body (submitted, destination), cancellable);
            return MembershipResponse.check_collections (response, submitted, destination);
        }

        public async ViewHistoryPage get_view_history (int page, int limit,
                                                        GLib.Object? cancellable = null) throws ApiError {
            return yield get_filtered_history (page, limit, null, null, cancellable);
        }

        public async ViewHistoryPage get_filtered_history (int page, int limit, string? period,
                                                          string? status, GLib.Object? cancellable = null) throws ApiError {
            if (page < 1 || limit < 1 ||
                (period != null && !(period in new string[] { "today", "yesterday", "week", "month" })) ||
                (status != null && status != "watched" && status != "unwatched")) {
                throw new ApiError.HTTP_CLIENT ("Invalid history filter");
            }
            var path = "/accounts/users/me/views/history?page=%d&limit=%d".printf (page, limit);
            if (period != null) {
                path += "&f%5Bperiod%5D=" + period;
            }
            if (status != null) {
                path += "&f%5Bstatus%5D=" + status;
            }
            var response = yield read_json (path, cancellable);
            return decode_history_page (require_body (response.body), page, limit);
        }

        public static ViewHistoryPage decode_history_page (Json.Node body, int page, int limit) throws ApiError {
            try {
                var object = JsonUtils.require_object (body);
                var meta = JsonUtils.object_member (object, "meta");
                var pagination = meta != null ? JsonUtils.object_member (meta, "pagination") : null;
                if (pagination == null || !JsonUtils.has_type (pagination, "current_page", typeof (int64)) ||
                    !JsonUtils.has_type (pagination, "total_pages", typeof (int64))) {
                    throw new ApiError.DECODE ("Missing history pagination");
                }
                // Validate before PaginationMeta narrows JSON int64 values.
                // A short or contradictory page cannot authorize a reset.
                foreach (string key in new string[] { "current_page", "total_pages", "total", "count" }) {
                    if (pagination.has_member (key) &&
                        (!JsonUtils.has_type (pagination, key, typeof (int64)) ||
                         pagination.get_int_member (key) < 0 || pagination.get_int_member (key) > int.MAX)) {
                        throw new ApiError.DECODE ("Invalid history pagination");
                    }
                }
                var history = new ViewHistoryPage.from_json (body);
                int rows = history.entries.length;
                int pages = history.meta.last_page;
                if (history.meta.current_page != page || rows > limit ||
                    (pagination.has_member ("count") && pagination.get_int_member ("count") != rows) ||
                    (rows == 0 ? (page != 1 || pages > 1) : pages < page) ||
                    (history.has_total && (history.meta.total < rows ||
                     (pages <= 1 && history.meta.total != rows)))) {
                    throw new ApiError.DECODE ("Inconsistent history pagination");
                }
                foreach (var item in history.entries) {
                    if (item.release_episode_id.strip ().length == 0) {
                        throw new ApiError.DECODE ("Missing history episode");
                    }
                }
                return history;
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async ViewHistoryEntry[] get_release_timecodes (string id_or_alias,
                                                                GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/releases/%s/episodes/timecodes".printf (
                GLib.Uri.escape_string (id_or_alias, "/", false));
            var response = yield read_json (path, cancellable);
            return decode_view_history_entries (response.body);
        }

        public async ViewHistoryEpisode get_episode (string episode_id,
                                                      GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/releases/episodes/%s".printf (
                GLib.Uri.escape_string (episode_id, null, false));
            var response = yield read_json (path, cancellable, RequestIdentity.ANONYMOUS);
            try {
                var episode = new ViewHistoryEpisode.from_json (require_body (response.body));
                if (episode.id != episode_id) {
                    throw new ApiError.DECODE ("Unexpected episode ID");
                }
                return episode;
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async ViewHistoryEntry get_episode_timecode (string episode_id,
                                                             GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/releases/episodes/%s/timecode".printf (
                GLib.Uri.escape_string (episode_id, null, false));
            var response = yield read_json (path, cancellable);
            try {
                var entry = new ViewHistoryEntry.from_json (require_body (response.body));
                if (entry.release_episode_id != episode_id) {
                    throw new ApiError.DECODE ("Unexpected episode timecode");
                }
                return entry;
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async Json.Node get_timecodes (GLib.Object? cancellable = null) throws ApiError {
            var response = yield read_json ("/accounts/users/me/views/timecodes", cancellable);
            var body = require_body (response.body);
            if (body.get_node_type () != Json.NodeType.ARRAY) {
                throw new ApiError.DECODE ("Expected timecode array");
            }
            return body;
        }

        public async void save_timecodes (Timecode[] timecodes,
                                          GLib.Object? cancellable = null) throws ApiError {
            require_online_mutation ();
            if (timecodes.length == 0 || timecodes.length > 1000) {
                throw new ApiError.HTTP_CLIENT ("Invalid timecode batch size");
            }
            var array = new Json.Array ();
            foreach (var timecode in timecodes) {
                if (timecode.episode_id.strip ().length == 0 || !timecode.time.is_finite () || timecode.time < 0) {
                    throw new ApiError.HTTP_CLIENT ("Invalid timecode");
                }
                var object = new Json.Object ();
                object.set_string_member ("release_episode_id", timecode.episode_id);
                object.set_double_member ("time", timecode.time);
                object.set_boolean_member ("is_watched", timecode.is_watched);
                array.add_element (JsonUtils.node_from_object (object));
            }
            var body = new Json.Node (Json.NodeType.ARRAY);
            body.set_array (array);
            yield transport.mutate ("POST", "/accounts/users/me/views/timecodes", body, cancellable);
        }

        public async void delete_timecodes (string[] episode_ids,
                                            GLib.Object? cancellable = null) throws ApiError {
            require_online_mutation ();
            if (episode_ids.length == 0 || episode_ids.length > 1000) {
                throw new ApiError.HTTP_CLIENT ("Invalid timecode batch size");
            }
            var array = new Json.Array ();
            foreach (var episode_id in episode_ids) {
                if (episode_id.strip ().length == 0) {
                    throw new ApiError.HTTP_CLIENT ("Missing episode ID");
                }
                var object = new Json.Object ();
                object.set_string_member ("release_episode_id", episode_id);
                array.add_element (JsonUtils.node_from_object (object));
            }
            var body = new Json.Node (Json.NodeType.ARRAY);
            body.set_array (array);
            yield transport.mutate ("DELETE", "/accounts/users/me/views/timecodes", body, cancellable);
        }

        private void require_online_mutation () throws ApiError {
            if (transport.offline) {
                throw new ApiError.TRANSPORT ("Account mutations are unavailable offline");
            }
        }

        private static string parse_token (Json.Node body) throws ApiError {
            try {
                var object = JsonUtils.require_object (body);
                if (!JsonUtils.has_type (object, "token", typeof (string))) {
                    throw new ApiError.DECODE ("Missing token");
                }
                var token = object.get_string_member ("token");
                if (token.length == 0) {
                    throw new ApiError.DECODE ("Empty token");
                }
                return token;
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        private static Json.Node release_ids_body (int[] release_ids, string? collection_type = null) {
            var array = new Json.Array ();
            foreach (var release_id in release_ids) {
                var object = new Json.Object ();
                object.set_int_member ("release_id", release_id);
                if (collection_type != null) {
                    object.set_string_member ("type_of_collection", collection_type);
                }
                array.add_element (JsonUtils.node_from_object (object));
            }
            var body = new Json.Node (Json.NodeType.ARRAY);
            body.set_array (array);
            return body;
        }

        private static ViewHistoryEntry[] decode_view_history_entries (Json.Node? body) throws ApiError {
            var root = require_body (body);
            if (root.get_node_type () != Json.NodeType.ARRAY) {
                throw new ApiError.DECODE ("Expected view history array");
            }
            ViewHistoryEntry[] entries = {};
            try {
                foreach (var element in root.get_array ().get_elements ()) {
                    var item = new ViewHistoryEntry.from_json (element);
                    if (item.release_episode_id.strip ().length == 0) {
                        throw new ApiError.DECODE ("Missing episode ID");
                    }
                    entries += item;
                }
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
            return entries;
        }

        private static OwnRating decode_own_rating (Json.Node? body, int expected_id) throws ApiError {
            try {
                var rating = new OwnRating.from_json (require_body (body));
                if (rating.release_id != expected_id) {
                    throw new ApiError.DECODE ("Wrong release in rating response");
                }
                return rating;
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        private static CommentPage decode_comment_page (Json.Node? body) throws ApiError {
            try {
                return new CommentPage.from_json (require_body (body));
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        private async CatalogResponse decode_catalog (string path,
                                                       GLib.Object? cancellable) throws ApiError {
            var response = yield read_json (path, cancellable);
            try {
                var body = require_body (response.body);
                var items = JsonUtils.array_member (JsonUtils.require_object (body), "data");
                if (items == null) {
                    throw new ApiError.DECODE ("Expected catalog data array");
                }
                var catalog = new CatalogResponse.from_json (body);
                if (catalog.releases.length != items.get_length ()) {
                    throw new ApiError.DECODE ("Invalid catalog entry");
                }
                return catalog;
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        private static Json.Node require_body (Json.Node? body) throws ApiError {
            if (body == null) {
                throw new ApiError.DECODE ("Empty response body");
            }
            return body;
        }
    }
}
