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
