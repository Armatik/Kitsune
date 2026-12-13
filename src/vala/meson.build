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
  dependency('gdk-pixbuf-2.0'),
]

kitsune_vala_lib_dependencies = vala_dependencies + [
  meson.get_compiler('c').find_library('m'),
  dependency('json-glib-1.0'),
  dependency('libsoup-3.0'),
  dependency('gstreamer-1.0'),
]

if host_machine.system() == 'linux'
  kitsune_vala_lib_dependencies += dependency('libsecret-1')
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
subdir('ui')
subdir('player')

# Embed the same Blueprint templates the Python bundle uses as a C resource
# object, so every native binary linking kitsune_vala_lib can load them.
# --manual-register drops the auto constructor: registration is explicit in
# ValaApplication.startup, and referencing its register function from
# application.vala is what pulls the object out of the static archive at link
# time.
kitsune_vala_resources = gnome.compile_resources(
  'kitsune-vala-resources',
  '../kitsune.gresource.xml',
  c_name: 'kitsune_vala_resources',
  source_dir: [meson.project_source_root() / 'src'],
  dependencies: [blueprints_ui, blueprints_widgets],
  extra_args: ['--manual-register'],
)

# The macOS media bridge is Objective-C (.m) and is compiled by the objc
# language registered in the root meson.build; -x only pins the language
# for the few non-objc C sources that share this c_args list.
if host_machine.system() == 'darwin'
  kitsune_vala_c_args = ['-DGETTEXT_PACKAGE="kitsune"',
                         '-x', 'c']
else
  kitsune_vala_c_args = ['-DGETTEXT_PACKAGE="kitsune"']
endif

kitsune_vala_lib = static_library('kitsune-vala-lib',
  'application.vala',
  'window.vala',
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

kitsune_vala = executable('kitsune-vala',
  vala_main,
  c_args: ['-DGETTEXT_PACKAGE="kitsune"'],
  dependencies: kitsune_vala_dep,
  install: true,
)
