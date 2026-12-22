// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // The API exposes one personal rating at a time. Never enumerate the
    // catalog: only queue locally known ids, in caller-supplied priority order.
    public class RatingSync : Object {
        private const uint LIMIT = 2;
        private ApiClient client;
        private RatingHistoryStore store;
        private Queue<int> queue = new Queue<int> ();
        private HashTable<int, Release> titles = new HashTable<int, Release> (direct_hash, direct_equal);
        private uint active;
        private Cancellable? current;
        private uint64 generation;
        private int uid;
        private bool incomplete;
        public bool running { get { return current != null; } }

        public RatingSync (ApiClient client, RatingHistoryStore store) {
            this.client = new ApiClient.background (client.transport);
            this.store = store;
        }

        // Choose a fixed number of recent ids before checking their age. A
        // fresh rating in the top 20 must not widen the five-minute window.
        private const int RECENT_LIMIT = 20;
        private static int[] recent_ids (Json.Object history) {
            var ids = new int[RECENT_LIMIT];
            var dates = new double[RECENT_LIMIT];
            int count = 0;
            foreach (var key in history.get_members ()) {
                unowned var title = JsonUtils.object_member (history, key);
                if (title == null) {
                    continue;
                }
                double updated = JsonUtils.double_member (title, "updated");
                if (count == RECENT_LIMIT && updated <= dates[count - 1]) {
                    continue;
                }
                int id;
                if (!int.try_parse (key, out id) || id <= 0 || id.to_string () != key) {
                    continue;
                }
                count = int.min (count + 1, RECENT_LIMIT);
                int pos = count - 1;
                while (pos > 0 && dates[pos - 1] < updated) {
                    dates[pos] = dates[pos - 1];
                    ids[pos] = ids[pos - 1];
                    pos--;
                }
                dates[pos] = updated;
                ids[pos] = id;
            }
            return ids[0:count];
        }

        private static Release history_title (int id, Json.Object title) {
            var release = new Release () { id = id };
            release.name.main = JsonUtils.string_member (title, "name");
            release.type = JsonUtils.string_member (title, "type");
            release.alias = JsonUtils.string_member (title, "alias");
            release.year = JsonUtils.int_member (title, "year");
            release.poster = JsonUtils.nullable_string_member (title, "poster");
            return release;
        }

        private bool needs_release (int id, bool watched, bool daily) {
            return store.needs_title (id) ||
                ((daily || watched) && store.due (id, SyncEngine.FULL_INTERVAL_SECONDS));
        }

        internal void from_checkpoint (SyncCheckpoint state, SearchIndex index, bool full) {
            if (!prepare (state.uid)) {
                return;
            }
            Release[] recent = {};
            Release[] completed = {};
            Release[] other = {};
            bool daily = full || store.daily_pending;
            var history = state.titles;
            var latest = recent_ids (history);
            foreach (int id in latest) {
                recent += history_title (id, history.get_object_member (id.to_string ()));
            }
            // Avoid constructing an entire library of Release objects on
            // every light pull. An unnamed local rating still needs its title.
            foreach (var key in history.get_members ()) {
                int id;
                if (!int.try_parse (key, out id) || id <= 0 || id in latest || id.to_string () != key) {
                    continue;
                }
                unowned var title = JsonUtils.object_member (history, key);
                if (title == null) {
                    continue;
                }
                bool watched = JsonUtils.bool_member (title, "watched");
                if (!needs_release (id, watched, daily)) {
                    continue;
                }
                if (watched) {
                    completed += history_title (id, title);
                } else {
                    other += history_title (id, title);
                }
            }
            foreach (var membership in new Json.Object?[] { state.collections, state.favorites }) {
                if (membership == null) {
                    continue;
                }
                foreach (var key in membership.get_members ()) {
                    if (history.has_member (key)) {
                        continue;
                    }
                    int id = int.parse (key);
                    bool watched = membership.get_string_member (key) == "watched";
                    if (!needs_release (id, watched, daily)) {
                        continue;
                    }
                    var release = index.summary (id) ?? new Release () { id = id };
                    if (watched) {
                        completed += release;
                    } else {
                        other += release;
                    }
                }
            }
            schedule (recent, completed, other, daily);
        }

        public void refresh (int uid, Release[] recent, Release[] completed, Release[] other, bool full) {
            if (prepare (uid)) {
                schedule (recent, completed, other, full || store.daily_pending);
            }
        }

        private bool prepare (int uid) {
            cancel ();
            var transport = client.transport;
            if (uid <= 0 || transport.account_pending || transport.token == null || transport.token == "" ||
                transport.offline || transport.retry_after_seconds > 0) {
                return false;
            }
            this.uid = uid;
            generation = transport.token_generation;
            try {
                store.bind_account (uid);
                return valid ();
            } catch (Error error) {
                debug ("Could not bind rating history (%s:%d)", error.domain.to_string (), error.code);
                return false;
            }
        }

        private void schedule (Release[] recent, Release[] completed, Release[] other, bool daily) {
            var token = new Cancellable ();
            current = token;
            try {
                enqueue (token, recent, (int) TimeoutPeriodicSyncScheduler.INTERVAL_SECONDS);
                enqueue (token, completed, SyncEngine.FULL_INTERVAL_SECONDS);
                if (daily) {
                    enqueue (token, other, SyncEngine.FULL_INTERVAL_SECONDS);
                }
                // Reconcile interrupted manual changes on the next light
                // cycle, including releases outside history and collections.
                enqueue (token, store.known_releases (!daily), SyncEngine.FULL_INTERVAL_SECONDS);
                if (!daily) {
                    enqueue (token, other, 0); // May supply a name for a history id.
                }
                store.checkpoint (daily && !queue.is_empty ());
            } catch (Error error) {
                debug ("Could not prepare rating checkpoint (%s:%d)", error.domain.to_string (), error.code);
                if (current == token) {
                    current = null;
                    queue.clear ();
                    titles.remove_all ();
                }
                return;
            }
            if (queue.is_empty ()) {
                current = null;
                return;
            }
            incomplete = false;
            pump ();
        }

        private void enqueue (Cancellable token, Release[] releases, int interval) throws IOError {
            foreach (var release in releases) {
                if (release.id <= 0) {
                    continue;
                }
                // Learning a name emits changed synchronously. An observer
                // can switch accounts or start a new refresh from the signal.
                if (store.learn_title (release) && (current != token || !valid ())) {
                    throw new IOError.CANCELLED ("Rating owner changed");
                }
                var previous = titles.lookup (release.id);
                if (previous != null) {
                    if (previous.name.main.strip () == "" && release.name.main.strip () != "") {
                        titles.insert (release.id, release);
                    }
                } else if (interval > 0 && store.due (release.id, interval)) {
                    titles.insert (release.id, release);
                    queue.push_tail (release.id);
                }
            }
        }

        public void cancel () {
            if (current != null) {
                var token = current;
                current = null;
                queue.clear ();
                titles.remove_all ();
                token.cancel ();
                flush (false);
            }
        }

        private void flush (bool complete) {
            if (store.uid != uid) {
                return;
            }
            try {
                store.checkpoint (store.daily_pending && !complete);
            } catch (Error error) {
                debug ("Could not save rating checkpoint (%s:%d)", error.domain.to_string (), error.code);
            }
        }

        private bool valid () {
            var transport = client.transport;
            return store.uid == uid && !transport.account_pending && transport.token_generation == generation &&
                !transport.offline && transport.retry_after_seconds == 0;
        }

        private void pump () {
            if (current == null) {
                return;
            }
            if (!valid ()) {
                cancel ();
                return;
            }
            while (active < LIMIT && !queue.is_empty ()) {
                int id = queue.pop_head ();
                var release = titles.lookup (id);
                titles.remove (id);
                // A manual update may have landed while this id was queued.
                if (!store.due (release.id, (int) TimeoutPeriodicSyncScheduler.INTERVAL_SECONDS)) {
                    continue;
                }
                active++;
                fetch.begin (release, current, store.revision_for (release.id));
            }
            if (active == 0) {
                current = null;
                flush (!incomplete);
            }
        }

        private async void fetch (Release release, Cancellable token, uint64 revision) {
            try {
                var rating = yield client.get_own_rating (release.id, token);
                if (current == token && valid ()) {
                    store.apply_remote (release, rating.score, revision, true);
                }
            } catch (ApiError error) {
                if (current == token && valid () &&
                    (ApiErrors.has_status (error, 404) || ApiErrors.has_status (error, 410))) {
                    // The title disappeared. Retain the last observation and
                    // let this daily pass finish, including on the next launch.
                    store.defer_missing (release.id, revision);
                } else if (current == token) {
                    incomplete = true;
                    // On an outage, stop instead of hitting every remaining id.
                    if (!(error is ApiError.HTTP_CLIENT || error is ApiError.DECODE)) {
                        cancel ();
                    }
                }
            } catch (Error error) {
                if (current == token) {
                    debug ("Could not update rating checkpoint (%s:%d)", error.domain.to_string (), error.code);
                    cancel ();
                }
            } finally {
                // Count cancelled requests until their callbacks unwind, even
                // if another refresh has already queued the next account.
                active--;
                pump ();
            }
        }
    }
}
