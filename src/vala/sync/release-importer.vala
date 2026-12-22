// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // Limit both concurrent network requests and the amount of decoded JSON
    // retained while the episode and search indexes are being updated.
    internal class ReleaseImporter : Object {
        private const int CHUNK = 16;
        private unowned SyncEngine engine;
        private ApiClient reader;
        private uint64 epoch;
        private int uid;
        private HashTable<int, Bytes> batch = new HashTable<int, Bytes> (direct_hash, direct_equal);
        internal bool missing;
        internal bool retry_needed;

        internal ReleaseImporter (SyncEngine engine, ApiClient reader, uint64 epoch, int uid) {
            this.engine = engine;
            this.reader = reader;
            this.epoch = epoch;
            this.uid = uid;
        }

        private bool stale (Cancellable? cancel) {
            return engine.stale_pull (epoch, uid) || engine.transport.offline ||
                (cancel != null && cancel.is_cancelled ());
        }

        private async void fetch_one (int id, Cancellable? cancel) {
            try {
                var meta = engine.library.search_index.get_release_meta (id);
                ReleaseDocument? document = null;
                if (meta != null) {
                    int64 age = get_real_time () / 1000000 - meta.cached_at;
                    if (age >= 0 && age < (meta.is_ongoing ? 3600 : 86400)) {
                        document = yield engine.library.release_cache.get_document (id, cancel);
                    }
                }
                if (stale (cancel)) {
                    return;
                }
                if (document == null) {
                    document = yield reader.get_release_document (id.to_string (), cancel);
                }
                if (document.root.get_node_type () != Json.NodeType.OBJECT ||
                    JsonUtils.int_member (document.root.get_object (), "id") != id) {
                    message ("Sync failed at release import: mismatched document");
                    retry_needed = true;
                    return;
                }
                batch[id] = document.bytes;
            } catch (ApiError error) {
                if (ApiErrors.has_status (error, 404) || ApiErrors.has_status (error, 410)) {
                    missing = true;
                } else {
                    SyncEngine.report_failure ("release import", error);
                    retry_needed = true;
                }
            }
        }

        internal async void fetch (HashTable<int, bool> ids, Cancellable? cancel) throws Error {
            uint64 cache_generation = engine.library.release_cache.generation;
            var pending = ids.get_keys ();
            int done = 0;
            while (pending != null && !stale (cancel)) {
                int running = 0;
                while (pending != null && running < RequestScheduler.BACKGROUND_LIMIT) {
                    int id = pending.data;
                    pending.delete_link (pending);
                    running++;
                    fetch_one.begin (id, cancel, (source, result) => {
                        fetch_one.end (result);
                        if (--running == 0) {
                            fetch.callback ();
                        }
                    });
                }
                yield;
                if (stale (cancel)) {
                    return;
                }
                if (cache_generation != engine.library.release_cache.generation) {
                    throw new IOError.CANCELLED ("Release cache cleared during import");
                }
                if (pending == null || batch.size () >= CHUNK || retry_needed) {
                    yield engine.library.release_cache.save_batch (batch, cancel);
                    done += (int) batch.size ();
                    batch.remove_all ();
                    if (stale (cancel)) {
                        return;
                    }
                    engine.import_progress (done, (int) ids.size ());
                }
                if (retry_needed) {
                    return;
                }
            }
        }
    }
}
