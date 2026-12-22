// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class MediaUrl : Object {
        private static bool is_https_uri (Uri uri) {
            return uri.get_scheme () == "https" && uri.get_host () != null && uri.get_host ().length > 0;
        }

        private static bool is_loopback_http_uri (Uri uri) {
            if (uri.get_scheme () != "http") {
                return false;
            }
            var host = uri.get_host ();
            return host == "127.0.0.1" || host == "::1";
        }

        // A signed media URL can grant account-specific access. It can be
        // displayed online but must not enter either persistent or LRU caches.
        internal static bool cacheable_url (string url) {
            try {
                return cacheable_uri (Uri.parse (url, UriFlags.NONE));
            } catch (UriError error) {
                return false;
            }
        }

        internal static bool cacheable_uri (Uri uri) {
            return (is_https_uri (uri) || is_loopback_http_uri (uri)) &&
                uri.get_userinfo () == null && uri.get_query () == null &&
                uri.get_fragment () == null;
        }

        internal static string? persistent_url (string? input) {
            var url = resolve (input);
            return url != null && cacheable_url (url) ? url : null;
        }

        private static Uri? parse_override_base (string override_base) {
            if (has_forbidden_characters (override_base)) {
                return null;
            }
            try {
                var uri = Uri.parse (override_base, UriFlags.NONE);
                if (uri.get_userinfo () != null || uri.get_query () != null || uri.get_fragment () != null) {
                    return null;
                }
                if (!is_https_uri (uri) && !is_loopback_http_uri (uri)) {
                    return null;
                }
                return uri;
            } catch (UriError error) {
                return null;
            }
        }

        private static int http_effective_port (Uri uri) {
            var port = uri.get_port ();
            return port == -1 ? 80 : port;
        }

        private static bool path_within_base (string path, string base_path) {
            var normalized = base_path;
            while (normalized.has_suffix ("/")) {
                normalized = normalized.substring (0, normalized.length - 1);
            }
            if (normalized.length == 0) {
                return true;
            }
            return path == normalized || path.has_prefix (normalized + "/");
        }

        private static bool matches_override_origin (Uri uri, Uri override_uri) {
            return is_loopback_http_uri (override_uri)
                && is_loopback_http_uri (uri)
                && uri.get_userinfo () == null
                && uri.get_query () == null
                && uri.get_fragment () == null
                && uri.get_host () == override_uri.get_host ()
                && http_effective_port (uri) == http_effective_port (override_uri)
                && path_within_base (uri.get_path (), override_uri.get_path ());
        }

        private static bool has_forbidden_characters (string value) {
            for (int index = 0; value[index] != '\0'; index++) {
                if (value[index] <= ' ' || value[index] == 0x7f) {
                    return true;
                }
            }
            return false;
        }

        public static bool is_loopback_stream (string uri) {
            var override_base = Environment.get_variable ("KITSUNE_MEDIA_BASE_URL");
            if (override_base == null) {
                return false;
            }
            var override_uri = parse_override_base (override_base);
            if (override_uri == null || !is_loopback_http_uri (override_uri)) {
                return false;
            }
            try {
                var parsed = Uri.parse (uri, UriFlags.NONE);
                return matches_override_origin (parsed, override_uri);
            } catch (UriError error) {
                return false;
            }
        }

        public static string? resolve (string? value, string site_base = "https://anilibria.top") {
            if (value == null || value.length == 0 || has_forbidden_characters (value)) {
                return null;
            }

            try {
                if (value.has_prefix ("//")) {
                    return null;
                }
                if (value.has_prefix ("/")) {
                    var override_base = Environment.get_variable ("KITSUNE_MEDIA_BASE_URL");
                    if (override_base != null) {
                        if (parse_override_base (override_base) == null) {
                            return null;
                        }
                        var normalized_base = override_base;
                        while (normalized_base.has_suffix ("/")) {
                            normalized_base = normalized_base.substring (0, normalized_base.length - 1);
                        }
                        return normalized_base + value;
                    }
                    if (has_forbidden_characters (site_base)) {
                        return null;
                    }
                    var base_uri = Uri.parse (site_base, UriFlags.NONE);
                    if (!is_https_uri (base_uri) || base_uri.get_query () != null || base_uri.get_fragment () != null) {
                        return null;
                    }
                    var normalized_base = site_base;
                    while (normalized_base.has_suffix ("/")) {
                        normalized_base = normalized_base.substring (0, normalized_base.length - 1);
                    }
                    return normalized_base + value;
                }

                var uri = Uri.parse (value, UriFlags.NONE);
                if (is_https_uri (uri)) {
                    return value;
                }
                var override_base = Environment.get_variable ("KITSUNE_MEDIA_BASE_URL");
                if (override_base != null) {
                    var override_uri = parse_override_base (override_base);
                    if (override_uri != null && matches_override_origin (uri, override_uri)) {
                        return value;
                    }
                }
                return null;
            } catch (UriError error) {
                return null;
            }
        }
    }
}
