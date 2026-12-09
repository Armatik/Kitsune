// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class StoragePaths : Object {
        public GLib.File data_dir { get; construct; }
        public GLib.File cache_dir { get; construct; }

        private StoragePaths (GLib.File data_dir, GLib.File cache_dir) {
            Object (data_dir: data_dir, cache_dir: cache_dir);
        }

        public static StoragePaths for_profile (string data_home, string cache_home,
                                                 string profile = "kitsune") {
            return new StoragePaths (
                GLib.File.new_for_path (data_home).get_child (profile),
                GLib.File.new_for_path (cache_home).get_child (profile)
            );
        }
    }
}
