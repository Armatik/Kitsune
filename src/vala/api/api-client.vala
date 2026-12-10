// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class ApiClient : Object {
        public const string BASE_URL = "https://anilibria.top/api/v1";

        public ApiTransport transport { get; construct; }

        public ApiClient (ApiTransport transport) {
            Object (transport: transport);
        }

        // The cancellable is typed GLib.Object? like ApiTransport.request_json:
        // a declared GLib.Cancellable? is handed to g_task_new, and GTask then
        // reports raw G_IO_ERROR_CANCELLED from end() instead of ApiError.CANCELLED.
        public async CatalogResponse get_catalog (int page, int limit,
                                                  GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/catalog/releases?page=%d&limit=%d".printf (page, limit);
            var response = yield transport.request_json ("GET", path, null, cancellable);
            var body = require_body (response.body);
            try {
                return new CatalogResponse.from_json (body);
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async Release get_release (string id_or_alias,
                                          GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/releases/%s".printf (GLib.Uri.escape_string (id_or_alias, "/", false));
            var response = yield transport.request_json ("GET", path, null, cancellable);
            var body = require_body (response.body);
            try {
                return new Release.from_json (body);
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async Json.Node get_release_raw (string id_or_alias,
                                                GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/releases/%s".printf (GLib.Uri.escape_string (id_or_alias, "/", false));
            var response = yield transport.request_json ("GET", path, null, cancellable);
            return require_body (response.body);
        }

        public async Franchise? get_franchise_for_release (int release_id,
                                                           GLib.Object? cancellable = null) throws ApiError {
            var path = "/anime/franchises/release/%d".printf (release_id);
            var response = yield transport.request_json ("GET", path, null, cancellable);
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
            var response = yield transport.request_json ("POST", "/accounts/users/auth/login",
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
            var response = yield transport.request_json ("POST", "/accounts/otp/get",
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
            var response = yield transport.request_json ("POST", "/accounts/otp/login",
                JsonUtils.node_from_object (object), cancellable);
            return parse_token (require_body (response.body));
        }

        public async User get_profile (GLib.Object? cancellable = null) throws ApiError {
            var response = yield transport.request_json ("GET", "/accounts/users/me/profile", null, cancellable);
            try {
                return new User.from_json (require_body (response.body));
            } catch (CoreError error) {
                throw new ApiError.DECODE (error.message);
            }
        }

        public async int[] get_favorite_ids (GLib.Object? cancellable = null) throws ApiError {
            var response = yield transport.request_json ("GET", "/accounts/users/me/favorites/ids", null, cancellable);
            var body = require_body (response.body);
            if (body.get_node_type () != Json.NodeType.ARRAY) {
                throw new ApiError.DECODE ("Expected favorite ID array");
            }
            int[] ids = {};
            foreach (var element in body.get_array ().get_elements ()) {
                if (element.get_node_type () != Json.NodeType.VALUE ||
                    element.get_value_type () != typeof (int64)) {
                    throw new ApiError.DECODE ("Invalid favorite ID");
                }
                ids += (int) element.get_int ();
            }
            return ids;
        }

        public async CollectionEntry[] get_collection_ids (GLib.Object? cancellable = null) throws ApiError {
            var response = yield transport.request_json ("GET", "/accounts/users/me/collections/ids", null, cancellable);
            var body = require_body (response.body);
            if (body.get_node_type () != Json.NodeType.ARRAY) {
                throw new ApiError.DECODE ("Expected collection array");
            }
            CollectionEntry[] entries = {};
            foreach (var element in body.get_array ().get_elements ()) {
                var entry = new CollectionEntry ();
                if (element.get_node_type () == Json.NodeType.OBJECT) {
                    var object = element.get_object ();
                    if (!JsonUtils.has_type (object, "release_id", typeof (int64)) ||
                        !JsonUtils.has_type (object, "type_of_collection", typeof (string))) {
                        throw new ApiError.DECODE ("Invalid collection entry");
                    }
                    entry.release_id = (int) object.get_int_member ("release_id");
                    entry.type_of_collection = object.get_string_member ("type_of_collection");
                } else if (element.get_node_type () == Json.NodeType.ARRAY) {
                    var array = element.get_array ();
                    if (array.get_length () != 2) {
                        throw new ApiError.DECODE ("Invalid collection entry");
                    }
                    var id = array.get_element (0);
                    var type = array.get_element (1);
                    if (id.get_node_type () != Json.NodeType.VALUE ||
                        id.get_value_type () != typeof (int64) ||
                        type.get_node_type () != Json.NodeType.VALUE ||
                        type.get_value_type () != typeof (string)) {
                        throw new ApiError.DECODE ("Invalid collection entry");
                    }
                    entry.release_id = (int) id.get_int ();
                    entry.type_of_collection = type.get_string ();
                } else {
                    throw new ApiError.DECODE ("Invalid collection entry");
                }
                entries += entry;
            }
            return entries;
        }

        public async void add_favorites (int[] release_ids,
                                         GLib.Object? cancellable = null) throws ApiError {
            yield transport.request_json ("POST", "/accounts/users/me/favorites",
                release_ids_body (release_ids), cancellable);
        }

        public async void remove_favorites (int[] release_ids,
                                            GLib.Object? cancellable = null) throws ApiError {
            yield transport.request_json ("DELETE", "/accounts/users/me/favorites",
                release_ids_body (release_ids), cancellable);
        }

        public async void add_to_collection (int release_id, string collection_type,
                                             GLib.Object? cancellable = null) throws ApiError {
            yield transport.request_json ("POST", "/accounts/users/me/collections",
                release_ids_body ({release_id}, collection_type), cancellable);
        }

        public async void remove_from_collection (int[] release_ids,
                                                  GLib.Object? cancellable = null) throws ApiError {
            yield transport.request_json ("DELETE", "/accounts/users/me/collections",
                release_ids_body (release_ids), cancellable);
        }

        public async Json.Node get_timecodes (GLib.Object? cancellable = null) throws ApiError {
            var response = yield transport.request_json ("GET", "/accounts/users/me/views/timecodes", null, cancellable);
            var body = require_body (response.body);
            if (body.get_node_type () != Json.NodeType.ARRAY) {
                throw new ApiError.DECODE ("Expected timecode array");
            }
            return body;
        }

        public async void save_timecodes (Timecode[] timecodes,
                                          GLib.Object? cancellable = null) throws ApiError {
            var array = new Json.Array ();
            foreach (var timecode in timecodes) {
                var object = new Json.Object ();
                object.set_string_member ("release_episode_id", timecode.episode_id);
                object.set_double_member ("time", timecode.time);
                object.set_boolean_member ("is_watched", timecode.is_watched);
                array.add_element (JsonUtils.node_from_object (object));
            }
            var body = new Json.Node (Json.NodeType.ARRAY);
            body.set_array (array);
            yield transport.request_json ("POST", "/accounts/users/me/views/timecodes", body, cancellable);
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

        private static Json.Node require_body (Json.Node? body) throws ApiError {
            if (body == null) {
                throw new ApiError.DECODE ("Empty response body");
            }
            return body;
        }
    }
}
