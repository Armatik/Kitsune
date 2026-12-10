vala_storage_paths_tests = executable('vala-storage-paths-tests',
  'test_storage_paths.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_storage_paths', vala_storage_paths_tests,
  env: vala_test_env,
)

vala_atomic_file_writer_tests = executable('vala-atomic-file-writer-tests',
  'test_atomic_file_writer.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_atomic_file_writer', vala_atomic_file_writer_tests,
  env: vala_test_env,
)

vala_watch_positions_store_tests = executable('vala-watch-positions-store-tests',
  'test_watch_positions_store.vala',
  'store-test-utils.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_watch_positions_store', vala_watch_positions_store_tests,
  env: vala_test_env,
)

vala_pending_queue_store_tests = executable('vala-pending-queue-store-tests',
  'test_pending_queue_store.vala',
  'store-test-utils.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_pending_queue_store', vala_pending_queue_store_tests,
  env: vala_test_env,
)

vala_storage_recovery_tests = executable('vala-storage-recovery-tests',
  'test_storage_recovery.vala',
  'store-test-utils.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_storage_recovery', vala_storage_recovery_tests,
  env: vala_test_env,
)

vala_position_key_tests = executable('vala-position-key-tests',
  'test_position_key.vala',
  'store-test-utils.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_position_key', vala_position_key_tests,
  env: vala_test_env,
)

vala_watch_positions_mutations_tests = executable('vala-watch-positions-mutations-tests',
  'test_watch_positions_mutations.vala',
  'store-test-utils.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_watch_positions_mutations', vala_watch_positions_mutations_tests,
  env: vala_test_env,
)

vala_tags_store_tests = executable('vala-tags-store-tests',
  'test_tags_store.vala',
  'store-test-utils.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_tags_store', vala_tags_store_tests,
  env: vala_test_env,
)

vala_episode_index_store_tests = executable('vala-episode-index-store-tests',
  'test_episode_index_store.vala',
  'store-test-utils.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_episode_index_store', vala_episode_index_store_tests,
  env: vala_test_env,
)

vala_release_cache_tests = executable('vala-release-cache-tests',
  'test_release_cache.vala',
  'store-test-utils.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_release_cache', vala_release_cache_tests,
  env: vala_test_env,
)

vala_auto_collections_tests = executable('vala-auto-collections-tests',
  'test_auto_collections.vala',
  'store-test-utils.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_auto_collections', vala_auto_collections_tests,
  env: vala_test_env,
)

fs = import('fs')

vala_test_schemas = custom_target('vala-test-schemas',
  input: meson.project_source_root() / 'data' / 'net.armatik.Kitsune.gschema.xml',
  output: 'gschemas.compiled',
  command: [find_program('sh'), '-c',
    'cp "$1" "$2/" && glib-compile-schemas "$2"', 'sh', '@INPUT@', '@OUTDIR@'],
)

vala_library_tests = executable('vala-library-tests',
  'test_library.vala',
  'store-test-utils.vala',
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND'],
  dependencies: kitsune_vala_dep,
)

vala_library_env = environment()
vala_library_env.set('KITSUNE_CONTRACT_FIXTURES',
  meson.project_source_root() / 'tests' / 'fixtures' / 'contract')
vala_library_env.set('GSETTINGS_SCHEMA_DIR', fs.parent(vala_test_schemas.full_path()))
vala_library_env.set('GSETTINGS_BACKEND', 'memory')

test('vala_library', vala_library_tests,
  env: vala_library_env,
  depends: vala_test_schemas,
)
