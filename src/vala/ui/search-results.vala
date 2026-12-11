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
            var words = new GLib.Regex ("\\s+").split (query.casefold ());
            GLib.HashTable<int, bool>[] matched_sets = {};
            foreach (var word in words) {
                if (word.char_count () < 2) {
                    continue;
                }
                // Eligible words always participate, even when no tag matches.
                var word_ids = new GLib.HashTable<int, bool> (null, null);
                foreach (var tag in snapshot.get_tags ()) {
                    if (word in tag.name.casefold ()) {
                        foreach (var release_id in tag.get_releases ()) {
                            word_ids[release_id] = true;
                        }
                    }
                }
                matched_sets += word_ids;
            }
            var intersection = new GLib.HashTable<int, bool> (null, null);
            if (matched_sets.length == 0) {
                return;
            }
            foreach (var release_id in matched_sets[0].get_keys ()) {
                // Eligible words must all match: an empty word set yields empty result.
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
                if (genre_ids.length == 0) {
                    var local_meta = local_by_id.lookup (release.id);
                    if (local_meta == null && index != null) {
                        local_meta = index.get_release_meta (release.id);
                    }
                    if (local_meta != null) {
                        genre_ids = local_meta.genre_ids;
                    }
                }
                seen[release.id] = true;
                merged += meta_from_release (release, genre_ids);
            }
            foreach (var meta in target.anime) {
                if (!seen.contains (meta.id)) {
                    merged += meta;
                }
            }
            target.anime = merged;
        }

        public static string[] ordered_categories (GLib.Settings settings) {
            string[] known = { "anime", "genres", "franchises", "tags" };
            var order = new string[0];
            if (settings != null) {
                try {
                    var raw = settings.get_string ("search-category-order");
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
                    }
                } catch (GLib.Error error) {
                    order = new string[0];
                }
            }
            foreach (var category in known) {
                bool present = false;
                foreach (var existing in order) {
                    if (existing == category) {
                        present = true;
                        break;
                    }
                }
                if (!present) {
                    order += category;
                }
            }
            return order;
        }
    }
}
