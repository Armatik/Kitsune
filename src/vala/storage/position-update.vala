// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    // All inputs are immutable snapshots. Computing and serializing the
    // update is safe on a worker. Only the owner commits or emits signals.
    internal class PositionUpdate : Object {
        internal WatchPositionsLoadResult before;
        private EpisodeIndexLoadResult index_state;
        internal ServerTimecodeApplySummary summary = new ServerTimecodeApplySummary ();
        internal WatchPositionsSnapshot? after;
        internal Bytes? encoded;

        internal PositionUpdate (WatchPositionsLoadResult positions, EpisodeIndexLoadResult index) {
            before = positions;
            index_state = index;
        }

        internal void prepare (ServerTimecodeEntry[] items) {
            if (!before.can_write || before.snapshot == null) {
                summary.blocked = items.length;
                return;
            }
            var snapshot = before.snapshot;
            // Build both maps once. Searching/copying the entire snapshot for
            // every incoming UUID made even an unchanged pull quadratic.
            var working = new HashTable<string, WatchPositionEntry> (str_hash, str_equal);
            var key_by_episode = new HashTable<string, string> (str_hash, str_equal);
            foreach (var existing_key in snapshot.keys) {
                var entry = snapshot.lookup (existing_key);
                working[existing_key] = entry;
                if (entry.episode_id != null && !key_by_episode.contains (entry.episode_id)) {
                    key_by_episode[entry.episode_id] = existing_key;
                }
            }
            double watermark = snapshot.last_push_at;
            foreach (var item in items) {
                string? key = key_by_episode.lookup (item.episode_id);
                if (key == null) {
                    if (!index_state.can_write || index_state.snapshot == null) {
                        summary.blocked++;
                        continue;
                    }
                    var mapped = index_state.snapshot.get_entry (item.episode_id);
                    if (mapped == null) {
                        summary.unmapped++;
                        continue;
                    }
                    key = PositionKey.make (mapped.release_id, mapped.ordinal);
                }
                var existing = working.lookup (key);
                if (existing != null && !item.replace_existing) {
                    if (item.updated_at > 0.0) {
                        if (existing.updated_at >= item.updated_at) {
                            summary.skipped++;
                            continue;
                        }
                    } else if (existing.position == -1.0 ||
                               (!item.is_watched && item.time <= existing.position)) {
                        summary.skipped++;
                        continue;
                    }
                }
                // Server partials stay raw: no local rounding on this path.
                if (existing != null && existing.episode_id != null &&
                    existing.episode_id != item.episode_id && key_by_episode[existing.episode_id] == key) {
                    key_by_episode.remove (existing.episode_id);
                }
                key_by_episode[item.episode_id] = key;
                working[key] = new WatchPositionEntry (
                    item.is_watched ? -1.0 : item.time, item.episode_id, item.updated_at);
                int separator = key.index_of ("_");
                if (separator > 0) {
                    summary.changed[int.parse (key.substring (0, separator))] = true;
                }
                summary.applied++;
                watermark = double.max (watermark, item.updated_at);
            }
            if (summary.applied > 0) {
                after = new WatchPositionsSnapshot.take ((owned) working, watermark);
                encoded = WatchPositionsStore.encode (after);
            }
        }
    }
}
