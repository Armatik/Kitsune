// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public enum CollectionActionType {
        AUTO,
        SUGGEST
    }

    public class CollectionAction : Object {
        public CollectionActionType action_type { get; construct; }
        public int release_id { get; construct; }
        public string? from_tag { get; construct; }
        public string to_tag { get; construct; }
        public string reason { get; construct; }

        public CollectionAction (CollectionActionType action_type, int release_id,
                                 string? from_tag, string to_tag, string reason) {
            Object (action_type: action_type, release_id: release_id,
                    from_tag: from_tag, to_tag: to_tag, reason: reason);
        }
    }

    public delegate double CollectionActivity (int release_id);

    public class AutoCollections : Object {
        public const double PAUSE_THRESHOLD_DAYS = 30.0;
        public const double ABANDON_THRESHOLD_DAYS = 180.0;
        public const double SCAN_INTERVAL_SECONDS = 86400.0;

        // Registry order is the lifecycle priority order used by Python's
        // _USER_COLLECTION_TAGS tuple when legacy state has two collections.
        public static string? current_user_collection (int release_id, TagsSnapshot tags) {
            foreach (unowned var definition in CollectionRegistry.all ()) {
                foreach (var member in tags.release_ids_for_tag (definition.tag_id)) {
                    if (member == release_id) {
                        return definition.tag_id;
                    }
                }
            }
            return null;
        }

        public static double? last_activity (int release_id, WatchPositionsSnapshot positions) {
            var prefix = "%d_".printf (release_id);
            double best = 0.0;
            foreach (var key in positions.keys) {
                if (!key.has_prefix (prefix)) {
                    continue;
                }
                double timestamp = positions.get_entry (key).updated_at;
                if (timestamp > best) {
                    best = timestamp;
                }
            }
            if (best > 0.0) {
                return best;
            }
            return null;
        }

        public static bool is_complete (int release_id, Release? meta,
                                        WatchPositionsSnapshot positions) {
            if (meta == null) {
                return false;
            }
            var prefix = "%d_".printf (release_id);
            int completed = 0;
            foreach (var key in positions.keys) {
                if (!key.has_prefix (prefix)) {
                    continue;
                }
                double ordinal;
                if (!PositionKey.parse_ordinal (key.substring (prefix.length), out ordinal)) {
                    continue;
                }
                if (positions.get_entry (key).position == -1.0) {
                    completed++;
                }
            }
            if (completed == 0) {
                return false;
            }
            if (meta.episodes_total != null && meta.episodes_total > 0) {
                return completed >= meta.episodes_total;
            }
            if (meta.is_ongoing) {
                return false;
            }
            if (meta.episodes.length == 0) {
                return false;
            }
            return completed >= meta.episodes.length;
        }

        public static CollectionAction[] evaluate_position_change (
                int release_id, double pos, Release? meta,
                TagsSnapshot tags, WatchPositionsSnapshot positions) {
            var actions = new CollectionAction[0];
            string? current = current_user_collection (release_id, tags);

            // Trigger 1 — started or progressed a release.
            if (pos > 0.0 || pos == -1.0) {
                if (current == null) {
                    actions += new CollectionAction (
                        CollectionActionType.AUTO, release_id, null, "watching", "first_watch");
                    // Simulate the post-action state so a one-shot complete
                    // chains into Trigger 2 (Python parity).
                    current = "watching";
                } else if (current == "planned" || current == "postponed" || current == "abandoned") {
                    if (pos == -1.0 && is_complete (release_id, meta, positions)) {
                        actions += new CollectionAction (
                            CollectionActionType.SUGGEST, release_id, current, "watched",
                            "all_episodes_watched");
                    } else {
                        actions += new CollectionAction (
                            CollectionActionType.SUGGEST, release_id, current, "watching",
                            "resumed_watching");
                    }
                }
            }

            // Trigger 2 — finished an episode that completes the whole title.
            if (pos == -1.0 && current == "watching") {
                if (is_complete (release_id, meta, positions)) {
                    actions += new CollectionAction (
                        CollectionActionType.AUTO, release_id, "watching", "watched",
                        "all_episodes_watched");
                }
            }
            return actions;
        }

        public static CollectionAction? evaluate_idle (int release_id, string current_tag,
                                                       double last_activity_ts, double now) {
            double days_idle = (now - last_activity_ts) / 86400.0;
            if (current_tag == "watching") {
                if (days_idle >= ABANDON_THRESHOLD_DAYS) {
                    return new CollectionAction (
                        CollectionActionType.AUTO, release_id, "watching", "abandoned", "idle_180d");
                }
                if (days_idle >= PAUSE_THRESHOLD_DAYS) {
                    return new CollectionAction (
                        CollectionActionType.AUTO, release_id, "watching", "postponed", "idle_30d");
                }
            } else if (current_tag == "postponed") {
                if (days_idle >= ABANDON_THRESHOLD_DAYS) {
                    return new CollectionAction (
                        CollectionActionType.AUTO, release_id, "postponed", "abandoned", "idle_180d");
                }
            }
            return null;
        }

        public static CollectionAction[] scan_all (TagsSnapshot tags,
                                                   WatchPositionsSnapshot positions, double now,
                                                   CollectionActivity? changed_at = null) {
            // Build the most recent playback per release once per scan.
            var playback = new HashTable<string, double?> (str_hash, str_equal);
            foreach (var key in positions.keys) {
                int split = key.index_of ("_");
                if (split <= 0) {
                    continue;
                }
                string id = key.substring (0, split);
                double time = positions.lookup (key).updated_at;
                if (time > (playback[id] ?? 0.0)) {
                    playback[id] = time;
                }
            }
            var suggestions = new CollectionAction[0];
            string[] scan_tags = {"watching", "postponed"};
            foreach (var tag_id in scan_tags) {
                foreach (var release_id in tags.release_ids_for_tag (tag_id)) {
                    double? last = playback[release_id.to_string ()];
                    if (last == null) {
                        continue;
                    }
                    // A recent manual status change restarts the idle period
                    // without changing the last playback time or position.
                    double change = changed_at != null ? changed_at (release_id) : 0;
                    var action = evaluate_idle (release_id, tag_id, double.max (last, change), now);
                    if (action != null) {
                        suggestions += action;
                    }
                }
            }
            return suggestions;
        }
    }

    public class AutoScanStore : Object {
        private GLib.File target;
        private AtomicFileWriter writer;

        public AutoScanStore (GLib.File target, AtomicFileWriter? writer = null) {
            this.target = target;
            this.writer = writer ?? new AtomicFileWriter ();
        }

        public double get_last_scan_time () {
            uint8[] contents;
            string etag;
            try {
                target.load_contents (null, out contents, out etag);
                var root = JsonUtils.parse_document (contents);
                if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                    return 0.0;
                }
                return JsonUtils.double_member (root.get_object (), "last_scan", 0.0);
            } catch (GLib.Error error) {
                // Rebuildable metadata: any failure reads as "never scanned".
                return 0.0;
            }
        }

        public void record_scan_time (double ts) throws GLib.Error {
            var root = new Json.Object ();
            root.set_double_member ("last_scan", ts);
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (root);
            var generator = new Json.Generator ();
            generator.set_root (node);
            generator.set_pretty (true);
            size_t length;
            var data = generator.to_data (out length);
            writer.write_bytes (target, new GLib.Bytes (data.data[0:length]));
        }

        public bool should_scan_now (double now) {
            return (now - get_last_scan_time ()) >= AutoCollections.SCAN_INTERVAL_SECONDS;
        }
    }
}
