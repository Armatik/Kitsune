// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune.StoragePlatform {
    [CCode (cname = "errno", cheader_filename = "errno.h")]
    private extern static int errno;

    [CCode (cname = "strerror", cheader_filename = "string.h")]
    private extern static unowned string strerror (int error_number);

    [CCode (cname = "mkstemp", cheader_filename = "stdlib.h")]
    private extern static int mkstemp (string template);

    [CCode (cname = "write", cheader_filename = "unistd.h")]
    private extern static ssize_t write (int fd, void* buffer, size_t count);

    [CCode (cname = "fsync", cheader_filename = "unistd.h")]
    private extern static int fsync (int fd);

    [CCode (cname = "close", cheader_filename = "unistd.h")]
    private extern static int close (int fd);

    [CCode (cname = "rename", cheader_filename = "stdio.h")]
    private extern static int rename (string source, string destination);

    [CCode (cname = "open", cheader_filename = "fcntl.h")]
    private extern static int open (string path, int flags);

    [CCode (cname = "unlink", cheader_filename = "unistd.h")]
    private extern static int unlink (string path);

    [CCode (cname = "O_RDONLY", cheader_filename = "fcntl.h")]
    private extern const int READ_ONLY;

    [CCode (cname = "O_DIRECTORY", cheader_filename = "fcntl.h")]
    private extern const int DIRECTORY_ONLY;

    [CCode (cname = "EINTR", cheader_filename = "errno.h")]
    private extern const int INTERRUPTED;
}

namespace Kitsune {
    public errordomain AtomicFileError {
        INTERRUPTED
    }

    public interface AtomicFileOperations : Object {
        public abstract int create_temp (string directory, string basename,
                                         out string temp_path) throws GLib.Error;
        public abstract ssize_t write (int fd, uint8[] data) throws GLib.Error;
        public abstract void fsync_file (int fd) throws GLib.Error;
        public abstract void close (int fd) throws GLib.Error;
        public abstract void rename (string source, string destination) throws GLib.Error;
        public abstract void fsync_directory (string directory) throws GLib.Error;
        public abstract void unlink (string path);
    }

    public class PosixAtomicFileOperations : Object, AtomicFileOperations {
        private static GLib.Error error_for_errno (string operation, int error_number) {
            if (error_number == StoragePlatform.INTERRUPTED) {
                return new AtomicFileError.INTERRUPTED ("%s: interrupted", operation);
            }
            return new GLib.IOError.FAILED ("%s: %s", operation, StoragePlatform.strerror (error_number));
        }

        public int create_temp (string directory, string basename,
                                out string temp_path) throws GLib.Error {
            var template = GLib.Path.build_filename (directory, ".%s.XXXXXX".printf (basename));
            var fd = StoragePlatform.mkstemp (template);
            if (fd < 0) {
                throw error_for_errno ("mkstemp failed", StoragePlatform.errno);
            }
            temp_path = template;
            return fd;
        }

        public ssize_t write (int fd, uint8[] data) throws GLib.Error {
            var written = StoragePlatform.write (fd, data, data.length);
            if (written < 0) {
                throw error_for_errno ("write failed", StoragePlatform.errno);
            }
            return written;
        }

        public void fsync_file (int fd) throws GLib.Error {
            if (StoragePlatform.fsync (fd) != 0) {
                throw error_for_errno ("file fsync failed", StoragePlatform.errno);
            }
        }

        public void close (int fd) throws GLib.Error {
            if (StoragePlatform.close (fd) != 0) {
                throw error_for_errno ("close failed", StoragePlatform.errno);
            }
        }

        public void rename (string source, string destination) throws GLib.Error {
            if (StoragePlatform.rename (source, destination) != 0) {
                throw error_for_errno ("rename failed", StoragePlatform.errno);
            }
        }

        public void fsync_directory (string directory) throws GLib.Error {
            var fd = StoragePlatform.open (directory, StoragePlatform.READ_ONLY | StoragePlatform.DIRECTORY_ONLY);
            if (fd < 0) {
                throw error_for_errno ("opening directory for fsync failed", StoragePlatform.errno);
            }

            if (StoragePlatform.fsync (fd) != 0) {
                var error_number = StoragePlatform.errno;
                StoragePlatform.close (fd);
                throw error_for_errno ("directory fsync failed", error_number);
            }
            if (StoragePlatform.close (fd) != 0) {
                throw error_for_errno ("closing directory after fsync failed", StoragePlatform.errno);
            }
        }

        public void unlink (string path) {
            StoragePlatform.unlink (path);
        }
    }
}
