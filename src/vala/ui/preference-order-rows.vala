// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public enum PreferenceOrderKind { NAVBAR, SEARCH_CATEGORIES }

    public class PreferenceOrderRows : Object {
        public PreferenceOrderKind kind { get; private set; }

        private string[] ordered_field = {};
        private string[] visible_field = {};
        private string[] hidden_ids = {};

        public string[] ordered_ids {
            get { return ordered_field; }
        }

        public string[] visible_ids {
            get { return visible_field; }
        }

        public PreferenceOrderRows (PreferenceOrderKind kind, string raw) {
            this.kind = kind;
            if (kind == PreferenceOrderKind.NAVBAR) {
                var visible = NavbarRegistry.parse_order (raw);
                ordered_field = NavbarRegistry.ensure_complete (visible);
                visible_field = visible;
                sync_hidden ();
            } else {
                var visible = SearchResults.parse_category_order (raw);
                if (visible.length == 0) {
                    visible = { "anime" };
                }
                ordered_field = SearchResults.ensure_complete_categories (visible);
                visible_field = visible;
                sync_hidden ();
            }
        }

        public bool move (string id, int delta) {
            int index = index_of (ordered_field, id);
            if (index < 0) {
                return false;
            }
            int target = index + delta;
            if (target < 0 || target >= ordered_field.length || target == index) {
                return false;
            }
            var without = new string[0];
            foreach (var candidate in ordered_field) {
                if (candidate == id) {
                    continue;
                }
                without += candidate;
            }
            var placed = new string[0];
            for (int pos = 0; pos < without.length; pos++) {
                if (pos == target) {
                    placed += id;
                }
                placed += without[pos];
            }
            if (target >= without.length) {
                placed += id;
            }
            ordered_field = placed;
            refresh_visible ();
            return true;
        }

        public bool drop (string source, string target, bool after) {
            if (source == target ||
                !contains (visible_field, source) || !contains (visible_field, target)) {
                return false;
            }
            if (index_of (ordered_field, source) < 0 ||
                index_of (ordered_field, target) < 0) {
                return false;
            }
            var result = new string[0];
            if (after) {
                foreach (var candidate in ordered_field) {
                    if (candidate == source) {
                        continue;
                    }
                    result += candidate;
                    if (candidate == target) {
                        result += source;
                    }
                }
            } else {
                foreach (var candidate in ordered_field) {
                    if (candidate == source) {
                        continue;
                    }
                    if (candidate == target) {
                        result += source;
                    }
                    result += candidate;
                }
            }
            ordered_field = result;
            refresh_visible ();
            return true;
        }

        public bool set_visible (string id, bool visible) {
            if (index_of (ordered_field, id) < 0) {
                return false;
            }
            if (visible) {
                if (contains (visible_field, id)) {
                    return false;
                }
                var next = new string[0];
                foreach (var candidate in ordered_field) {
                    if ((contains (visible_field, candidate) || candidate == id) &&
                        !contains (next, candidate)) {
                        next += candidate;
                    }
                }
                visible_field = next;
                sync_hidden ();
                return true;
            }
            if (!contains (visible_field, id)) {
                return false;
            }
            if (visible_field.length == 1) {
                string fallback = kind == PreferenceOrderKind.NAVBAR ? "catalog" : "anime";
                if (id == fallback) {
                    return false;
                }
                visible_field = { fallback };
                sync_hidden ();
                return true;
            }
            var next = new string[0];
            foreach (var candidate in visible_field) {
                if (candidate != id) {
                    next += candidate;
                }
            }
            visible_field = next;
            sync_hidden ();
            return true;
        }

        public string serialize () {
            if (kind == PreferenceOrderKind.NAVBAR) {
                return NavbarRegistry.serialize_order (visible_field);
            }
            return SearchResults.serialize_category_order (visible_field);
        }

        private void refresh_visible () {
            var visible = new string[0];
            foreach (var candidate in ordered_field) {
                if (!contains (hidden_ids, candidate)) {
                    visible += candidate;
                }
            }
            visible_field = visible;
        }

        private void sync_hidden () {
            hidden_ids = {};
            foreach (var candidate in ordered_field) {
                if (!contains (visible_field, candidate)) {
                    hidden_ids += candidate;
                }
            }
        }

        private static int index_of (string[] values, string value) {
            for (int index = 0; index < values.length; index++) {
                if (values[index] == value) {
                    return index;
                }
            }
            return -1;
        }

        private static bool contains (string[] values, string value) {
            foreach (var candidate in values) {
                if (candidate == value) {
                    return true;
                }
            }
            return false;
        }
    }
}
