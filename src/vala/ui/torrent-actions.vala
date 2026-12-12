// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public interface MagnetLauncher : GLib.Object {
        public abstract async bool launch (string uri) throws GLib.Error;
    }

    public class GtkMagnetLauncher : Object, MagnetLauncher {
        public async bool launch (string uri) throws GLib.Error {
            yield new Gtk.UriLauncher (uri).launch (null, null);
            return true;
        }
    }

    public class TorrentActions : Object {
        private Gtk.Window? window;
        private MagnetLauncher launcher;

        public TorrentActions (Gtk.Window? window, MagnetLauncher? launcher = null) {
            this.window = window;
            this.launcher = launcher ?? new GtkMagnetLauncher ();
        }

        public static string? download_path (Torrent torrent) {
            return torrent.id > 0 ? "/anime/torrents/%d/file".printf (torrent.id) : null;
        }

        public static bool valid_magnet (string uri) {
            if (!uri.has_prefix ("magnet:") || uri.length <= "magnet:".length) {
                return false;
            }
            try {
                return GLib.Uri.parse (uri, GLib.UriFlags.NONE).get_scheme () == "magnet";
            } catch (GLib.Error error) {
                return false;
            }
        }

        public async bool launch_magnet (string uri) throws GLib.Error {
            if (!valid_magnet (uri)) {
                throw new GLib.IOError.INVALID_ARGUMENT ("Not a magnet URI");
            }
            try {
                var result = yield launcher.launch (uri);
                return result;
            } catch (GLib.Error error) {
                throw new GLib.IOError.FAILED ("Magnet launch failed: %s", error.message);
            }
        }

        public async bool download (Torrent torrent, ApiTransport transport,
                                     GLib.Cancellable? cancellable = null) throws GLib.Error {
            var path = download_path (torrent);
            if (path == null) {
                throw new GLib.IOError.INVALID_ARGUMENT ("Torrent has no download id");
            }
            GLib.File? destination = null;
            if (window != null) {
                var dialog = new Gtk.FileDialog ();
                dialog.initial_name = torrent.label;
                destination = yield dialog.save (window, cancellable);
            }
            if (destination == null) {
                return false;
            }
            yield transport.download_to_file (path, destination, cancellable);
            return true;
        }
    }
}