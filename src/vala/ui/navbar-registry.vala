// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class NavbarRegistry : Object {
        public const string[] ALL_TAB_IDS = { "catalog", "genres", "franchises", "tags", "home" };

        private const string[] ICONS = {
            "net.armatik.Kitsune.view-grid-symbolic",
            "net.armatik.Kitsune.genres-symbolic",
            "net.armatik.Kitsune.franchises-symbolic",
            "net.armatik.Kitsune.starred-symbolic",
            "net.armatik.Kitsune.home-symbolic"
        };

        public static string[] parse_order (string raw) {
            string[] result = {};
            try {
                var parser = new Json.Parser ();
                parser.load_from_data (raw, -1);
                var root = parser.get_root ();
                if (root == null || root.get_node_type () != Json.NodeType.ARRAY) {
                    return clone (ALL_TAB_IDS);
                }
                var array = root.get_array ();
                for (uint index = 0; index < array.get_length (); index++) {
                    var element = array.get_element (index);
                    if (element.get_node_type () != Json.NodeType.VALUE ||
                        element.get_value_type () != typeof (string)) {
                        continue;
                    }
                    string id = element.get_string ();
                    if (contains (ALL_TAB_IDS, id) && !contains (result, id)) {
                        result += id;
                    }
                }
            } catch (GLib.Error error) {
                return clone (ALL_TAB_IDS);
            }
            if (result.length == 0) {
                string[] fallback = { ALL_TAB_IDS[0] };
                return fallback;
            }
            return result;
        }

        public static string[] clone_all () {
            return clone (ALL_TAB_IDS);
        }

        public static string[] ensure_complete (string[] ids) {
            string[] result = {};
            foreach (var id in ids) {
                if (contains (ALL_TAB_IDS, id) && !contains (result, id)) {
                    result += id;
                }
            }
            foreach (var id in ALL_TAB_IDS) {
                if (!contains (result, id)) {
                    result += id;
                }
            }
            return result;
        }

        public static string[] visible_tabs (GLib.Settings? settings, bool narrow) {
            if (settings == null) {
                return clone (ALL_TAB_IDS);
            }
            bool sync = settings.get_boolean ("navbar-sync");
            string raw = narrow && !sync
                ? settings.get_string ("navbar-mobile")
                : settings.get_string ("navbar-desktop");
            return parse_order (raw);
        }

        public static string serialize_order (string[] ids) {
            var builder = new Json.Builder ();
            builder.begin_array ();
            foreach (var id in ids) {
                if (contains (ALL_TAB_IDS, id)) {
                    builder.add_string_value (id);
                }
            }
            builder.end_array ();
            var generator = new Json.Generator ();
            generator.set_root (builder.get_root ());
            return generator.to_data (null);
        }

        public static string label_for (string id) {
            switch (id) {
                case "home": return C_("navigation", "Home");
                case "genres": return _("Genres");
                case "franchises": return _("Franchises");
                case "tags": return _("Favorites and Tags");
                default: return _("Catalog");
            }
        }

        public static string icon_for (string id) {
            return ICONS[index_for (id)] ?? ICONS[0];
        }

        private static int index_for (string id) {
            for (int index = 0; index < ALL_TAB_IDS.length; index++) {
                if (ALL_TAB_IDS[index] == id) {
                    return index;
                }
            }
            return 0;
        }

        private static bool contains (string[] values, string value) {
            foreach (var candidate in values) {
                if (candidate == value) {
                    return true;
                }
            }
            return false;
        }

        private static string[] clone (string[] values) {
            string[] result = {};
            foreach (var value in values) {
                result += value;
            }
            return result;
        }
    }
}