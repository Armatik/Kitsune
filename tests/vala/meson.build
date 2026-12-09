vala_test_env = environment()
vala_test_env.set('KITSUNE_CONTRACT_FIXTURES',
  meson.project_source_root() / 'tests' / 'fixtures' / 'contract')

test('vala-version', py_installation,
  args: [meson.current_source_dir() / 'test_version.py', kitsune_vala],
  env: vala_test_env,
)

test('vala_preview_smoke', py_installation,
  args: [meson.current_source_dir() / 'test_preview_smoke.py', kitsune_vala],
  env: vala_test_env,
  is_parallel: false,
  timeout: 30,
)
