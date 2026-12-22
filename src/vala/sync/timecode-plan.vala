// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // The worker never touches a live engine or mutates a stored checkpoint.
    // The main context can discard the entire plan if the player edits a
    // position while the server response is being reconciled.
    internal class TimecodePlan : BackgroundJob {
        private ServerTimecodeEntry[] items;
        private SyncCheckpoint checkpoint;
        private SyncCheckpoint delta;
        private PendingOperation[] operations;
        private double now;
        private MergeStrategy strategy;
        internal PositionUpdate update;
        internal PendingOperationInput[] retry = {};

        internal TimecodePlan (ServerTimecodeEntry[] items, SyncCheckpoint checkpoint,
                               owned PendingOperation[] operations, PositionUpdate update, double now,
                               MergeStrategy strategy) {
            this.items = items;
            this.checkpoint = checkpoint;
            this.operations = (owned) operations;
            this.update = update;
            this.now = now;
            this.strategy = strategy;
            delta = new SyncCheckpoint (checkpoint.uid);
        }

        private static bool matches_local (WatchPositionEntry? entry, double position) {
            if (entry == null) {
                return position >= 0 && position <= 5;
            }
            return entry.position == position || entry.position == PositionKey.round_position (position);
        }

        private static double requested_position (PendingOperation op) {
            unowned var payload = op.read_payload ().get_object ();
            return JsonUtils.bool_member (payload, "is_watched")
                ? -1.0 : JsonUtils.double_member (payload, "time");
        }

        // Only ordinary playback can be resolved by choosing the larger
        // position. A new episode has an implicit zero after a full pull.
        // Compare a rewind with the last acknowledged POST, even when it
        // has not yet been reflected in a GET.
        internal static HashTable<string, double?> advances (SyncCheckpoint state, PendingOperation[] ready,
                                                            GenericSet<PendingOperation> checked,
                                                            HashTable<string, bool> uncertain) {
            var targets = new HashTable<string, double?> (str_hash, str_equal);
            foreach (var op in ready) {
                if (op.user_id != state.uid || op.operation != "save_timecode" || !checked.add (op)) {
                    continue;
                }
                if (uncertain.size () > 0) {
                    var key = PendingQueue.resource_key (op);
                    if (key != null && uncertain.contains (key)) {
                        continue;
                    }
                }
                double desired = requested_position (op);
                if (desired <= 5) {
                    continue;
                }
                string id = JsonUtils.string_member (op.read_payload ().get_object (), "episode_id");
                double prior;
                bool known = StorageJson.number_member (state.progress, id, out prior);
                var receipt = JsonUtils.object_member (state.unverified, id);
                if (receipt != null && JsonUtils.double_member (receipt, "position") != desired) {
                    prior = JsonUtils.double_member (receipt, "position");
                    known = true;
                }
                if ((known && prior >= 0 && desired >= prior) || (!known && state.last_full > 0)) {
                    targets[id] = desired;
                }
            }
            return targets;
        }

        private void confirm (PendingOperation op) {
            int revision = JsonUtils.int_member (op.read_payload ().get_object (), "edit_revision");
            delta.applied_progress.set_int_member (op.id, revision);
        }

        private static bool matches_previous_send (Json.Object receipt, double remote) {
            double previous;
            if (StorageJson.number_member (receipt, "verify", out previous) && previous == remote) {
                return true;
            }
            var candidates = JsonUtils.array_member (receipt, "candidates");
            if (candidates != null) {
                foreach (var node in candidates.get_elements ()) {
                    if (node.get_node_type () == Json.NodeType.OBJECT &&
                        StorageJson.number_member (node.get_object (), "position", out previous) && previous == remote) {
                        return true;
                    }
                }
            }
            return false;
        }

        internal void prepare (Cancellable? cancel) throws Error {
            var pending = new HashTable<string, PendingOperation> (str_hash, str_equal);
            foreach (var op in operations) {
                if (op.operation == "save_timecode") {
                    pending[JsonUtils.string_member (op.read_payload ().get_object (), "episode_id")] = op;
                }
            }
            ServerTimecodeEntry[] apply = {};
            var positions = update.before.snapshot;
            var local = new HashTable<string, WatchPositionEntry> (str_hash, str_equal);
            if (positions != null) {
                foreach (var key in positions.keys) {
                    var entry = positions.lookup (key);
                    if (entry.episode_id != null && !local.contains (entry.episode_id)) {
                        local[entry.episode_id] = entry;
                    }
                }
            }
            // Replacing a JSON-GLib object member walks its ordered keys.
            // Build the new map linearly and retain facts omitted by the API.
            var observed = delta.progress;
            var checked = new HashTable<string, bool> (str_hash, str_equal);
            uint row = 0;
            foreach (var item in items) {
                if (cancel != null && row++ % 256 == 0) {
                    cancel.set_error_if_cancelled ();
                }
                string id = item.episode_id;
                double remote = item.is_watched ? -1.0 : item.time;
                var op = pending.lookup (id);
                double desired = op == null ? 0 : requested_position (op);
                var existing = local.lookup (id);
                double prior;
                bool known = StorageJson.number_member (checkpoint.progress, id, out prior);
                // Compare server timestamps only with other server timestamps.
                // A missing date still allows a remote rewind or rewatch.
                double prior_date = JsonUtils.double_member (checkpoint.progress_dates, id);
                if (item.updated_at > 0) {
                    if (item.updated_at < prior_date) {
                        continue;
                    }
                    delta.progress_dates.set_double_member (id, item.updated_at);
                }
                observed.set_double_member (id, remote);
                var receipt = JsonUtils.object_member (checkpoint.unverified, id);
                if (receipt != null) {
                    double sent = JsonUtils.double_member (receipt, "position");
                    if ((op == null || desired == sent) && existing != null && matches_local (existing, sent) &&
                        remote != sent && matches_previous_send (receipt, remote)) {
                        if (op == null && now - JsonUtils.double_member (receipt, "sent") >= SyncCheckpoint.SAVE_WINDOW) {
                            retry += new PendingOperationInput ("save_timecode",
                                JsonUtils.int_member (receipt, "release"),
                                SyncEngine.timecode_payload (id, sent, false));
                        }
                        // Keep the expired receipt until that retry is sent.
                        // The GET that triggered the retry is not another
                        // device's fresh save and must not rearm the window.
                        continue;
                    }
                    checked[id] = true;
                    if (remote == sent) {
                        if (SyncCheckpoint.recent (receipt, now)) {
                            delta.recent_sends.set_object_member (id, SyncCheckpoint.attempt (sent,
                                JsonUtils.double_member (receipt, "sent")));
                        }
                        if (op == null && !matches_local (existing, remote)) {
                            apply += item.authoritative ();
                            continue;
                        }
                    }
                    // Classify new edits relative to the preceding save. A
                    // retry is still relative to the last observed baseline.
                    if (op == null || desired != sent) {
                        prior = sent;
                        known = true;
                    }
                }
                if (op != null) {
                    // After a complete baseline, two clients can start the
                    // same new episode independently. An ordinary first
                    // advance must not undo the other client's completion.
                    if (!known && checkpoint.last_full > 0 && desired > 5 &&
                        strategy != MergeStrategy.PREFER_LOCAL) {
                        prior = 0;
                        known = true;
                    }
                    if (desired == remote) {
                        confirm (op);
                        // The operation may have reached disk just before the
                        // local position write failed. Repair it before ACK.
                        if (!matches_local (existing, remote)) {
                            apply += item.authoritative ();
                        }
                    } else if (known && prior != remote) {
                        // Only ordinary concurrent forward playback is monotone.
                        // A rewind, reset or rewatch is an explicit distinct intent.
                        if (desired != prior) {
                            delta.conflict ("episode:" + id, prior.to_string (),
                                desired.to_string (), remote.to_string ());
                        }
                        if (strategy != MergeStrategy.PREFER_LOCAL && prior >= 0 &&
                            desired > 5 && desired >= prior && (remote == -1 || remote > desired)) {
                            confirm (op);
                            apply += item.authoritative ();
                        }
                    }
                    continue;
                }
                if (!known && existing != null && strategy == MergeStrategy.MERGE) {
                    // import_guest_progress has already queued the local
                    // winners. Guest and server clocks are unrelated.
                    if (!matches_local (existing, remote)) {
                        apply += item.authoritative ();
                    }
                    continue;
                }
                if (known && existing != null) {
                    bool unchanged = matches_local (existing, prior);
                    if (unchanged && remote != prior) {
                        // A server-side rewatch or rewind may have no timestamp.
                        apply += item.authoritative ();
                        continue;
                    }
                    if (remote == prior && (!unchanged || item.updated_at <= existing.updated_at)) {
                        continue;
                    }
                }
                apply += item;
            }
            foreach (var id in checkpoint.progress.get_members ()) {
                if (!observed.has_member (id)) {
                    observed.set_member (id, checkpoint.progress.get_member (id).copy ());
                }
            }
            foreach (var id in checkpoint.progress_dates.get_members ()) {
                if (!delta.progress_dates.has_member (id)) {
                    delta.progress_dates.set_member (id, checkpoint.progress_dates.get_member (id).copy ());
                }
            }
            foreach (var id in checkpoint.recent_sends.get_members ()) {
                var last = JsonUtils.object_member (checkpoint.recent_sends, id);
                if (last != null && SyncCheckpoint.recent (last, now) && !delta.recent_sends.has_member (id)) {
                    delta.recent_sends.set_object_member (id, last);
                }
            }
            foreach (var id in checkpoint.unverified.get_members ()) {
                if (!checked.contains (id)) {
                    delta.unverified.set_member (id, checkpoint.unverified.get_member (id).copy ());
                }
            }
            if (apply.length != 0) {
                update.prepare (apply);
            }
        }

        protected override void compute (Cancellable? cancel) throws Error {
            prepare (cancel);
        }

        internal void accept () {
            checkpoint.applied_progress = delta.applied_progress;
            checkpoint.progress = delta.progress;
            checkpoint.progress_dates = delta.progress_dates;
            checkpoint.recent_sends = delta.recent_sends;
            checkpoint.unverified = delta.unverified;
            foreach (var id in delta.conflicts.get_members ()) {
                checkpoint.conflicts.set_member (id, delta.conflicts.get_member (id).copy ());
            }
        }
    }
}
