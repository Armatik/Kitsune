// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public enum RatingState {
        UNKNOWN,
        NONE,
        RATED,
        PENDING,
        CONFLICT
    }

    public class RatedRelease : Object {
        public Release release { get; construct; }
        public int score { get; construct; }
        public int64 updated_at { get; construct; }

        public RatedRelease (Release release, int score, int64 updated_at) {
            Object (release: release, score: score, updated_at: updated_at);
        }
    }

    // Only confirmed scores belong in the comparison list. A pending manual
    // change keeps its intended value separately (null means DELETE).
    private class RatingEntry : Object {
        internal Release release;
        internal int? score;
        internal int? requested;
        internal int64 checked_at;
        internal int64 updated_at;
        internal RatingState state;
        internal uint64 revision;
        internal bool writing;
        internal Json.Object? serialized;

        internal RatingEntry (Release release, int? score, int64 now) {
            this.release = release;
            this.score = score;
            this.checked_at = this.updated_at = now;
            this.state = score == null ? RatingState.NONE : RatingState.RATED;
        }

        internal bool same_summary (Release other) {
            return release == other || other.name.main.strip () == "" ||
                (release.name.main == other.name.main && release.name.english == other.name.english &&
                release.name.alternative == other.name.alternative && release.alias == other.alias &&
                release.type == other.type && release.year == other.year && release.poster == other.poster &&
                release.poster_preview == other.poster_preview);
        }

        private static int? read_score (Json.Object object, string key) throws CoreError {
            if (object.has_member (key) && object.get_null_member (key)) {
                return null;
            }
            if (!JsonUtils.has_type (object, key, typeof (int64)) ||
                object.get_int_member (key) < 1 || object.get_int_member (key) > 10) {
                throw new CoreError.DECODE ("Invalid rating score");
            }
            return (int) object.get_int_member (key);
        }

        internal RatingEntry.from_json (Json.Object object) throws CoreError {
            var title = JsonUtils.object_member (object, "release");
            if (title == null || !JsonUtils.has_type (title, "id", typeof (int64)) ||
                title.get_int_member ("id") <= 0 || title.get_int_member ("id") > int.MAX ||
                !JsonUtils.has_type (object, "updated_at", typeof (int64))) {
                throw new CoreError.DECODE ("Invalid rating history entry");
            }
            this (new Release.from_json (object.get_member ("release")),
                read_score (object, "score"), object.get_int_member ("updated_at"));
            // Earlier v1 files only contained positive scores. Recheck them
            // during the first sweep, including removals on another device.
            checked_at = JsonUtils.has_type (object, "checked_at", typeof (int64))
                ? object.get_int_member ("checked_at") : 0;
            if (object.has_member ("requested")) {
                requested = read_score (object, "requested");
                state = JsonUtils.bool_member (object, "conflict") ? RatingState.CONFLICT : RatingState.PENDING;
            }
        }

        internal Json.Object to_json () {
            if (serialized != null) {
                return serialized;
            }
            var object = new Json.Object ();
            JsonUtils.set_nullable_int (object, "score", score);
            object.set_int_member ("checked_at", checked_at);
            object.set_int_member ("updated_at", updated_at);
            if (state == RatingState.PENDING || state == RatingState.CONFLICT) {
                JsonUtils.set_nullable_int (object, "requested", requested);
                object.set_boolean_member ("conflict", state == RatingState.CONFLICT);
            }
            // Avoid copying episode streams, torrents and other full release
            // details into every background checkpoint.
            var title = new Json.Object ();
            title.set_int_member ("id", release.id);
            title.set_member ("name", release.name.to_json ());
            title.set_string_member ("alias", release.alias);
            title.set_string_member ("type", release.type);
            title.set_int_member ("year", release.year);
            var poster = new Json.Object ();
            JsonUtils.set_nullable_string (poster, "src", MediaUrl.persistent_url (release.poster));
            JsonUtils.set_nullable_string (poster, "preview", MediaUrl.persistent_url (release.poster_preview));
            title.set_object_member ("poster", poster);
            object.set_object_member ("release", title);
            serialized = object;
            return object;
        }
    }

    public class RatingHistoryStore : Object {
        private File file;
        private AtomicFileWriter writer;
        private PositionClock clock;
        private HashTable<int, RatingEntry> entries = new HashTable<int, RatingEntry> (direct_hash, direct_equal);
        private List<RatingEntry> ordered = new List<RatingEntry> ();
        // A missing release is not an observation of the user's score.
        // Keep this short-lived suppression separate from persisted NONE.
        private HashTable<int, double?> missing = new HashTable<int, double?> (direct_hash, direct_equal);
        private bool loaded;
        private Bytes? contents;
        private uint64 next_revision;
        private uint64 empty_revision;
        private uint dirty;
        private int64 last_checkpoint;
        internal int uid;
        internal bool daily_pending;
        // A zero id invalidates all rows. Zero scores are absent.
        public signal void changed (int release_id, int previous, int current);

        public RatingHistoryStore (File file, AtomicFileWriter? writer = null, PositionClock? clock = null) {
            this.file = file;
            this.writer = writer ?? new AtomicFileWriter ();
            this.clock = clock ?? new PositionClock ();
        }

        public void bind_account (int uid) throws Error {
            if (uid <= 0) {
                throw new IOError.INVALID_ARGUMENT ("Invalid rating owner");
            }
            load ();
            if (this.uid == uid) {
                return;
            }
            if (this.uid != 0) {
                clear_all ();
            }
            this.uid = uid;
            if (entries.size () > 0) {
                save ();
            }
        }

        private RatingEntry? lookup (int id) {
            try {
                load ();
                return entries.lookup (id);
            } catch (Error error) {
                return null;
            }
        }

        public RatingState state_for (int id) {
            var entry = lookup (id);
            return entry == null ? RatingState.UNKNOWN : entry.state;
        }

        public int? score_for (int id) {
            var entry = lookup (id);
            return entry == null ? null : entry.score;
        }

        // Capture at dispatch, including misses. A clear or account switch
        // invalidates even a GET for an id that never appeared in the store.
        public uint64 revision_for (int id) {
            var entry = lookup (id);
            return entry == null ? empty_revision : entry.revision;
        }

        internal bool is_writing (int id) {
            var entry = lookup (id);
            return entry != null && entry.writing;
        }

        internal void defer_missing (int id, uint64 expected) {
            if (revision_for (id) == expected && !is_writing (id)) {
                missing[id] = clock.now ();
            }
        }

        internal bool due (int id, int interval) {
            var entry = lookup (id);
            if (missing.contains (id)) {
                double elapsed = clock.now () - missing[id];
                if (elapsed >= 0 && elapsed < TimeSpan.DAY / TimeSpan.SECOND) {
                    return false;
                }
                missing.remove (id);
            }
            if (entry == null) {
                return true;
            }
            var age = clock.now () - entry.checked_at;
            return !entry.writing && (entry.state == RatingState.PENDING ||
                entry.checked_at == 0 || age < 0 || age >= interval);
        }

        internal Release[] known_releases (bool pending_only) {
            Release[] result = {};
            foreach (var entry in ordered) {
                // A title rated on a second device can still be NONE locally.
                if (!pending_only || entry.state == RatingState.PENDING) {
                    result += entry.release;
                }
            }
            return result;
        }

        internal bool needs_title (int id) {
            var entry = entries.lookup (id);
            return entry != null && entry.release.name.main.strip () == "";
        }

        internal bool learn_title (Release release) {
            var entry = entries.lookup (release.id);
            if (entry != null && entry.release.name.main.strip () == "" && release.name.main.strip () != "") {
                entry.release = release;
                entry.serialized = null;
                dirty++;
                changed (release.id, entry.score ?? 0, entry.score ?? 0);
                return true;
            }
            return false;
        }

        private static void validate (Release release, int? score) throws Error {
            if (release.id <= 0 || (score != null && (score < 1 || score > 10))) {
                throw new IOError.INVALID_ARGUMENT ("Invalid rating history entry");
            }
        }

        public void record (Release release, int? score) throws Error {
            validate (release, score);
            load ();
            put (new RatingEntry (release, score, (int64) clock.now ()), false);
        }

        public bool apply_remote (Release release, int? score, uint64 expected, bool background = false) throws Error {
            validate (release, score);
            load ();
            if (revision_for (release.id) != expected || is_writing (release.id)) {
                return false;
            }
            var previous = entries.lookup (release.id);
            // Do not reorder or rebuild the editor's rows on an unchanged
            // background GET. Persist its age and still invalidate older GETs.
            if (background && previous != null && previous.score == score &&
                (previous.state == RatingState.NONE || previous.state == RatingState.RATED) &&
                previous.same_summary (release)) {
                previous.checked_at = (int64) clock.now ();
                previous.revision = ++next_revision;
                if (previous.serialized != null) {
                    previous.serialized.set_int_member ("checked_at", previous.checked_at);
                }
                missing.remove (release.id);
                mark_dirty (true);
                return true;
            }
            var entry = new RatingEntry (release, score, (int64) clock.now ());
            if (previous != null) {
                if (previous.score == score) {
                    entry.updated_at = previous.updated_at;
                }
                // A request interrupted by shutdown is reconciled by reading.
                // Keep both values if the server disagrees. Never replay a POST.
                if ((previous.state == RatingState.PENDING || previous.state == RatingState.CONFLICT) &&
                    previous.requested != score) {
                    entry.state = RatingState.CONFLICT;
                    entry.requested = previous.requested;
                }
            }
            put (entry, background);
            return true;
        }

        public uint64 begin_write (Release release, int? requested) throws Error {
            validate (release, requested);
            load ();
            var previous = entries.lookup (release.id);
            var entry = new RatingEntry (release, previous == null ? null : previous.score,
                previous == null ? 0 : previous.updated_at);
            entry.checked_at = previous == null ? 0 : previous.checked_at;
            entry.requested = requested;
            entry.state = RatingState.PENDING;
            entry.writing = true;
            try {
                put (entry, false);
            } catch (Error error) {
                entry.writing = false;
                throw error;
            }
            return entry.revision;
        }

        public bool finish_write (Release release, uint64 expected, bool success, int? score) throws Error {
            var pending = entries.lookup (release.id);
            if (pending == null || !pending.writing || pending.revision != expected) {
                return false;
            }
            if (success) {
                record (release, score);
            } else if (pending.checked_at == 0 && pending.score == null) {
                entries.remove (release.id);
                ordered.remove (pending);
                save ();
                changed (release.id, 0, 0);
            } else {
                var restored = new RatingEntry (release, pending.score, pending.updated_at);
                restored.checked_at = pending.checked_at;
                put (restored, false);
            }
            return true;
        }

        internal void abandon_write (int id, uint64 expected) {
            var pending = entries.lookup (id);
            if (pending != null && pending.writing && pending.revision == expected) {
                pending.writing = false;
                pending.revision = ++next_revision;
            }
        }

        private void put (RatingEntry entry, bool background) throws Error {
            int id = entry.release.id;
            missing.remove (id);
            var previous = entries.lookup (id);
            if (previous != null) {
                if (entry.release.name.main.strip () == "") {
                    entry.release = previous.release;
                }
                ordered.remove (previous);
            }
            entry.revision = ++next_revision;
            entries.insert (id, entry);
            ordered.prepend (entry);
            mark_dirty (background);
            changed (id, previous == null ? 0 : previous.score ?? 0, entry.score ?? 0);
        }

        private void mark_dirty (bool background) throws Error {
            dirty++;
            // Bound full snapshot writes during a large sweep. Manual changes
            // and the end/cancellation of a sweep always flush immediately.
            if (!background || dirty >= 16 || get_monotonic_time () - last_checkpoint >= TimeSpan.SECOND) {
                save ();
            }
        }

        public RatedRelease[] matching (int score, int excluded_release_id) {
            RatedRelease[] matches = {};
            try {
                load ();
            } catch (Error error) {
                return matches;
            }
            foreach (var entry in ordered) {
                if (entry.score == score && entry.release.id != excluded_release_id &&
                    entry.release.name.main.strip () != "") {
                    matches += new RatedRelease (entry.release, score, entry.updated_at);
                }
            }
            return matches;
        }

        internal RatedRelease? matching_title (int id, int score) {
            var entry = lookup (id);
            if (entry == null || entry.score != score || entry.release.name.main.strip () == "") {
                return null;
            }
            return new RatedRelease (entry.release, score, entry.updated_at);
        }

        private void invalidate () {
            entries.remove_all ();
            missing.remove_all ();
            ordered = new List<RatingEntry> ();
            empty_revision = ++next_revision;
            dirty = 0;
            uid = 0;
            daily_pending = false;
            loaded = false;
            contents = null;
        }

        internal void reload () throws Error {
            invalidate ();
            load ();
            changed (0, 0, 0);
        }

        public void clear_all () throws Error {
            load ();
            entries.remove_all ();
            missing.remove_all ();
            ordered = new List<RatingEntry> ();
            empty_revision = ++next_revision;
            uid = 0;
            daily_pending = false;
            save ();
            changed (0, 0, 0);
        }

        private void load () throws Error {
            if (loaded) {
                return;
            }
            try {
                contents = file.load_bytes (null, null);
                var document = JsonUtils.parse_document (contents.get_data ());
                var root = JsonUtils.require_object (document);
                if (!JsonUtils.has_type (root, "version", typeof (int64)) || root.get_int_member ("version") != 1) {
                    throw new IOError.NOT_SUPPORTED ("Unsupported rating history");
                }
                var array = JsonUtils.array_member (root, "entries");
                if (array == null || (root.has_member ("uid") && (!JsonUtils.has_type (root, "uid", typeof (int64)) ||
                    root.get_int_member ("uid") < 0 || root.get_int_member ("uid") > int.MAX))) {
                    throw new CoreError.DECODE ("Invalid rating checkpoint");
                }
                for (int i = (int) array.get_length () - 1; i >= 0; i--) {
                    var entry = new RatingEntry.from_json (JsonUtils.require_object (array.get_element (i)));
                    if (entries.contains (entry.release.id)) {
                        throw new CoreError.DECODE ("Duplicate rating id");
                    }
                    entry.revision = ++next_revision;
                    entries.insert (entry.release.id, entry);
                    ordered.prepend (entry);
                }
                uid = JsonUtils.int_member (root, "uid");
                daily_pending = JsonUtils.bool_member (root, "daily_pending");
            } catch (IOError.NOT_FOUND error) {
                // No observations yet.
                contents = null;
            } catch (Error error) {
                if (error is Json.ParserError || error is CoreError) {
                    var invalid = contents;
                    invalidate ();
                    StorageJson.check_revision (file, invalid);
                    CorruptionQuarantine.preserve (file);
                }
                throw error;
            }
            loaded = true;
        }

        internal void checkpoint (bool daily_pending) throws Error {
            if (this.daily_pending != daily_pending || dirty > 0) {
                this.daily_pending = daily_pending;
                save ();
            }
        }

        private void save () throws Error {
            var array = new Json.Array ();
            foreach (var entry in ordered) {
                array.add_object_element (entry.to_json ());
            }
            var root = new Json.Object ();
            root.set_int_member ("version", 1);
            root.set_int_member ("uid", uid);
            root.set_boolean_member ("daily_pending", daily_pending);
            root.set_array_member ("entries", array);
            var data = Json.to_string (JsonUtils.node_from_object (root), false);
            var bytes = new Bytes (data.data);
            try {
                StorageJson.check_revision (file, contents);
                writer.write_bytes (file, bytes);
            } catch (Error error) {
                // A failed write must not leave the editor displaying an
                // uncommitted rating or accepting callbacks from that copy.
                invalidate ();
                changed (0, 0, 0);
                throw error;
            }
            contents = bytes;
            dirty = 0;
            last_checkpoint = get_monotonic_time ();
        }
    }
}
