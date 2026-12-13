/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "macos-media-bridge.h"

#ifdef __APPLE__
#define KITSUNE_HAS_MEDIABRIDGE 1
#import <AppKit/AppKit.h>
#import <MediaPlayer/MediaPlayer.h>
#endif

#ifdef KITSUNE_HAS_MEDIABRIDGE

/* The callback table is copied on init and copied back out on clear, so the
 * Vala side may free/replace its copy as soon as init returns. Handlers run
 * on MediaPlayer's private dispatch queue and may overlap a main-thread
 * clear(), so the table and the trampoline pointer are guarded by a static
 * mutex plus an in-flight counter: a handler takes a reference before it
 * reads the table, clear() drops the table and waits for the counter to
 * drain, so the trampoline (user_data) can never be freed while a handler
 * is still between reading the table and calling into Vala. */
static GMutex mediabridge_lock;
static GCond mediabridge_drained;
static int mediabridge_inflight = 0;
static KitsuneMediaCallbacks mediabridge_callbacks;
static NSString *mediabridge_last_artwork_path = NULL;
static MPMediaItemArtwork *mediabridge_artwork = NULL;

static void
mediabridge_ref (void)
{
	mediabridge_inflight++;
}

static void
mediabridge_unref (void)
{
	g_mutex_lock (&mediabridge_lock);
	if (--mediabridge_inflight == 0) {
		g_cond_signal (&mediabridge_drained);
	}
	g_mutex_unlock (&mediabridge_lock);
}

/* Run fn with one reference held; the reference is dropped after fn
 * returns, which is what keeps clear() from freeing the trampoline while
 * fn is still between reading the callback table and calling into Vala. */
static void
mediabridge_with_ref (void (*fn) (void))
{
	g_mutex_lock (&mediabridge_lock);
	mediabridge_ref ();
	g_mutex_unlock (&mediabridge_lock);
	fn ();
	mediabridge_unref ();
}
load_artwork (NSString *path)
{
	if (path == nil || path.length == 0) {
		return nil;
	}
	NSImage *image = [[[NSImage alloc] initWithContentsOfFile: path] autorelease];
	if (image == nil) {
		return nil;
	}
	NSSize size = [image size];
	return [[[MPMediaItemArtwork alloc] initWithBoundsSize: size
	                                         requestHandler: ^NSImage * (NSSize bounds) {
		                                         return image;
	                                         }] autorelease];
}

static void
set_artwork_path (NSString *path)
{
	if (mediabridge_last_artwork_path != nil) {
		[mediabridge_last_artwork_path release];
		mediabridge_last_artwork_path = NULL;
	}
	if (mediabridge_artwork != nil) {
		[mediabridge_artwork release];
		mediabridge_artwork = NULL;
	}
	if (path != nil) {
		mediabridge_last_artwork_path = [path retain];
		mediabridge_artwork = [load_artwork (path) retain];
	}
}

int
kitsune_mediabridge_available (void)
{
	return 1;
}

void
kitsune_mediabridge_init (const KitsuneMediaCallbacks *callbacks)
{
	if (callbacks == NULL) {
		return;
	}
	g_mutex_init (&mediabridge_lock);
	g_cond_init (&mediabridge_drained);
	mediabridge_inflight = 0;
	g_mutex_lock (&mediabridge_lock);
	mediabridge_callbacks = *callbacks;
	g_mutex_unlock (&mediabridge_lock);
	if ([MPRemoteCommandCenter sharedCommandCenter] == nil) {
		return;
	}
	MPRemoteCommandCenter *cc = [MPRemoteCommandCenter sharedCommandCenter];

	[cc.playCommand addTargetWithHandler:
		^MPRemoteCommandHandlerStatus (MPEvent *event) {
			mediabridge_with_ref (^{
				if (mediabridge_callbacks.on_play != NULL) {
					mediabridge_callbacks.on_play (mediabridge_callbacks.user_data);
				}
			});
			return MPRemoteCommandHandlerStatusSuccess;
		}];
	[cc.pauseCommand addTargetWithHandler:
		^MPRemoteCommandHandlerStatus (MPEvent *event) {
			mediabridge_with_ref (^{
				if (mediabridge_callbacks.on_pause != NULL) {
					mediabridge_callbacks.on_pause (mediabridge_callbacks.user_data);
				}
			});
			return MPRemoteCommandHandlerStatusSuccess;
		}];
	[cc.togglePlayPauseCommand addTargetWithHandler:
		^MPRemoteCommandHandlerStatus (MPEvent *event) {
			mediabridge_with_ref (^{
				if (mediabridge_callbacks.on_toggle != NULL) {
					mediabridge_callbacks.on_toggle (mediabridge_callbacks.user_data);
				}
			});
			return MPRemoteCommandHandlerStatusSuccess;
		}];
	[cc.nextTrackCommand addTargetWithHandler:
		^MPRemoteCommandHandlerStatus (MPEvent *event) {
			mediabridge_with_ref (^{
				if (mediabridge_callbacks.on_next != NULL) {
					mediabridge_callbacks.on_next (mediabridge_callbacks.user_data);
				}
			});
			return MPRemoteCommandHandlerStatusSuccess;
		}];
	[cc.previousTrackCommand addTargetWithHandler:
		^MPRemoteCommandHandlerStatus (MPEvent *event) {
			mediabridge_with_ref (^{
				if (mediabridge_callbacks.on_prev != NULL) {
					mediabridge_callbacks.on_prev (mediabridge_callbacks.user_data);
				}
			});
			return MPRemoteCommandHandlerStatusSuccess;
		}];
	[cc.changePlaybackPositionCommand setEnabled: YES];
	[cc.changePlaybackPositionCommand addTargetWithHandler:
		^MPRemoteCommandHandlerStatus (MPEvent *event) {
			mediabridge_with_ref (^{
				if ([event isKindOfClass: [MPChangePlaybackPositionCommandEvent class]] &&
				    mediabridge_callbacks.on_seek != NULL) {
					mediabridge_callbacks.on_seek (
						((MPChangePlaybackPositionCommandEvent *) event).positionTime,
						mediabridge_callbacks.user_data);
				}
			});
			return MPRemoteCommandHandlerStatusSuccess;
		}];
}

void
kitsune_mediabridge_clear (void)
{
	@autoreleasepool {
		MPRemoteCommandCenter *cc = [MPRemoteCommandCenter sharedCommandCenter];
		if (cc != nil) {
			[cc.playCommand removeAllTargets];
			[cc.pauseCommand removeAllTargets];
			[cc.togglePlayPauseCommand removeAllTargets];
			[cc.nextTrackCommand removeAllTargets];
			[cc.previousTrackCommand removeAllTargets];
			[cc.changePlaybackPositionCommand removeAllTargets];
		}
		/* Drop the table, then wait for every handler that already took a
		 * reference to finish; the trampoline behind user_data stays valid
		 * until then. */
		g_mutex_lock (&mediabridge_lock);
		mediabridge_callbacks = (KitsuneMediaCallbacks) { NULL };
		while (mediabridge_inflight > 0) {
			g_cond_wait (&mediabridge_drained, &mediabridge_lock);
		}
		g_mutex_unlock (&mediabridge_lock);
		[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = nil;
		set_artwork_path (nil);
	}
}

void
kitsune_mediabridge_update (const char *title, const char *artist,
                            const char *album, double duration_sec,
                            double elapsed_sec, int is_playing,
                            const char *artwork_path)
{
	@autoreleasepool {
		g_mutex_lock (&mediabridge_lock);
		NSString *ns_title = title ? [NSString stringWithUTF8String: title] : @"";
		NSString *ns_artist = artist ? [NSString stringWithUTF8String: artist] : @"";
		NSString *ns_album = album ? [NSString stringWithUTF8String: album] : @"";

		/* Oracle parity: a NULL artwork path keeps the previous artwork
		 * instead of dropping it (PlayerView may pass a null poster). */
		if (artwork_path != NULL) {
			NSString *new_path = [NSString stringWithUTF8String: artwork_path];
			if (new_path != mediabridge_last_artwork_path &&
			    (mediabridge_last_artwork_path == nil ||
			     [new_path isEqualToString: mediabridge_last_artwork_path] == NO)) {
				set_artwork_path (new_path);
			}
		}

		NSMutableDictionary *info = [NSMutableDictionary dictionary];
		info[MPMediaItemPropertyTitle] = ns_title;
		info[MPMediaItemPropertyArtist] = ns_artist;
		info[MPMediaItemPropertyAlbumTitle] = ns_album;
		info[MPMediaItemPropertyPlaybackDuration] = @(duration_sec);
		info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(elapsed_sec);
		info[MPNowPlayingInfoPropertyPlaybackRate] = @(is_playing ? 1.0 : 0.0);
		if (mediabridge_artwork != nil) {
			info[MPMediaItemPropertyArtwork] = mediabridge_artwork;
		}
		[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = info;
		g_mutex_unlock (&mediabridge_lock);
	}
}

void
kitsune_mediabridge_update_state (double elapsed_sec, int is_playing)
{
	@autoreleasepool {
		g_mutex_lock (&mediabridge_lock);
		NSMutableDictionary *info =
			[[[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo mutableCopy]
				autorelease];
		if (info == nil) {
			g_mutex_unlock (&mediabridge_lock);
			return;
		}
		info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(elapsed_sec);
		info[MPNowPlayingInfoPropertyPlaybackRate] = @(is_playing ? 1.0 : 0.0);
		if (mediabridge_artwork != nil &&
		    info[MPMediaItemPropertyArtwork] == nil) {
			info[MPMediaItemPropertyArtwork] = mediabridge_artwork;
		}
		[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = info;
		g_mutex_unlock (&mediabridge_lock);
	}
}

#else /* !__APPLE__ */

int
kitsune_mediabridge_available (void)
{
	return 0;
}

void
kitsune_mediabridge_init (const KitsuneMediaCallbacks *callbacks)
{
	(void) callbacks;
}

void
kitsune_mediabridge_clear (void)
{
}

void
kitsune_mediabridge_update (const char *title, const char *artist,
                            const char *album, double duration_sec,
                            double elapsed_sec, int is_playing,
                            const char *artwork_path)
{
	(void) title; (void) artist; (void) album; (void) duration_sec;
	(void) elapsed_sec; (void) is_playing; (void) artwork_path;
}

void
kitsune_mediabridge_update_state (double elapsed_sec, int is_playing)
{
	(void) elapsed_sec; (void) is_playing;
}

#endif /* KITSUNE_HAS_MEDIABRIDGE */

