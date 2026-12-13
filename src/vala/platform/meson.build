kitsune_platform_sources = files(
  'token-store.vala',
  'display-rotate.vala',
  'macos-media-keys.vala',
)

kitsune_platform_c_sources = files()
if host_machine.system() == 'darwin'
  kitsune_platform_c_sources += files('macos-media-bridge.c',
                                     'keychain-bridge.c')
endif

if host_machine.system() == 'linux'
  kitsune_platform_sources += files('secret-token-store.vala')
elif host_machine.system() == 'darwin'
  kitsune_platform_sources += files('keychain-token-store.vala')
endif
