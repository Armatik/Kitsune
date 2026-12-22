// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // A favorite is independent from a collection. The latter is a single
    // status per release: changing it requires only ADD of the destination.
    internal class MembershipPlan : Object {
        internal PendingOperationInput[] send = {};
        internal string[] confirmed = {};
        internal Json.Object changes = new Json.Object ();

        internal static Json.Object favorite_map (int[] ids) {
            var map = new Json.Object ();
            foreach (var id in ids) {
                map.set_string_member (id.to_string (), "favorites");
            }
            return map;
        }

        internal static Json.Object local_map (TagsSnapshot snapshot, bool favorites) {
            if (favorites) {
                return favorite_map (snapshot.release_ids_for_tag ("favorites"));
            }
            var map = new Json.Object ();
            foreach (unowned var definition in CollectionRegistry.all ()) {
                foreach (int id in snapshot.release_ids_for_tag (definition.tag_id)) {
                    if (!map.has_member (id.to_string ())) {
                        map.set_string_member (id.to_string (), definition.tag_id);
                    }
                }
            }
            return map;
        }

        internal static string? target (PendingOperation op, bool favorites) {
            if (favorites) {
                if (op.operation == "add_favorite") { return "favorites"; }
                if (op.operation == "remove_favorite") { return ""; }
            } else {
                if (op.operation == "add_collection") {
                    return CollectionRegistry.tag_for_type (JsonUtils.string_member (
                        op.read_payload ().get_object (), "collection_type"));
                }
                if (op.operation == "remove_collection") { return ""; }
            }
            return null;
        }

        // An online removal check is deliberately narrower than a pull.
        // Other titles and pending additions may be ahead of this GET.
        internal MembershipPlan.removal_check (SyncCheckpoint checkpoint, TagsSnapshot snapshot,
                                                Json.Object remote, PendingOperation[] pending,
                                                GenericSet<string> candidates) {
            var local = local_map (snapshot, false);
            var baseline = checkpoint.collections;
            foreach (var op in pending) {
                if (op.operation != "remove_collection" || !candidates.contains (op.id)) {
                    continue;
                }
                string key = op.release_id.to_string ();
                string there = JsonUtils.string_member (remote, key);
                if (there != "" && CollectionIntent.matches_removal (op, there)) {
                    continue;
                }
                if (baseline != null) {
                    string prior = JsonUtils.string_member (baseline, key);
                    if (there != "") {
                        if (prior != there) {
                            checkpoint.conflict ("collection:" + key, prior, "", there);
                        }
                        baseline.set_string_member (key, there);
                    } else if (baseline.has_member (key)) {
                        baseline.remove_member (key);
                    }
                }
                if (JsonUtils.string_member (local, key) != there) {
                    changes.set_string_member (key, there);
                }
                confirmed += op.id;
            }
        }

        internal MembershipPlan (SyncCheckpoint checkpoint, bool favorites, MergeStrategy strategy,
                                 TagsSnapshot snapshot, Json.Object remote, PendingOperation[] pending) {
            var local = local_map (snapshot, favorites);
            var before = favorites ? checkpoint.favorites : checkpoint.collections;
            var repairing = JsonUtils.object_member (checkpoint.membership_repairs,
                favorites ? "favorites" : "collections");
            var keys = new Json.Object ();
            var intents = new HashTable<string, string> (str_hash, str_equal);
            var removals = new HashTable<string, PendingOperation> (str_hash, str_equal);
            foreach (var key in local.get_members ()) { keys.set_boolean_member (key, true); }
            foreach (var key in remote.get_members ()) { keys.set_boolean_member (key, true); }
            foreach (var op in pending) {
                var value = target (op, favorites);
                if (value != null) {
                    string key = op.release_id.to_string ();
                    intents[key] = value;
                    if (op.operation == "remove_collection") {
                        removals[key] = op;
                    }
                    keys.set_boolean_member (key, true);
                }
            }
            foreach (var key in keys.get_members ()) {
                string here = JsonUtils.string_member (local, key);
                string there = JsonUtils.string_member (remote, key);
                string prior = before == null ? "" : JsonUtils.string_member (before, key);
                string desired = here;
                bool explicit_intent = intents.contains (key);
                if (explicit_intent) {
                    desired = intents[key];
                } else if (repairing != null && repairing.has_member (key)) {
                    desired = there;
                } else if (strategy == MergeStrategy.MERGE && before == null) {
                    desired = there != "" ? there : here;
                } else if (strategy != MergeStrategy.PREFER_LOCAL) {
                    // Without a baseline only an explicit first import may
                    // upload local-only records. Preserve both sides of a
                    // conflict, preferring the server absent durable intent.
                    if (before == null || here == prior || there != prior) {
                        desired = there;
                    }
                }
                string intent = explicit_intent ? desired : here;
                if (before != null && intent != prior && there != prior && intent != there) {
                    checkpoint.conflict ((favorites ? "favorite:" : "collection:") + key, prior, intent, there);
                }
                // A removal targets the status that the user saw. If that
                // status is already gone, DELETE by release ID would erase
                // a concurrent move. Accept that move and retire the removal.
                // Use the original intent even if a failed local write
                // already advanced the baseline to the remote status.
                if (explicit_intent && desired == "" && there != "" && removals.contains (key) &&
                    !CollectionIntent.matches_removal (removals[key], there) && strategy != MergeStrategy.PREFER_LOCAL) {
                    desired = there;
                    intents[key] = there;
                }
                if (desired != here) {
                    changes.set_string_member (key, desired);
                }
                if (desired != there && !explicit_intent) {
                    int id = int.parse (key);
                    if (favorites) {
                        send += new PendingOperationInput (desired == "" ? "remove_favorite" : "add_favorite",
                            id, SyncEngine.empty_payload ());
                    } else {
                        send += new PendingOperationInput (desired == "" ? "remove_collection" : "add_collection",
                            id, SyncEngine.collection_payload (CollectionRegistry.type_for_tag (
                                desired == "" ? there : desired)));
                    }
                }
            }
            // If several edits accumulated while a request was in flight,
            // acknowledge the entire chain only when the final state matches.
            foreach (var op in pending) {
                string key = op.release_id.to_string ();
                if (target (op, favorites) != null && intents[key] == JsonUtils.string_member (remote, key)) {
                    confirmed += op.id;
                }
            }
        }
    }
}
