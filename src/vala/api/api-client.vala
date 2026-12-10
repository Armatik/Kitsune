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

        private static Json.Node require_body (Json.Node? body) throws ApiError {
            if (body == null) {
                throw new ApiError.DECODE ("Empty response body");
            }
            return body;
        }
    }
}
