project('daemonette', ['c', 'vala'],
  version : '1.4.3',
  default_options : ['warning_level=3'])

gui_enabled = not get_option('gui').disabled()
cli_enabled = not get_option('cli').disabled()

if not gui_enabled and not cli_enabled
  error('At least one of -Dgui or -Dcli must be enabled')
endif

# ------------------------------------------------------------------------------
# Core layer: models, configuration, runtime, ANSI tokenizer, utilities.
# This layer must never depend on GTK so it can run on headless hosts.
# ------------------------------------------------------------------------------
core_deps = [
    dependency('glib-2.0'),
    dependency('gobject-2.0'),
    dependency('gio-2.0'),
    dependency('json-glib-1.0'),
    dependency('gee-0.8'),
    meson.get_compiler('vala').find_library('posix')
]

core_sources = files(
  'src/core/models/service_definition.vala',
  'src/core/models/app_settings.vala',
  'src/core/config/service_manager.vala',
  'src/core/runtime/log_buffer.vala',
  'src/core/runtime/process_runner.vala',
  'src/core/runtime/docker_runner.vala',
  'src/core/runtime/resource_monitor.vala',
  'src/core/runtime/log_filter.vala',
  'src/core/runtime/container_runtime.vala',
  'src/core/ansi/ansi_tokenizer.vala',
  'src/core/util/i18n.vala',
  'src/core/util/paths.vala',
)

# ------------------------------------------------------------------------------
# IPC layer: JSON-RPC 2.0 over NDJSON on the per-user Unix control socket.
# It depends on GIO Unix socket support but never on GTK.
# ------------------------------------------------------------------------------
ipc_deps = core_deps + [
  dependency('gio-unix-2.0'),
]

ipc_sources = files(
  'src/ipc/protocol.vala',
  'src/ipc/daemon_json.vala',
  'src/ipc/framing.vala',
  'src/ipc/json_line_connection.vala',
  'src/ipc/server.vala',
  'src/ipc/client.vala',
)

# ------------------------------------------------------------------------------
# GUI layer: GTK widgets, the GTK-specific ANSI renderer, and the daemon client
# bridge.
# ------------------------------------------------------------------------------
gui_sources = files(
  'src/gui/ansi_renderer.vala',
  'src/gui/terminal_launcher.vala',
  'src/gui/daemon_bridge.vala',
  'src/gui/tray_indicator.vala',
  'src/gui/service_editor_dialog.vala',
  'src/gui/log_viewer_window.vala',
)

app_version_arg = '-DAPP_VERSION="' + meson.project_version() + '"'

if gui_enabled
  gui_deps = ipc_deps + [
    dependency('gtk+-3.0'),
    dependency('ayatana-appindicator3-0.1'),
  ]

  executable('daemonette',
    core_sources + ipc_sources + gui_sources + files('src/gui/main.vala'),
    dependencies : gui_deps,
    c_args : [app_version_arg],
    install : true)

  install_data('data/gui/io.github.edpmath.Daemonette.desktop',
    install_dir : get_option('datadir') / 'applications')

  install_data('data/gui/io.github.edpmath.Daemonette.metainfo.xml',
    install_dir : get_option('datadir') / 'metainfo')

  install_data('data/gui/icons/hicolor/16x16/apps/daemonette.png',
    install_dir : get_option('datadir') / 'icons/hicolor/16x16/apps')
  install_data('data/gui/icons/hicolor/24x24/apps/daemonette.png',
    install_dir : get_option('datadir') / 'icons/hicolor/24x24/apps')
  install_data('data/gui/icons/hicolor/32x32/apps/daemonette.png',
    install_dir : get_option('datadir') / 'icons/hicolor/32x32/apps')
  install_data('data/gui/icons/hicolor/64x64/apps/daemonette.png',
    install_dir : get_option('datadir') / 'icons/hicolor/64x64/apps')
  install_data('data/gui/icons/hicolor/128x128/apps/daemonette.png',
    install_dir : get_option('datadir') / 'icons/hicolor/128x128/apps')
  install_data('data/gui/icons/hicolor/256x256/apps/daemonette.png',
    install_dir : get_option('datadir') / 'icons/hicolor/256x256/apps')
  install_data('data/gui/icons/hicolor/512x512/apps/daemonette.png',
    install_dir : get_option('datadir') / 'icons/hicolor/512x512/apps')
endif

# ------------------------------------------------------------------------------
# Daemon layer: per-user supervisor. It owns processes, configuration, metrics,
# and logs; it links only against core/ipc and never against GTK.
# ------------------------------------------------------------------------------
daemon_sources = files(
  'src/daemon/daemon_options.vala',
  'src/daemon/log_store.vala',
  'src/daemon/handler.vala',
  'src/daemon/controller.vala',
)

# ------------------------------------------------------------------------------
# CLI layer. daemonettectl is implemented in DAE-3; it already links only
# against core/ipc so the build proves the CLI package does not need GTK.
# ------------------------------------------------------------------------------
cli_lib_sources = files(
  'src/cli/cli_version.vala',
  'src/cli/cli_options.vala',
  'src/cli/cli_output.vala',
  'src/cli/cli_client.vala',
  'src/cli/commands.vala',
  'src/cli/schema.vala',
)
cli_sources = cli_lib_sources + files('src/cli/main.vala')

if cli_enabled
  cli_exe = executable('daemonettectl',
    core_sources + ipc_sources + cli_sources,
    dependencies : ipc_deps,
    c_args : [app_version_arg],
    install : true)

  daemon_exe = executable('daemonette-daemon',
    core_sources + ipc_sources + daemon_sources + files('src/daemon/main.vala'),
    dependencies : ipc_deps,
    c_args : [app_version_arg],
    install : true)

  systemd_unit_conf = configuration_data()
  systemd_unit_conf.set('BINDIR', get_option('prefix') / get_option('bindir'))
  daemonette_systemd_unit = configure_file(
    input : 'data/systemd/user/daemonette.service.in',
    output : 'daemonette.service',
    configuration : systemd_unit_conf)

  install_data(daemonette_systemd_unit,
    install_dir : get_option('prefix') / 'lib/systemd/user')

  cli_test_sources = core_sources + ipc_sources + cli_lib_sources + files(
    'tests/support/test_utils.vala',
    'tests/cli/test_cli.vala',
    'tests/cli/test_cli_options.vala',
    'tests/cli/test_cli_output.vala',
    'tests/cli/test_cli_schema.vala',
    'tests/cli/runner.vala',
  )

  cli_test_exe = executable('daemonettectl-tests', cli_test_sources,
    dependencies : ipc_deps,
    c_args : [app_version_arg])

  test('cli', cli_test_exe,
    env : [
      'DAEMONETTECTL_BIN=' + cli_exe.full_path(),
      'DAEMONETTE_DAEMON_BIN=' + daemon_exe.full_path(),
    ],
    is_parallel : false,
    timeout : 180)
endif

# ------------------------------------------------------------------------------
# Tests are split by layer: core tests are headless, GUI tests need GTK.
# ------------------------------------------------------------------------------
core_test_sources = core_sources + files(
  'tests/support/test_utils.vala',
  'tests/core/test_models.vala',
  'tests/core/test_i18n.vala',
  'tests/core/test_paths.vala',
  'tests/core/test_log_buffer.vala',
  'tests/core/test_service_manager.vala',
  'tests/core/test_container_runtime.vala',
  'tests/core/test_docker_runner.vala',
  'tests/core/test_process_runner.vala',
  'tests/core/test_log_filter.vala',
  'tests/core/test_ansi_tokenizer.vala',
  'tests/core/runner.vala',
)

core_test_exe = executable('daemonette-core-tests', core_test_sources,
  dependencies : core_deps)

test('core', core_test_exe, is_parallel : false)

ipc_test_sources = core_sources + ipc_sources + files(
  'tests/support/test_utils.vala',
  'tests/ipc/test_ipc_protocol.vala',
  'tests/ipc/test_ipc_framing.vala',
  'tests/ipc/test_ipc_server_client.vala',
  'tests/ipc/runner.vala',
)

ipc_test_exe = executable('daemonette-ipc-tests', ipc_test_sources,
  dependencies : ipc_deps)

test('ipc', ipc_test_exe, is_parallel : false)

daemon_test_sources = core_sources + ipc_sources + daemon_sources + files(
  'tests/support/test_utils.vala',
  'tests/daemon/test_daemon_json.vala',
  'tests/daemon/test_daemon_options.vala',
  'tests/daemon/test_log_store.vala',
  'tests/daemon/test_daemon_controller.vala',
  'tests/daemon/runner.vala',
)

daemon_test_exe = executable('daemonette-daemon-tests', daemon_test_sources,
  dependencies : ipc_deps)

test('daemon', daemon_test_exe, is_parallel : false, timeout : 180)

if gui_enabled
  gui_test_sources = core_sources + ipc_sources + gui_sources + files(
    'tests/support/test_utils.vala',
    'tests/gui/test_ansi_renderer.vala',
    'tests/gui/test_service_editor_dialog.vala',
    'tests/gui/test_daemon_bridge.vala',
    'tests/gui/runner.vala',
  )

  gui_test_exe = executable('daemonette-gui-tests', gui_test_sources,
    dependencies : gui_deps)

  test('gui', gui_test_exe, is_parallel : false)
endif
