vala_session_tests = executable('vala-session-tests',
  'test_session.vala',
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND'],
  dependencies: kitsune_vala_dep,
)

test('vala_session', vala_session_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
  timeout: 60,
)
