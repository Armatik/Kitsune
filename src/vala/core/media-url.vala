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

        private static bool has_forbidden_characters (string value) {
            for (int index = 0; value[index] != '\0'; index++) {
                if (value[index] <= ' ' || value[index] == 0x7f) {
                    return true;
                }
            }
            return false;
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
                    var effective_base = override_base ?? site_base;
                    if (has_forbidden_characters (effective_base)) {
                        return null;
                    }
                    var base_uri = Uri.parse (effective_base, UriFlags.NONE);
                    if (base_uri.get_query () != null || base_uri.get_fragment () != null) {
                        return null;
                    }
                    if (override_base != null) {
                        if (base_uri.get_userinfo () != null
                            || (!is_https_uri (base_uri) && !is_loopback_http_uri (base_uri))) {
                            return null;
                        }
                    } else if (!is_https_uri (base_uri)) {
                        return null;
                    }
                    var normalized_base = effective_base;
                    while (normalized_base.has_suffix ("/")) {
                        normalized_base = normalized_base.substring (0, normalized_base.length - 1);
                    }
                    return normalized_base + value;
                }

                var uri = Uri.parse (value, UriFlags.NONE);
                return is_https_uri (uri) ? value : null;
            } catch (UriError error) {
                return null;
            }
        }
    }
}
