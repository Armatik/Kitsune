vala_main = configure_file(
  input: 'main.vala',
  output: 'main.vala',
  configuration: conf,
)

vala_dependencies = [
  dependency('glib-2.0'),
  dependency('gobject-2.0'),
  dependency('gio-2.0'),
  dependency('gtk4'),
  dependency('libadwaita-1'),
]

kitsune_vala_lib_dependencies = vala_dependencies + [
  dependency('json-glib-1.0'),
  dependency('libsoup-3.0'),
]

if host_machine.system() == 'linux'
  kitsune_vala_lib_dependencies += dependency('libsecret-1')
endif

subdir('core')
subdir('api')
subdir('storage')
subdir('platform')

kitsune_vala_lib = static_library('kitsune-vala-lib',
  'application.vala',
  kitsune_core_sources,
  kitsune_api_sources,
  kitsune_storage_sources,
  kitsune_platform_sources,
  dependencies: kitsune_vala_lib_dependencies,
)

kitsune_vala_dep = declare_dependency(
  link_with: kitsune_vala_lib,
  dependencies: kitsune_vala_lib_dependencies,
  include_directories: include_directories('.'),
)

kitsune_vala = executable('kitsune-vala',
  vala_main,
  dependencies: kitsune_vala_dep,
  install: true,
)
