// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    internal class SyncPullMerger : Object {
        private unowned SyncEngine engine;
        private ApiClient reader;

        internal SyncPullMerger (SyncEngine engine) {
            this.engine = engine;
            reader = new ApiClient.background (engine.client.transport);
        }

        private bool apply_membership_leg (SyncCheckpoint checkpoint, MergeStrategy strategy,
                                           bool favorites, Json.Object remote) {
            var local = engine.library.tags_snapshot ();
            if (local == null || engine.queue.sync_blocked) {
                return false;
            }
            // Read intent after the GET, including edits made during the request.
            var plan = new MembershipPlan (checkpoint, favorites, strategy, local, remote,
                engine.queue.for_user (checkpoint.uid), engine.clock.now ());
            if (!persist_plan (plan.send, checkpoint.uid)) {
                return false;
            }
            var previous = favorites ? checkpoint.favorites : checkpoint.collections;
            bool changed = previous == null || previous.get_size () != remote.get_size ();
            if (previous != null) {
                foreach (var id in remote.get_members ()) {
                    if (JsonUtils.string_member (previous, id) != remote.get_string_member (id)) {
                        changed = true;
                    }
                    if (!previous.has_member (id) && !checkpoint.new_titles.has_member (id)) {
                        checkpoint.new_titles.set_boolean_member (id, true);
                    }
                }
            }
            if (favorites) {
                checkpoint.favorites = remote;
            } else {
                checkpoint.collections = remote;
            }
            return commit_memberships (checkpoint, plan, favorites, changed, strategy == MergeStrategy.RESET_TO_SERVER);
        }

        // Both a pull and a guarded DELETE can confirm queued edits. Persist
        // their IDs and any outstanding mirror changes before editing tags
        // or the queue, even when the baseline itself has not changed.
        internal bool commit_memberships (SyncCheckpoint checkpoint, MembershipPlan plan, bool favorites,
                                          bool changed = false, bool reset = false) {
            try {
                if (changed || plan.changes.get_size () != 0 || plan.confirmed.length > 0) {
                    checkpoint.confirm_memberships (favorites, plan.changes, plan.confirmed);
                    checkpoint.save (engine.library);
                    if (!favorites && !reset) {
                        engine.collection_activity = checkpoint.collection_activity;
                    }
                }
                if (!engine.library.apply_server_memberships (favorites, plan.changes)) {
                    engine.reconcile_before_drain = true;
                    return false;
                }
                if (plan.confirmed.length > 0) {
                    engine.queue.mark_success_many (plan.confirmed);
                    engine.queue_changed (engine.queue_size);
                }
                checkpoint.finish_memberships (favorites);
                return true;
            } catch (Error error) {
                SyncEngine.report_failure ("membership commit", error);
                engine.reconcile_before_drain = true;
                return false;
            }
        }

        private bool stale (uint64 epoch, int uid, Cancellable? cancel) {
            return engine.stale_pull (epoch, uid) || engine.transport.offline ||
                (cancel != null && cancel.is_cancelled ());
        }

        internal async bool pull_merge (MergeStrategy strategy, Cancellable? cancellable,
                                        uint64 captured_epoch, int captured_uid,
                                        SyncCheckpoint checkpoint, bool full) {
            bool success = true;
            Json.Object? favorites = null;
            Json.Object? collections = null;
            bool reset = strategy == MergeStrategy.RESET_TO_SERVER;
            try {
                favorites = MembershipPlan.favorite_map (yield reader.get_favorite_ids (cancellable));
            } catch (Error error) {
                SyncEngine.report_failure ("favorites", error);
                success = false;
            }
            if (stale (captured_epoch, captured_uid, cancellable)) {
                return false;
            }
            if (!reset && favorites != null &&
                !apply_membership_leg (checkpoint, strategy, true, favorites)) {
                return false;
            }
            try {
                collections = yield engine.read_collections (reader, cancellable);
            } catch (Error error) {
                SyncEngine.report_failure ("collections", error);
                success = false;
            }
            if (stale (captured_epoch, captured_uid, cancellable)) {
                return false;
            }
            if (!reset && collections != null) {
                if (!apply_membership_leg (checkpoint, strategy, false, collections)) {
                    return false;
                }
                engine.collections_paused = false;
            }
            string stage = "timecodes";
            try {
                var body = yield reader.get_timecodes (cancellable);
                if (stale (captured_epoch, captured_uid, cancellable)) {
                    return false;
                }
                var decoded = new TimecodeBatch (body, captured_uid);
                yield decoded.decode (cancellable);
                if (stale (captured_epoch, captured_uid, cancellable)) {
                    return false;
                }
                bool valid = decoded.valid;
                if (!valid) {
                    message ("Sync failed at timecodes: invalid batch");
                }
                var items = (owned) decoded.items;
                if ((strategy == MergeStrategy.MERGE || strategy == MergeStrategy.PREFER_LOCAL) &&
                    (!success || !valid)) {
                    // A partial import must leave the guest's choice intact
                    // until both sides of the comparison are available.
                    return false;
                }
                stage = "history";
                var history = new HistoryImport (engine, reader, checkpoint);
                if (success && valid && !yield history.fetch (full, reset, cancellable)) {
                    return false;
                }
                if (stale (captured_epoch, captured_uid, cancellable)) {
                    return false;
                }
                items = history.supplement (items);
                if (success && valid) {
                    stage = "episode lookup";
                    yield history.resolve_sparse (items, full, reset, cancellable);
                    if (stale (captured_epoch, captured_uid, cancellable)) {
                        return false;
                    }
                }
                if (reset) {
                    // No destructive writes until all snapshots are valid.
                    if (!success || !valid || favorites == null || collections == null) {
                        return false;
                    }
                    var backup = new ResetSnapshot (engine.library, engine.queue);
                    bool committed = false;
                    try {
                        if (!engine.commit_reset () ||
                            !apply_membership_leg (checkpoint, strategy, true, favorites) ||
                            !apply_membership_leg (checkpoint, strategy, false, collections)) {
                            return false;
                        }
                        stage = "history index";
                        history.commit ();
                        // The reset transaction must not yield between wipe and commit.
                        var plan = plan_progress (items, checkpoint);
                        plan.prepare (cancellable);
                        if (!commit_progress (plan, checkpoint)) {
                            return false;
                        }
                        checkpoint.save (engine.library);
                        committed = true;
                        engine.collection_activity = checkpoint.collection_activity;
                        engine.collections_paused = false;
                        return true;
                    } finally {
                        if (!committed) {
                            backup.rollback ();
                            engine.queue_changed (engine.queue_size);
                        }
                    }
                }
                stage = "history index";
                history.commit ();
                if (success && valid && !engine.needs_reindex && checkpoint.new_titles.get_size () > 0) {
                    var ids = new HashTable<int, bool> (direct_hash, direct_equal);
                    foreach (var id in checkpoint.new_titles.get_members ()) {
                        if (favorites.has_member (id) || collections.has_member (id)) {
                            ids[int.parse (id)] = true;
                        }
                    }
                    var importer = new ReleaseImporter (engine, reader, captured_epoch, captured_uid);
                    stage = "release import";
                    yield importer.fetch (ids, cancellable);
                    if (stale (captured_epoch, captured_uid, cancellable) || importer.retry_needed) {
                        return false;
                    }
                    checkpoint.new_titles = new Json.Object ();
                }
                if (success && valid && (strategy == MergeStrategy.MERGE || strategy == MergeStrategy.PREFER_LOCAL) &&
                    !import_guest_progress (items, checkpoint, strategy)) {
                    return false;
                }
                stage = "progress merge";
                if (!yield apply_timecodes (items, checkpoint, cancellable, captured_epoch, strategy)) {
                    return false;
                }
                if (!valid || !success) {
                    // Keep the accepted progress baseline even if a different
                    // resource failed. Do not advance the successful-sync time.
                    stage = "partial checkpoint";
                    yield checkpoint.save_async (engine, cancellable);
                    return false;
                }
                return true;
            } catch (Error error) {
                SyncEngine.report_failure (stage, error);
                return false;
            }
        }

        // Guest data has no shared baseline. Queue an explicit import before
        // applying the server snapshot so the watermark of another episode
        // cannot hide guest-only progress. Never infer intent on a normal pull.
        private bool import_guest_progress (ServerTimecodeEntry[] items, SyncCheckpoint checkpoint,
                                            MergeStrategy strategy) {
            var pending = new HashTable<string, bool> (str_hash, str_equal);
            foreach (var op in engine.queue.for_user (checkpoint.uid)) {
                if (op.operation == "save_timecode") {
                    pending[JsonUtils.string_member (op.payload.get_object (), "episode_id")] = true;
                }
            }
            var remote = new HashTable<string, ServerTimecodeEntry> (str_hash, str_equal);
            foreach (var item in items) {
                remote[item.episode_id] = item;
            }
            PendingOperationInput[] send = {};
            foreach (var item in engine.library.positions.identified_positions (false)) {
                string id = item.entry.episode_id;
                if (pending.contains (id) || (strategy == MergeStrategy.MERGE &&
                    (checkpoint.progress.has_member (id) || checkpoint.unverified.has_member (id)))) {
                    continue;
                }
                double here = item.entry.position;
                var there = remote.lookup (id);
                if (there != null) {
                    double position = there.is_watched ? -1 : there.time;
                    if (position == here || PositionKey.round_position (position) == here ||
                        (strategy == MergeStrategy.MERGE && (there.is_watched || (here >= 0 && position > here)))) {
                        continue;
                    }
                }
                send += new PendingOperationInput ("save_timecode", item.release_id,
                    SyncEngine.timecode_payload (id, here, here == -1));
                pending[id] = true;
            }
            return persist_plan (send, checkpoint.uid);
        }

        private TimecodePlan plan_progress (ServerTimecodeEntry[] items, SyncCheckpoint checkpoint,
                                            MergeStrategy strategy = MergeStrategy.PREFER_SERVER) {
            return new TimecodePlan (items, checkpoint, engine.queue.for_user (checkpoint.uid),
                engine.library.positions.begin_update (engine.library.episode_index), engine.clock.now (), strategy);
        }

        private bool commit_progress (TimecodePlan plan, SyncCheckpoint checkpoint) throws Error {
            if (!persist_plan (plan.retry, checkpoint.uid) ||
                engine.library.commit_positions (plan.update).blocked != 0) {
                message ("Sync failed at progress commit: queue or position write blocked");
                return false;
            }
            plan.accept ();
            if (checkpoint.applied_operations.get_size () > 0) {
                checkpoint.save (engine.library);
                engine.clear_applied_operations (checkpoint);
            }
            return true;
        }

        private async bool apply_timecodes (ServerTimecodeEntry[] items, SyncCheckpoint checkpoint,
                                           Cancellable? cancel, uint64 epoch,
                                           MergeStrategy strategy = MergeStrategy.PREFER_SERVER) throws Error {
            if (items.length == 0) {
                return true;
            }
            uint64 generation = engine.transport.token_generation;
            // Recompute once against a fresh snapshot if a local write wins
            // the race. A continuously changing player defers the pull.
            for (int attempt = 0; attempt < 2; attempt++) {
                uint64 revision = engine.queue.revision;
                var plan = plan_progress (items, checkpoint, strategy);
                var positions = plan.update.before.snapshot;
                if (items.length >= 512 || (positions != null && positions.size >= 512)) {
                    yield plan.run (cancel);
                } else {
                    plan.prepare (cancel);
                }
                if (stale (epoch, checkpoint.uid, cancel) || generation != engine.transport.token_generation ||
                    (engine.draining && (!engine.can_dispatch || revision != engine.queue.revision))) {
                    return false;
                }
                if (revision == engine.queue.revision && positions == engine.library.positions.snapshot ()) {
                    return commit_progress (plan, checkpoint);
                }
            }
            message ("Sync deferred: local playback changed during progress merge");
            return false;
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
                message ("Could not persist merge plan (%s:%d)", error.domain.to_string (), error.code);
                return false;
            }
            engine.queue_changed (engine.queue_size);
            return true;
        }

        // The bulk list sees changes earlier than the history and
        // episode endpoints. Keep only the pending advances on which
        // another device has already reached the same or a later point.
        internal async bool check_advances (SyncCheckpoint state, HashTable<string, double?> desired,
                                            Cancellable cancel) throws Error {
            uint64 epoch = engine.epoch;
            uint64 generation = engine.transport.token_generation;
            uint64 revision = engine.queue.revision;
            var body = yield reader.get_timecodes (cancel);
            var decoded = new TimecodeBatch (body, state.uid, desired);
            yield decoded.decode (cancel);
            if (!decoded.valid || stale (epoch, state.uid, cancel) || !engine.can_dispatch ||
                generation != engine.transport.token_generation || revision != engine.queue.revision) {
                return false;
            }
            // The service can silently skip a save for ten seconds after
            // another device's write. A newly observed smaller advance is a
            // candidate for verification, never a reason to rewind locally.
            double observed_at = engine.clock.now ();
            foreach (var item in decoded.behind) {
                string id = item.episode_id;
                var receipt = JsonUtils.object_member (state.unverified, id);
                if (item.time > JsonUtils.double_member (state.progress, id) &&
                    (receipt == null || item.time > JsonUtils.double_member (receipt, "position")) &&
                    (item.updated_at <= 0 || item.updated_at >= JsonUtils.double_member (state.progress_dates, id))) {
                    state.recent_sends.set_object_member (id, SyncCheckpoint.attempt (item.time, observed_at));
                }
            }
            return yield apply_timecodes ((owned) decoded.items, state, cancel, epoch);
        }

        private async bool pull_timecodes (GLib.Cancellable? cancellable,
                                           uint64 captured_epoch, int captured_uid, SyncCheckpoint checkpoint) {
            try {
                var body = yield reader.get_timecodes (cancellable);
                if (engine.stale_pull (captured_epoch, captured_uid)) {
                    return false;
                }
                var decoded = new TimecodeBatch (body, captured_uid);
                yield decoded.decode (cancellable);
                if (stale (captured_epoch, captured_uid, cancellable)) {
                    return false;
                }
                bool valid = decoded.valid;
                var items = (owned) decoded.items;
                return (yield apply_timecodes (items, checkpoint, cancellable, captured_epoch)) && valid;
            } catch (GLib.Error error) {
                message ("Timecodes pull failed (%s:%d)", error.domain.to_string (), error.code);
                return false;
            }
        }

        internal async bool run_reindex (Cancellable? cancellable, SyncCheckpoint checkpoint,
                                         bool reuse_snapshot = false) {
            uint64 captured_epoch = engine.epoch;
            int captured_uid = engine.current_uid ();
            var ids = new HashTable<int, bool> (direct_hash, direct_equal);
            try {
                var favorites = reuse_snapshot ? checkpoint.favorites :
                    MembershipPlan.favorite_map (yield reader.get_favorite_ids (cancellable));
                if (stale (captured_epoch, captured_uid, cancellable)) {
                    return false;
                }
                var collections = reuse_snapshot ? checkpoint.collections :
                    yield engine.read_collections (reader, cancellable);
                if (stale (captured_epoch, captured_uid, cancellable) || favorites == null || collections == null) {
                    return false;
                }
                foreach (var key in favorites.get_members ()) { ids[int.parse (key)] = true; }
                foreach (var key in collections.get_members ()) { ids[int.parse (key)] = true; }
                var importer = new ReleaseImporter (engine, reader, captured_epoch, captured_uid);
                yield importer.fetch (ids, cancellable);
                if (stale (captured_epoch, captured_uid, cancellable) || importer.retry_needed ||
                    !(yield pull_timecodes (cancellable, captured_epoch, captured_uid, checkpoint)) ||
                    stale (captured_epoch, captured_uid, cancellable)) {
                    return false;
                }
                // A deleted title is a partial result, but never forces the
                // same full reindex at every launch. Transient errors do.
                mark_reindexed ();
                checkpoint.new_titles = new Json.Object ();
                return !importer.missing;
            } catch (Error error) {
                SyncEngine.report_failure ("reindex", error);
                return false;
            }
        }

        private GLib.File reindex_flag () {
            return engine.library.paths.data_dir.get_child ("reindexed_user_id");
        }

        private void mark_reindexed () throws Error {
            int uid = engine.current_uid ();
            if (uid == 0) {
                return;
            }
            engine.library.file_writer.write_bytes (reindex_flag (), new GLib.Bytes ("%d".printf (uid).data));
        }
    }
}
