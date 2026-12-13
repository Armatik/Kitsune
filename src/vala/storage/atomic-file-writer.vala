// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public class AtomicFileWriter : Object {
        private AtomicFileOperations operations;

        public AtomicFileWriter (AtomicFileOperations? operations = null) {
            this.operations = operations ?? new PosixAtomicFileOperations ();
        }

        private void fsync_directory (string directory) throws GLib.Error {
            while (true) {
                try {
                    operations.fsync_directory (directory);
                    return;
                } catch (AtomicFileError error) {
                    if (error.code != AtomicFileError.INTERRUPTED) {
                        throw error;
                    }
                }
            }
        }

        public void write_bytes (GLib.File target, GLib.Bytes contents) throws GLib.Error {
            var parent = target.get_parent ();
            if (parent == null) {
                throw new GLib.IOError.FAILED (_("Target has no parent directory"));
            }

            GLib.File[] missing_parents = {};
            var ancestor = parent;
            while (!ancestor.query_exists ()) {
                missing_parents += ancestor;
                var next = ancestor.get_parent ();
                if (next == null) {
                    throw new GLib.IOError.FAILED (_("Could not find an existing parent directory"));
                }
                ancestor = next;
            }
            if (missing_parents.length > 0) {
                parent.make_directory_with_parents ();
            }

            var directory = parent.get_path ();
            var destination = target.get_path ();
            if (directory == null || destination == null) {
                throw new GLib.IOError.FAILED (_("Atomic writes require local file paths"));
            }

            int fd = -1;
            string? temp_path = null;
            try {
                fd = operations.create_temp (directory, target.get_basename (), out temp_path);
                unowned uint8[] data = contents.get_data ();
                size_t offset = 0;
                while (offset < data.length) {
                    ssize_t written;
                    try {
                        written = operations.write (fd, data[offset:data.length]);
                    } catch (AtomicFileError error) {
                        if (error.code == AtomicFileError.INTERRUPTED) {
                            continue;
                        }
                        throw error;
                    }
                    if (written <= 0) {
                        throw new GLib.IOError.FAILED (_("Write made no progress"));
                    }
                    offset += (size_t) written;
                }

                while (true) {
                    try {
                        operations.fsync_file (fd);
                        break;
                    } catch (AtomicFileError error) {
                        if (error.code != AtomicFileError.INTERRUPTED) {
                            throw error;
                        }
                    }
                }

                var closing_fd = fd;
                fd = -1;
                operations.close (closing_fd);

                while (true) {
                    try {
                        operations.rename (temp_path, destination);
                        break;
                    } catch (AtomicFileError error) {
                        if (error.code != AtomicFileError.INTERRUPTED) {
                            throw error;
                        }
                    }
                }
                temp_path = null;

                fsync_directory (directory);
                for (int index = 1; index < missing_parents.length; index++) {
                    fsync_directory (missing_parents[index].get_path ());
                }
                if (missing_parents.length > 0) {
                    fsync_directory (ancestor.get_path ());
                }
            } catch (GLib.Error error) {
                if (fd >= 0) {
                    var closing_fd = fd;
                    fd = -1;
                    try {
                        operations.close (closing_fd);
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
