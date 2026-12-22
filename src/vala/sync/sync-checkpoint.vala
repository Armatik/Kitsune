// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // The last remote facts, never a copy of the user's mutable library. An
    // absent leg means "no baseline", distinct from a confirmed empty set.
    internal class SyncCheckpoint : Object {
        private Bytes? contents;
        internal int uid;
        internal Json.Object? favorites;
        internal Json.Object? collections;
        // Observation times are local idle-scan hints, never server revisions.
        internal Json.Object collection_activity = new Json.Object ();
        // IDs whose new baseline was published before mirroring it to tags.
        // A crash between those writes must never turn the old local copy
        // into an apparent edit. Explicit queued intent still wins.
        internal Json.Object membership_repairs = new Json.Object ();
        // Transient receipts bridge checkpoint and queue writes. Membership
        // edits get fresh IDs, coalesced timecodes also need a revision.
        internal Json.Object applied_operations = new Json.Object ();
        internal Json.Object progress = new Json.Object ();
        internal Json.Object progress_dates = new Json.Object ();
        internal Json.Object recent_sends = new Json.Object ();
        internal Json.Object conflicts = new Json.Object ();
        internal Json.Object unverified = new Json.Object ();
        internal bool awaiting_import;
        internal double last_full;
        internal double last_light;
        internal int history_page = 1;
        internal int history_rows;
        internal int history_pages;
        internal int history_total = -1;
        internal string history_anchor = "";
        internal Json.Object titles = new Json.Object ();
        internal Json.Object history_progress = new Json.Object ();
        internal Json.Object new_titles = new Json.Object ();

        internal SyncCheckpoint (int uid) {
            this.uid = uid;
        }

        // A guest has no shared baseline with this account. Keep the disk
        // revision guard while retiring stale facts from an earlier login.
        internal SyncCheckpoint for_guest (bool needs_choice) {
            var fresh = new SyncCheckpoint (uid);
            fresh.contents = contents;
            fresh.awaiting_import = needs_choice;
            return fresh;
        }

        internal bool exists { get { return contents != null; } }

        internal void conflict (string key, string before, string local, string remote) {
            var record = new Json.Object ();
            record.set_string_member ("base", before);
            record.set_string_member ("local", local);
            record.set_string_member ("remote", remote);
            conflicts.set_object_member (key, record);
        }

        private static File file (Library library) {
            return library.paths.data_dir.get_child ("sync_snapshot.json");
        }

        private static void validate_map (Json.Object? map, bool favorites) throws Error {
            if (map == null) {
                return;
            }
            foreach (var key in map.get_members ()) {
                int id;
                string tag = JsonUtils.string_member (map, key);
                if (!int.try_parse (key, out id) || id <= 0 || id.to_string () != key ||
                    (favorites ? tag != "favorites" : CollectionRegistry.find_by_tag (tag) == null)) {
                    throw new IOError.INVALID_DATA ("Invalid membership checkpoint");
                }
            }
        }

        private void decode (Json.Node document) throws Error {
            var root = JsonUtils.require_object (document);
            if (!JsonUtils.has_type (root, "version", typeof (int64)) || root.get_int_member ("version") != 1) {
                throw new IOError.NOT_SUPPORTED ("Unsupported sync checkpoint");
            }
            if (!JsonUtils.has_type (root, "uid", typeof (int64)) ||
                root.get_int_member ("uid") <= 0 || root.get_int_member ("uid") > int.MAX) {
                throw new IOError.INVALID_DATA ("Invalid sync checkpoint owner");
            }
            if (root.get_int_member ("uid") != uid) {
                return;
            }
            foreach (string key in new string[] { "favorites", "collections", "collection_activity", "progress", "conflicts",
                                                   "unverified", "progress_dates", "recent_sends",
                                                   "applied_operations", "applied_progress",
                                                   "history_progress", "new_titles", "titles", "membership_repairs" }) {
                if (root.has_member (key) && JsonUtils.object_member (root, key) == null) {
                    throw new IOError.INVALID_DATA ("Invalid sync checkpoint");
                }
            }
            favorites = JsonUtils.object_member (root, "favorites");
            collections = JsonUtils.object_member (root, "collections");
            validate_map (favorites, true);
            validate_map (collections, false);
            collection_activity = JsonUtils.object_member (root, "collection_activity") ?? new Json.Object ();
            membership_repairs = JsonUtils.object_member (root, "membership_repairs") ?? new Json.Object ();
            applied_operations = JsonUtils.object_member (root, "applied_operations") ??
                JsonUtils.object_member (root, "applied_progress") ?? new Json.Object ();
            foreach (var id in applied_operations.get_members ()) {
                if (id.strip () == "" || !JsonUtils.has_type (applied_operations, id, typeof (int64)) ||
                    applied_operations.get_int_member (id) < 0 || applied_operations.get_int_member (id) > int.MAX) {
                    throw new IOError.INVALID_DATA ("Invalid operation acknowledgement");
                }
            }
            progress = JsonUtils.object_member (root, "progress") ?? new Json.Object ();
            progress_dates = JsonUtils.object_member (root, "progress_dates") ?? new Json.Object ();
            recent_sends = JsonUtils.object_member (root, "recent_sends") ?? new Json.Object ();
            conflicts = JsonUtils.object_member (root, "conflicts") ?? new Json.Object ();
            unverified = JsonUtils.object_member (root, "unverified") ?? new Json.Object ();
            foreach (var id in unverified.get_members ()) {
                var receipt = JsonUtils.object_member (unverified, id);
                int release = 0;
                double position = 0;
                double sent = 0;
                if (id.strip () == "" || receipt == null ||
                    !StorageJson.integer_member (receipt, "release", out release) || release <= 0 ||
                    !StorageJson.number_member (receipt, "position", out position) || !position.is_finite () ||
                    (position < 0 && position != -1) ||
                    !StorageJson.number_member (receipt, "sent", out sent) || !sent.is_finite ()) {
                    throw new IOError.INVALID_DATA ("Invalid progress receipt");
                }
            }
            awaiting_import = JsonUtils.bool_member (root, "awaiting_import");
            last_full = JsonUtils.double_member (root, "last_full");
            last_light = JsonUtils.double_member (root, "last_light");
            history_progress = JsonUtils.object_member (root, "history_progress") ?? new Json.Object ();
            new_titles = JsonUtils.object_member (root, "new_titles") ?? new Json.Object ();
            titles = JsonUtils.object_member (root, "titles") ?? new Json.Object ();
            history_anchor = JsonUtils.string_member (root, "history_anchor");
            history_page = int.max (1, JsonUtils.int_member (root, "history_page", 1));
            history_rows = int.max (0, JsonUtils.int_member (root, "history_rows"));
            history_pages = int.max (0, JsonUtils.int_member (root, "history_pages"));
            history_total = int.max (-1, JsonUtils.int_member (root, "history_total", -1));
        }

        private void quarantine_if_corrupt (File target, Error error) throws Error {
            if (error is Json.ParserError || error is CoreError || error is IOError.INVALID_DATA) {
                StorageJson.check_revision (target, contents);
                CorruptionQuarantine.preserve (target);
            }
        }

        internal static SyncCheckpoint load (Library library, int uid) throws Error {
            var checkpoint = new SyncCheckpoint (uid);
            var target = file (library);
            try {
                var bytes = target.load_bytes (null, null);
                checkpoint.contents = bytes;
                checkpoint.decode (JsonUtils.parse_document (bytes.get_data ()));
            } catch (IOError.NOT_FOUND error) {
                return checkpoint;
            } catch (Error error) {
                checkpoint.quarantine_if_corrupt (target, error);
                throw error;
            }
            return checkpoint;
        }

        internal static async SyncCheckpoint load_async (Library library, int uid,
                                                         Cancellable? cancel = null) throws Error {
            var checkpoint = new SyncCheckpoint (uid);
            var target = file (library);
            try {
                var bytes = yield target.load_bytes_async (cancel, null);
                checkpoint.contents = bytes;
                var reader = new JsonReadJob (bytes, false);
                var document = yield reader.parse (cancel);
                StorageJson.check_revision (target, bytes);
                checkpoint.decode (document);
            } catch (IOError.NOT_FOUND error) {
                return checkpoint;
            } catch (Error error) {
                checkpoint.quarantine_if_corrupt (target, error);
                throw error;
            }
            return checkpoint;
        }

        internal const double SAVE_WINDOW = 10.0;

        internal static bool recent (Json.Object attempt, double now) {
            double elapsed = now - JsonUtils.double_member (attempt, "sent");
            return elapsed >= 0 && elapsed < SAVE_WINDOW;
        }

        internal static Json.Object attempt (double position, double now) {
            var value = new Json.Object ();
            value.set_double_member ("sent", now);
            value.set_double_member ("position", position);
            return value;
        }

        // The API can silently ignore forward progress within ten seconds.
        // Only previously submitted or observed positions are candidates.
        // Several successful requests in a row may have been skipped.
        private void record_timecode (PendingOperation op, double now, bool acknowledged) {
            unowned var payload = op.read_payload ().get_object ();
            string episode = JsonUtils.string_member (payload, "episode_id");
            double position = JsonUtils.bool_member (payload, "is_watched")
                ? -1 : JsonUtils.double_member (payload, "time");
            var receipt = attempt (position, now);
            if (!acknowledged) {
                // A failed HTTP exchange may still have reached the server.
                // Its timestamp is useful for verification, never as a fact.
                recent_sends.set_object_member (episode, receipt);
                return;
            }
            receipt.set_int_member ("release", op.release_id);
            var previous = JsonUtils.object_member (unverified, episode);
            var last = JsonUtils.object_member (recent_sends, episode);
            if (last != null && (previous == null ||
                JsonUtils.double_member (last, "sent") > JsonUtils.double_member (previous, "sent"))) {
                previous = last;
            }
            // The server's window is shared by devices. A newly observed
            // baseline can belong to a different device's recent write.
            double observed = 0;
            double pulled = double.max (last_full, last_light);
            if (previous == null && pulled > 0 && now >= pulled && now - pulled < SAVE_WINDOW &&
                StorageJson.number_member (progress, episode, out observed)) {
                previous = attempt (observed, pulled);
            }
            double prior = previous == null ? 0 : JsonUtils.double_member (previous, "position");
            if (previous != null && recent (previous, now) && position > 0 &&
                (prior == -1 || position > prior)) {
                var candidates = new Json.Array ();
                candidates.add_object_element (attempt (prior, JsonUtils.double_member (previous, "sent")));
                var earlier = JsonUtils.array_member (previous, "candidates");
                if (earlier != null) {
                    foreach (var node in earlier.get_elements ()) {
                        if (node.get_node_type () == Json.NodeType.OBJECT && recent (node.get_object (), now)) {
                            candidates.add_element (node.copy ());
                        }
                    }
                }
                // Keep the original single-value field readable by older builds.
                receipt.set_double_member ("verify", prior);
                receipt.set_array_member ("candidates", candidates);
            }
            unverified.set_object_member (episode, receipt);
        }

        internal void attempted (PendingOperation op, double now) {
            record_timecode (op, now, false);
        }

        internal void observe_collection (string key, string previous, string current, double now, bool automatic) {
            if (previous == current) {
                return;
            }
            if (current != "watching" && current != "postponed") {
                if (collection_activity.has_member (key)) {
                    collection_activity.remove_member (key);
                }
            } else if (!automatic) {
                // In particular, automatic WATCHING -> POSTPONED at day 30
                // keeps the original anchor for abandonment at day 180.
                collection_activity.set_double_member (key, now);
            }
        }

        internal void confirm_progress (PendingOperation op) {
            int revision = JsonUtils.int_member (op.read_payload ().get_object (), "edit_revision");
            applied_operations.set_int_member (op.id, revision);
        }

        internal void confirm_memberships (bool favorites, Json.Object changes, string[] ids) {
            membership_repairs.set_object_member (favorites ? "favorites" : "collections", changes);
            foreach (var id in ids) {
                applied_operations.set_int_member (id, 0);
            }
        }

        // Successful queue removal retires these on the next checkpoint
        // write. Until then a crash can leave only already-removed IDs.
        internal void finish_memberships (bool favorites) {
            string leg = favorites ? "favorites" : "collections";
            if (membership_repairs.has_member (leg)) {
                membership_repairs.remove_member (leg);
            }
            applied_operations = new Json.Object ();
        }

        // Persist the acknowledgement before removing the pending operation.
        // Otherwise a deletion by a second device can look like an unsent ADD.
        internal void acknowledge (PendingOperation op, double now) {
            if (op.operation == "save_timecode") {
                confirm_progress (op);
                record_timecode (op, now, true);
                return;
            }
            bool favorite = op.operation.has_suffix ("_favorite");
            var map = favorite ? favorites : collections;
            var target = MembershipPlan.target (op, favorite);
            string key = op.release_id.to_string ();
            var changes = new Json.Object ();
            changes.set_string_member (key, target ?? "");
            confirm_memberships (favorite, changes, {op.id});
            if (map != null && target != null) {
                if (!favorite) {
                    observe_collection (key, JsonUtils.string_member (map, key), target, now,
                        CollectionIntent.automatic (op));
                }
                if (target.length > 0) {
                    map.set_string_member (key, target);
                } else if (map.has_member (key)) {
                    map.remove_member (key);
                }
            }
        }

        private Bytes serialize () {
            var root = new Json.Object ();
            root.set_int_member ("version", 1);
            root.set_int_member ("uid", uid);
            if (favorites != null) {
                root.set_object_member ("favorites", favorites);
            }
            if (collections != null) {
                root.set_object_member ("collections", collections);
            }
            if (collection_activity.get_size () != 0) {
                root.set_object_member ("collection_activity", collection_activity);
            }
            if (membership_repairs.get_size () != 0) {
                root.set_object_member ("membership_repairs", membership_repairs);
            }
            if (applied_operations.get_size () > 0) {
                root.set_object_member ("applied_operations", applied_operations);
            }
            root.set_object_member ("progress", progress);
            if (progress_dates.get_size () > 0) {
                root.set_object_member ("progress_dates", progress_dates);
            }
            if (recent_sends.get_size () > 0) {
                root.set_object_member ("recent_sends", recent_sends);
            }
            root.set_object_member ("conflicts", conflicts);
            root.set_object_member ("unverified", unverified);
            root.set_boolean_member ("awaiting_import", awaiting_import);
            root.set_double_member ("last_full", last_full);
            root.set_double_member ("last_light", last_light);
            root.set_int_member ("history_page", history_page);
            root.set_string_member ("history_anchor", history_anchor);
            root.set_int_member ("history_pages", history_pages);
            if (history_total >= 0) {
                root.set_int_member ("history_total", history_total);
            }
            root.set_object_member ("titles", titles);
            root.set_object_member ("new_titles", new_titles);
            if (history_page > 1) {
                root.set_int_member ("history_rows", history_rows);
                root.set_object_member ("history_progress", history_progress);
            }
            var data = Json.to_string (JsonUtils.node_from_object (root), false);
            return new Bytes (data.data);
        }

        internal void save (Library library) throws Error {
            var target = file (library);
            var bytes = serialize ();
            StorageJson.check_revision (target, contents);
            library.file_writer.write_bytes (target, bytes);
            contents = bytes;
        }

        internal async void save_async (SyncEngine owner, Cancellable? cancel = null) throws Error {
            var target = file (owner.library);
            uint64 epoch = owner.epoch;
            uint64 session = owner.transport.token_generation;
            var bytes = serialize ();
            var replacement = yield owner.library.file_writer.prepare_async (target, bytes, cancel);
            if (owner.late_completion (epoch, uid) || session != owner.transport.token_generation ||
                (cancel != null && cancel.is_cancelled ())) {
                throw new IOError.CANCELLED ("Sync owner changed");
            }
            StorageJson.check_revision (target, contents);
            replacement.commit ();
            contents = bytes;
        }

        internal static bool clear (Library library, int uid) {
            try {
                var state = load (library, uid); // Preserve future versions on downgrade.
                var target = file (library);
                StorageJson.check_revision (target, state.contents);
                target.delete ();
                return true;
            } catch (IOError.NOT_FOUND error) {
                return true;
            } catch (Error error) {
                return false;
            }
        }
    }
}
