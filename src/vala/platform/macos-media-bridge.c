/* SPDX-License-Identifier: GPL-3.0-or-later */
#include "macos-media-bridge.h"

#ifdef __APPLE__
#define KITSUNE_HAS_MEDIABRIDGE 1
#import <AppKit/AppKit.h>
#import <MediaPlayer/MediaPlayer.h>
#endif

#ifdef KITSUNE_HAS_MEDIABRIDGE

/* The bridge calls back into the Vala-side Kitsune.MacOsMediaKeys instance.
 * Vala generates an Objective-C class named KitsuneMacOsMediaKeys whose
 * dispatch methods are exposed with these selectors (see [CCode] attributes
 * in macos-media-keys.vala). The instance is retained for the lifetime of
 * the registration; clear() releases it. */

static id <NSObject> mediabridge_keys = NULL;
static BOOL mediabridge_targets_added = NO;
static NSString *mediabridge_last_artwork_path = NULL;
static MPMediaItemArtwork *mediabridge_artwork = NULL;

static MPMediaItemArtwork *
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
	if (path != nil) {
		mediabridge_last_artwork_path = [path retain];
	}
	mediabridge_artwork = load_artwork (path);
}

bool
kitsune_mediabridge_available (void)
{
	return true;
}

void
kitsune_mediabridge_init (void *media_keys)
{
	mediabridge_keys = (id <NSObject>) media_keys;
	if (mediabridge_targets_added) {
		return;
	}
	MPRemoteCommandCenter *cc = [MPRemoteCommandCenter sharedCommandCenter];

	[cc.playCommand addTargetWithHandler:
		^MPRemoteCommandHandlerStatus (MPEvent *event) {
			[mediabridge_keys dispatchPlayPause: YES];
			return MPRemoteCommandHandlerStatusSuccess;
		}];
	[cc.pauseCommand addTargetWithHandler:
		^MPRemoteCommandHandlerStatus (MPEvent *event) {
			[mediabridge_keys dispatchPlayPause: NO];
			return MPRemoteCommandHandlerStatusSuccess;
		}];
	[cc.togglePlayPauseCommand addTargetWithHandler:
		^MPRemoteCommandHandlerStatus (MPEvent *event) {
			[mediabridge_keys dispatchToggle];
			return MPRemoteCommandHandlerStatusSuccess;
		}];
	[cc.nextTrackCommand addTargetWithHandler:
		^MPRemoteCommandHandlerStatus (MPEvent *event) {
			[mediabridge_keys dispatchNext];
			return MPRemoteCommandHandlerStatusSuccess;
		}];
	[cc.previousTrackCommand addTargetWithHandler:
		^MPRemoteCommandHandlerStatus (MPEvent *event) {
			[mediabridge_keys dispatchPrevious];
			return MPRemoteCommandHandlerStatusSuccess;
		}];
	[cc.changePlaybackPositionCommand setEnabled: YES];
	[cc.changePlaybackPositionCommand addTargetWithHandler:
		^MPRemoteCommandHandlerStatus (MPEvent *event) {
			if ([event isKindOfClass: [MPChangePlaybackPositionCommandEvent class]]) {
				[mediabridge_keys dispatchSeek:
					((MPChangePlaybackPositionCommandEvent *) event).positionTime];
			}
			return MPRemoteCommandHandlerStatusSuccess;
		}];
	mediabridge_targets_added = YES;
}

void
kitsune_mediabridge_clear (void)
{
	MPRemoteCommandCenter *cc = [MPRemoteCommandCenter sharedCommandCenter];
	[cc.playCommand removeAllTargets];
	[cc.pauseCommand removeAllTargets];
	[cc.togglePlayPauseCommand removeAllTargets];
	[cc.nextTrackCommand removeAllTargets];
	[cc.previousTrackCommand removeAllTargets];
	[cc.changePlaybackPositionCommand removeAllTargets];
	mediabridge_targets_added = NO;
	mediabridge_keys = NULL;
	[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = nil;
	set_artwork_path (nil);
}

void
kitsune_mediabridge_update (const char *title, const char *artist,
                            const char *album, double duration_sec,
                            double elapsed_sec, bool is_playing,
                            const char *artwork_path)
{
	NSString *ns_title = title ? [NSString stringWithUTF8String: title] : @"";
	NSString *ns_artist = artist ? [NSString stringWithUTF8String: artist] : @"";
	NSString *ns_album = album ? [NSString stringWithUTF8String: album] : @"";

	NSString *new_path =
		artwork_path ? [NSString stringWithUTF8String: artwork_path] : nil;
	if (new_path != mediabridge_last_artwork_path &&
	    (new_path == nil ||
	     [new_path isEqualToString: mediabridge_last_artwork_path] == NO)) {
		set_artwork_path (new_path);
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
}

void
kitsune_mediabridge_update_state (double elapsed_sec, bool is_playing)
{
	NSMutableDictionary *info =
		[[[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo mutableCopy]
			autorelease];
	if (info == nil) {
		return;
	}
	info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = @(elapsed_sec);
	info[MPNowPlayingInfoPropertyPlaybackRate] = @(is_playing ? 1.0 : 0.0);
	if (mediabridge_artwork != nil &&
	    info[MPMediaItemPropertyArtwork] == nil) {
		info[MPMediaItemPropertyArtwork] = mediabridge_artwork;
	}
	[MPNowPlayingInfoCenter defaultCenter].nowPlayingInfo = info;
}

#else /* !__APPLE__ */

bool
kitsune_mediabridge_available (void)
{
	return false;
}

void
kitsune_mediabridge_init (void *media_keys)
{
	(void) media_keys;
}

void
kitsune_mediabridge_clear (void)
{
}

void
kitsune_mediabridge_update (const char *title, const char *artist,
                            const char *album, double duration_sec,
                            double elapsed_sec, bool is_playing,
                            const char *artwork_path)
{
	(void) title; (void) artist; (void) album; (void) duration_sec;
	(void) elapsed_sec; (void) is_playing; (void) artwork_path;
}

void
kitsune_mediabridge_update_state (double elapsed_sec, bool is_playing)
{
	(void) elapsed_sec; (void) is_playing;
}

#endif /* KITSUNE_HAS_MEDIABRIDGE */