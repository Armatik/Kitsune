// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class YearRange : Object {
        public int minimum { get; construct; }
        public int maximum { get; construct; }

        public YearRange (int minimum, int maximum) {
            Object (minimum: minimum, maximum: maximum);
        }
    }

    public class CatalogFilters : Object {
        public int[] genre_ids = {};
        public string[] types = {};
        public string[] seasons = {};
        public string[] age_ratings = {};
        public string? sorting = null;
        public string[] publish_statuses = {};
        public string[] production_statuses = {};
        public int? from_year = null;
        public int? to_year = null;

        public bool is_empty () {
            return genre_ids.length == 0 && types.length == 0 && seasons.length == 0
                && age_ratings.length == 0 && sorting == null && publish_statuses.length == 0
                && production_statuses.length == 0 && from_year == null && to_year == null;
        }

        private static int[] clone_ints (int[] source) {
            int[] result = {};
            foreach (var value in source) {
                result += value;
            }
            return result;
        }

        private static string[] clone_strings (string[] source) {
            string[] result = {};
            foreach (var value in source) {
                result += value;
            }
            return result;
        }

        public CatalogFilters copy () {
            var result = new CatalogFilters ();
            result.genre_ids = clone_ints (genre_ids);
            result.types = clone_strings (types);
            result.seasons = clone_strings (seasons);
            result.age_ratings = clone_strings (age_ratings);
            result.sorting = sorting;
            result.publish_statuses = clone_strings (publish_statuses);
            result.production_statuses = clone_strings (production_statuses);
            result.from_year = from_year;
            result.to_year = to_year;
            return result;
        }

        private static void append_values (GLib.StringBuilder query, string key, string[] values) {
            foreach (var value in values) {
                query.append ("&f%5B").append (key).append ("%5D%5B%5D=")
                    .append (GLib.Uri.escape_string (value, null, false));
            }
        }

        public string query_suffix () {
            var query = new GLib.StringBuilder ();
            string[] ids = {};
            foreach (var id in genre_ids) {
                ids += id.to_string ();
            }
            append_values (query, "genres", ids);
            append_values (query, "types", types);
            append_values (query, "seasons", seasons);
            append_values (query, "age_ratings", age_ratings);
            if (sorting != null) {
                query.append ("&f%5Bsorting%5D=")
                    .append (GLib.Uri.escape_string (sorting, null, false));
            }
            append_values (query, "publish_statuses", publish_statuses);
            append_values (query, "production_statuses", production_statuses);
            if (from_year != null) {
                query.append ("&f%%5Byears%%5D%%5Bfrom_year%%5D=%d".printf (from_year));
            }
            if (to_year != null) {
                query.append ("&f%%5Byears%%5D%%5Bto_year%%5D=%d".printf (to_year));
            }
            return query.str;
        }
    }
}
