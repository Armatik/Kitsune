// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    internal class SyncPullMerger : Object {
        private unowned SyncEngine engine;

        internal SyncPullMerger (SyncEngine engine) {
            this.engine = engine;
        }

        internal async bool pull_merge (MergeStrategy strategy, GLib.Cancellable? cancellable,
                                        uint64 captured_epoch, int captured_uid,
                                        int[] protected_ids) {
            bool success = true;
            bool planning_stopped = false;
            int uid = engine.current_uid ();

            try {
                var server_ids = yield engine.client.get_favorite_ids (cancellable);
                if (engine.stale_pull (captured_epoch, captured_uid)) {
                    return false;
                }
                var local_snapshot = engine.library.tags_snapshot ();
                int[] local_ids = local_snapshot != null
                    ? local_snapshot.release_ids_for_tag ("favorites") : new int[0];
                if (strategy != MergeStrategy.PREFER_LOCAL) {
                    foreach (var id in server_ids) {
                        if (!(id in local_ids) && !(id in protected_ids) &&
                            !engine.library.apply_server_membership ("favorites", id, true)) {
                            success = false;
                        }
                    }
                    if (strategy == MergeStrategy.PREFER_SERVER) {
                        foreach (var id in local_ids) {
                            if (!(id in server_ids) && !(id in protected_ids) &&
                                !engine.library.apply_server_membership ("favorites", id, false)) {
                                success = false;
                            }
                        }
                    }
                }
                if (strategy == MergeStrategy.MERGE || strategy == MergeStrategy.PREFER_LOCAL) {
                    PendingOperationInput[] inputs = {};
                    foreach (var id in local_ids) {
                        if (!(id in server_ids) && !(id in protected_ids)) {
                            inputs += new PendingOperationInput ("add_favorite", id, SyncEngine.empty_payload ());
                        }
                    }
                    if (strategy == MergeStrategy.PREFER_LOCAL) {
                        foreach (var id in server_ids) {
                            if (!(id in local_ids) && !(id in protected_ids)) {
                                inputs += new PendingOperationInput ("remove_favorite", id, SyncEngine.empty_payload ());
                            }
                        }
                    }
                    if (!persist_plan (inputs, uid)) {
                        success = false;
                        planning_stopped = true;
                    }
                }
            } catch (GLib.Error error) {
                message ("Favorites sync failed: %s", error.message);
                success = false;
            }

            if (!planning_stopped) {
                try {
                    var entries = yield engine.client.get_collection_ids (cancellable);
                    if (engine.stale_pull (captured_epoch, captured_uid)) {
                        return false;
                    }
                    PendingOperationInput[] inputs = {};
                    foreach (unowned var definition in CollectionRegistry.all ()) {
                        int[] server_ids = {};
                        foreach (var entry in entries) {
                            if (entry.type_of_collection == definition.api_type &&
                                !(entry.release_id in server_ids)) {
                                server_ids += entry.release_id;
                            }
                        }
                        var local_snapshot = engine.library.tags_snapshot ();
                        int[] local_ids = local_snapshot != null
                            ? local_snapshot.release_ids_for_tag (definition.tag_id) : new int[0];
                        if (strategy != MergeStrategy.PREFER_LOCAL) {
                            foreach (var id in server_ids) {
                                if (!(id in local_ids) && !(id in protected_ids) &&
                                    !engine.library.apply_server_membership (definition.tag_id, id, true)) {
                                    success = false;
                                }
                            }
                            if (strategy == MergeStrategy.PREFER_SERVER) {
                                foreach (var id in local_ids) {
                                    if (!(id in server_ids) && !(id in protected_ids) &&
                                        !engine.library.apply_server_membership (definition.tag_id, id, false)) {
                                        success = false;
                                    }
                                }
                            }
                        }
                        if (strategy == MergeStrategy.MERGE || strategy == MergeStrategy.PREFER_LOCAL) {
                            foreach (var id in local_ids) {
                                if (!(id in server_ids) && !(id in protected_ids)) {
                                    inputs += new PendingOperationInput ("add_collection", id,
                                        SyncEngine.collection_payload (definition.api_type));
                                }
                            }
                            if (strategy == MergeStrategy.PREFER_LOCAL) {
                                foreach (var id in server_ids) {
                                    if (!(id in local_ids) && !(id in protected_ids)) {
                                        inputs += new PendingOperationInput ("remove_collection", id,
                                            SyncEngine.collection_payload (definition.api_type));
                                    }
                                }
                            }
                        }
                    }
                    if (strategy != MergeStrategy.PREFER_SERVER) {
                        if (!persist_plan (inputs, uid)) {
                            success = false;
                            planning_stopped = true;
                        }
                    }
                } catch (GLib.Error error) {
                    message ("Collections sync failed: %s", error.message);
                    success = false;
                }
            }

            if (!planning_stopped) {
                if (!yield pull_timecodes (cancellable, captured_epoch, captured_uid)) {
                    success = false;
                }
            }
            return success;
        }

        private bool persist_plan (PendingOperationInput[] inputs, int uid) {
            if (inputs.length == 0) {
                return true;
            }
            if (engine.queue.sync_blocked || uid == 0) {
                return false;
            }
            try {
                engine.queue.enqueue_many (inputs, uid);
            } catch (GLib.Error error) {
                message ("Could not persist merge plan: %s", error.message);
                return false;
            }
            engine.queue_changed (engine.queue.size);
            return true;
        }

        private async bool pull_timecodes (GLib.Cancellable? cancellable,
                                           uint64 captured_epoch, int captured_uid) {
            try {
                var body = yield engine.client.get_timecodes (cancellable);
                if (engine.stale_pull (captured_epoch, captured_uid)) {
                    return false;
                }
                ServerTimecodeEntry[] items;
                bool valid = parse_server_timecodes (body, out items);
                var summary = engine.library.apply_server_timecodes (items);
                return valid && summary.blocked == 0;
            } catch (GLib.Error error) {
                message ("Timecodes pull failed: %s", error.message);
                return false;
            }
        }

        private static bool json_number (Json.Node node, out double value) {
            value = 0.0;
            if (node.get_node_type () != Json.NodeType.VALUE) {
                return false;
            }
            if (node.get_value_type () == typeof (double)) {
                value = node.get_double ();
                return true;
            }
            if (node.get_value_type () == typeof (int64)) {
                value = (double) node.get_int ();
                return true;
            }
            return false;
        }

        // Numeric timestamps pass through; ISO-8601 strings are parsed;
        // anything else degrades to 0.0 (local-wins) instead of throwing.
        private static double coerce_timestamp (Json.Node node) {
            double numeric;
            if (json_number (node, out numeric)) {
                return numeric;
            }
            if (node.get_node_type () == Json.NodeType.VALUE &&
                node.get_value_type () == typeof (string)) {
                GLib.DateTime? parsed = new GLib.DateTime.from_iso8601 (
                    node.get_string ().replace ("Z", "+00:00"), null);
                if (parsed != null) {
                    return (double) parsed.to_unix () + parsed.get_microsecond () / 1000000.0;
                }
            }
            return 0.0;
        }

        // Accepts [episode_id, time, is_watched, updated_at?] tuples and
        // object aliases episode_id/release_episode_id/id. Malformed entries
        // are reported (partial failure) without discarding the valid ones.
        private static bool parse_server_timecodes (Json.Node body, out ServerTimecodeEntry[] items) {
            ServerTimecodeEntry[] parsed = {};
            items = parsed;
            if (body.get_node_type () != Json.NodeType.ARRAY) {
                return false;
            }
            bool valid = true;
            foreach (var element in body.get_array ().get_elements ()) {
                if (element.get_node_type () == Json.NodeType.ARRAY) {
                    var array = element.get_array ();
                    double time = 0.0;
                    if (array.get_length () < 3 ||
                        array.get_element (0).get_node_type () != Json.NodeType.VALUE ||
                        array.get_element (0).get_value_type () != typeof (string) ||
                        !json_number (array.get_element (1), out time) ||
                        array.get_element (2).get_node_type () != Json.NodeType.VALUE ||
                        array.get_element (2).get_value_type () != typeof (bool)) {
                        valid = false;
                        continue;
                    }
                    double updated = 0.0;
                    if (array.get_length () >= 4 &&
                        array.get_element (3).get_node_type () != Json.NodeType.NULL) {
                        updated = coerce_timestamp (array.get_element (3));
                    }
                    parsed += new ServerTimecodeEntry (
                        array.get_element (0).get_string (), time,
                        array.get_element (2).get_boolean (), updated);
                } else if (element.get_node_type () == Json.NodeType.OBJECT) {
                    var object = element.get_object ();
                    string episode_id = "";
                    string[] aliases = {"episode_id", "release_episode_id", "id"};
                    foreach (var alias in aliases) {
                        if (object.has_member (alias) &&
                            object.get_member (alias).get_node_type () == Json.NodeType.VALUE &&
                            object.get_member (alias).get_value_type () == typeof (string) &&
                            object.get_string_member (alias).length > 0) {
                            episode_id = object.get_string_member (alias);
                            break;
                        }
                    }
                    if (episode_id.length == 0) {
                        valid = false;
                        continue;
                    }
                    double time = 0.0;
                    if (object.has_member ("time")) {
                        json_number (object.get_member ("time"), out time);
                    }
                    bool watched = object.has_member ("is_watched") &&
                        object.get_member ("is_watched").get_node_type () == Json.NodeType.VALUE &&
                        object.get_member ("is_watched").get_value_type () == typeof (bool) &&
                        object.get_boolean_member ("is_watched");
                    double updated = 0.0;
                    if (object.has_member ("updated_at") &&
                        object.get_member ("updated_at").get_node_type () != Json.NodeType.NULL) {
                        updated = coerce_timestamp (object.get_member ("updated_at"));
                    }
                    parsed += new ServerTimecodeEntry (episode_id, time, watched, updated);
                } else {
                    valid = false;
                }
            }
            items = parsed;
            return valid;
        }

        // Sequentially fetch the unique favorite/collection releases into the
        // raw cache (populating the episode index), then re-pull timecodes.
        // The marker is written even on partial failures so a deleted/404
        // release cannot re-trigger the full reindex on every start.
        internal async bool run_reindex (GLib.Cancellable? cancellable) {
            uint64 captured_epoch = engine.epoch;
            int captured_uid = engine.current_uid ();
            var ids = new HashTable<int, bool> (GLib.direct_hash, GLib.direct_equal);
            bool ok = true;
            try {
                foreach (var id in yield engine.client.get_favorite_ids (cancellable)) {
                    ids[id] = true;
                }
            } catch (GLib.Error error) {
                message ("Reindex favorites fetch failed: %s", error.message);
                ok = false;
            }
            if (engine.stale_pull (captured_epoch, captured_uid)) {
                return false;
            }
            try {
                foreach (var entry in yield engine.client.get_collection_ids (cancellable)) {
                    if (entry.release_id != 0) {
                        ids[entry.release_id] = true;
                    }
                }
            } catch (GLib.Error error) {
                message ("Reindex collections fetch failed: %s", error.message);
                ok = false;
            }
            if (engine.stale_pull (captured_epoch, captured_uid)) {
                return false;
            }
            foreach (var id in ids.get_keys ()) {
                try {
                    var raw = yield engine.client.get_release_raw (id.to_string (), cancellable);
                    if (engine.stale_pull (captured_epoch, captured_uid)) {
                        return false;
                    }
                    engine.library.release_cache.save (id, raw);
                } catch (GLib.Error error) {
                    message ("Reindex release %d fetch failed: %s", id, error.message);
                    ok = false;
                }
            }
            if (!yield pull_timecodes (cancellable, captured_epoch, captured_uid)) {
                ok = false;
            }
            if (engine.stale_pull (captured_epoch, captured_uid)) {
                return false;
            }
            mark_reindexed ();
            return ok;
        }

        private GLib.File reindex_flag () {
            return engine.library.paths.data_dir.get_child ("reindexed_user_id");
        }

        private void mark_reindexed () {
            int uid = engine.current_uid ();
            if (uid == 0) {
                return;
            }
            try {
                engine.library.file_writer.write_bytes (reindex_flag (), new GLib.Bytes ("%d".printf (uid).data));
            } catch (GLib.Error error) {
                message ("Could not persist reindex flag: %s", error.message);
            }
        }
    }
}
