// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // Explicit "Keep server" is the only multi-file destructive operation
    // during a pull. Capture after the last network await. Commit and rollback
    // are synchronous so an intervening user edit cannot be overwritten.
    internal class ResetSnapshot : Object {
        private const string[] FILES = {
            "tags.json", "watch_positions.json", "episode_index.json",
            "rating_history.json", "pending_ops.json", "sync_snapshot.json", "reindexed_user_id"
        };
        private HashTable<string, Bytes> previous = new HashTable<string, Bytes> (str_hash, str_equal);
        private Library library;
        private PendingQueue queue;

        internal ResetSnapshot (Library library, PendingQueue queue) throws Error {
            this.library = library;
            this.queue = queue;
            if (queue.sync_blocked || !library.positions.load ().can_write ||
                !library.tags_store.load_store ().can_write || !library.episode_index.load_store ().can_write) {
                throw new IOError.PERMISSION_DENIED ("Cannot reset read-only data");
            }
            foreach (var name in FILES) {
                try {
                    previous[name] = library.paths.data_dir.get_child (name).load_bytes (null, null);
                } catch (IOError.NOT_FOUND error) {
                }
            }
        }

        internal void rollback () {
            foreach (var name in FILES) {
                var target = library.paths.data_dir.get_child (name);
                try {
                    if (previous.contains (name)) {
                        if (!target.query_exists () || previous[name].compare (target.load_bytes (null, null)) != 0) {
                            library.file_writer.write_bytes (target, previous[name]);
                        }
                    } else if (target.query_exists ()) {
                        target.delete ();
                    }
                } catch (Error error) {
                    library.storage_warning (_("Could not restore local data after a failed reset"));
                }
            }
            queue.reload ();
            library.refresh_status ();
            try {
                library.rating_history.reload ();
            } catch (Error error) {
                library.storage_warning (_("Could not restore local data after a failed reset"));
            }
            library.tags_changed (0);
            library.positions_changed (0);
        }
    }
}
