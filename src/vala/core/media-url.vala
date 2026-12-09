// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class MediaUrl : Object {
        private static bool is_https_uri (Uri uri) {
            return uri.get_scheme () == "https" && uri.get_host () != null && uri.get_host ().length > 0;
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
                return is_https_uri (uri) ? value : null;
            } catch (UriError error) {
                return null;
            }
        }
    }
}
