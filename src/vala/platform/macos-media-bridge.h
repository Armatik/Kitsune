/* SPDX-License-Identifier: GPL-3.0-or-later */
#ifndef KITSUNE_MACOS_MEDIA_BRIDGE_H
#define KITSUNE_MACOS_MEDIA_BRIDGE_H

#include <stdbool.h>

/* Objective-C bridge over MediaPlayer/MPRemoteCommandCenter and
 * MPNowPlayingInfoCenter. All functions are safe to call on Linux too:
 * they compile to no-ops when KITSUNE_HAS_MEDIABRIDGE is not defined.
 *
 * The bridge keeps strong references to the Vala-side MacOsMediaKeys and
 * forwards command events to it; the Vala class re-dispatches onto the GLib
 * main context with the oracle's debounce rules.
 *
 * init() receives the Kitsune.MacOsMediaKeys instance (as a void*) and keeps
 * it for the lifetime of the registration; the Vala side must therefore out
 * live the bridge (it is owned by the PlayerView, which owns the bridge). */

bool kitsune_mediabridge_available (void);
void kitsune_mediabridge_init (void *media_keys);
void kitsune_mediabridge_clear (void);
void kitsune_mediabridge_update (const char *title, const char *artist,
                                 const char *album, double duration_sec,
                                 double elapsed_sec, bool is_playing,
                                 const char *artwork_path);
void kitsune_mediabridge_update_state (double elapsed_sec, bool is_playing);

#endif /* KITSUNE_MACOS_MEDIA_BRIDGE_H */