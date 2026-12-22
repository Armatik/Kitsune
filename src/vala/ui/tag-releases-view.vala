// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // A single, cancellable load owned by a grid or a preview strip. Only the
    // grid supplies a client. Expanding a preview never starts API requests.
    internal class TagReleaseLoader : Object {
        private const int BATCH_SIZE = 4;
        private Library library;
        private uint64 cache_generation;
        private ApiClient? reader;
        private int[] ids = {};
        private int next;
        private uint idle;
        private Cancellable cancel = new Cancellable ();
        private Queue<int> local = new Queue<int> ();
        private Queue<int> remote = new Queue<int> ();
        private uint running;
        private bool missing;
        private HashTable<int, Bytes> writes = new HashTable<int, Bytes> (direct_hash, direct_equal);
        private HashTable<int, Release> cards = new HashTable<int, Release> (direct_hash, direct_equal);

        internal signal void found (Release release);
        internal signal void finished (bool missing);

        internal TagReleaseLoader (Library library, int[] ids, ApiClient? client = null) {
            this.library = library;
            cache_generation = library.release_cache.generation;
            var seen = new HashTable<int, bool> (direct_hash, direct_equal);
            foreach (var id in ids) {
                if (id > 0 && !seen.contains (id)) {
                    seen[id] = true;
                    this.ids += id;
                }
            }
            if (client != null) {
                reader = new ApiClient.background (client.transport);
            }
        }

        internal void stop () {
            cancel.cancel ();
            if (idle != 0) {
                Source.remove (idle);
                idle = 0;
            }
        }

        internal void start () {
            // The first few indexed cards appear immediately. Limit the GTK
            // work in each following iteration, including for large tags.
            add_cards ();
        }

        private bool add_cards () {
            idle = 0;
            int end = int.min (next + BATCH_SIZE, ids.length);
            while (!cancel.is_cancelled () && next < end) {
                int id = ids[next++];
                var release = library.search_index.summary (id);
                if (release != null && release.name.main.length > 0) {
                    found (release);
                } else {
                    local.push_tail (id);
                }
            }
            if (!cancel.is_cancelled ()) {
                if (next < ids.length) {
                    idle = Idle.add (add_cards);
                } else {
                    pump ();
                }
            }
            return Source.REMOVE;
        }

        // Bound work before it reaches either GIO or the shared API scheduler.
        // Look up local misses first so a slow server never hides a disk hit.
        private void pump () {
            if (cancel.is_cancelled ()) {
                return;
            }
            while (running < RequestScheduler.BACKGROUND_LIMIT && !local.is_empty ()) {
                running++;
                read_cache.begin (local.pop_head ());
            }
            if (reader != null && !reader.transport.offline && !reader.transport.account_pending &&
                reader.transport.retry_after_seconds == 0) {
                while (running < RequestScheduler.BACKGROUND_LIMIT && !remote.is_empty ()) {
                    running++;
                    fetch.begin (remote.pop_head ());
                }
            }
            if (running == 0) {
                finished (missing || !remote.is_empty ());
            }
        }

        private async void read_cache (int id) {
            var raw = yield library.release_cache.get_async (id, cancel);
            if (cancel.is_cancelled ()) {
                return;
            }
            var release = card_from_raw (id, raw);
            if (release != null) {
                found (release);
            } else if (reader != null) {
                remote.push_tail (id);
            }
            running--;
            pump ();
        }

        private async void fetch (int id) {
            try {
                var document = yield reader.get_release_document (id.to_string (), cancel);
                if (cancel.is_cancelled ()) {
                    return;
                }
                var release = card_from_raw (id, document.root);
                if (release != null) {
                    writes[id] = document.bytes;
                    cards[id] = release;
                    if (idle == 0) {
                        idle = Idle.add (() => {
                            idle = 0;
                            commit.begin ();
                            return Source.REMOVE;
                        });
                    }
                    return;
                }
            } catch (ApiError error) {
                // Show the retry action for missing entries.
            }
            missing = true;
            running--;
            pump ();
        }

        // Group responses from the same main-loop iteration. A save holds its
        // slots until completion, bounding the amount of outstanding raw data.
        private async void commit () {
            var batch = writes;
            writes = new HashTable<int, Bytes> (direct_hash, direct_equal);
            try {
                if (cache_generation == library.release_cache.generation) {
                    yield library.release_cache.save_batch (batch, cancel);
                }
            } catch (Error error) {
                // A failed cache write need not hide a valid release.
            }
            foreach (var id in batch.get_keys ()) {
                if (cancel.is_cancelled ()) {
                    return;
                }
                found (cards[id]);
                cards.remove (id);
                running--;
            }
            pump ();
        }

        // A release can contain thousands of episodes. Use the existing model
        // decoder only for the card fields. ReleaseView loads the full details.
        private static Release? card_from_raw (int id, Json.Node? raw) {
            if (raw == null || raw.get_node_type () != Json.NodeType.OBJECT) {
                return null;
            }
            var source = raw.get_object ();
            if (!JsonUtils.has_type (source, "id", typeof (int64)) || source.get_int_member ("id") != id) {
                return null;
            }
            var card = new Json.Object ();
            foreach (var key in new string[] {"id", "alias", "name", "poster", "type", "year",
                "description", "age_rating", "is_ongoing", "episodes_total"}) {
                if (source.has_member (key)) {
                    card.set_member (key, source.get_member (key).copy ());
                }
            }
            try {
                var release = new Release.from_json (JsonUtils.node_from_object (card));
                return release.name.main.length > 0 ? release : null;
            } catch (CoreError error) {
                return null;
            }
        }
    }

    public class TagReleasesView : Gtk.Box, RefreshableView {
        public signal void release_activated (Release release);
        public Tag tag { get; construct; }

        private Library library;
        private ApiClient client;
        private ImageLoader image_loader;
        private ContentGrid grid;
        private TagReleaseLoader? loader;
        private HashTable<int, GenericArray<Tag>> badges = new HashTable<int, GenericArray<Tag>> (
            direct_hash, direct_equal);
        private bool dirty = true;
        private bool missing;
        private uint refresh_idle;
        private uint64 revision;

        public TagReleasesView (Tag tag, Library library, ApiClient client, ImageLoader image_loader) {
            Object (orientation: Gtk.Orientation.VERTICAL, tag: tag);
            this.library = library;
            this.client = client;
            this.image_loader = image_loader;
            grid = new ContentGrid ();
            append (grid);
            grid.child_activated.connect (on_child_activated);
            grid.retry.connect (refresh);
            library.tags_changed.connect (schedule_refresh);
            client.transport.notify["token-generation"].connect (clear_session);
            client.transport.notify["account-pending"].connect (on_account_changed);
            client.transport.network_ok.connect (retry_missing);
            client.transport.rate_limit_ended.connect (retry_missing);
            map.connect (on_map);
        }

        public override void dispose () {
            cancel_requests ();
            base.dispose ();
        }

        public override void unmap () {
            cancel_requests ();
            base.unmap ();
        }

        public void set_narrow (bool narrow) {
            grid.set_narrow (narrow);
        }

        private void cancel_requests () {
            if (refresh_idle != 0) {
                Source.remove (refresh_idle);
                refresh_idle = 0;
            }
            if (loader != null) {
                loader.stop ();
                loader = null;
                dirty = true;
            }
        }

        private void on_map () {
            if (dirty || missing || revision != library.search_index.revision) {
                refresh ();
            }
        }

        private void clear_session () {
            cancel_requests ();
            grid.set_spinner_visible (false);
            grid.clear ();
            badges.remove_all ();
            dirty = true;
            missing = false;
        }

        private void on_account_changed () {
            if (client.transport.account_pending) {
                clear_session ();
            } else {
                schedule_refresh ();
            }
        }

        private void retry_missing () {
            if (missing) {
                schedule_refresh ();
            }
        }

        private void schedule_refresh () {
            dirty = true;
            if (refresh_idle == 0 && get_mapped ()) {
                cancel_requests ();
                refresh_idle = Idle.add (() => {
                    refresh_idle = 0;
                    refresh ();
                    return Source.REMOVE;
                });
            }
        }

        public void refresh () {
            cancel_requests ();
            if (!get_mapped ()) {
                dirty = true;
                return;
            }
            dirty = false;
            missing = false;
            revision = library.search_index.revision;
            grid.clear (true);
            badges.remove_all ();
            var snapshot = library.tags_snapshot ();
            int[] ids = snapshot == null ? new int[0] : snapshot.release_ids_for_tag (tag.id);
            if (ids.length == 0) {
                grid.show_end (_("No releases in this tag yet"));
                return;
            }
            foreach (var id in ids) {
                badges[id] = new GenericArray<Tag> ();
            }
            foreach (var group in snapshot.get_tags ()) {
                foreach (var id in group.get_releases ()) {
                    if (badges.contains (id)) {
                        badges[id].add (group);
                    }
                }
            }
            grid.set_spinner_visible (true);
            var current = new TagReleaseLoader (library, ids, client);
            loader = current;
            current.found.connect (append_release);
            current.finished.connect (on_finished);
            current.start ();
        }

        private void append_release (Release release) {
            var card = new ReleaseCard (release, image_loader);
            card.set_tag_badges (badges[release.id].data);
            grid.append_child (card);
            grid.set_spinner_visible (true);
        }

        private void on_finished (bool partial) {
            loader = null;
            missing = partial;
            if (partial) {
                grid.show_error ();
            } else {
                grid.show_end (_("That's all!"));
            }
        }

        private void on_child_activated (Gtk.FlowBoxChild child) {
            var card = child as ReleaseCard;
            if (card != null) {
                release_activated (card.release);
            }
        }
    }
}
