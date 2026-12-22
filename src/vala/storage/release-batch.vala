// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    internal class ReleaseWriteTicket : Object {
        internal signal void ready ();
    }

    // Only private staging files are touched off the main context. A cancelled
    // job cannot reinstate cache entries or publish stale episode coordinates.
    internal class ReleaseBatch : BackgroundJob {
        private File directory;
        private HashTable<int, Bytes> input;
        internal HashTable<int, File> staged = new HashTable<int, File> (direct_hash, direct_equal);
        internal HashTable<int, Json.Object> metadata = new HashTable<int, Json.Object> (direct_hash, direct_equal);
        internal HashTable<string, EpisodeIndexEntry> episodes =
            new HashTable<string, EpisodeIndexEntry> (str_hash, str_equal);

        internal ReleaseBatch (File directory, HashTable<int, Bytes> input) {
            this.directory = directory;
            this.input = input;
        }

        protected override void compute (Cancellable? cancel) throws Error {
            try {
                directory.make_directory_with_parents (cancel);
            } catch (IOError.EXISTS error) {
            }
            foreach (int id in input.get_keys ()) {
                if (cancel != null) {
                    cancel.set_error_if_cancelled ();
                }
                // Json.Node.copy() would still share nested objects and
                // arrays. Decode a private graph for this worker instead.
                var bytes = input[id];
                var release = new Release.from_json (JsonUtils.parse_document (bytes.get_data (), true));
                if (id <= 0 || release.id != id) {
                    throw new IOError.INVALID_DATA ("Mismatched cached release");
                }
                metadata[id] = SearchIndex.build_entry (release);
                foreach (var episode in release.episodes) {
                    if (episode.id.length > 0 && episode.ordinal.is_finite () && episode.ordinal > 0) {
                        episodes[episode.id] = new EpisodeIndexEntry (id, episode.ordinal);
                    }
                }
                var temp = directory.get_child ("." + Uuid.string_random () + ".part");
                staged[id] = temp;
                temp.replace_contents (bytes.get_data (), null, false, FileCreateFlags.PRIVATE, null, cancel);
            }
        }

        internal void discard () {
            staged.foreach ((id, file) => {
                try {
                    file.delete ();
                } catch (Error error) {
                    // Already published via an atomic rename.
                }
            });
        }
    }
}
