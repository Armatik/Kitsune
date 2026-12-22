vala_pending_queue_tests = executable('vala-pending-queue-tests',
  'test_pending_queue.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_pending_queue', vala_pending_queue_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
)

sync_store_test_utils_mirror = configure_file(
  input: '../storage/store-test-utils.vala',
  output: 'store-test-utils.vala',
  copy: true,
)

vala_sync_engine_tests = executable('vala-sync-engine-tests',
  'test_sync_engine.vala',
  'net-sync-cases.vala',
  'reconciliation-edge-cases.vala',
  'recovery-cases.vala',
  'membership-cases.vala',
  'auto-collection-cases.vala',
  'history-edge-cases.vala',
  'rating-checkpoint-cases.vala',
  sync_store_test_utils_mirror,
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND'],
  dependencies: kitsune_vala_dep,
)

test('vala_sync_engine', vala_sync_engine_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
  # Includes real scheduler pacing and Retry-After waits across loopback sessions.
  timeout: 150,
)

vala_rating_sync_tests = executable('vala-rating-sync-tests',
  'test_rating_sync.vala',
  sync_store_test_utils_mirror,
  dependencies: kitsune_vala_dep,
)

test('vala_rating_sync', vala_rating_sync_tests,
  env: vala_test_env,
)
