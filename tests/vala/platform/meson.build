if host_machine.system() == 'linux'
  vala_secret_schema_tests = executable('vala-secret-schema-tests',
    'test_secret_schema.vala',
    dependencies: kitsune_vala_dep,
  )

  test('vala_secret_schema', vala_secret_schema_tests,
    env: vala_test_env,
  )

  vala_secret_service_live_tests = executable('vala-secret-service-live-tests',
    'test_secret_service_live.vala',
    dependencies: kitsune_vala_dep,
  )

  vala_secret_live_env = environment()
  vala_secret_live_env.set('KITSUNE_SECRET_TEST_HELPER',
    meson.current_source_dir() / 'secret_service_helper.py')

  test('vala_secret_service_live', py_installation,
    args: [
      meson.current_source_dir() / 'run_secret_service_live.py',
      vala_secret_service_live_tests,
    ],
    env: vala_secret_live_env,
    is_parallel: false,
    timeout: 70,
  )
endif
