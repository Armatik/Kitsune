// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class AtomicFileWriter : Object {
        private AtomicFileOperations operations;

        public AtomicFileWriter (AtomicFileOperations? operations = null) {
            this.operations = operations ?? new PosixAtomicFileOperations ();
        }

        public void write_bytes (GLib.File target, GLib.Bytes contents) throws GLib.Error {
            var parent = target.get_parent ();
            if (parent == null) {
                throw new GLib.IOError.FAILED ("Target has no parent directory");
            }
            if (!parent.query_exists ()) {
                parent.make_directory_with_parents ();
            }

            var directory = parent.get_path ();
            var destination = target.get_path ();
            if (directory == null || destination == null) {
                throw new GLib.IOError.FAILED ("Atomic writes require local file paths");
            }

            int fd = -1;
            string? temp_path = null;
            try {
                fd = operations.create_temp (directory, target.get_basename (), out temp_path);
                unowned uint8[] data = contents.get_data ();
                size_t offset = 0;
                while (offset < data.length) {
                    var written = operations.write (fd, data[offset:data.length]);
                    if (written <= 0) {
                        throw new GLib.IOError.FAILED ("Write made no progress");
                    }
                    offset += (size_t) written;
                }
                operations.fsync_file (fd);
                operations.close (fd);
                fd = -1;
                operations.rename (temp_path, destination);
                operations.fsync_directory (directory);
                temp_path = null;
            } catch (GLib.Error error) {
                if (fd >= 0) {
                    try {
                        operations.close (fd);
                    } catch (GLib.Error close_error) {
                    }
                }
                if (temp_path != null) {
                    operations.unlink (temp_path);
                }
                throw error;
            }
        }
    }
}
