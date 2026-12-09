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

kitsune_vala = executable('kitsune-vala',
  vala_main,
  'application.vala',
  dependencies: vala_dependencies,
  install: true,
)
