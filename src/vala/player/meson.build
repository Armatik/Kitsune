kitsune_player_sources = files(
  'player-backend.vala',
)
if android
  kitsune_player_sources += files('android-player.vala')
else
  kitsune_player_sources += files('gst-player.vala')
endif
