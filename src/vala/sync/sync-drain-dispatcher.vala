// SPDX-License-Identifier: GPL-3.0-or-later

internal class Kitsune.SyncDrainDispatcher : Object {
    private const int TIMECODE_BATCH_CAP = 50;
    private unowned Kitsune.SyncEngine engine;

    internal SyncDrainDispatcher (Kitsune.SyncEngine engine) {
        this.engine = engine;
    }

    internal async bool drain_ready () {
        if (engine.draining || !engine.can_dispatch) {
            return false;
        }
        engine.draining = true;
        engine.sync_started ();
        bool success = true;
        bool dispatched_any = false;
        while (engine.can_dispatch) {
            var ready = engine.queue.peek_ready (engine.clock.now ());
            Kitsune.PendingOperation? single = null;
            foreach (var operation in ready) {
                if (operation.operation != "save_timecode" && operation.operation in engine.known_kinds) {
                    single = operation;
                    break;
                }
            }
            bool dispatched;
            if (single != null) {
                dispatched_any = true;
                dispatched = yield dispatch_single (single);
            } else {
                Kitsune.PendingOperation[] batch = {};
                foreach (var operation in ready) {
                    if (operation.operation == "save_timecode") {
                        batch += operation;
                        if (batch.length == TIMECODE_BATCH_CAP) {
                            break;
                        }
                    }
                }
                if (batch.length == 0) {
                    // Nothing dispatchable left (empty or unknown-only).
                    break;
                }
                dispatched_any = true;
                dispatched = yield dispatch_batch (batch);
            }
            if (!dispatched) {
                success = false;
                // token_rejected may arrive only after the error unwinds,
                // so stop on the authorization failure itself rather than
                // waiting for the expired flag; the session pause then
                // prevents any automatic redispatch.
                if (engine.auth_failed || (engine.session != null && engine.session.is_expired)) {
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

    private async bool dispatch_single (Kitsune.PendingOperation operation) {
        engine.auth_failed = false;
        engine.queue.mark_in_flight (operation.id);
        uint64 captured_epoch = engine.epoch;
        int captured_uid = operation.user_id;
        try {
            switch (operation.operation) {
                case "add_favorite":
                    yield engine.client.add_favorites ({operation.release_id});
                    break;
                case "remove_favorite":
                    yield engine.client.remove_favorites ({operation.release_id});
                    break;
                case "add_collection":
                    yield engine.client.add_to_collection (operation.release_id,
                        payload_string (operation, "collection_type"));
                    break;
                case "remove_collection":
                    yield engine.client.remove_from_collection ({operation.release_id});
                    break;
            }
        } catch (GLib.Error error) {
            if (engine.late_completion (captured_epoch, captured_uid)) {
                return false;
            }
            bool permanent = error is Kitsune.ApiError.HTTP_CLIENT;
            bool authorization = error is Kitsune.ApiError.AUTHORIZATION;
            engine.auth_failed = authorization;
            try {
                if (permanent) {
                    engine.queue.quarantine (operation.id, error.message);
                } else {
                    engine.queue.mark_failure (operation.id, error.message);
                }
            } catch (GLib.Error persist_error) {
                message ("Could not persist failure: %s", persist_error.message);
            }
            engine.queue_changed (engine.queue.size);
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
            engine.queue.mark_success (operation.id);
        } catch (GLib.Error error) {
            message ("Could not persist success: %s", error.message);
            return false;
        }
        engine.last_sync = engine.clock.now ();
        engine.queue_changed (engine.queue.size);
        return true;
    }

    private async bool dispatch_batch (Kitsune.PendingOperation[] batch) {
        engine.auth_failed = false;
        string[] ids = {};
        double[] captured_timestamps = {};
        var snapshot = engine.library.positions.snapshot ();
        foreach (var operation in batch) {
            engine.queue.mark_in_flight (operation.id);
            ids += operation.id;
            // Capture the local updated_at BEFORE awaiting HTTP: a later
            // local edit must not advance the watermark for a value that
            // was never sent.
            string episode_id = payload_string (operation, "episode_id");
            double timestamp = 0.0;
            if (snapshot != null) {
                foreach (var key in snapshot.keys) {
                    var entry = snapshot.get_entry (key);
                    if (entry.episode_id == episode_id) {
                        timestamp = entry.updated_at;
                        break;
                    }
                }
            }
            captured_timestamps += timestamp;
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
            bool permanent = error is Kitsune.ApiError.HTTP_CLIENT;
            bool authorization = error is Kitsune.ApiError.AUTHORIZATION;
            engine.auth_failed = authorization;
            try {
                // One shared backoff (or permanent quarantine) per response.
                engine.queue.mark_failure_many (ids, error.message, permanent);
            } catch (GLib.Error persist_error) {
                message ("Could not persist batch failure: %s", persist_error.message);
            }
            engine.queue_changed (engine.queue.size);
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
            engine.queue.mark_success_many (ids);
        } catch (GLib.Error error) {
            message ("Could not persist batch success: %s", error.message);
            return false;
        }
        advance_watermark (captured_timestamps);
        engine.last_sync = engine.clock.now ();
        engine.queue_changed (engine.queue.size);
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
            message ("Could not advance push watermark: %s", error.message);
        }
    }

    private void stop_timer_if_idle () {
        if (!engine.queue.has_dispatchable (engine.known_kinds)) {
            engine.stop_retry_timer ();
        }
    }
}
