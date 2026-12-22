vala_main = configure_file(
  input: 'main.vala',
  output: 'main.vala',
  configuration: conf,
)

vala_application_profile = configure_file(
  input: 'application-profile.vala.in',
  output: 'application-profile.vala',
  configuration: conf,
)

vala_dependencies = [
  dependency('glib-2.0'),
  dependency('gobject-2.0'),
  dependency('gio-2.0'),
  dependency('gtk4'),
  dependency('libadwaita-1'),
  dependency('gdk-pixbuf-2.0'),
]

kitsune_vala_lib_dependencies = vala_dependencies + [
  meson.get_compiler('c').find_library('m'),
  dependency('json-glib-1.0'),
  dependency('gmodule-2.0'),
  dependency('libsoup-3.0'),
]
if android
  kitsune_vala_lib_dependencies += dependency('gioopenssl')
  kitsune_vala_lib_dependencies += declare_dependency(
    include_directories: include_directories('../../build-aux/android/player', '../../build-aux/android'),
  )
else
  kitsune_vala_lib_dependencies += dependency('gstreamer-1.0')
endif

if host_machine.system() == 'linux'
  kitsune_vala_lib_dependencies += dependency('libsecret-1', version: '>=0.19.0')
endif

kitsune_darwin_link_args = []
if host_machine.system() == 'darwin'
  kitsune_darwin_link_args = ['-framework', 'MediaPlayer',
    '-framework', 'AppKit', '-framework', 'Security']
endif

subdir('core')
subdir('api')
subdir('storage')
subdir('auth')
subdir('sync')
subdir('platform')
if android
  kitsune_platform_c_sources += files('../../build-aux/android/player/player.c', '../../build-aux/android/session-vault.c')
endif
subdir('ui')
subdir('player')

# Embed the shared Blueprint templates as a C resource
# object, so every native binary linking kitsune_vala_lib can load them.
# --manual-register drops the auto constructor: registration is explicit in
# ValaApplication.startup, and referencing its register function from
# application.vala is what pulls the object out of the static archive at link
# time.
kitsune_vala_resources = gnome.compile_resources(
  'kitsune-vala-resources',
  '../kitsune.gresource.xml',
  c_name: 'kitsune_vala_resources',
  source_dir: [
    meson.project_source_root() / 'src',
    meson.project_source_root() / 'data/icons/hicolor/scalable/actions',
  ],
  dependencies: [blueprints_ui, blueprints_widgets],
  extra_args: ['--manual-register'],
)

# The macOS media bridge is Objective-C (.m). The objc language is
# registered in the root meson.build (darwin only); the .m file is added to
# kitsune_platform_c_sources there and compiled by meson's objc compiler,
# so this shared c_args list stays plain C for the remaining sources.
kitsune_vala_c_args = ['-DGETTEXT_PACKAGE="kitsune"']

kitsune_vala_lib = static_library('kitsune-vala-lib',
  vala_application_profile,
  'application.vala',
  'window.vala',
  'ui/card-ambilight.vala',
  kitsune_vala_resources,
  kitsune_core_sources,
  kitsune_api_sources,
  kitsune_storage_sources,
  kitsune_auth_sources,
  kitsune_sync_sources,
  kitsune_platform_sources,
  kitsune_ui_sources,
  kitsune_ui_widget_sources,
  kitsune_player_sources,
  kitsune_platform_c_sources,
  c_args: kitsune_vala_c_args,
  link_args: kitsune_darwin_link_args,
  dependencies: kitsune_vala_lib_dependencies,
)

kitsune_vala_dep = declare_dependency(
  link_with: kitsune_vala_lib,
  link_args: kitsune_darwin_link_args,
  dependencies: kitsune_vala_lib_dependencies,
  include_directories: include_directories('.'),
)

exe_options = {}
if android
  exe_options = {
    'android_exe_type': 'application',
    'sources': files('../../build-aux/android/insets.c'),
  }
endif
kitsune_vala = executable('kitsune',
  vala_main,
  kwargs: exe_options,
  c_args: ['-DGETTEXT_PACKAGE="kitsune"'],
  dependencies: kitsune_vala_dep,
  install: true,
)
