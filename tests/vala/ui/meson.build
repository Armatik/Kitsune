# The canonical test source lives at tests/vala/test_image_loader.vala (one
# level up). Meson's Vala output naming breaks for sources outside the current
# subdir, so compile a build-dir copy instead.
vala_image_loader_test_source = configure_file(
  input: '../test_image_loader.vala',
  output: 'test_image_loader.vala',
  copy: true,
)

vala_image_loader_tests = executable('vala-image-loader-tests',
  vala_image_loader_test_source,
  'image-test-utils.vala',
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_image_loader', xvfb_run,
    args: ['-a', vala_image_loader_tests.full_path()],
    env: vala_test_env,
    timeout: 120,
  )
else
  test('vala_image_loader', vala_image_loader_tests,
    env: vala_test_env,
    timeout: 120,
  )
endif

store_test_utils_mirror = configure_file(
  input: '../storage/store-test-utils.vala',
  output: 'store-test-utils.vala',
  copy: true,
)

vala_comments_section_tests = executable('vala-comments-section-tests',
  'test_comments_section.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_comments_section', vala_comments_section_tests,
  env: vala_test_env,
  timeout: 120,
  is_parallel: false,
)

vala_watching_indicator_tests = executable('vala-watching-indicator-tests',
  'test_watching_indicator.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_watching_indicator', vala_watching_indicator_tests,
  env: vala_test_env,
  timeout: 120,
  is_parallel: false,
)

vala_release_view_tests = executable('vala-release-view-tests',
  'test_release_view.vala',
  store_test_utils_mirror,
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_release_view', xvfb_run,
    args: ['-a', vala_release_view_tests.full_path()],
    env: vala_test_env,
    depends: vala_test_schemas,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_release_view', vala_release_view_tests,
    env: vala_test_env,
    depends: vala_test_schemas,
    timeout: 120,
    is_parallel: false,
  )
endif

vala_release_rating_section_tests = executable('vala-release-rating-section-tests',
  'test_release_rating_section.vala',
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_release_rating_section', xvfb_run,
    args: ['-a', vala_release_rating_section_tests.full_path()],
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_release_rating_section', vala_release_rating_section_tests,
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
endif

vala_own_rating_control_tests = executable('vala-own-rating-control-tests',
  'test_own_rating_control.vala',
  store_test_utils_mirror,
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_own_rating_control', xvfb_run,
    args: ['-a', vala_own_rating_control_tests.full_path()],
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_own_rating_control', vala_own_rating_control_tests,
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
endif

vala_mobile_rating_editor_tests = executable('vala-mobile-rating-editor-tests',
  'test_mobile_rating_editor.vala',
  'image-test-utils.vala',
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_mobile_rating_editor', xvfb_run,
    args: ['-a', vala_mobile_rating_editor_tests.full_path()],
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_mobile_rating_editor', vala_mobile_rating_editor_tests,
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
endif

vala_catalog_test_server = configure_file(
  input: '../api_test_server.vala',
  output: 'api_test_server.vala',
  copy: true,
)

vala_catalog_view_tests = executable('vala-catalog-view-tests',
  'test_catalog_view.vala',
  vala_catalog_test_server,
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_catalog_view', xvfb_run,
    args: ['-a', vala_catalog_view_tests.full_path()],
    env: vala_test_env,
    depends: vala_test_schemas,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_catalog_view', vala_catalog_view_tests,
    env: vala_test_env,
    depends: vala_test_schemas,
    timeout: 120,
    is_parallel: false,
  )
endif

vala_window_tests = executable('vala-window-tests',
  'test_window.vala',
  'test-session.vala',
  store_test_utils_mirror,
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND'],
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_window', xvfb_run,
    args: ['-a', vala_window_tests.full_path()],
    env: vala_test_env,
    depends: vala_test_schemas,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_window', vala_window_tests,
    env: vala_test_env,
    depends: vala_test_schemas,
    timeout: 120,
    is_parallel: false,
  )
endif

subdir('widgets')

vala_tag_card_tests = executable('vala-tag-card-tests',
  'test_tag_card.vala',
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_tag_card', xvfb_run,
    args: ['-a', vala_tag_card_tests.full_path()],
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_tag_card', vala_tag_card_tests,
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
endif

vala_posix_dep = meson.get_compiler('vala').find_library('posix')

vala_tag_popover_tests = executable('vala-tag-popover-tests',
  'test_tag_popover.vala',
  store_test_utils_mirror,
  dependencies: [kitsune_vala_dep, vala_posix_dep],
)

if xvfb_run.found()
  test('vala_tag_popover', xvfb_run,
    args: ['-a', vala_tag_popover_tests.full_path()],
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_tag_popover', vala_tag_popover_tests,
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
endif

vala_tags_view_tests = executable('vala-tags-view-tests',
  'test_tags_view.vala',
  store_test_utils_mirror,
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_tags_view', xvfb_run,
    args: ['-a', vala_tags_view_tests.full_path()],
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_tags_view', vala_tags_view_tests,
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
endif

vala_player_view_tests = executable('vala-player-view-tests',
  'test_player_view.vala',
  kitsune_vala_resources,
  store_test_utils_mirror,
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_player_view', xvfb_run,
    args: ['-a', vala_player_view_tests.full_path()],
    env: vala_test_env,
    depends: vala_test_schemas,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_player_view', vala_player_view_tests,
    env: vala_test_env,
    depends: vala_test_schemas,
    timeout: 120,
    is_parallel: false,
  )
endif

vala_profile_view_tests = executable('vala-profile-view-tests',
  'test_profile_view.vala',
  kitsune_vala_resources,
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND', '-DGETTEXT_PACKAGE="kitsune"'],
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_profile_view', xvfb_run,
    args: ['-a', vala_profile_view_tests.full_path()],
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_profile_view', vala_profile_view_tests,
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
endif

vala_release_actions_tests = executable('vala-release-actions-tests',
  'test_release_actions.vala',
  vala_catalog_test_server,
  dependencies: kitsune_vala_dep,
)

test('vala_release_actions', vala_release_actions_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
  timeout: 120,
  is_parallel: false,
)

vala_episode_flows_tests = executable('vala-episode-flows-tests',
  'test_episode_flows.vala',
  'image-test-utils.vala',
  kitsune_vala_resources,
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND'],
  dependencies: kitsune_vala_dep,
)

test('vala_episode_flows', vala_episode_flows_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
  timeout: 120,
  is_parallel: false,
)

vala_auth_dialog_tests = executable('vala-auth-dialog-tests',
  'test_auth_dialog.vala',
  kitsune_vala_resources,
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND'],
  dependencies: kitsune_vala_dep,
)

if xvfb_run.found()
  test('vala_auth_dialog', xvfb_run,
    args: ['-a', vala_auth_dialog_tests.full_path()],
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
else
  test('vala_auth_dialog', vala_auth_dialog_tests,
    env: vala_test_env,
    timeout: 120,
    is_parallel: false,
  )
endif

vala_genres_view_tests = executable('vala-genres-view-tests',
  'test_genres_view.vala',
  vala_catalog_test_server,
  kitsune_vala_resources,
  dependencies: kitsune_vala_dep,
)

test('vala_genres_view', vala_genres_view_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
  timeout: 120,
  is_parallel: false,
)

vala_franchises_view_tests = executable('vala-franchises-view-tests',
  'test_franchises_view.vala',
  vala_catalog_test_server,
  kitsune_vala_resources,
  dependencies: kitsune_vala_dep,
)

test('vala_franchises_view', vala_franchises_view_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
  timeout: 120,
  is_parallel: false,
)

vala_search_dialog_tests = executable('vala-search-dialog-tests',
  'test_search_dialog.vala',
  'search-results-test-cases.vala',
  'quick-play-selector-test-cases.vala',
  store_test_utils_mirror,
  kitsune_vala_resources,
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND'],
  dependencies: kitsune_vala_dep,
)

test('vala_search_dialog', vala_search_dialog_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
  timeout: 120,
  is_parallel: false,
)

vala_search_navigation_tests = executable('vala-search-navigation-tests',
  'test_search_navigation.vala',
  'test-session.vala',
  vala_catalog_test_server,
  store_test_utils_mirror,
  kitsune_vala_resources,
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND'],
  dependencies: kitsune_vala_dep,
)

test('vala_search_navigation', vala_search_navigation_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
  timeout: 120,
  is_parallel: false,
)

vala_preferences_window_tests = executable('vala-preferences-window-tests',
  'test_preferences_window.vala',
  kitsune_vala_resources,
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND'],
  dependencies: kitsune_vala_dep,
)

test('vala_preferences_window', vala_preferences_window_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
  timeout: 120,
  is_parallel: false,
)

vala_adult_gating_tests = executable('vala-adult-gating-tests',
  'test_adult_gating.vala',
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND'],
  dependencies: kitsune_vala_dep,
)

test('vala_adult_gating', vala_adult_gating_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
  timeout: 120,
  is_parallel: false,
)

vala_application_actions_tests = executable('vala-application-actions-tests',
  'test_application_actions.vala',
  'test-session.vala',
  kitsune_vala_resources,
  vala_catalog_test_server,
  store_test_utils_mirror,
  vala_args: ['-X', '-DG_SETTINGS_ENABLE_BACKEND'],
  c_args: ['-DG_SETTINGS_ENABLE_BACKEND'],
  dependencies: kitsune_vala_dep,
)

test('vala_application_actions', vala_application_actions_tests,
  env: vala_test_env,
  depends: vala_test_schemas,
  timeout: 120,
  is_parallel: false,
)

vala_home_view_tests = executable('vala-home-view-tests',
  'test_home_view.vala', vala_catalog_test_server, store_test_utils_mirror,
  c_args: ['-DGETTEXT_PACKAGE="kitsune"'],
  dependencies: kitsune_vala_dep,
)
test('vala_home_view', vala_home_view_tests,
  env: vala_test_env, depends: vala_test_schemas, is_parallel: false, timeout: 60,
)
