test('vala-version', py_installation,
  args: [meson.current_source_dir() / 'test_version.py', kitsune_vala],
)

test('vala_preview_smoke', py_installation,
  args: [meson.current_source_dir() / 'test_preview_smoke.py', kitsune_vala],
  is_parallel: false,
  timeout: 30,
)
