// SPDX-License-Identifier: GPL-3.0-or-later

internal class Kitsune.SyncDrainDispatcher : Object {
    private const int TIMECODE_BATCH_CAP = 50;
    private unowned Kitsune.SyncEngine engine;
    private bool persistence_failed;

    private static bool outcome_unknown (GLib.Error error) {
        return error is ApiError.TIMEOUT || error is ApiError.TRANSPORT || error is ApiError.HTTP_SERVER ||
            error is ApiError.DECODE || error is ApiError.SIZE || error is ApiError.CANCELLED;
    }

    private void defer_unconfirmed (string[] ids, bool uncertain_write = true) {
        engine.queue.release_in_flight (ids, uncertain_write);
        engine.reconcile_before_drain = true;
        persistence_failed = true;
        engine.start_retry_timer ();
    }

    internal SyncDrainDispatcher (Kitsune.SyncEngine engine) {
        this.engine = engine;
    }

    internal async bool drain_ready () {
        if (engine.draining || !engine.can_dispatch) {
            return false;
        }
        uint64 epoch = engine.epoch;
        uint64 generation = engine.transport.token_generation;
        int uid = engine.current_uid ();
        var uncertain = new HashTable<string, bool> (str_hash, str_equal);
        var checked_collections = new GenericSet<string> (str_hash, str_equal);
        bool defer_collections = false;
        engine.draining = true;
        persistence_failed = false;
        engine.sync_started ();
        // Validate the existing file before sending a mutation. Reuse its
        // snapshot throughout the serial drain instead of parsing a whole
        // account history for each queued operation.
        SyncCheckpoint state;
        try {
            state = yield SyncCheckpoint.load_async (engine.library, uid);
        } catch (Error error) {
            if (!engine.late_completion (epoch, uid)) {
                engine.reconcile_before_drain = true;
            }
            engine.draining = false;
            engine.sync_complete (false);
            return false;
        }
        bool success = true;
        bool dispatched_any = false;
        // Timecode coalescing reuses IDs but replaces immutable operations.
        // A successor added during POST needs its own preflight.
        var checked_progress = new GenericSet<PendingOperation> (direct_hash, direct_equal);
        while (engine.can_dispatch && !engine.late_completion (epoch, uid) &&
               generation == engine.transport.token_generation) {
            if (state.applied_operations.get_size () > 0) {
                try {
                    if (engine.clear_applied_operations (state)) {
                        dispatched_any = true;
                        continue;
                    }
                } catch (Error error) {
                    success = false;
                    engine.start_retry_timer ();
                    break;
                }
            }
            var ready = engine.queue.peek_ready (engine.clock.now ());
            Kitsune.PendingOperation? single = null;
            Kitsune.PendingOperation[] batch = {};
            foreach (var operation in ready) {
                if (operation.user_id != uid || !(operation.operation in engine.dispatchable_kinds (defer_collections))) {
                    continue;
                }
                if (uncertain.size () != 0) {
                    var key = PendingQueue.resource_key (operation);
                    if (key != null && uncertain.contains (key)) {
                        continue;
                    }
                }
                if (operation.operation != "save_timecode") {
                    single = operation;
                    break;
                }
                if (batch.length < TIMECODE_BATCH_CAP) {
                    batch += operation;
                }
            }
            if (single != null && CollectionIntent.requires_check (single) &&
                !checked_collections.contains (single.id)) {
                // One GET covers the ready removals and automatic moves.
                // Edits arriving during the GET have different IDs.
                foreach (var op in ready) {
                    if (op.user_id == uid && CollectionIntent.requires_check (op)) {
                        checked_collections.add (op.id);
                    }
                }
                try {
                    var current = yield engine.read_collections (engine.client, null);
                    if (!engine.check_collection_changes (state, current, checked_collections)) {
                        success = false;
                        engine.start_retry_timer ();
                        break;
                    }
                    dispatched_any = true;
                } catch (ApiError error) {
                    success = false;
                    if (error is ApiError.HTTP_SERVER && !engine.reconcile_before_drain) {
                        // Only the read of this resource failed. Keep its
                        // writes pending until a fresh GET in a later pass.
                        defer_collections = true;
                        checked_collections.remove_all ();
                        engine.start_retry_timer ();
                    } else if (!engine.collections_paused || !(error is ApiError.DECODE || error is ApiError.SIZE)) {
                        engine.start_retry_timer ();
                        break;
                    }
                }
                // The merge may have retired, replaced or paused this
                // operation. Select again from the current durable queue.
                continue;
            }
            bool dispatched;
            if (single != null) {
                dispatched_any = true;
                dispatched = yield dispatch_single (single, state, checked_collections);
            } else {
                if (batch.length == 0) {
                    // Nothing dispatchable left (empty or unknown-only).
                    break;
                }
                var advances = TimecodePlan.advances (state, ready, checked_progress, uncertain);
                if (advances.size () != 0) {
                    if (!yield engine.check_advances (state, advances)) {
                        success = false;
                        engine.start_retry_timer ();
                        break;
                    }
                    // One read covers the whole ready set, including
                    // subsequent batches. Reselect after local ACKs.
                    dispatched_any = true;
                    continue;
                }
                dispatched_any = true;
                dispatched = yield dispatch_batch (batch, state);
            }
            if (!dispatched) {
                success = false;
                // A successor can be enqueued while its predecessor is in
                // flight. Keep draining independent resources but never send
                // another edit for an uncertain key before reconciliation.
                if (engine.reconcile_before_drain) {
                    if (single != null) {
                        var key = PendingQueue.resource_key (single);
                        if (key != null) { uncertain[key] = true; }
                    } else {
                        foreach (var operation in batch) {
                            var key = PendingQueue.resource_key (operation);
                            if (key != null) { uncertain[key] = true; }
                        }
                    }
                }
                // token_rejected may arrive only after the error unwinds,
                // so stop on the authorization failure itself rather than
                // waiting for the expired flag; the session pause then
                // prevents any automatic redispatch.
                if (persistence_failed || engine.auth_failed || (engine.session != null && engine.session.is_expired)) {
                    break;
                }
            }
        }
        engine.draining = false;
        stop_timer_if_idle ();
        engine.sync_complete (success);
        // True only when at least one operation was dispatched and every
        // dispatch succeeded; an idle or blocked drain reports false.
        return success && dispatched_any;
    }

    private static string payload_string (Kitsune.PendingOperation operation, string member) {
        var node = operation.payload;
        var object = node.get_object ();
        if (object == null || !object.has_member (member) ||
            object.get_member (member).get_value_type () != typeof (string)) {
            return "";
        }
        return object.get_string_member (member);
    }

    private static double payload_double (Kitsune.PendingOperation operation, string member) {
        var node = operation.payload;
        var object = node.get_object ();
        if (object == null || !object.has_member (member)) {
            return 0.0;
        }
        var value = object.get_member (member);
        if (value.get_value_type () == typeof (double)) {
            return value.get_double ();
        }
        if (value.get_value_type () == typeof (int64)) {
            return (double) value.get_int ();
        }
        return 0.0;
    }

    private static bool payload_bool (Kitsune.PendingOperation operation, string member) {
        var node = operation.payload;
        var object = node.get_object ();
        if (object == null || !object.has_member (member) ||
            object.get_member (member).get_value_type () != typeof (bool)) {
            return false;
        }
        return object.get_boolean_member (member);
    }

    // Queue-first means tags.json may still have the old value after a
    // failed local save. Only repair the latest edit for this resource.
    internal bool mirror_receipt (PendingOperation op, SyncCheckpoint state) {
        if (!engine.queue.is_latest (op)) {
            return true;
        }
        bool favorite = op.operation.has_suffix ("_favorite");
        // A preflight can retire a stale DELETE before a complete baseline
        // exists. Only the recorded changes need to be mirrored.
        var changes = JsonUtils.object_member (state.membership_repairs, favorite ? "favorites" : "collections");
        string key = op.release_id.to_string ();
        if (changes == null || !changes.has_member (key)) {
            return true;
        }
        var target = JsonUtils.nullable_string_member (changes, key);
        if (target == null || (target != "" && (favorite ? target != "favorites" :
            CollectionRegistry.find_by_tag (target) == null))) {
            return false;
        }
        if (favorite || target != "") {
            return engine.library.apply_server_membership (
                favorite ? "favorites" : target, op.release_id, target != "");
        }
        var snapshot = engine.library.tags_snapshot ();
        if (snapshot == null) {
            return false;
        }
        foreach (var tag in snapshot.tags_for_release (op.release_id)) {
            if (CollectionRegistry.find_by_tag (tag.id) != null) {
                var removal = new Json.Object ();
                removal.set_string_member (key, "");
                return engine.library.apply_server_memberships (false, removal);
            }
        }
        return true;
    }

    private async bool dispatch_single (Kitsune.PendingOperation operation, SyncCheckpoint state,
                                        GenericSet<string> checked_collections) {
        Json.Object? collection_receipt = null;
        engine.auth_failed = false;
        engine.queue.mark_in_flight (operation.id);
        uint64 captured_epoch = engine.epoch;
        int captured_uid = operation.user_id;
        uint64 generation = engine.transport.token_generation;
        try {
            switch (operation.operation) {
                case "add_favorite":
                    yield engine.client.add_favorites ({operation.release_id});
                    break;
                case "remove_favorite":
                    yield engine.client.remove_favorites ({operation.release_id});
                    break;
                case "add_collection":
                    collection_receipt = yield engine.client.change_collections (
                        {operation.release_id}, payload_string (operation, "collection_type"));
                    break;
                case "remove_collection":
                    collection_receipt = yield engine.client.change_collections ({operation.release_id}, null);
                    break;
            }
        } catch (GLib.Error error) {
            if (engine.late_completion (captured_epoch, captured_uid)) {
                return false;
            }
            bool uncertain_write = outcome_unknown (error);
            if (uncertain_write) {
                engine.reconcile_before_drain = true;
                checked_collections.remove_all ();
            }
            bool permanent = error is Kitsune.ApiError.HTTP_CLIENT;
            bool authorization = error is Kitsune.ApiError.AUTHORIZATION;
            engine.auth_failed = authorization;
            try {
                if (permanent) {
                    engine.queue.quarantine (operation.id, error.message);
                } else {
                    engine.queue.mark_failure (operation.id, error.message, uncertain_write);
                }
            } catch (GLib.Error persist_error) {
                defer_unconfirmed ({operation.id}, uncertain_write);
                message ("Could not persist failure (%s:%d)", persist_error.domain.to_string (), persist_error.code);
            }
            engine.queue_changed (engine.queue_size);
            engine.sync_error (operation.operation, operation.release_id, error.message);
            if (!permanent && !authorization) {
                engine.start_retry_timer ();
            }
            return false;
        }
        if (engine.late_completion (captured_epoch, captured_uid)) {
            return true;
        }
        try {
            state.acknowledge (operation, engine.clock.now ());
            yield state.save_async (engine);
            if (engine.late_completion (captured_epoch, captured_uid)) {
                return false;
            }
            engine.collection_activity = state.collection_activity;
            if (!mirror_receipt (operation, state)) {
                throw new IOError.FAILED ("Could not mirror membership");
            }
            if (engine.late_completion (captured_epoch, captured_uid)) {
                return false;
            }
            engine.queue.mark_success (operation.id);
            state.finish_memberships (operation.operation.has_suffix ("_favorite"));
        } catch (GLib.Error error) {
            if (engine.late_completion (captured_epoch, captured_uid)) {
                return false;
            }
            defer_unconfirmed ({operation.id});
            message ("Could not persist success (%s:%d)", error.domain.to_string (), error.code);
            return false;
        }
        engine.last_sync = engine.clock.now ();
        engine.queue_changed (engine.queue_size);
        checked_collections.remove (operation.id);
        if (collection_receipt != null && checked_collections.length > 0 &&
            generation == engine.transport.token_generation &&
            !engine.late_completion (captured_epoch, captured_uid) &&
            !engine.check_collection_changes (state, collection_receipt, checked_collections)) {
            // The first write is durable. A later one still needs a fresh
            // read, especially when persisting this newer observation failed.
            checked_collections.remove_all ();
            persistence_failed = true;
            engine.start_retry_timer ();
            return false;
        }
        return true;
    }

    private async bool dispatch_batch (Kitsune.PendingOperation[] batch, SyncCheckpoint state) {
        engine.auth_failed = false;
        string[] ids = {};
        double[] captured_timestamps = {};
        var snapshot = engine.library.positions.snapshot ();
        var timestamps = new HashTable<string, double?> (str_hash, str_equal);
        if (snapshot != null) {
            foreach (var key in snapshot.keys) {
                var entry = snapshot.get_entry (key);
                if (entry.episode_id != null && !timestamps.contains (entry.episode_id)) {
                    timestamps[entry.episode_id] = entry.updated_at;
                }
            }
        }
        foreach (var operation in batch) {
            engine.queue.mark_in_flight (operation.id);
            ids += operation.id;
            // Capture the local updated_at BEFORE awaiting HTTP: a later
            // local edit must not advance the watermark for a value that
            // was never sent.
            string episode_id = payload_string (operation, "episode_id");
            captured_timestamps += timestamps[episode_id] ?? 0.0;
        }
        uint64 captured_epoch = engine.epoch;
        int captured_uid = batch[0].user_id;
        Kitsune.Timecode[] wire = {};
        foreach (var operation in batch) {
            var timecode = new Kitsune.Timecode ();
            timecode.episode_id = payload_string (operation, "episode_id");
            bool watched = payload_bool (operation, "is_watched");
            // Watched and unmark both travel as time 0; partials keep the
            // exact writer-callback value (no local rounding).
            timecode.time = watched ? 0.0 : payload_double (operation, "time");
            timecode.is_watched = watched;
            wire += timecode;
        }
        try {
            yield engine.client.save_timecodes (wire);
        } catch (GLib.Error error) {
            if (engine.late_completion (captured_epoch, captured_uid)) {
                return false;
            }
            if (outcome_unknown (error)) {
                engine.reconcile_before_drain = true;
                // A later edit can supersede this operation in the queue.
                // Preserve the possible send time for silent-skip detection.
                try {
                    foreach (var operation in batch) {
                        state.attempted (operation, engine.clock.now ());
                    }
                    yield state.save_async (engine);
                } catch (GLib.Error checkpoint_error) {
                    message ("Could not record an uncertain batch (%d)", checkpoint_error.code);
                }
                if (engine.late_completion (captured_epoch, captured_uid)) {
                    return false;
                }
            }
            bool permanent = error is Kitsune.ApiError.HTTP_CLIENT;
            bool authorization = error is Kitsune.ApiError.AUTHORIZATION;
            engine.auth_failed = authorization;
            try {
                // One shared backoff (or permanent quarantine) per response.
                engine.queue.mark_failure_many (ids, error.message, permanent);
            } catch (GLib.Error persist_error) {
                defer_unconfirmed (ids);
                message ("Could not persist batch failure (%s:%d)", persist_error.domain.to_string (), persist_error.code);
            }
            engine.queue_changed (engine.queue_size);
            foreach (var operation in batch) {
                engine.sync_error (operation.operation, operation.release_id, error.message);
            }
            if (!permanent && !authorization) {
                engine.start_retry_timer ();
            }
            return false;
        }
        if (engine.late_completion (captured_epoch, captured_uid)) {
            return true;
        }
        try {
            foreach (var operation in batch) {
                state.acknowledge (operation, engine.clock.now ());
            }
            yield state.save_async (engine);
            if (engine.late_completion (captured_epoch, captured_uid)) {
                return false;
            }
            engine.queue.mark_success_many (ids);
            state.applied_operations = new Json.Object ();
        } catch (GLib.Error error) {
            if (engine.late_completion (captured_epoch, captured_uid)) {
                return false;
            }
            defer_unconfirmed (ids);
            message ("Could not persist batch success (%s:%d)", error.domain.to_string (), error.code);
            return false;
        }
        advance_watermark (captured_timestamps);
        engine.last_sync = engine.clock.now ();
        engine.queue_changed (engine.queue_size);
        return true;
    }

    private void advance_watermark (double[] captured_timestamps) {
        double pushed = 0.0;
        foreach (var timestamp in captured_timestamps) {
            pushed = double.max (pushed, timestamp);
        }
        if (pushed <= 0.0) {
            return;
        }
        try {
            engine.library.positions.advance_push_watermark (pushed);
        } catch (GLib.Error error) {
            message ("Could not advance push watermark (%s:%d)", error.domain.to_string (), error.code);
        }
    }

    private void stop_timer_if_idle () {
        if (!engine.has_dispatchable_work (double.MAX)) {
            engine.stop_retry_timer ();
        }
    }
}
