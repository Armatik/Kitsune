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
  dependencies: kitsune_vala_dep,
)

test('vala_image_loader', vala_image_loader_tests,
  timeout: 120,
)

vala_release_view_tests = executable('vala-release-view-tests',
  'test_release_view.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_release_view', vala_release_view_tests,
  timeout: 120,
  is_parallel: false,
)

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

test('vala_catalog_view', vala_catalog_view_tests,
  timeout: 120,
  is_parallel: false,
)

vala_window_tests = executable('vala-window-tests',
  'test_window.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_window', vala_window_tests,
  timeout: 120,
  is_parallel: false,
)

subdir('widgets')
