# valac resolves generated C paths against the target's source directory,
# so a Vala source outside it breaks the C compile step. Mirror the test
# (owned at tests/vala/ui/test_content_grid.vala) into this directory.
test_content_grid_source = configure_file(
  input: '../test_content_grid.vala',
  output: 'test_content_grid.vala',
  copy: true,
)

vala_content_grid_tests = executable('vala-content-grid-tests',
  test_content_grid_source,
  dependencies: kitsune_vala_dep,
)

test('vala_content_grid', vala_content_grid_tests,
  env: vala_test_env,
  is_parallel: false,
)
