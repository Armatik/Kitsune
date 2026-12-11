vala_gst_player_tests = executable('vala-gst-player-tests',
  'test_gst_player.vala',
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_gst_player', xvfb_run,
    args: ['-a', vala_gst_player_tests.full_path()],
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_gst_player', vala_gst_player_tests,
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
endif
