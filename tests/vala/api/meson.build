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
  'account-contract.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_api_client', vala_api_client_tests,
  env: vala_test_env,
  timeout: 60,
)

# Manual, read-only contract check. Never installed, registered with meson
# test or built by the default target. See ../NET.md for the access scope.
if host_machine.system() == 'linux'
  executable('kitsune-inspect-account',
    'inspect-account.vala',
    'account-contract.vala',
    dependencies: kitsune_vala_dep,
    build_by_default: false,
    install: false,
  )
endif

vala_realtime_transport_tests = executable('vala-realtime-transport-tests',
  'test_realtime_transport.vala',
  dependencies: kitsune_vala_dep,
)

test('vala_realtime_transport', vala_realtime_transport_tests,
  env: vala_test_env,
  timeout: 30,
)

vala_home_feed_tests = executable('vala-home-feed-tests',
  'test_home_feed.vala', api_client_test_server_source,
  dependencies: kitsune_vala_dep,
)
test('vala_home_feed', vala_home_feed_tests, env: vala_test_env)
