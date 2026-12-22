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

        internal static Json.Object local_map (TagsSnapshot snapshot, bool favorites,
                                               Json.Object? duplicates = null) {
            if (favorites) {
                return favorite_map (snapshot.release_ids_for_tag ("favorites"));
            }
            var map = new Json.Object ();
            foreach (unowned var definition in CollectionRegistry.all ()) {
                foreach (int id in snapshot.release_ids_for_tag (definition.tag_id)) {
                    string key = id.to_string ();
                    if (!map.has_member (key)) {
                        map.set_string_member (key, definition.tag_id);
                    } else if (duplicates != null && map.get_string_member (key) != definition.tag_id) {
                        string previous = JsonUtils.string_member (duplicates, key, map.get_string_member (key));
                        duplicates.set_string_member (key, previous + "," + definition.tag_id);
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

        // A preflight check is deliberately narrower than a pull.
        // Other titles and manual additions may be ahead of this GET.
        internal MembershipPlan.collection_check (SyncCheckpoint checkpoint, TagsSnapshot snapshot,
                                                Json.Object remote, PendingOperation[] pending,
                                                GenericSet<string> candidates, double now) {
            var duplicates = new Json.Object ();
            var local = local_map (snapshot, false, duplicates);
            var baseline = checkpoint.collections;
            foreach (var op in pending) {
                if (!candidates.contains (op.id) || !CollectionIntent.requires_check (op)) {
                    continue;
                }
                string key = op.release_id.to_string ();
                string there = JsonUtils.string_member (remote, key);
                if (CollectionIntent.applies_to (op, there)) {
                    continue;
                }
                if (baseline != null) {
                    string prior = JsonUtils.string_member (baseline, key);
                    string intent = target (op, false) ?? "";
                    checkpoint.observe_collection (key, prior, there, now, intent == there && CollectionIntent.automatic (op));
                    if (prior != there && intent != there) {
                        checkpoint.conflict ("collection:" + key, prior, intent, there);
                    }
                    if (there != "") {
                        baseline.set_string_member (key, there);
                    } else if (baseline.has_member (key)) {
                        baseline.remove_member (key);
                    }
                }
                if (duplicates.has_member (key) || JsonUtils.string_member (local, key) != there) {
                    changes.set_string_member (key, there);
                }
                confirmed += op.id;
            }
        }

        internal MembershipPlan (SyncCheckpoint checkpoint, bool favorites, MergeStrategy strategy,
                                 TagsSnapshot snapshot, Json.Object remote, PendingOperation[] pending, double now) {
            var duplicates = new Json.Object ();
            var local = local_map (snapshot, favorites, duplicates);
            var before = favorites ? checkpoint.favorites : checkpoint.collections;
            var repairing = JsonUtils.object_member (checkpoint.membership_repairs,
                favorites ? "favorites" : "collections");
            var keys = new Json.Object ();
            var intents = new HashTable<string, string> (str_hash, str_equal);
            var guarded = new HashTable<string, PendingOperation> (str_hash, str_equal);
            foreach (var key in local.get_members ()) { keys.set_boolean_member (key, true); }
            foreach (var key in remote.get_members ()) { keys.set_boolean_member (key, true); }
            foreach (var op in pending) {
                var value = target (op, favorites);
                if (value != null) {
                    string key = op.release_id.to_string ();
                    intents[key] = value;
                    if (CollectionIntent.requires_check (op)) {
                        guarded[key] = op;
                    } else {
                        guarded.remove (key);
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
                bool ambiguous = duplicates.has_member (key);
                if (explicit_intent) {
                    desired = intents[key];
                } else if (repairing != null && repairing.has_member (key)) {
                    desired = there;
                } else if (strategy == MergeStrategy.MERGE && before == null) {
                    desired = there != "" ? there : here;
                } else if (ambiguous && strategy != MergeStrategy.PREFER_LOCAL) {
                    // A legacy duplicate is not evidence that the first
                    // tag in registry order was an intentional local move.
                    desired = there;
                } else if (strategy != MergeStrategy.PREFER_LOCAL) {
                    // Without a baseline only an explicit first import may
                    // upload local-only records. Preserve both sides of a
                    // conflict, preferring the server absent durable intent.
                    if (before == null || here == prior || there != prior) {
                        desired = there;
                    }
                }
                if (!favorites && before != null && prior != there) {
                    bool automatic = guarded.contains (key) && CollectionIntent.automatic (guarded[key]) && desired == there;
                    checkpoint.observe_collection (key, prior, there, now, automatic);
                }
                string intent = explicit_intent ? desired : here;
                if (ambiguous) {
                    checkpoint.conflict ("collection:" + key, prior, duplicates.get_string_member (key), there);
                } else if (before != null && intent != prior && there != prior && intent != there) {
                    checkpoint.conflict ((favorites ? "favorite:" : "collection:") + key, prior, intent, there);
                }
                // A newer remote choice supersedes stale removals and
                // automatic transitions, even after a failed local mirror
                // advanced the baseline to the new server value.
                if (guarded.contains (key) && !CollectionIntent.applies_to (guarded[key], there) &&
                    strategy != MergeStrategy.PREFER_LOCAL) {
                    desired = there;
                    intents[key] = there;
                }
                if (ambiguous || desired != here) {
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
