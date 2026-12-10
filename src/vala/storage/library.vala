// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // Phase-4 mutation seam: Phase 4 implements this with queue-first
    // enqueue (add_favorite/remove_favorite/add_collection/remove_collection
    // with collection_type, save_timecode). Phase 3 ships the local-only
    // no-op implementation; every local write has already been persisted.
    public interface LibraryWriter : Object {
        public abstract void favorite_added (int release_id);
        public abstract void favorite_removed (int release_id);
        public abstract void collection_added (int release_id, string api_type);
        public abstract void collection_removed (int release_id, string api_type);
        public abstract void collection_moved (int release_id, string from_api_type, string to_api_type);
        public abstract void timecode_saved (int release_id, string episode_id, double position, bool is_watched);
    }

    public class LocalLibraryWriter : Object, LibraryWriter {
        public void favorite_added (int release_id) {}
        public void favorite_removed (int release_id) {}
        public void collection_added (int release_id, string api_type) {}
        public void collection_removed (int release_id, string api_type) {}
        public void collection_moved (int release_id, string from_api_type, string to_api_type) {}
        public void timecode_saved (int release_id, string episode_id, double position, bool is_watched) {}
    }

    public class Library : Object {
        public signal void tags_changed (int release_id);
        public signal void positions_changed (int release_id);
        public signal void storage_warning (string warning);
        public signal void collection_suggested (CollectionAction action);

        public StoragePaths paths { get; construct; }
        public TagsStore tags_store { get; construct; }
        public WatchPositions positions { get; construct; }
        public EpisodeIndexStore episode_index { get; construct; }
        public ReleaseCache release_cache { get; construct; }
        public AutoScanStore scan_store { get; construct; }
        public bool writes_blocked { get; private set; }

        private LibraryWriter writer;
        private GLib.Settings? settings;

        public Library (StoragePaths paths, LibraryWriter? writer = null,
                        GLib.Settings? settings = null, PositionClock? clock = null,
                        AtomicFileWriter? file_writer = null) {
            var index = new EpisodeIndexStore (
                paths.data_dir.get_child ("episode_index.json"), file_writer);
            Object (paths: paths,
                    tags_store: new TagsStore (paths.data_dir.get_child ("tags.json"), file_writer),
                    positions: new WatchPositions (
                        paths.data_dir.get_child ("watch_positions.json"), file_writer, clock),
                    episode_index: index,
                    release_cache: new ReleaseCache (
                        paths.cache_dir.get_child ("releases"), index, file_writer),
                    scan_store: new AutoScanStore (
                        paths.data_dir.get_child ("auto_collections.json"), file_writer));
            this.writer = writer ?? new LocalLibraryWriter ();
            this.settings = settings;
            refresh_status ();
        }

        public void refresh_status () {
            bool blocked = false;
            var tags_state = tags_store.load_store ();
            if (tags_state.warning != null) {
                storage_warning (tags_state.warning);
            }
            blocked = blocked || !tags_state.can_write;
            var positions_state = positions.load ();
            if (positions_state.warning != null) {
                storage_warning (positions_state.warning);
            }
            blocked = blocked || !positions_state.can_write;
            var index_state = episode_index.load_store ();
            if (index_state.warning != null) {
                storage_warning (index_state.warning);
            }
            writes_blocked = blocked;
        }

        private bool gate (string key) {
            return settings == null ? true : settings.get_boolean (key);
        }

        private void warn_blocked (string? warning) {
            storage_warning (warning ?? "Library storage is read-only");
        }

        public bool is_favorited (int release_id) {
            var snapshot = tags_store.load_store ().snapshot;
            return snapshot != null && snapshot.is_favorited (release_id);
        }

        public TagsSnapshot? tags_snapshot () {
            return tags_store.load_store ().snapshot;
        }

        public bool toggle_favorite (int release_id) {
            var state = tags_store.load_store ();
            if (!state.can_write || state.snapshot == null) {
                warn_blocked (state.warning);
                return false;
            }
            bool new_state;
            var next = state.snapshot.toggle_favorite (release_id, out new_state);
            if (next == null) {
                return false;
            }
            try {
                tags_store.save (next);
            } catch (GLib.Error error) {
                storage_warning (error.message);
                return false;
            }
            if (new_state) {
                writer.favorite_added (release_id);
            } else {
                writer.favorite_removed (release_id);
            }
            tags_changed (release_id);
            // Returns the new favorite state (false also covers blocked/failed
            // writes; callers distinguish via writer callbacks and signals).
            return new_state;
        }

        public bool set_membership (string tag_id, int release_id, bool member) {
            var state = tags_store.load_store ();
            if (!state.can_write || state.snapshot == null) {
                warn_blocked (state.warning);
                return false;
            }
            var snapshot = state.snapshot;
            string[] evicted_types = {};
            bool changed = false;
            if (member) {
                if (CollectionRegistry.find_by_tag (tag_id) != null) {
                    // Collections are mutually exclusive: evict the others.
                    foreach (unowned var other in CollectionRegistry.all ()) {
                        if (other.tag_id == tag_id) {
                            continue;
                        }
                        var removed = snapshot.remove_release (other.tag_id, release_id);
                        if (removed != null) {
                            snapshot = removed;
                            changed = true;
                            evicted_types += other.api_type;
                        }
                    }
                }
                var added = snapshot.add_release (tag_id, release_id);
                if (added != null) {
                    snapshot = added;
                    changed = true;
                }
            } else {
                var removed = snapshot.remove_release (tag_id, release_id);
                if (removed != null) {
                    snapshot = removed;
                    changed = true;
                }
            }
            if (!changed) {
                return false;
            }
            try {
                tags_store.save (snapshot);
            } catch (GLib.Error error) {
                storage_warning (error.message);
                return false;
            }
            foreach (var api_type in evicted_types) {
                writer.collection_removed (release_id, api_type);
            }
            if (tag_id == "favorites") {
                if (member) {
                    writer.favorite_added (release_id);
                } else {
                    writer.favorite_removed (release_id);
                }
            } else {
                unowned var definition = CollectionRegistry.find_by_tag (tag_id);
                if (definition != null) {
                    if (member) {
                        writer.collection_added (release_id, definition.api_type);
                    } else {
                        writer.collection_removed (release_id, definition.api_type);
                    }
                }
            }
            tags_changed (release_id);
            return true;
        }

        public bool move_collection (int release_id, string from_tag, string to_tag) {
            var state = tags_store.load_store ();
            if (!state.can_write || state.snapshot == null) {
                warn_blocked (state.warning);
                return false;
            }
            var removed = state.snapshot.remove_release (from_tag, release_id);
            TagsSnapshot working = removed != null ? removed : state.snapshot;
            var added = working.add_release (to_tag, release_id);
            if (removed == null && added == null) {
                return false;
            }
            try {
                tags_store.save (added ?? working);
            } catch (GLib.Error error) {
                storage_warning (error.message);
                return false;
            }
            unowned var from_definition = CollectionRegistry.find_by_tag (from_tag);
            unowned var to_definition = CollectionRegistry.find_by_tag (to_tag);
            if (from_definition != null && to_definition != null) {
                writer.collection_moved (release_id, from_definition.api_type, to_definition.api_type);
            }
            tags_changed (release_id);
            return true;
        }

        public Tag? create_tag (string name, string icon_type, string icon_value) {
            var state = tags_store.load_store ();
            if (!state.can_write || state.snapshot == null) {
                warn_blocked (state.warning);
                return null;
            }
            var next = state.snapshot.create_tag (name, icon_type, icon_value);
            try {
                tags_store.save (next);
            } catch (GLib.Error error) {
                storage_warning (error.message);
                return null;
            }
            // create_tag appends; the last tag is the created one.
            var tags = next.get_tags ();
            return tags[tags.length - 1];
        }

        public bool delete_tag (string tag_id) {
            var state = tags_store.load_store ();
            if (!state.can_write || state.snapshot == null) {
                warn_blocked (state.warning);
                return false;
            }
            var tag = state.snapshot.find (tag_id);
            if (tag == null || tag.builtin) {
                return false;
            }
            var next = state.snapshot.delete_tag (tag_id);
            if (next == null) {
                return false;
            }
            try {
                tags_store.save (next);
            } catch (GLib.Error error) {
                storage_warning (error.message);
                return false;
            }
            foreach (var release_id in tag.get_releases ()) {
                tags_changed (release_id);
            }
            return true;
        }

        public bool save_position (int release_id, double ordinal, double position,
                                   string? episode_id = null, Release? meta = null) {
            try {
                if (!positions.save_position (release_id, ordinal, position, episode_id)) {
                    return false;
                }
            } catch (GLib.Error error) {
                storage_warning (error.message);
                return false;
            }
            after_position_write (release_id,
                episode_id ?? positions.get_episode_id (release_id, ordinal),
                position, false, meta);
            return true;
        }

        public bool mark_completed (int release_id, double ordinal,
                                    string? episode_id = null, Release? meta = null) {
            try {
                positions.mark_completed (release_id, ordinal, episode_id);
            } catch (GLib.Error error) {
                storage_warning (error.message);
                return false;
            }
            after_position_write (release_id,
                episode_id ?? positions.get_episode_id (release_id, ordinal),
                -1.0, true, meta);
            return true;
        }

        private void after_position_write (int release_id, string? episode_id,
                                           double position, bool is_watched, Release? meta) {
            if (episode_id != null && episode_id.length > 0) {
                writer.timecode_saved (release_id, episode_id, position, is_watched);
            }
            positions_changed (release_id);
            if (!gate ("auto-collections-watch-events")) {
                return;
            }
            var tags_state = tags_store.load_store ();
            var snapshot = positions.snapshot ();
            if (tags_state.snapshot == null || snapshot == null) {
                return;
            }
            apply_actions (AutoCollections.evaluate_position_change (
                release_id, position, meta, tags_state.snapshot, snapshot));
        }

        private void apply_actions (CollectionAction[] actions) {
            foreach (var action in actions) {
                if (action.action_type == CollectionActionType.SUGGEST) {
                    collection_suggested (action);
                    continue;
                }
                if (action.from_tag == null) {
                    set_membership (action.to_tag, action.release_id, true);
                } else {
                    move_collection (action.release_id, action.from_tag, action.to_tag);
                }
            }
        }

        public bool mark_all_watched (Release release) {
            var marks = new EpisodeMark[0];
            foreach (var episode in release.episodes) {
                marks += new EpisodeMark (episode.ordinal,
                    episode.id.length > 0 ? episode.id : null);
            }
            try {
                positions.mark_completed_many (release.id, marks);
            } catch (GLib.Error error) {
                storage_warning (error.message);
                return false;
            }
            foreach (var episode in release.episodes) {
                if (episode.id.length > 0) {
                    writer.timecode_saved (release.id, episode.id, -1.0, true);
                }
            }
            positions_changed (release.id);
            if (gate ("auto-collections-watch-events")) {
                var tags_state = tags_store.load_store ();
                var snapshot = positions.snapshot ();
                if (tags_state.snapshot != null && snapshot != null) {
                    apply_actions (AutoCollections.evaluate_position_change (
                        release.id, -1.0, release, tags_state.snapshot, snapshot));
                }
            }
            return true;
        }

        public bool unmark_all (Release release) {
            var ordinals = new double[0];
            foreach (var episode in release.episodes) {
                ordinals += episode.ordinal;
            }
            try {
                if (!positions.remove_positions (release.id, ordinals)) {
                    return false;
                }
            } catch (GLib.Error error) {
                storage_warning (error.message);
                return false;
            }
            foreach (var episode in release.episodes) {
                if (episode.id.length > 0) {
                    writer.timecode_saved (release.id, episode.id, 0.0, false);
                }
            }
            positions_changed (release.id);
            return true;
        }

        public CollectionAction[] run_idle_scan (double now) {
            var result = new CollectionAction[0];
            if (!gate ("auto-collections-idle-scan") || !scan_store.should_scan_now (now)) {
                return result;
            }
            var tags_state = tags_store.load_store ();
            var snapshot = positions.snapshot ();
            if (tags_state.snapshot != null && snapshot != null) {
                result = AutoCollections.scan_all (tags_state.snapshot, snapshot, now);
                apply_actions (result);
            }
            try {
                scan_store.record_scan_time (now);
            } catch (GLib.Error error) {
                storage_warning (error.message);
            }
            return result;
        }

        public void recover_tags () throws GLib.Error {
            tags_store.recover_empty ();
            refresh_status ();
        }

        public void recover_positions () throws GLib.Error {
            positions.recover_fresh ();
            refresh_status ();
        }
    }
}
