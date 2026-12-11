kitsune_platform_sources = files(
  'token-store.vala',
  'display-rotate.vala',
)

if host_machine.system() == 'linux'
  kitsune_platform_sources += files('secret-token-store.vala')
endif
