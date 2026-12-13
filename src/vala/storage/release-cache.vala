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

        public Json.Node? get (int release_id) {
            uint8[] contents;
            string etag;
            try {
                file_for (release_id).load_contents (null, out contents, out etag);
                var parser = new Json.Parser ();
                parser.load_from_data (((string) contents).substring (0, contents.length));
                var root = parser.get_root ();
                if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                    return null;
                }
                return root.copy ();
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
                int release_id = int.parse (name.substring (0, name.length - 5));
                if (release_id <= 0 || file_for (release_id).get_basename () != name) {
                    return;
                }
                release_ids += release_id;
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
            var files = new GLib.File[0];
            foreach_json_file ((file, info) => { files += file; });
            foreach (var file in files) {
                file.delete ();
            }
            if (search_index != null) {
                search_index.clear_releases ();
            }
        }

        private delegate void JsonFileVisitor (GLib.File file, GLib.FileInfo info);

        private void foreach_json_file (JsonFileVisitor visitor) {
            try {
                var enumerator = directory.enumerate_children (
                    GLib.FileAttribute.STANDARD_NAME + "," +
                    GLib.FileAttribute.STANDARD_TYPE + "," +
                    GLib.FileAttribute.STANDARD_SIZE,
                    GLib.FileQueryInfoFlags.NONE);
                GLib.FileInfo info;
                while ((info = enumerator.next_file ()) != null) {
                    if (info.get_file_type () != GLib.FileType.REGULAR ||
                        !info.get_name ().has_suffix (".json")) {
                        continue;
                    }
                    visitor (directory.get_child (info.get_name ()), info);
                }
            } catch (GLib.Error error) {
                // Missing/unreadable cache directory: zero files.
            }
        }
    }
}