// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class ReleaseCache : Object {
        private GLib.File directory;
        private EpisodeIndexStore index;
        private SearchIndex? search_index;
        private AtomicFileWriter writer;

        public signal void storage_warning (string warning);

        public ReleaseCache (GLib.File directory, EpisodeIndexStore index,
                             AtomicFileWriter? writer = null) {
            this.directory = directory;
            this.index = index;
            this.writer = writer ?? new AtomicFileWriter ();
        }

        public ReleaseCache.with_search_index (GLib.File directory, EpisodeIndexStore index,
                                               SearchIndex search_index, AtomicFileWriter? writer = null) {
            this (directory, index, writer);
            this.search_index = search_index;
        }

        private GLib.File file_for (int release_id) {
            return directory.get_child ("%d.json".printf (release_id));
        }

        private Queue<ReleaseWriteTicket> writes = new Queue<ReleaseWriteTicket> ();
        internal uint64 generation { get; private set; }
        public uint64 hits { get; private set; }

        public async Json.Node? get_async (int id, Cancellable? cancel = null) {
            var document = yield get_document (id, cancel);
            return document == null ? null : document.root;
        }

        internal async ReleaseDocument? get_document (int id, Cancellable? cancel) {
            uint64 before = generation;
            try {
                uint8[] contents;
                string etag;
                var file = file_for (id);
                var info = yield file.query_info_async (FileAttribute.STANDARD_SIZE, FileQueryInfoFlags.NONE,
                    Priority.DEFAULT, cancel);
                if (info.get_size () > 10 * 1024 * 1024) {
                    return null;
                }
                yield file.load_contents_async (cancel, out contents, out etag);
                var bytes = new Bytes.take ((owned) contents);
                var parser = new JsonReadJob (bytes);
                var raw = yield parser.parse (cancel);
                if (before != generation || (cancel != null && cancel.is_cancelled ()) ||
                    raw.get_node_type () != Json.NodeType.OBJECT ||
                    JsonUtils.int_member (raw.get_object (), "id") != id) {
                    return null;
                }
                hits++;
                return new ReleaseDocument (raw, bytes);
            } catch (Error error) {
                return null;
            }
        }

        internal async void save_async (int id, ReleaseDocument document, Cancellable? cancel = null) throws Error {
            var input = new HashTable<int, Bytes> (direct_hash, direct_equal);
            input[id] = document.bytes;
            yield save_batch (input, cancel);
        }

        internal async void save_batch (HashTable<int, Bytes> input, Cancellable? cancel) throws Error {
            if (input.size () == 0) {
                return;
            }
            uint64 before = generation;
            var ticket = new ReleaseWriteTicket ();
            writes.push_tail (ticket);
            if (writes.peek_head () != ticket) {
                ulong handler = ticket.ready.connect (() => { save_batch.callback (); });
                yield;
                SignalHandler.disconnect (ticket, handler);
            }
            var batch = new ReleaseBatch (directory, input);
            try {
                if (before != generation) {
                    throw new IOError.CANCELLED ("Cache cleared");
                }
                yield batch.run (cancel);
                if (before != generation || (cancel != null && cancel.is_cancelled ())) {
                    throw new IOError.CANCELLED ("Stale release batch");
                }
                foreach (int id in batch.staged.get_keys ()) {
                    batch.staged[id].move (file_for (id),
                        FileCopyFlags.OVERWRITE | FileCopyFlags.NO_FALLBACK_FOR_MOVE, cancel);
                }
                batch.staged.remove_all ();
                index.add_batch (batch.episodes);
                if (search_index != null) {
                    search_index.index_batch (batch.metadata);
                }
            } finally {
                batch.discard ();
                writes.pop_head ();
                if (!writes.is_empty ()) {
                    var next = writes.peek_head ();
                    next.ready ();
                }
            }
        }

        public new Json.Node? get (int release_id) {
            uint8[] contents;
            string etag;
            try {
                file_for (release_id).load_contents (null, out contents, out etag);
                var root = JsonUtils.parse_document (contents);
                if (root.get_node_type () != Json.NodeType.OBJECT) {
                    return null;
                }
                hits++;
                return (owned) root;
            } catch (GLib.Error error) {
                // Cache miss: missing/unreadable/corrupt cache files hold no
                // user intent, so there is no quarantine and no sync block.
                return null;
            }
        }

        public void save (int release_id, Json.Node raw) throws GLib.Error {
            var generator = new Json.Generator ();
            generator.set_root (raw.copy ());
            generator.set_pretty (true);
            size_t length;
            var data = generator.to_data (out length);
            writer.write_bytes (file_for (release_id), new GLib.Bytes (data.data[0:length]));
            try {
                index.add_from_release_data (release_id, raw);
            } catch (GLib.Error error) {
                storage_warning (_("Could not update episode index: %s").printf (error.message));
            }
            if (search_index != null) {
                try {
                    search_index.index_release (release_id, raw);
                } catch (GLib.Error error) {
                    storage_warning (_("Could not update search index: %s").printf (error.message));
                }
            }
        }

        public void rebuild_episode_index () throws GLib.Error {
            int[] release_ids = {};
            foreach_json_file ((file, info) => {
                string name = info.get_name ();
                release_ids += int.parse (name.substring (0, name.length - 5));
            });
            foreach (var release_id in release_ids) {
                var raw = get (release_id);
                if (raw == null) {
                    continue;
                }
                try {
                    index.add_from_release_data (release_id, raw);
                } catch (GLib.Error error) {
                    storage_warning (_("Could not update episode index: %s").printf (error.message));
                    throw error;
                }
            }
        }

        public int get_count () {
            int count = 0;
            foreach_json_file ((file, info) => { count++; });
            return count;
        }

        public int64 get_size () {
            int64 total = 0;
            foreach_json_file ((file, info) => {
                total += (int64) info.get_size ();
            });
            return total;
        }

        public void clear_all () throws GLib.Error {
            generation++;
            var files = new GLib.File[0];
            if (!foreach_json_file ((file, info) => { files += file; })) {
                throw new IOError.FAILED ("Cannot enumerate the release cache");
            }
            foreach (var file in files) {
                file.delete ();
            }
            if (search_index != null) {
                search_index.clear_releases ();
            }
        }

        private delegate void JsonFileVisitor (GLib.File file, GLib.FileInfo info);

        private bool foreach_json_file (JsonFileVisitor visitor) {
            try {
                var scope = directory.query_info (FileAttribute.STANDARD_TYPE, FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
                if (scope.get_file_type () != FileType.DIRECTORY) {
                    return false;
                }
                var enumerator = directory.enumerate_children (
                    GLib.FileAttribute.STANDARD_NAME + "," +
                    GLib.FileAttribute.STANDARD_TYPE + "," +
                    GLib.FileAttribute.STANDARD_SIZE,
                    GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
                GLib.FileInfo info;
                while ((info = enumerator.next_file ()) != null) {
                    var name = info.get_name ();
                    if (info.get_file_type () != FileType.REGULAR || !name.has_suffix (".json")) {
                        continue;
                    }
                    int id;
                    if (int.try_parse (name.substring (0, name.length - 5), out id) &&
                        id > 0 && file_for (id).get_basename () == name) {
                        visitor (directory.get_child (name), info);
                    }
                }
                return true;
            } catch (GLib.Error error) {
                return error is IOError.NOT_FOUND;
            }
        }
    }
}
