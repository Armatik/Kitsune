vala_test_env = environment()
vala_test_env.set('KITSUNE_TEST_APPLICATION_ID', APPLICATION_ID)
vala_test_env.set('KITSUNE_TEST_STORAGE_PROFILE', STORAGE_PROFILE)
vala_test_env.set('KITSUNE_CONTRACT_FIXTURES',
  meson.project_source_root() / 'tests' / 'fixtures' / 'contract')
vala_test_env.set('KITSUNE_TEST_MEDIA_DIR',
  meson.project_source_root() / 'tests' / 'fixtures' / 'media')

vala_test_schemas = custom_target('vala-test-schemas',
  input: application_schema,
  output: 'gschemas.compiled',
  command: [find_program('sh'), '-c',
    'cp "$1" "$2/" && glib-compile-schemas "$2"', 'sh', '@INPUT@', '@OUTDIR@'],
)

vala_test_env.set('GSETTINGS_SCHEMA_DIR', fs.parent(vala_test_schemas.full_path()))
vala_test_env.set('GSETTINGS_BACKEND', 'memory')
vala_test_env.set('LC_ALL', 'C')
vala_test_env.set('LANGUAGE', 'C')

vala_application_profile_test_source = configure_file(
  input: 'test_application_profile.vala.in',
  output: 'test_application_profile.vala',
  configuration: conf,
)

vala_application_profile_tests = executable('vala-application-profile-tests',
  vala_application_profile,
  vala_application_profile_test_source,
  dependencies: dependency('glib-2.0'),
)

test('vala_application_profile', vala_application_profile_tests)

subdir('storage')
subdir('auth')
subdir('sync')
subdir('platform')
subdir('api')
subdir('ui')
subdir('player')

vala_contract_driver = executable('vala-contract-driver',
  'contract_driver.vala',
  'api_test_server.vala',
  dependencies: kitsune_vala_dep,
)

vala_rollback_env = environment()
vala_rollback_env.set('KITSUNE_TEST_APPLICATION_ID', APPLICATION_ID)
vala_rollback_env.set('KITSUNE_TEST_STORAGE_PROFILE', STORAGE_PROFILE)
vala_rollback_env.set('KITSUNE_VALA_CONTRACT_DRIVER', vala_contract_driver.full_path())
vala_rollback_env.set('KITSUNE_CONTRACT_FIXTURES',
  meson.project_source_root() / 'tests' / 'fixtures' / 'contract')
vala_rollback_env.set('LC_ALL', 'C')
vala_rollback_env.set('LANGUAGE', 'C')

test('vala_rollback', py_installation,
  suite: 'rollback',
  args: ['-m', 'pytest', '--noconftest', meson.project_source_root() / 'tests' / 'test_vala_rollback.py', '-v'],
  env: vala_rollback_env,
  is_parallel: false,
  timeout: 60,
)

vala_rollback_library_env = environment()
vala_rollback_library_env.set('KITSUNE_TEST_APPLICATION_ID', APPLICATION_ID)
vala_rollback_library_env.set('KITSUNE_TEST_STORAGE_PROFILE', STORAGE_PROFILE)
vala_rollback_library_env.set('KITSUNE_VALA_CONTRACT_DRIVER', vala_contract_driver.full_path())
vala_rollback_library_env.set('GSETTINGS_SCHEMA_DIR', fs.parent(vala_test_schemas.full_path()))
vala_rollback_library_env.set('KITSUNE_GSETTINGS_SCHEMA_DIR', fs.parent(vala_test_schemas.full_path()))
vala_rollback_library_env.set('GSETTINGS_BACKEND', 'keyfile')
vala_rollback_library_env.set('LC_ALL', 'C')
vala_rollback_library_env.set('LANGUAGE', 'C')

test('vala_rollback_library', py_installation,
  suite: 'rollback',
  args: ['-m', 'pytest', '--noconftest', meson.project_source_root() / 'tests' / 'test_vala_rollback_library.py', '-v'],
  env: vala_rollback_library_env,
  depends: vala_test_schemas,
  is_parallel: false,
  timeout: 120,
)

test('vala_rollback_sync', py_installation,
  suite: 'rollback',
  args: ['-m', 'pytest', '--noconftest', meson.project_source_root() / 'tests' / 'test_vala_rollback_sync.py', '-v'],
  env: vala_rollback_env,
  is_parallel: false,
  timeout: 120,
)

test('vala_rollback_player', py_installation,
  suite: 'rollback',
  args: ['-m', 'pytest', '--noconftest', meson.project_source_root() / 'tests' / 'test_vala_rollback_player.py', '-v'],
  env: vala_rollback_env,
  is_parallel: false,
  timeout: 120,
)

vala_native_library_smoke = executable('vala-native-library-smoke',
  'test_native_library_smoke.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_native_library_smoke', vala_native_library_smoke,
  env: vala_test_env,
)

vala_core_model_tests = executable('vala-core-model-tests',
  'test_core_models.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_core_models', vala_core_model_tests,
  env: vala_test_env,
)

vala_media_url_tests = executable('vala-media-url-tests',
  'test_media_url.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_media_url', vala_media_url_tests,
  env: vala_test_env,
)

vala_comments_tests = executable('vala-comments-tests',
  'test_comments.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_comments', vala_comments_tests,
  env: vala_test_env,
  timeout: 60,
)

vala_watching_counts_tests = executable('vala-watching-counts-tests',
  'test_watching_counts.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_watching_counts', vala_watching_counts_tests,
  env: vala_test_env,
)

search_store_test_utils = configure_file(
  input: 'storage/store-test-utils.vala',
  output: 'store-test-utils.vala',
  copy: true,
)

vala_search_index_tests = executable('vala-search-index-tests',
  'test_search_index.vala',
  search_store_test_utils,
  dependencies: kitsune_vala_dep,
)

test('vala_search_index', vala_search_index_tests,
  env: vala_test_env,
  timeout: 60,
)

vala_collection_registry_tests = executable('vala-collection-registry-tests',
  'test_collection_registry.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_collection_registry', vala_collection_registry_tests,
  env: vala_test_env,
)

vala_ui_resources_tests = executable('vala-ui-resources-tests',
  'test_ui_resources.vala',
  kitsune_vala_resources,
  dependencies: kitsune_vala_dep,
)

test('vala_ui_resources', vala_ui_resources_tests,
  env: vala_test_env,
  is_parallel: false,
)

vala_api_transport_tests = executable('vala-api-transport-tests',
  'test_api_transport.vala',
  'api_test_server.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_api_transport', vala_api_transport_tests,
  env: vala_test_env,
  timeout: 60,
)

vala_discovery_api_tests = executable('vala-discovery-api-tests',
  'test_discovery_api.vala',
  'api_test_server.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_discovery_api', vala_discovery_api_tests,
  env: vala_test_env,
  timeout: 60,
)

vala_navbar_tests = executable('vala-navbar-tests',
  'test_navbar.vala',
  kitsune_vala_resources,
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND'],
  dependencies: kitsune_vala_dep,
)

test('vala_navbar', vala_navbar_tests,
  env: vala_test_env,
  timeout: 120,
  is_parallel: false,
)

test('vala-version', py_installation,
  args: [meson.current_source_dir() / 'test_version.py', kitsune_vala],
  env: vala_test_env,
)

vala_isolated_smoke_program = py_installation
vala_isolated_smoke_prefix = []
if host_machine.system() == 'linux'
  vala_isolated_smoke_program = find_program('dbus-run-session')
  gui_session = meson.project_source_root() / 'tests' / 'gui-session.conf'
  vala_isolated_smoke_prefix = ['--config-file=' + gui_session, '--', py_installation]
endif

test('vala_preview_smoke', vala_isolated_smoke_program,
  suite: 'x11',
  args: vala_isolated_smoke_prefix + [meson.current_source_dir() / 'test_preview_smoke.py', kitsune_vala],
  env: vala_test_env,
  depends: vala_test_schemas,
  is_parallel: false,
  timeout: 30,
)

test('vala_slice_smoke', vala_isolated_smoke_program,
  suite: 'x11',
  args: vala_isolated_smoke_prefix + [meson.current_source_dir() / 'test_slice_smoke.py', kitsune_vala,
         meson.project_source_root() / 'tests' / 'fixtures' / 'ui'],
  env: vala_test_env,
  depends: vala_test_schemas,
  is_parallel: false,
  timeout: 90,
)

test('vala_library_smoke', vala_isolated_smoke_program,
  suite: 'x11',
  args: vala_isolated_smoke_prefix + [meson.current_source_dir() / 'test_library_smoke.py', kitsune_vala,
         meson.project_source_root() / 'tests' / 'fixtures' / 'ui'],
  env: vala_test_env,
  depends: vala_test_schemas,
  is_parallel: false,
  timeout: 240,
)

test('vala_auth_sync_smoke', py_installation,
  suite: 'x11',
  args: [meson.current_source_dir() / 'test_auth_sync_smoke.py', kitsune_vala,
         meson.project_source_root() / 'tests' / 'fixtures' / 'ui'],
  env: vala_test_env,
  depends: vala_test_schemas,
  is_parallel: false,
  timeout: 240,
)

test('vala_player_smoke', py_installation,
  suite: 'x11',
  args: [meson.current_source_dir() / 'test_player_smoke.py', kitsune_vala,
         meson.project_source_root() / 'tests' / 'fixtures' / 'ui'],
  env: vala_test_env,
  depends: vala_test_schemas,
  is_parallel: false,
  timeout: 240,
)

vala_localization_store_utils = configure_file(
  input: 'storage/store-test-utils.vala',
  output: 'localization-store-test-utils.vala',
  copy: true,
)
vala_localization_tests = executable('vala-localization-tests',
  'test_localization.vala',
  vala_localization_store_utils,
  kitsune_vala_resources,
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND', '-DGETTEXT_PACKAGE="kitsune"'],
  dependencies: kitsune_vala_dep,
)
vala_localization_depends = kitsune_gmo_targets + [vala_test_schemas]
test('vala_localization', py_installation,
  args: [
    meson.current_source_dir() / 'test_localization.py',
    vala_localization_tests,
    meson.project_build_root() / 'po',
  ],
  env: vala_test_env,
  depends: vala_localization_depends,
  timeout: 120,
  is_parallel: false,
)
