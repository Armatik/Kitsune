// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class TimecodeMutation : Object {
        public int release_id { get; construct; }
        public string episode_id { get; construct; }
        public double position { get; construct; }
        public bool is_watched { get; construct; }

        public TimecodeMutation (int release_id, string episode_id, double position, bool is_watched) {
            Object (release_id: release_id, episode_id: episode_id,
                    position: position, is_watched: is_watched);
        }
    }

    public class MembershipMutation : Object {
        // add_favorite/remove_favorite/add_collection/remove_collection
        public string operation { get; construct; }
        public int release_id { get; construct; }
        public string? collection_type { get; construct; }

        public MembershipMutation (string operation, int release_id, string? collection_type = null) {
            Object (operation: operation, release_id: release_id, collection_type: collection_type);
        }
    }

    // Queue-first mutation seam: every method persists durable intent before
    // the caller writes local state and returns false to block the local
    // mutation. Bulk methods carry a whole mixed move in one atomic batch.
    public interface LibraryWriter : Object {
        // Preflight also covers changes for which no episode UUID is known.
        // The writer rechecks this before persisting any queue intent.
        public virtual bool allows_synced_writes () { return true; }
        public virtual double collection_changed_at (int release_id) { return 0; }
        public abstract bool favorite_added (int release_id);
        public abstract bool favorite_removed (int release_id);
        public abstract bool collection_added (int release_id, string api_type);
        public abstract bool collection_removed (int release_id, string api_type);
        public abstract bool collection_moved (int release_id, string from_api_type, string to_api_type);
        public virtual bool automatic_collection (int release_id, string? from_api_type, string to_api_type) {
            return from_api_type == null ? collection_added (release_id, to_api_type) :
                collection_moved (release_id, from_api_type, to_api_type);
        }
        public abstract bool timecode_saved (int release_id, string episode_id, double position, bool is_watched);
        public abstract bool timecodes_saved (TimecodeMutation[] items);
        public abstract bool memberships_changed (MembershipMutation[] items);
    }

    public class LocalLibraryWriter : Object, LibraryWriter {
        private bool enabled = true;

        public LocalLibraryWriter () {}

        // Keep stale callbacks from implicitly becoming guest writes after
        // the account writer has detached during shutdown.
        internal LocalLibraryWriter.closed () {
            enabled = false;
        }

        public bool allows_synced_writes () { return enabled; }
        public bool favorite_added (int release_id) { return enabled; }
        public bool favorite_removed (int release_id) { return enabled; }
        public bool collection_added (int release_id, string api_type) { return enabled; }
        public bool collection_removed (int release_id, string api_type) { return enabled; }
        public bool collection_moved (int release_id, string from_api_type, string to_api_type) { return enabled; }
        public bool timecode_saved (int release_id, string episode_id, double position, bool is_watched) { return enabled; }
        public bool timecodes_saved (TimecodeMutation[] items) { return enabled; }
        public bool memberships_changed (MembershipMutation[] items) { return enabled; }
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
        public SearchIndex search_index { get; construct; }
        public ReleaseCache release_cache { get; construct; }
        public RatingHistoryStore rating_history { get; construct; }
        public AutoScanStore scan_store { get; construct; }
        public bool writes_blocked { get; private set; }
        // The injected writer backing every store, shared with sync-side
        // file writes (e.g. the reindex marker) so failures stay observable.
        public AtomicFileWriter file_writer { get; private set; }

        // Settable so the sync engine can be attached after construction
        // (the engine itself needs the finished Library).
        public LibraryWriter writer { get; set; }
        private GLib.Settings? settings;

        public Library (StoragePaths paths, LibraryWriter? writer = null,
                        GLib.Settings? settings = null, PositionClock? clock = null,
                        AtomicFileWriter? file_writer = null) {
            var atomic_writer = file_writer ?? new AtomicFileWriter ();
            var index = new EpisodeIndexStore (
                paths.data_dir.get_child ("episode_index.json"), atomic_writer);
            var search = new SearchIndex (paths.cache_dir.get_child ("index.json"), atomic_writer);
            var cache = new ReleaseCache.with_search_index (
                paths.cache_dir.get_child ("releases"), index, search, atomic_writer);
            Object (paths: paths,
                    tags_store: new TagsStore (paths.data_dir.get_child ("tags.json"), atomic_writer),
                    positions: new WatchPositions (
                        paths.data_dir.get_child ("watch_positions.json"), atomic_writer, clock),
                    episode_index: index,
                    search_index: search,
                    release_cache: cache,
                    rating_history: new RatingHistoryStore (
                        paths.data_dir.get_child ("rating_history.json"), atomic_writer, clock),
                    scan_store: new AutoScanStore (
                        paths.data_dir.get_child ("auto_collections.json"), atomic_writer));
            cache.storage_warning.connect ((warning) => { storage_warning (warning); });
            this.file_writer = atomic_writer;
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
            blocked = blocked || !index_state.can_write;
            writes_blocked = blocked;
        }

        private bool gate (string key) {
            return settings == null ? true : settings.get_boolean (key);
        }

        private void warn_blocked (string? warning) {
            storage_warning (warning ?? _("Library storage is read-only"));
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
            // Queue-first: durable intent before the local write.
            bool accepted = new_state
                ? writer.favorite_added (release_id)
                : writer.favorite_removed (release_id);
            if (!accepted) {
                return false;
            }
            try {
                tags_store.save (next);
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                return false;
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
            MembershipMutation[] mutations = {};
            foreach (var api_type in evicted_types) {
                mutations += new MembershipMutation ("remove_collection", release_id, api_type);
            }
            if (tag_id == "favorites") {
                mutations += new MembershipMutation (
                    member ? "add_favorite" : "remove_favorite", release_id);
            } else {
                unowned var definition = CollectionRegistry.find_by_tag (tag_id);
                if (definition != null) {
                    mutations += new MembershipMutation (
                        member ? "add_collection" : "remove_collection", release_id, definition.api_type);
                }
            }
            if (!apply_membership_mutations (mutations)) {
                return false;
            }
            try {
                tags_store.save (snapshot);
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                return false;
            }
            tags_changed (release_id);
            return true;
        }

        // One writer call per membership change: a single synced operation
        // uses the matching single method, a mixed batch goes through
        // memberships_changed so the whole intent lands in one enqueue_many.
        private bool apply_membership_mutations (MembershipMutation[] mutations) {
            if (mutations.length == 0) {
                return true;
            }
            if (mutations.length > 1) {
                return writer.memberships_changed (mutations);
            }
            unowned var mutation = mutations[0];
            switch (mutation.operation) {
                case "add_favorite":
                    return writer.favorite_added (mutation.release_id);
                case "remove_favorite":
                    return writer.favorite_removed (mutation.release_id);
                case "add_collection":
                    return writer.collection_added (mutation.release_id, mutation.collection_type ?? "");
                case "remove_collection":
                    return writer.collection_removed (mutation.release_id, mutation.collection_type ?? "");
                default:
                    return true;
            }
        }

        public bool move_collection (int release_id, string from_tag, string to_tag) {
            return move_membership (release_id, from_tag, to_tag, null);
        }

        internal bool apply_collection_action (CollectionAction action) {
            return move_membership (action.release_id, action.from_tag, action.to_tag, action.action_type);
        }

        private bool move_membership (int release_id, string? from_tag, string to_tag,
                                      CollectionActionType? action_type) {
            var state = tags_store.load_store ();
            if (!state.can_write || state.snapshot == null) {
                warn_blocked (state.warning);
                return false;
            }
            if (from_tag == to_tag || state.snapshot.find (to_tag) == null) {
                return false;
            }
            unowned var from_definition = from_tag == null ? null : CollectionRegistry.find_by_tag (from_tag);
            unowned var to_definition = CollectionRegistry.find_by_tag (to_tag);
            var removed = from_tag == null ? null : state.snapshot.remove_release (from_tag, release_id);
            if (from_definition != null && removed == null) {
                return false;
            }
            TagsSnapshot working = removed != null ? removed : state.snapshot;
            // A suggestion may outlive its source status. Check the same snapshot
            // that will be saved, including actions that expected no status.
            if (action_type != null && AutoCollections.current_user_collection (release_id, working) != null) {
                return false;
            }
            if (to_definition != null && action_type == null) {
                // A manual selection also resolves legacy files in which a
                // release belonged to more than one built-in collection.
                foreach (unowned var other in CollectionRegistry.all ()) {
                    if (other.tag_id != to_tag && other.tag_id != from_tag) {
                        var evicted = working.remove_release (other.tag_id, release_id);
                        if (evicted != null) {
                            working = evicted;
                        }
                    }
                }
            }
            var added = working.add_release (to_tag, release_id);
            if (removed == null && added == null) {
                return false;
            }
            bool accepted;
            if (action_type == CollectionActionType.AUTO && to_definition != null) {
                accepted = writer.automatic_collection (release_id, from_definition?.api_type, to_definition.api_type);
            } else if (from_definition != null && to_definition != null) {
                // Collection-to-collection enqueues only the destination ADD.
                accepted = writer.collection_moved (release_id, from_definition.api_type, to_definition.api_type);
            } else {
                MembershipMutation[] mutations = {};
                if (from_definition != null) {
                    mutations += new MembershipMutation ("remove_collection", release_id, from_definition.api_type);
                } else if (from_tag == "favorites") {
                    mutations += new MembershipMutation ("remove_favorite", release_id);
                }
                if (to_definition != null) {
                    mutations += new MembershipMutation ("add_collection", release_id, to_definition.api_type);
                } else if (to_tag == "favorites") {
                    mutations += new MembershipMutation ("add_favorite", release_id);
                }
                accepted = apply_membership_mutations (mutations);
            }
            if (!accepted) {
                return false;
            }
            try {
                tags_store.save (added ?? working);
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                return false;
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
                storage_warning (_("Could not save library data: %s").printf (error.message));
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
                storage_warning (_("Could not save library data: %s").printf (error.message));
                return false;
            }
            foreach (var release_id in tag.get_releases ()) {
                tags_changed (release_id);
            }
            return true;
        }

        public bool save_position (int release_id, double ordinal, double position,
                                   string? episode_id = null, Release? meta = null) {
            if (!writer.allows_synced_writes ()) {
                return false;
            }
            // Resolve the episode ID before writing so the durable intent
            // carries it even when the caller omitted it.
            string? resolved = episode_id ?? positions.get_episode_id (release_id, ordinal);
            // Existence is key presence, not position value: a server-applied
            // raw partial can store 0.0, and a <=5 save must still remove it.
            var snapshot = positions.snapshot ();
            bool existed = snapshot != null &&
                snapshot.get_entry (PositionKey.make (release_id, ordinal)) != null;
            if (position <= 5.0 && !existed) {
                return false;
            }
            if (resolved != null && resolved.length > 0) {
                if (!writer.timecode_saved (release_id, resolved, position, false)) {
                    return false;
                }
            }
            try {
                if (!positions.save_position (release_id, ordinal, position, episode_id)) {
                    return false;
                }
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                return false;
            }
            after_position_write (release_id, position, meta);
            return true;
        }

        public bool mark_completed (int release_id, double ordinal,
                                    string? episode_id = null, Release? meta = null) {
            if (!writer.allows_synced_writes ()) {
                return false;
            }
            string? resolved = episode_id ?? positions.get_episode_id (release_id, ordinal);
            if (resolved != null && resolved.length > 0) {
                if (!writer.timecode_saved (release_id, resolved, -1.0, true)) {
                    return false;
                }
            }
            try {
                positions.mark_completed (release_id, ordinal, episode_id);
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                return false;
            }
            after_position_write (release_id, -1.0, meta);
            return true;
        }

        private void after_position_write (int release_id, double position, Release? meta) {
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
                apply_collection_action (action);
            }
        }

        public bool mark_all_watched (Release release) {
            var marks = new EpisodeMark[0];
            TimecodeMutation[] mutations = {};
            foreach (var episode in release.episodes) {
                marks += new EpisodeMark (episode.ordinal,
                    episode.id.length > 0 ? episode.id : null);
                if (episode.id.length > 0) {
                    mutations += new TimecodeMutation (release.id, episode.id, -1.0, true);
                }
            }
            // One bulk writer call before the positions write.
            if (!writer.timecodes_saved (mutations)) {
                return false;
            }
            try {
                positions.mark_completed_many (release.id, marks);
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                return false;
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
            TimecodeMutation[] mutations = {};
            foreach (var episode in release.episodes) {
                ordinals += episode.ordinal;
                if (episode.id.length > 0) {
                    mutations += new TimecodeMutation (release.id, episode.id, 0.0, false);
                }
            }
            // One bulk writer call before the positions write.
            if (!writer.timecodes_saved (mutations)) {
                return false;
            }
            try {
                if (!positions.remove_positions (release.id, ordinals)) {
                    return false;
                }
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                return false;
            }
            positions_changed (release.id);
            return true;
        }

        public CollectionAction[] run_idle_scan (double now) {
            var result = new CollectionAction[0];
            if (!writer.allows_synced_writes () || !gate ("auto-collections-idle-scan") || !scan_store.should_scan_now (now)) {
                return result;
            }
            var tags_state = tags_store.load_store ();
            var snapshot = positions.snapshot ();
            if (tags_state.snapshot != null && snapshot != null) {
                result = AutoCollections.scan_all (tags_state.snapshot, snapshot, now, writer.collection_changed_at);
                apply_actions (result);
            }
            try {
                scan_store.record_scan_time (now);
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
            }
            return result;
        }

        // --- Server-apply seam: writer-bypassing, no queue operations ---

        private static int release_id_from_key (string key) {
            var separator = key.index_of ("_");
            return separator <= 0 ? 0 : int.parse (key.substring (0, separator));
        }

        // Apply a server membership fact locally without enqueueing anything.
        // Idempotent: an unchanged membership is success without a write.
        public bool apply_server_membership (string tag_id, int release_id, bool member) {
            var state = tags_store.load_store ();
            if (!state.can_write || state.snapshot == null) {
                warn_blocked (state.warning);
                return false;
            }
            var snapshot = state.snapshot;
            bool changed = false;
            if (member) {
                if (CollectionRegistry.find_by_tag (tag_id) != null) {
                    foreach (unowned var other in CollectionRegistry.all ()) {
                        if (other.tag_id == tag_id) {
                            continue;
                        }
                        var removed = snapshot.remove_release (other.tag_id, release_id);
                        if (removed != null) {
                            snapshot = removed;
                            changed = true;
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
                return true;
            }
            try {
                tags_store.save (snapshot);
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                return false;
            }
            tags_changed (release_id);
            return true;
        }

        // Commit an entire validated server leg in one atomic tag-store write.
        // Changes are keyed by release ID. The empty string removes membership.
        internal bool apply_server_memberships (bool favorites, Json.Object changes) {
            if (changes.get_size () == 0) {
                return true;
            }
            var state = tags_store.load_store ();
            if (!state.can_write || state.snapshot == null) {
                warn_blocked (state.warning);
                return false;
            }
            var tags = state.snapshot.get_tags ();
            for (int i = 0; i < tags.length; i++) {
                var tag = tags[i];
                if (favorites ? tag.id != "favorites" : CollectionRegistry.find_by_tag (tag.id) == null) {
                    continue;
                }
                int[] ids = {};
                foreach (var id in tag.get_releases ()) {
                    if (!changes.has_member (id.to_string ())) {
                        ids += id;
                    }
                }
                foreach (var key in changes.get_members ()) {
                    if (changes.get_string_member (key) == tag.id) {
                        ids += int.parse (key);
                    }
                }
                tags[i] = tag.with_releases (ids);
            }
            try {
                tags_store.save (new TagsSnapshot (tags, state.snapshot.extra_fields));
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                return false;
            }
            if (changes.get_size () > 32) {
                tags_changed (0);
            } else {
                foreach (var key in changes.get_members ()) {
                    tags_changed (int.parse (key));
                }
            }
            return true;
        }

        public ServerTimecodeApplySummary apply_server_timecodes (ServerTimecodeEntry[] items) {
            return notify_positions (positions.apply_server_entries (items, episode_index));
        }

        internal ServerTimecodeApplySummary commit_positions (PositionUpdate update) {
            return notify_positions (positions.commit_update (update));
        }

        private ServerTimecodeApplySummary notify_positions (ServerTimecodeApplySummary summary) {
            foreach (var release_id in summary.changed.get_keys ()) {
                positions_changed (release_id);
            }
            return summary;
        }

        // Wipe favorites + the five collection memberships, every watch
        // position, rating history and the episode index. Custom tags and release/poster
        // caches survive; read-only/corrupt gates fail the wipe without
        // overwriting unknown-version files.
        public bool clear_synced_local () {
            bool ok = true;
            var state = tags_store.load_store ();
            if (state.snapshot != null && state.can_write) {
                var tags = state.snapshot.get_tags ();
                var touched = new HashTable<int, bool> (GLib.direct_hash, GLib.direct_equal);
                for (int i = 0; i < tags.length; i++) {
                    if (tags[i].id == "favorites" || CollectionRegistry.find_by_tag (tags[i].id) != null) {
                        foreach (var id in tags[i].get_releases ()) {
                            touched[id] = true;
                        }
                        tags[i] = tags[i].with_releases (new int[0]);
                    }
                }
                try {
                    tags_store.save (new TagsSnapshot (tags, state.snapshot.extra_fields));
                    foreach (var release_id in touched.get_keys ()) {
                        tags_changed (release_id);
                    }
                } catch (GLib.Error error) {
                    storage_warning (_("Could not save library data: %s").printf (error.message));
                    ok = false;
                }
            } else if (!state.can_write) {
                warn_blocked (state.warning);
                ok = false;
            }
            var positions_snapshot = positions.snapshot ();
            try {
                positions.clear_all ();
                if (positions_snapshot != null) {
                    var touched = new HashTable<int, bool> (GLib.direct_hash, GLib.direct_equal);
                    foreach (var key in positions_snapshot.keys) {
                        int release_id = release_id_from_key (key);
                        if (release_id != 0) {
                            touched[release_id] = true;
                        }
                    }
                    foreach (var release_id in touched.get_keys ()) {
                        positions_changed (release_id);
                    }
                }
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                ok = false;
            }
            try {
                episode_index.clear ();
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                ok = false;
            }
            try {
                rating_history.clear_all ();
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                ok = false;
            }
            return ok;
        }

        // Queue-aware destructive clears for the preferences window. Both
        // load a FRESH store state before touching any writer:
        // - read-only and unknown-version states fail with storage_warning
        //   and leave store and queue byte-identical with zero writer calls;
        // - corrupt states also fail, but the corrupt live file may be
        //   quarantined or removed as part of recovery;
        // - empty positions are a no-op without any writer call;
        // - empty tags still restore builtin defaults and may call the
        //   writer with an empty batch.
        public bool clear_all_positions () {
            if (!writer.allows_synced_writes ()) {
                return false;
            }
            var state = positions.load ();
            if (!state.can_write) {
                warn_blocked (state.warning);
                return false;
            }
            var snapshot = state.snapshot;
            if (snapshot == null || snapshot.keys.length == 0) {
                return true;
            }
            TimecodeMutation[] mutations = {};
            foreach (var key in snapshot.keys) {
                var entry = snapshot.get_entry (key);
                if (entry.episode_id == null || entry.episode_id.length == 0) {
                    continue;
                }
                int release_id = release_id_from_key (key);
                if (release_id == 0) {
                    continue;
                }
                mutations += new TimecodeMutation (release_id, entry.episode_id, 0.0, false);
            }
            // One bulk writer call before the local clear; skipped entirely
            // when no valid key produced a mutation, but the local clear
            // still runs after the fresh writable preflight so the UI never
            // reports a cleared store that still holds entries.
            if (mutations.length > 0 && !writer.timecodes_saved (mutations)) {
                return false;
            }
            try {
                positions.clear_all ();
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                return false;
            }
            positions_changed (0);
            return true;
        }

        public bool clear_all_tags () {
            var state = tags_store.load_store ();
            if (!state.can_write || state.snapshot == null) {
                warn_blocked (state.warning);
                return false;
            }
            var snapshot = state.snapshot;
            MembershipMutation[] mutations = {};
            // Empty synced state still reaches the writer with an empty batch
            // and resets the store to builtin defaults.
            foreach (var release_id in snapshot.release_ids_for_tag ("favorites")) {
                mutations += new MembershipMutation ("remove_favorite", release_id);
            }
            foreach (unowned var definition in CollectionRegistry.all ()) {
                foreach (var release_id in snapshot.release_ids_for_tag (definition.tag_id)) {
                    mutations += new MembershipMutation (
                        "remove_collection", release_id, definition.api_type);
                }
            }
            // One bulk writer call before the local reset.
            if (!writer.memberships_changed (mutations)) {
                return false;
            }
            try {
                tags_store.save (TagsStore.builtin_defaults_snapshot ());
            } catch (GLib.Error error) {
                storage_warning (_("Could not save library data: %s").printf (error.message));
                return false;
            }
            tags_changed (0);
            return true;
        }

        public void recover_tags () throws GLib.Error {
            tags_store.recover_empty ();
            refresh_status ();
        }

        public void recover_positions () throws GLib.Error {
            positions.recover_fresh ();
            refresh_status ();
        }

        public void recover_episode_index () throws GLib.Error {
            episode_index.recover_empty ();
            release_cache.rebuild_episode_index ();
            refresh_status ();
        }
    }
}
