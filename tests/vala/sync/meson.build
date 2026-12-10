vala_pending_queue_tests = executable('vala-pending-queue-tests',
  'test_pending_queue.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_pending_queue', vala_pending_queue_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
)
