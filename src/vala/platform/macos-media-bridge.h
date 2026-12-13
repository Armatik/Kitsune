/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef KITSUNE_MACOS_MEDIA_BRIDGE_H
#define KITSUNE_MACOS_MEDIA_BRIDGE_H

/* Objective-C bridge over MediaPlayer/MPRemoteCommandCenter and
 * MPNowPlayingInfoCenter, driven by plain C function-pointer callbacks
 * registered from the Vala side (Kitsune.MacOsMediaKeys).
 *
 * The bridge owns no Vala object: it stores the callback table handed to
 * kitsune_mediabridge_init and invokes it from MediaPlayer's private
 * dispatch queue. The Vala side re-dispatches onto the GLib main context
 * with the oracle's debounce rules, so the callbacks must be thread-safe
 * or hop contexts themselves (MacOsMediaKeys does the hop).
 *
 * All functions are safe to call on Linux too: they compile to no-ops when
 * KITSUNE_HAS_MEDIABRIDGE is not defined. */

typedef void (*KitsuneMediaCommandFn) (void *user_data);
typedef void (*KitsuneMediaSeekFn) (double position, void *user_data);

typedef struct {
    void *user_data;
    KitsuneMediaCommandFn on_play;
    KitsuneMediaCommandFn on_pause;
    KitsuneMediaCommandFn on_toggle;
    KitsuneMediaCommandFn on_next;
    KitsuneMediaCommandFn on_prev;
    KitsuneMediaSeekFn on_seek;
} KitsuneMediaCallbacks;

int kitsune_mediabridge_available (void);
void kitsune_mediabridge_init (const KitsuneMediaCallbacks *callbacks);
void kitsune_mediabridge_clear (void);
void kitsune_mediabridge_update (const char *title, const char *artist,
                                 const char *album, double duration_sec,
                                 double elapsed_sec, int is_playing,
                                 const char *artwork_path);
void kitsune_mediabridge_update_state (double elapsed_sec, bool is_playing);

#endif /* KITSUNE_MACOS_MEDIA_BRIDGE_H */

