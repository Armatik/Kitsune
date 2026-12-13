vala_display_rotate_tests = executable('vala-display-rotate-tests',
  'test_display_rotate.vala',
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_display_rotate', xvfb_run,
    args: ['-a', vala_display_rotate_tests.full_path()],
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_display_rotate', vala_display_rotate_tests,
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
endif

if host_machine.system() == 'linux'
  # Manual real-Mutter acceptance gate; launched by run-real-display-rotate.sh
  # inside an isolated headless gnome-shell session, not by the default suite.
  vala_real_display_rotate_tests = executable('vala-real-display-rotate-tests',
    'test_real_display_rotate.vala',
    dependencies: kitsune_vala_dep,
  )
endif

if host_machine.system() == 'linux' or host_machine.system() == 'darwin'
  vala_keychain_tests = executable('vala-keychain-token-store-tests',
    'test_keychain_token_store.vala',
    'fake-keychain-bridge.c',
    'keychain-bridge-copy.h',
    meson.project_source_root() / 'src' / 'vala' / 'platform' / 'token-store.vala',
    meson.project_source_root() / 'src' / 'vala' / 'platform' / 'keychain-token-store.vala',
    dependencies: [dependency('glib-2.0'), dependency('gio-2.0')],
  )

  test('vala_keychain_token_store', vala_keychain_tests,
    env: vala_test_env,
  )
endif

if host_machine.system() == 'darwin'
  # Real Security.framework roundtrip gate: proves the SecItem bridge against
  # the login keychain (no fake). Requires a macOS host; skipped elsewhere.
  vala_keychain_real_tests = executable('vala-keychain-real-tests',
    'test_keychain_real.vala',
    meson.project_source_root() / 'src' / 'vala' / 'platform' / 'token-store.vala',
    meson.project_source_root() / 'src' / 'vala' / 'platform' / 'keychain-token-store.vala',
    meson.project_source_root() / 'src' / 'vala' / 'platform' / 'keychain-bridge.c',
    dependencies: [dependency('glib-2.0'), dependency('gio-2.0')],
    link_args: ['-framework', 'Security'],
  )

  test('vala_keychain_real', vala_keychain_real_tests,
    env: vala_test_env,
    is_parallel: false,
    timeout: 60,
  )
endif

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
  vala_secret_live_env.set('LC_ALL', 'C')
  vala_secret_live_env.set('LANGUAGE', 'C')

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
