project('kitsune',
  version: '1.0.0',
  meson_version: '>= 1.0.0',
  default_options: ['warning_level=2'],
)

i18n = import('i18n')
gnome = import('gnome')
python = import('python')

python_modules = get_option('vala').enabled() ? [] : ['gi', 'cairo', 'keyring']
py_installation = python.find_installation('python3', modules: python_modules)

APPLICATION_ID = 'net.armatik.Kitsune'

pkgdatadir = join_paths(get_option('prefix'), get_option('datadir'), 'kitsune')

conf = configuration_data()
conf.set('APPLICATION_ID', APPLICATION_ID)
conf.set('PYTHON', py_installation.full_path())
conf.set('VERSION', meson.project_version())
conf.set('PKGDATADIR', pkgdatadir)
conf.set('LOCALEDIR', join_paths(get_option('prefix'), get_option('localedir')))

if get_option('vala').enabled()
  add_languages('c', 'vala', native: false)
  # The macOS media bridge is Objective-C (.m); clang only compiles it when
  # the objc language is enabled, so register it on darwin explicitly.
  if host_machine.system() == 'darwin'
    add_languages('objc', native: false)
  endif
endif

subdir('src')
subdir('data')
subdir('po')
subdir('tests')

# update-desktop-database is Linux-only; skip the post-install step on
# platforms that don't ship it (macOS CI, BSDs without desktop-file-utils).
gnome.post_install(
  glib_compile_schemas: true,
  gtk_update_icon_cache: true,
  update_desktop_database: find_program('update-desktop-database', required: false).found(),
)
