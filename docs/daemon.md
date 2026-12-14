# Daemonette daemon

`daemonette-daemon` is a per-user supervisor that owns service processes,
configuration, metrics, and logs. GUI, CLI, and future MCP clients connect to it
over a Unix socket, so they all see the same state and cannot split-brain.

The daemon is headless: it does not link GTK or require a display. It works on
a desktop session, a headless Ubuntu Server, or any systemd-based host that can
run per-user units.

## Responsibilities

- Start, stop, restart, autostart, and monitor local processes with independent
  process groups (`PGID`), so child processes are terminated together.
- Manage standalone Docker containers and Docker Compose stacks through the
  existing `ProcessRunner`/`DockerRunner` layer.
- Own `services.json`: it is the only process allowed to write it. Writes are
  atomic (temporary file plus rename, mode `0600`).
- Persist logs per service and keep a bounded in-memory tail for clients.
- Publish daemon, service, and log events to subscribed clients.
- Reload configuration and logs after a restart without losing state.

## Paths

The daemon follows the XDG base directory specification:

| Purpose | Path |
| --- | --- |
| Configuration | `$XDG_CONFIG_HOME/daemonette/services.json` (usually `~/.config/daemonette/services.json`) |
| Durable state | `$XDG_STATE_HOME/daemonette` (usually `~/.local/state/daemonette`) |
| Logs | `$XDG_STATE_HOME/daemonette/logs/<stack>/<service>.log` |
| Control socket | `$XDG_RUNTIME_DIR/daemonette/control.sock` |
| Socket fallback | `$XDG_STATE_HOME/daemonette/run/control.sock` |

The socket directory is created with mode `0700` and the socket with `0600`.
Every connection is checked with `SO_PEERCRED`; connections from other UIDs are
rejected. The daemon never requires or runs as root.

## Running manually

```bash
./build/daemonette-daemon
```

Useful options:

| Option | Description |
| --- | --- |
| `--socket PATH` | Override the control socket path. |
| `--config-dir PATH` | Override the configuration directory. |
| `--logs-dir PATH` | Override the persistent log directory. |
| `--no-autostart` | Do not start services marked `autostart`. |
| `--allow-shutdown` | Allow `system.shutdown` over the control socket. |
| `--foreground` | Run in the foreground (the default). |
| `--version` | Print the version and exit. |
| `--help` | Print usage and exit. |

`--allow-shutdown` is disabled by default so a buggy client cannot stop the
supervisor accidentally. systemd may stop the unit normally.

## systemd user unit

`ninja -C build install` installs `daemonette-daemon` and
`daemonette.service` under the selected prefix (`/usr/lib/systemd/user` for a
distro package, `/usr/local/lib/systemd/user` for a local install).

```bash
systemctl --user daemon-reload
systemctl --user enable --now daemonette.service
systemctl --user status daemonette.service
```

For headless servers and SSH sessions, enable lingering so the user manager
starts at boot and keeps running after logout:

```bash
loginctl enable-linger "$USER"
```

Then inspect the unit with:

```bash
systemctl --user status daemonette.service
journalctl --user -u daemonette.service -f
```

The unit uses `RuntimeDirectory=daemonette` (`0700`) and `KillMode=control-group`
with a 10-second stop timeout. `daemonette-daemon` stops local processes
gracefully (SIGTERM to the process group, SIGKILL after the grace period).

## Logs

Every service writes JSON Lines to its persisted log file:

```json
{"timestamp":"2026-12-13T10:01:05-0400","text":"ready in 320 ms","is_stderr":false}
```

Directories are created with mode `0700` and files with `0600`. Files rotate to
`<service>.log.1` after roughly 10 MiB. On startup the daemon loads the newest
entries (bounded by `max_log_lines`) back into the in-memory ring buffer, so
`services.logs` returns history after a daemon restart. `services.logs.clear`
truncates both the in-memory buffer and the persisted file.

## Protocol

The full JSON-RPC contract is documented in [ipc-protocol.md](ipc-protocol.md).
The daemon implements:

- `daemon.status`
- `services.list`, `services.get`, `services.start`, `services.stop`,
  `services.restart`, `services.stack.start`, `services.stack.stop`,
  `services.logs`, `services.logs.clear`, `services.add`, `services.update`,
  `services.remove`, `services.duplicate`
- `config.get`, `config.set`

Configuration writes require all services to be stopped before replacing the
entire service list with `config.set`.

## Current integration status

The GUI still starts and supervises services in-process; migrating it to the
daemon is tracked as DAE-12. The `daemonettectl` client will be implemented in
DAE-3. Until those land, use the protocol directly or `daemonette-daemon`
manually. Configuration and logs already live in the shared XDG locations, so
no migration step is needed when the clients switch over.
