// SPDX-License-Identifier: GPL-3.0-or-later

/* Native port of src/kitsune/player/macos_media_keys.py (oracle 1.0.0):
 * MPRemoteCommandCenter handlers (play/pause/toggle/next/previous/seek) and
 * MPNowPlayingInfoCenter metadata updates for PlayerView integration.
 *
 * macOS only: on every other platform the class exists but every method is
 * a no-op and `available` is false, so call sites need no #if guards.
 *
 * Callbacks from MPRemoteCommandCenter arrive on a private queue; they are
 * re-dispatched onto the GLib main context (GLib.Idle) exactly like the
 * Python oracle. Toggle gets a 300 ms debounce, play/pause a 100 ms one.
 *
 * The MediaPlayer/AppKit surface is reached through the Objective-C bridge
 * in macos-media-bridge.{h,c}; this file keeps the Vala-side state
 * (callbacks, debounce clocks) that the oracle kept module globals. The
 * bridge calls the dispatch_* methods below through the generated
 * KitsuneMacOsMediaKeys Objective-C class.
 */

[CCode (cheader_filename = "macos-media-bridge.h")]
namespace Kitsune.MacOsMediaBridge {
    [CCode (cname = "kitsune_mediabridge_available")]
    public static extern bool available ();

    [CCode (cname = "kitsune_mediabridge_init")]
    public static extern void init (void *media_keys);

    [CCode (cname = "kitsune_mediabridge_clear")]
    public static extern void clear ();

    [CCode (cname = "kitsune_mediabridge_update")]
    public static extern void update (string title, string artist, string album,
                               double duration_sec, double elapsed_sec,
                               bool is_playing, string? artwork_path);

    [CCode (cname = "kitsune_mediabridge_update_state")]
    public static extern void update_state (double elapsed_sec, bool is_playing);
}

namespace Kitsune {
    public delegate void MediaKeysCommandCallback ();
    public delegate void MediaKeysSeekCallback (double position);

    [CCode (obj_class_name = "KitsuneMacOsMediaKeys")]
    public class MacOsMediaKeys : Object {
        private const uint64 TOGGLE_DEBOUNCE = 300000;
        private const uint64 PLAY_PAUSE_DEBOUNCE = 100000;

        private MediaKeysCommandCallback? on_play = null;
        private MediaKeysCommandCallback? on_pause = null;
        private MediaKeysCommandCallback? on_toggle = null;
        private MediaKeysCommandCallback? on_next = null;
        private MediaKeysCommandCallback? on_prev = null;
        private MediaKeysSeekCallback? on_seek = null;

        private uint64 last_toggle = 0;
        private uint64 last_play_pause = 0;
        private bool initialized = false;

        /* True when the native MediaPlayer layer exists (macOS). Linux
         * builds keep this false forever. */
        public bool available { get; private set; default = false; }

        public MacOsMediaKeys () {
            available = MacOsMediaBridge.available ();
        }

        /* Register command handlers. Must be called from the main thread
         * (PlayerView does this in its constructor, like the Python side). */
        public void init (owned MediaKeysCommandCallback on_play,
                          owned MediaKeysCommandCallback on_pause,
                          owned MediaKeysCommandCallback on_toggle,
                          owned MediaKeysCommandCallback on_next,
                          owned MediaKeysCommandCallback on_prev,
                          owned MediaKeysSeekCallback on_seek) {
            if (!available) {
                return;
            }
            this.on_play = (owned) on_play;
            this.on_pause = (owned) on_pause;
            this.on_toggle = (owned) on_toggle;
            this.on_next = (owned) on_next;
            this.on_prev = (owned) on_prev;
            this.on_seek = (owned) on_seek;
            if (!initialized) {
                MacOsMediaBridge.init (this);
                initialized = true;
            }
        }

        /* Push full track metadata (title/artist/album/duration/elapsed/
         * rate/artwork) to MPNowPlayingInfoCenter. */
        public void update (string? title, string? artist, string? album,
                            double duration_sec, double elapsed_sec,
                            bool is_playing, string? artwork_url) {
            if (!available) {
                return;
            }
            var path = artwork_url == null ? null : thumbnail_path (artwork_url);
            MacOsMediaBridge.update (title ?? "", artist ?? "", album ?? "",
                                     duration_sec, elapsed_sec, is_playing,
                                     path);
        }

        /* Lightweight elapsed/rate refresh; re-attaches artwork if macOS
         * dropped it from the current info dict. */
        public void update_state (double elapsed_sec, bool is_playing) {
            if (!available) {
                return;
            }
            MacOsMediaBridge.update_state (elapsed_sec, is_playing);
        }

        /* Clear Now Playing info and remove command targets. */
        public void clear () {
            if (!available) {
                return;
            }
            MacOsMediaBridge.clear ();
            initialized = false;
            on_play = null;
            on_pause = null;
            on_toggle = null;
            on_next = null;
            on_prev = null;
            on_seek = null;
        }

        /* The C bridge invokes these from its dispatch queue; they hop onto
         * the GLib main context with the oracle's debounce rules. */

        [CCode (cname = "dispatchPlayPause:")]
        internal void dispatch_play_pause (bool is_play) {
            var now = GLib.get_monotonic_time ();
            if (now - last_play_pause < (uint64) (PLAY_PAUSE_DEBOUNCE * 1e6)) {
                return;
            }
            last_play_pause = now;
            var handler = is_play ? on_play : on_pause;
            if (handler != null) {
                GLib.Idle.add (() => {
                    handler ();
                    return false;
                });
            }
        }

        [CCode (cname = "dispatchToggle")]
        internal void dispatch_toggle () {
            var now = GLib.get_monotonic_time ();
            if (now - last_toggle < (uint64) (TOGGLE_DEBOUNCE * 1e6)) {
                return;
            }
            last_toggle = now;
            var handler = on_toggle;
            if (handler != null) {
                GLib.Idle.add (() => {
                    handler ();
                    return false;
                });
            }
        }

        [CCode (cname = "dispatchNext")]
        internal void dispatch_next () {
            var handler = on_next;
            if (handler != null) {
                GLib.Idle.add (() => {
                    handler ();
                    return false;
                });
            }
        }

        [CCode (cname = "dispatchPrevious")]
        internal void dispatch_previous () {
            var handler = on_prev;
            if (handler != null) {
                GLib.Idle.add (() => {
                    handler ();
                    return false;
                });
            }
        }

        [CCode (cname = "dispatchSeek:")]
        internal void dispatch_seek (double position) {
            var handler = on_seek;
            if (handler != null) {
                GLib.Idle.add (() => {
                    handler (position);
                    return false;
                });
            }
        }

        /* ~/.cache/kitsune/thumbnails/<sha256(url)[:16]>_square.png, the
         * pre-generated square thumbnail the Python side writes. */
        private static string? thumbnail_path (string url) {
            var hasher = new GLib.Checksum (GLib.ChecksumType.SHA256);
            hasher.update (url.data, url.length);
            var hash = hasher.get_string ();
            var home = GLib.Environment.get_home_dir ();
            return Path.build_filename (home, ".cache", "kitsune",
                                        "thumbnails",
                                        "%s_square.png".printf (hash.substring (0, 16)));
        }
    }
}