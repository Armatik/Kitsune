kitsune_platform_sources = files(
  'token-store.vala',
  'display-rotate.vala',
)

kitsune_platform_c_sources = files()
if host_machine.system() == 'linux'
  kitsune_platform_sources += files('secret-token-store.vala')
elif android
  kitsune_platform_sources += files('android-token-store.vala', 'android-runtime.vala')
elif host_machine.system() == 'darwin'
  kitsune_platform_sources += files('macos-media-keys.vala',
                                    'keychain-token-store.vala')
  kitsune_platform_c_sources += files('macos-media-bridge.m',
                                      'keychain-bridge.c')
endif
