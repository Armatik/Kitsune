// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class TagReleasesView : Gtk.Box, RefreshableView {
        private const int BATCH_SIZE = 4;

        public signal void release_activated (Release release);
        public Tag tag { get; construct; }

        private Library library;
        private ApiClient client;
        private ImageLoader image_loader;
        private ContentGrid grid;
        private Release[] batch = {};
        private uint batch_idle = 0;
        private int[] loaded_release_ids = {};
        private int[] displayed_release_ids = {};
        private GLib.Cancellable? fetch_cancellable = null;
        private uint fetch_generation = 0;

        public TagReleasesView (Tag tag, Library library, ApiClient client, ImageLoader image_loader) {
            Object (orientation: Gtk.Orientation.VERTICAL, tag: tag);
            this.library = library;
            this.client = client;
            this.image_loader = image_loader;
            grid = new ContentGrid ();
            append (grid);
            grid.child_activated.connect (on_child_activated);
            map.connect (on_map);
            load_releases ();
        }

        public override void dispose () {
            cancel_batch ();
            fetch_generation++;
            if (fetch_cancellable != null) {
                fetch_cancellable.cancel ();
                fetch_cancellable = null;
            }
            base.dispose ();
        }

        public override void unmap () {
            cancel_batch ();
            base.unmap ();
        }

        public void set_narrow (bool narrow) {
            grid.set_narrow (narrow);
        }

        public void refresh () {
            cancel_fetches ();
            cancel_batch ();
            batch = {};
            grid.clear ();
            load_releases ();
        }

        private void load_releases () {
            var snapshot = library.tags_snapshot ();
            int[] release_ids = snapshot == null ? new int[0] : snapshot.release_ids_for_tag (tag.id);
            loaded_release_ids = {};
            displayed_release_ids = {};
            foreach (var release_id in release_ids) {
                loaded_release_ids += release_id;
            }
            if (release_ids.length == 0) {
                grid.show_end (_("No releases in this tag yet"));
                return;
            }
            grid.set_spinner_visible (true);
            Release[] pending = {};
            int[] missing = {};
            foreach (var release_id in release_ids) {
                var cached = library.release_cache.get (release_id);
                Release? release = null;
                if (cached != null) {
                    try {
                        release = new Release.from_json (cached);
                    } catch (CoreError error) {
                        release = null;
                    }
                }
                if (release != null) {
                    pending += release;
                } else {
                    missing += release_id;
                }
            }
            if (missing.length == 0) {
                show_all (pending);
                return;
            }
            show_all (pending, false);
            fetch_generation++;
            uint generation = fetch_generation;
            var cancellable = new GLib.Cancellable ();
            fetch_cancellable = cancellable;
            int completed = 0;
            foreach (var release_id in missing) {
                int requested_id = release_id;
                client.get_release_raw.begin (release_id.to_string (), cancellable, (source, result) => {
                    if (generation != fetch_generation) {
                        return;
                    }
                    try {
                        var raw = client.get_release_raw.end (result);
                        var release = new Release.from_json (raw);
                        try {
                            library.release_cache.save (requested_id, raw);
                        } catch (GLib.Error error) {
                        }
                        queue_release (release);
                    } catch (GLib.Error error) {
                    }
                    completed++;
                    if (completed == missing.length) {
                        fetch_cancellable = null;
                        grid.set_spinner_visible (false);
                        if (batch.length == 0) {
                            grid.show_end ();
                        }
                    }
                });
            }
        }

        private void show_all (Release[] pending, bool finished = true) {
            grid.set_spinner_visible (!finished);
            if (pending.length == 0) {
                if (finished) {
                    grid.show_end ();
                }
                return;
            }
            batch = pending;
            add_batch ();
        }

        private void queue_release (Release release) {
            foreach (var id in displayed_release_ids) {
                if (id == release.id) {
                    return;
                }
            }
            batch += release;
            if (batch_idle == 0) {
                add_batch ();
            }
        }

        private bool add_batch () {
            batch_idle = 0;
            if (!get_mapped ()) {
                return GLib.Source.REMOVE;
            }
            int count = int.min (BATCH_SIZE, batch.length);
            for (int index = 0; index < count; index++) {
                displayed_release_ids += batch[index].id;
                grid.append_child (new ReleaseCard (batch[index], image_loader, null, library));
            }
            if (count < batch.length) {
                Release[] remaining = {};
                for (int index = count; index < batch.length; index++) {
                    remaining += batch[index];
                }
                batch = remaining;
                batch_idle = GLib.Idle.add (add_batch);
            } else {
                batch = {};
                if (fetch_cancellable == null) {
                    grid.show_end ();
                } else {
                    grid.set_spinner_visible (true);
                }
            }
            return GLib.Source.REMOVE;
        }

        private void on_map () {
            var snapshot = library.tags_snapshot ();
            int[] fresh = snapshot == null ? new int[0] : snapshot.release_ids_for_tag (tag.id);
            if (!same_ids (fresh, loaded_release_ids)) {
                cancel_fetches ();
                cancel_batch ();
                batch = {};
                grid.clear ();
                load_releases ();
                return;
            }
            if (batch.length > 0 && batch_idle == 0) {
                batch_idle = GLib.Idle.add (add_batch);
            }
        }

        private void cancel_fetches () {
            fetch_generation++;
            if (fetch_cancellable != null) {
                fetch_cancellable.cancel ();
                fetch_cancellable = null;
            }
        }

        private static bool same_ids (int[] a, int[] b) {
            if (a.length != b.length) {
                return false;
            }
            foreach (var id in a) {
                bool found = false;
                foreach (var other in b) {
                    if (other == id) {
                        found = true;
                        break;
                    }
                }
                if (!found) {
                    return false;
                }
            }
            return true;
        }

        private void on_child_activated (Gtk.FlowBoxChild child) {
            var card = child as ReleaseCard;
            if (card != null) {
                release_activated (card.release);
            }
        }

        private void cancel_batch () {
            if (batch_idle != 0) {
                GLib.Source.remove (batch_idle);
                batch_idle = 0;
            }
        }
    }
}
