project('kitsune',
  version: '2.0.0',
  meson_version: '>= 1.0.0',
  default_options: ['warning_level=2'],
)

i18n = import('i18n')
gnome = import('gnome')
python = import('python')
fs = import('fs')

py_installation = python.find_installation('python3')

development_profile = get_option('profile') == 'development'
APPLICATION_ID = development_profile ? 'net.armatik.Kitsune.Devel' : 'net.armatik.Kitsune'
STORAGE_PROFILE = development_profile ? 'kitsune-devel' : 'kitsune'
APPLICATION_PATH = development_profile ? '/net/armatik/Kitsune/Devel/' : '/net/armatik/Kitsune/'

pkgdatadir = join_paths(get_option('prefix'), get_option('datadir'), STORAGE_PROFILE)

conf = configuration_data()
conf.set('APPLICATION_ID', APPLICATION_ID)
conf.set('STORAGE_PROFILE', STORAGE_PROFILE)
conf.set('DEVELOPMENT', development_profile ? 'true' : 'false')
conf.set('APPLICATION_PATH', APPLICATION_PATH)
conf.set('VERSION', meson.project_version())
conf.set('PKGDATADIR', pkgdatadir)
conf.set('LOCALEDIR', join_paths(get_option('prefix'), get_option('localedir')))

add_languages('c', 'vala', native: false)
# The macOS media bridge is Objective-C (.m); clang only compiles it when
# the objc language is enabled, so register it on darwin explicitly.
if host_machine.system() == 'darwin'
  add_languages('objc', native: false)
endif

android = host_machine.system() == 'android'
if android
  subdir('build-aux/android')
endif
subdir('src')
subdir('data')
subdir('po')
if android
  subdir_done()
endif
subdir('tests')

# update-desktop-database is Linux-only; skip the post-install step on
# platforms that don't ship it (macOS CI, BSDs without desktop-file-utils).
gnome.post_install(
  glib_compile_schemas: true,
  gtk_update_icon_cache: true,
  update_desktop_database: find_program('update-desktop-database', required: false).found(),
)
