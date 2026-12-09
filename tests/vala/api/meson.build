# Vala sources live in the parent directory; Meson 1.12 misplaces the
# generated C for '../' sources, so copy them next to this target first.
api_client_test_source = configure_file(
  input: '../test_api_client.vala',
  output: 'test_api_client.vala',
  copy: true,
)

api_client_test_server_source = configure_file(
  input: '../api_test_server.vala',
  output: 'api_test_server.vala',
  copy: true,
)

vala_api_client_tests = executable('vala-api-client-tests',
  api_client_test_source,
  api_client_test_server_source,
  dependencies: kitsune_vala_dep,
)

test('vala_api_client', vala_api_client_tests,
  env: vala_test_env,
  timeout: 60,
)
