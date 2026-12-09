// SPDX-License-Identifier: GPL-3.0-or-later

namespace StoreTest {
    public string make_directory () {
        try {
            var directory = GLib.DirUtils.make_tmp ("kitsune-store-XXXXXX");
            assert (directory != null);
            return directory;
        } catch (GLib.FileError error) {
            GLib.Test.fail_printf ("%s", error.message);
            assert_not_reached ();
        }
    }

    public string fixtures_directory () {
        var directory = GLib.Environment.get_variable ("KITSUNE_CONTRACT_FIXTURES");
        assert (directory != null);
        return GLib.Path.build_filename (directory, "storage");
    }

    public void copy_fixture (string name, GLib.File target) {
        try {
            var source = GLib.File.new_for_path (GLib.Path.build_filename (fixtures_directory (), name));
            source.copy (target, GLib.FileCopyFlags.NONE);
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("%s", error.message);
        }
    }

    public string read_file (GLib.File file) {
        try {
            uint8[] contents;
            string etag;
            assert (file.load_contents (null, out contents, out etag));
            return ((string) contents).substring (0, contents.length);
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("%s", error.message);
            assert_not_reached ();
        }
    }

    public void write_file (GLib.File file, string contents) {
        try {
            file.replace_contents (contents.data, null, false, GLib.FileCreateFlags.NONE, null);
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("%s", error.message);
        }
    }

    public Json.Node parse_file (GLib.File file) {
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (read_file (file));
            return parser.get_root ().copy ();
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("%s", error.message);
            assert_not_reached ();
        }
    }

    public GLib.File data_file (string directory, string name) {
        return GLib.File.new_for_path (directory).get_child (name);
    }

    public void assert_sentinels (string directory, string tags, string device_id, string settings) {
        assert (read_file (data_file (directory, "tags.json")) == tags);
        assert (read_file (data_file (directory, "device_id")) == device_id);
        assert (read_file (data_file (directory, "settings.ini")) == settings);
    }

    public void write_sentinels (string directory) {
        write_file (data_file (directory, "tags.json"), "{\"sentinel\":true}\n");
        write_file (data_file (directory, "device_id"), "device-sentinel\n");
        write_file (data_file (directory, "settings.ini"), "[sentinel]\nvalue=unchanged\n");
    }

    public string[] children_with_prefix (string directory, string prefix) {
        string[] matches = {};
        try {
            var enumerator = GLib.File.new_for_path (directory).enumerate_children (
                GLib.FileAttribute.STANDARD_NAME, GLib.FileQueryInfoFlags.NONE);
            GLib.FileInfo info;
            while ((info = enumerator.next_file ()) != null) {
                var name = info.get_name ();
                if (name.has_prefix (prefix)) {
                    matches += name;
                }
            }
        } catch (GLib.Error error) {
            GLib.Test.fail_printf ("%s", error.message);
        }
        return matches;
    }

    public void remove_tree (GLib.File file) {
        try {
            if (!file.query_exists ()) {
                return;
            }
            var enumerator = file.enumerate_children (
                GLib.FileAttribute.STANDARD_NAME + "," + GLib.FileAttribute.STANDARD_TYPE,
                GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
            GLib.FileInfo info;
            while ((info = enumerator.next_file ()) != null) {
                var child = file.get_child (info.get_name ());
                if (info.get_file_type () == GLib.FileType.DIRECTORY) {
                    remove_tree (child);
                } else {
                    child.delete ();
                }
            }
            file.delete ();
        } catch (GLib.Error error) {
            GLib.warning ("Test cleanup failed: %s", error.message);
        }
    }
}
