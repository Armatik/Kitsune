# The target libraries are Meson subprojects without host introspection files.
add_project_arguments(
  '--define=ANDROID', '--vapidir=' + meson.project_source_root() / 'vapi',
  '--pkg=gtk4', '--pkg=libadwaita-1', '--pkg=libsoup-3.0',
  '--pkg=json-glib-1.0', '--pkg=gdk-pixbuf-2.0', '--pkg=gio-2.0', '--pkg=gmodule-2.0',
  language: 'vala',
)
ssl_dir = meson.project_source_root() / 'openssl'
ssl_dep = declare_dependency(
  include_directories: include_directories('../../openssl/include'),
  link_args: [ssl_dir / 'libssl.a', ssl_dir / 'libcrypto.a'],
  version: '3.5.10',
)
meson.override_dependency('openssl', ssl_dep)
