desktop_template = configure_file(
  input: 'net.armatik.Kitsune.desktop.in',
  output: 'application.desktop.in',
  configuration: conf,
)

desktop_file = i18n.merge_file(
  input: desktop_template,
  output: APPLICATION_ID + '.desktop',
  type: 'desktop',
  po_dir: '../po',
  install: true,
  install_dir: join_paths(get_option('datadir'), 'applications'),
)

desktop_utils = find_program('desktop-file-validate', required: false)
if desktop_utils.found()
  test('Validate desktop file', desktop_utils, args: [desktop_file])
endif

metainfo_template = configure_file(
  input: 'net.armatik.Kitsune.metainfo.xml.in',
  output: 'application.metainfo.xml.in',
  configuration: conf,
)

appstream_file = i18n.merge_file(
  input: metainfo_template,
  output: APPLICATION_ID + '.metainfo.xml',
  po_dir: '../po',
  install: true,
  install_dir: join_paths(get_option('datadir'), 'metainfo'),
)

appstreamcli = find_program('appstreamcli', required: false)
if appstreamcli.found()
  test('Validate appstream file', appstreamcli,
    args: ['validate', '--no-net', '--explain', appstream_file],
  )
endif

application_schema = configure_file(
  input: 'net.armatik.Kitsune.gschema.xml',
  output: APPLICATION_ID + '.gschema.xml',
  configuration: conf,
)

install_data(
  application_schema,
  install_dir: join_paths(get_option('datadir'), 'glib-2.0', 'schemas'),
)

compile_schemas = find_program('glib-compile-schemas', required: false)
if compile_schemas.found()
  test('Validate schema file',
    compile_schemas,
    args: ['--strict', '--dry-run', fs.parent(application_schema.full_path())],
  )
endif

subdir('icons')
