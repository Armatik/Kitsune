// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class SearchResults : Object {
        public ReleaseMeta[] anime = {};
        public Genre[] genres = {};
        public Franchise[] franchises = {};
        public Tag[] tags = {};

        private static ReleaseMeta meta_from_release (Release release, int[] genre_ids) {
            var meta = new ReleaseMeta ();
            meta.id = release.id;
            meta.name = release.name;
            meta.description = release.description;
            meta.poster_preview = release.poster_preview;
            meta.type = release.type;
            meta.year = release.year;
            meta.is_ongoing = release.is_ongoing;
            meta.is_adult = release.is_adult;
            meta.episodes_total = release.episodes_total;
            meta.genre_ids = genre_ids;
            return meta;
        }

        private static void enrich_from_tags (SearchResults target, SearchIndex? index, TagsSnapshot snapshot, string query) {
            var words = GLib.Regex.split_simple ("\\s+", query.casefold ());
            GLib.HashTable<int, bool>[] matched_sets = {};
            foreach (var word in words) {
                if (word.char_count () < 2) {
                    continue;
                }
                var word_ids = new GLib.HashTable<int, bool> (null, null);
                foreach (var tag in snapshot.get_tags ()) {
                    if (word in tag.name.casefold ()) {
                        foreach (var release_id in tag.get_releases ()) {
                            word_ids[release_id] = true;
                        }
                    }
                }
                if (word_ids.size () > 0) {
                    matched_sets += word_ids;
                }
            }
            var intersection = new GLib.HashTable<int, bool> (null, null);
            if (matched_sets.length == 0) {
                return;
            }
            foreach (var release_id in matched_sets[0].get_keys ()) {
                // A release must belong to every matched tag-word set.
                bool present = true;
                foreach (var set in matched_sets) {
                    if (!set.contains (release_id)) {
                        present = false;
                        break;
                    }
                }
                if (present) {
                    intersection[release_id] = true;
                }
            }
            var seen = new GLib.HashTable<int, bool> (null, null);
            foreach (var existing in target.anime) {
                seen[existing.id] = true;
            }
            foreach (var release_id in intersection.get_keys ()) {
                if (seen.contains (release_id)) {
                    continue;
                }
                var meta = index == null ? null : index.get_release_meta (release_id);
                if (meta == null) {
                    continue;
                }
                seen[release_id] = true;
                var anime = target.anime;
                anime += meta;
                target.anime = anime;
            }
        }

        public static SearchResults local (SearchIndex? index, TagsSnapshot? snapshot, string query) {
            var target = new SearchResults ();
            if (index != null) {
                target.anime = index.search_releases (query);
                target.genres = index.search_genres (query);
                target.franchises = index.search_franchises (query);
            }
            if (snapshot != null) {
                var normalized = query.casefold ();
                foreach (var tag in snapshot.get_tags ()) {
                    if (normalized in tag.name.casefold ()) {
                        var tags = target.tags;
                        tags += tag;
                        target.tags = tags;
                    }
                }
                enrich_from_tags (target, index, snapshot, query);
            }
            return target;
        }

        public static void merge_api (SearchResults target, Release[] api, SearchIndex? index) {
            var local_by_id = new GLib.HashTable<int, ReleaseMeta> (null, null);
            foreach (var meta in target.anime) {
                local_by_id[meta.id] = meta;
            }
            var merged = new ReleaseMeta[0];
            var seen = new GLib.HashTable<int, bool> (null, null);
            foreach (var release in api) {
                if (seen.contains (release.id)) {
                    continue;
                }
                int[] genre_ids = {};
                foreach (var genre in release.genres) {
                    genre_ids += genre.id;
                }
                var local_meta = local_by_id.lookup (release.id);
                if (local_meta == null && index != null) {
                    local_meta = index.get_release_meta (release.id);
                }
                var merged_meta = meta_from_release (release, genre_ids);
                if (local_meta != null) {
                    if (genre_ids.length == 0) {
                        merged_meta.genre_ids = local_meta.genre_ids;
                    }
                    // Search responses omit episode details. Keep local
                    // progress and quick play on both cached and live rows.
                    merged_meta.episodes = local_meta.episodes;
                    if (merged_meta.episodes_total == null) {
                        merged_meta.episodes_total = local_meta.episodes_total;
                    }
                }
                seen[release.id] = true;
                merged += merged_meta;
            }
            foreach (var meta in target.anime) {
                if (!seen.contains (meta.id)) {
                    merged += meta;
                }
            }
            target.anime = merged;
        }

        public static string[] parse_category_order (string raw) {
            string[] known = { "anime", "genres", "franchises", "tags" };
            var order = new string[0];
            try {
                var parser = new Json.Parser ();
                parser.load_from_data (raw);
                var root = parser.get_root ();
                if (root != null && root.get_node_type () == Json.NodeType.ARRAY) {
                    foreach (var node in root.get_array ().get_elements ()) {
                        if (node.get_node_type () != Json.NodeType.VALUE || node.get_value ().type () != typeof (string)) {
                            continue;
                        }
                        var category = (string) node.get_value ();
                        bool known_category = false;
                        foreach (var candidate in known) {
                            if (candidate == category) {
                                known_category = true;
                                break;
                            }
                        }
                        if (!known_category) {
                            continue;
                        }
                        bool duplicate = false;
                        foreach (var existing in order) {
                            if (existing == category) {
                                duplicate = true;
                                break;
                            }
                        }
                        if (!duplicate) {
                            order += category;
                        }
                    }
                    return order;
                }
            } catch (GLib.Error error) {
            }
            return known;
        }

        public static string[] ensure_complete_categories (string[] ids) {
            string[] known = { "anime", "genres", "franchises", "tags" };
            string[] result = {};
            foreach (var id in ids) {
                if (contains_category (known, id) && !contains_category (result, id)) {
                    result += id;
                }
            }
            foreach (var id in known) {
                if (!contains_category (result, id)) {
                    result += id;
                }
            }
            return result;
        }

        public static string serialize_category_order (string[] ids) {
            string[] known = { "anime", "genres", "franchises", "tags" };
            var builder = new Json.Builder ();
            builder.begin_array ();
            foreach (var id in ids) {
                if (contains_category (known, id)) {
                    builder.add_string_value (id);
                }
            }
            builder.end_array ();
            var generator = new Json.Generator ();
            generator.set_root (builder.get_root ());
            return generator.to_data (null);
        }

        public static string[] ordered_categories (GLib.Settings? settings) {
            return parse_category_order (settings == null ? "" : settings.get_string ("search-category-order"));
        }

        private static bool contains_category (string[] values, string value) {
            foreach (var candidate in values) {
                if (candidate == value) {
                    return true;
                }
            }
            return false;
        }
    }
}
