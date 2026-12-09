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

if xvfb_run.found()
  test('vala_content_grid', xvfb_run,
    args: ['-a', vala_content_grid_tests.full_path()],
    env: vala_test_env,
    is_parallel: false,
  )
else
  test('vala_content_grid', vala_content_grid_tests,
    env: vala_test_env,
    is_parallel: false,
  )
endif

# Keep the mirrored source beside this build file for valac's generated C paths.
test_release_card_source = configure_file(
  input: '../test_release_card.vala',
  output: 'test_release_card.vala',
  copy: true,
)

vala_release_card_tests = executable('vala-release-card-tests',
  test_release_card_source,
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_release_card', xvfb_run,
    args: ['-a', vala_release_card_tests.full_path()],
    env: vala_test_env,
    is_parallel: false,
  )
else
  test('vala_release_card', vala_release_card_tests,
    env: vala_test_env,
    is_parallel: false,
  )
endif
