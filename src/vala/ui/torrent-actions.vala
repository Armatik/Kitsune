// SPDX-License-Identifier: GPL-3.0-or-later

namespace Kitsune {
    public interface MagnetLauncher : GLib.Object {
        public abstract bool launch (string uri);
    }

    public class GtkMagnetLauncher : Object, MagnetLauncher {
        public bool launch (string uri) {
            try {
                new Gtk.UriLauncher (uri).launch.begin (null, null, null);
            } catch (GLib.Error error) {
                return false;
            }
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

        public bool launch_magnet (string uri) {
            return valid_magnet (uri) && launcher.launch (uri);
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