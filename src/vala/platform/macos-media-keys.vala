// SPDX-License-Identifier: GPL-3.0-or-later

/* Native port of src/kitsune/player/macos_media_keys.py (oracle 1.0.0):
 * MPRemoteCommandCenter handlers (play/pause/toggle/next/previous/seek) and
 * MPNowPlayingInfoCenter metadata updates for PlayerView integration.
 *
 * macOS only: on every other platform the class exists but every method is
 * a no-op and `available` is false, so call sites need no #if guards.
 *
 * The MediaPlayer/AppKit surface is reached through the Objective-C bridge
 * in macos-media-bridge.{h,c}. The bridge holds a plain C callback table
 * (KitsuneMediaCallbacks) copied at init; it never touches a Vala object.
 * Command events arrive on MediaPlayer's private queue and are forwarded
 * straight into the static trampoline below, which re-dispatches onto the
 * GLib main context (GLib.Idle) exactly like the Python oracle. Toggle gets
 * a 300 ms debounce, play/pause a 100 ms one; the debounce clocks live only
 * in the main context (read/written inside the idle closure), so there is
 * no cross-thread state.
 */

[CCode (cheader_filename = "macos-media-bridge.h")]
namespace Kitsune.MacOsMediaBridge {
    [CCode (cname = "KitsuneMediaCommandFn")]
    public delegate void CommandFn (void *user_data);

    [CCode (cname = "KitsuneMediaSeekFn")]
    public delegate void SeekFn (double position, void *user_data);

    [CCode (cname = "KitsuneMediaCallbacks")]
    [Compact]
    public struct Callbacks {
        public void *user_data;
        public void *on_play;
        public void *on_pause;
        public void *on_toggle;
        public void *on_next;
        public void *on_prev;
        public void *on_seek;
    }

    [CCode (cname = "kitsune_mediabridge_available")]
    public static extern int available ();

    [CCode (cname = "kitsune_mediabridge_init")]
    public static extern void init (Callbacks *callbacks);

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

    /* Per-instance trampoline state owned by one MacOsMediaKeys. The bridge
     * keeps only the user_data pointer, so this struct must outlive the
     * registration (it is freed in clear()). */
    [CCode (cname = "KitsuneMediaTrampoline")]
    [Compact]
    public class Trampoline {
        /* Weak so the closure never keeps a freed owner alive; guarded by
         * the trampoline mutex against the main-thread clear(). */
        public weak MacOsMediaKeys? owner;
        public Mutex mutex = Mutex ();
        /* Ids of queued idle sources, removed on clear(). */
        public GLib.Source[] pending = {};
        public int pending_count = 0;
    }

    public class MacOsMediaKeys : Object {
        /* Debounce windows in microseconds, matching GLib.get_monotonic_time
         * units exactly (oracle: 0.3 s toggle, 0.1 s play/pause). */
        private const uint64 TOGGLE_DEBOUNCE_US = 300000;
        private const uint64 PLAY_PAUSE_DEBOUNCE_US = 100000;

        private Trampoline? trampoline = null;
        private bool initialized = false;

        private MediaKeysCommandCallback? on_play = null;
        private MediaKeysCommandCallback? on_pause = null;
        private MediaKeysCommandCallback? on_toggle = null;
        private MediaKeysCommandCallback? on_next = null;
        private MediaKeysCommandCallback? on_prev = null;
        private MediaKeysSeekCallback? on_seek = null;

        /* Debounce clocks, microseconds; touched only from the main context
         * (inside the idle closures), so no cross-thread state. */
        private uint64 last_toggle = 0;
        private uint64 last_play_pause = 0;

        /* True when the native MediaPlayer layer exists (macOS). Linux
         * builds keep this false forever. */
        public bool available { get; private set; default = false; }

        public MacOsMediaKeys () {
            available = MacOsMediaBridge.available () != 0;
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
            clear_trampoline ();
            trampoline = new Trampoline ();
            trampoline.owner = this;
            this.on_play = (owned) on_play;
            this.on_pause = (owned) on_pause;
            this.on_toggle = (owned) on_toggle;
            this.on_next = (owned) on_next;
            this.on_prev = (owned) on_prev;
            this.on_seek = (owned) on_seek;
            var cb = MacOsMediaBridge.Callbacks ();
            cb.user_data = trampoline;
            cb.on_play = (void *) on_trampoline_play;
            cb.on_pause = (void *) on_trampoline_pause;
            cb.on_toggle = (void *) on_trampoline_toggle;
            cb.on_next = (void *) on_trampoline_next;
            cb.on_prev = (void *) on_trampoline_prev;
            cb.on_seek = (void *) on_trampoline_seek;
            MacOsMediaBridge.init (&cb);
            initialized = true;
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

        /* Clear Now Playing info and remove command targets. Safe to call
         * when never initialized. */
        public void clear () {
            if (!available) {
                return;
            }
            MacOsMediaBridge.clear ();
            clear_trampoline ();
            on_play = null;
            on_pause = null;
            on_toggle = null;
            on_next = null;
            on_prev = null;
            on_seek = null;
            initialized = false;
        }

        private void clear_trampoline () {
            if (trampoline == null) {
                return;
            }
            unowned var t = trampoline;
            trampoline = null;
            t.mutex.lock ();
            t.owner = null;
            for (int i = 0; i < t.pending_count; i++) {
                t.pending[i].destroy ();
            }
            t.pending = {};
            t.pending_count = 0;
            t.mutex.unlock ();
        }

        /* Queue an idle closure bound to the trampoline; the closure checks
         * the weak owner under the mutex, so a concurrent clear() can only
         * make it a no-op, never use freed memory. */
        private static void queue_idle (Trampoline t, owned GLib.SourceFunc func) {
            t.mutex.lock ();
            var source = new GLib.IdleSource ();
            source.set_callback ((owned) func);
            source.attach (null);
            if (t.pending == null) {
                t.pending = new GLib.Source[8];
            } else if (t.pending_count == t.pending.length) {
                var grown = new GLib.Source[t.pending.length * 2];
                for (int i = 0; i < t.pending_count; i++) {
                    grown[i] = t.pending[i];
                }
                t.pending = grown;
            }
            t.pending[t.pending_count++] = source;
            t.mutex.unlock ();
        }

        /* Static trampolines: invoked by the bridge on MediaPlayer's queue,
         * they hop onto the GLib main context. The debounce decision is
         * made inside the idle closure so its state lives only in the main
         * context. */

        private static void on_trampoline_play (void *u) {
            dispatch_play_pause ((Trampoline) u, true);
        }

        private static void on_trampoline_pause (void *u) {
            dispatch_play_pause ((Trampoline) u, false);
        }

        private static void on_trampoline_toggle (void *u) {
            dispatch_toggle ((Trampoline) u);
        }

        private static void on_trampoline_next (void *u) {
            dispatch_simple ((Trampoline) u, true);
        }

        private static void on_trampoline_prev (void *u) {
            dispatch_simple ((Trampoline) u, false);
        }

        private static void on_trampoline_seek (double pos, void *u) {
            dispatch_seek ((Trampoline) u, pos);
        }

        private static void dispatch_play_pause (Trampoline t, bool is_play) {
            if (t == null) {
                return;
            }
            queue_idle (t, () => {
                t.mutex.lock ();
                var owner = t.owner;
                if (owner == null) {
                    t.mutex.unlock ();
                    return false;
                }
                var now = GLib.get_monotonic_time ();
                if (now - owner.last_play_pause < PLAY_PAUSE_DEBOUNCE_US) {
                    t.mutex.unlock ();
                    return false;
                }
                owner.last_play_pause = now;
                if (is_play) {
                    if (owner.on_play != null) {
                        owner.on_play ();
                    }
                } else if (owner.on_pause != null) {
                    owner.on_pause ();
                }
                return false;
            });
        }

        private static void dispatch_toggle (Trampoline t) {
            if (t == null) {
                return;
            }
            queue_idle (t, () => {
                t.mutex.lock ();
                var owner = t.owner;
                if (owner == null) {
                    t.mutex.unlock ();
                    return false;
                }
                var now = GLib.get_monotonic_time ();
                if (now - owner.last_toggle < TOGGLE_DEBOUNCE_US) {
                    t.mutex.unlock ();
                    return false;
                }
                owner.last_toggle = now;
                if (owner.on_toggle != null) {
                    owner.on_toggle ();
                }
                return false;
            });
        }

        private static void dispatch_simple (Trampoline t, bool is_next) {
            if (t == null) {
                return;
            }
            queue_idle (t, () => {
                t.mutex.lock ();
                var owner = t.owner;
                if (owner == null) {
                    t.mutex.unlock ();
                    return false;
                }
                if (is_next) {
                    if (owner.on_next != null) {
                        owner.on_next ();
                    }
                } else if (owner.on_prev != null) {
                    owner.on_prev ();
                }
                return false;
            });
        }

        private static void dispatch_seek (Trampoline t, double position) {
            if (t == null || t.owner == null) {
                return;
            }
            var owner = t.owner;
            GLib.Idle.add (() => {
                if (owner == null) {
                    return false;
                }
                if (owner.on_seek != null) {
                    owner.on_seek (position);
                }
                return false;
            });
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

