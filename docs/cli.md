# daemonettectl

`daemonettectl` is the command-line client of the per-user Daemonette daemon.
It never supervises services itself: every command is a JSON-RPC request over
the control socket, so the CLI and the GUI see the same state. It is headless
and never links GTK or AppIndicator.

The daemon must be running (`systemctl --user start daemonette.service`, or
`daemonette-daemon` in the foreground). When it is not reachable the CLI exits
with code `3` and explains how to start it. `daemonettectl` and the daemon ship
in the `daemonette-cli` package, which has no GTK dependency.

## Usage

```bash
daemonettectl [GLOBAL OPTIONS] COMMAND [ARGS]
```

| Command | What it does |
| --- | --- |
| `status [SERVICE] [--watch] [--stack STACK]` | Daemon summary plus the service table, or one service in detail. `list` is an alias. |
| `start SERVICE` | Start a service. |
| `stop SERVICE` | Stop a service gracefully. |
| `restart SERVICE` | Restart a service. |
| `stop-all` | Stop every running service. |
| `stack start\|stop STACK` | Start or stop every service in a stack. |
| `logs SERVICE [-f] [--limit N] [-t]` | Print buffered logs; `-f` follows new lines until interrupted. |
| `top` | Running services sorted by CPU usage. |
| `add [OPTIONS]` | Register a service. |
| `update SERVICE [OPTIONS]` | Patch fields of a service; only the given fields change. |
| `remove SERVICE` | Remove a stopped service. `delete` is an alias. |
| `duplicate SERVICE [--name NAME]` | Clone a service. `clone` is an alias. |
| `schema [--json]` | Print the machine-readable command contract. |

`SERVICE` is a service id or a unique name. An ambiguous name is rejected with
exit code `6` and the matching ids. `status SERVICE` cannot be combined with
`--stack`; that is a usage error (exit code `2`).

### Global options

| Option | Description |
| --- | --- |
| `--json` | Stable JSON on stdout; errors as a JSON object on stderr. |
| `--no-color` | Disable ANSI colors (also disabled when stdout is not a TTY). |
| `--quiet`, `-q` | Suppress informational messages. |
| `--non-interactive` | Never prompt for confirmation. |
| `--yes`, `-y` | Assume yes for confirmation prompts. |
| `--dry-run` | Print the JSON-RPC request and exit without changing state. |
| `--socket PATH` | Control socket (default: XDG runtime directory). |
| `--timeout SECONDS` | Request timeout, 1-3600 (default 30). |
| `--version`, `--help` | Version and global help. |

`remove` asks for confirmation only on a TTY; pass `--yes` to skip it.

### Registering and editing services

```bash
daemonettectl add --id srv_api --name "API" --stack shop \
    --dir ~/shop/api --command "npm run dev" --env PORT=3000 --autostart

daemonettectl update srv_api --command "npm run dev:watch" --env DEBUG=1

# Full-fidelity payloads (variants, Docker fields, ...) come from a JSON file:
daemonettectl add --file service.json
daemonettectl update srv_api --file patch.json
```

`--env` is repeatable. On `update` it is merged into the current environment;
on `add` it starts a new one. Supported flags: `--id` (add only), `--name`,
`--stack`, `--type process|docker|compose`, `--dir`/`--working-directory`,
`--command`, `--url`, `--container`, `--compose-file`, `--compose-service`,
`--env KEY=VALUE`, `--autostart`/`--no-autostart`,
`--auto-restart`/`--no-auto-restart`, `--shell`/`--no-shell`,
`--dotenv`/`--no-dotenv`.

## Machine-readable output

- With `--json`, stdout carries only data: one JSON object per command, or
  NDJSON for `status --watch` and `logs --follow`.
- Errors are a single JSON object on stderr:
  `{"error": {"code": -32010, "message": "...", "exit_code": 4}}`.
- `status --watch --json` prints the initial snapshot and then one
  `{"event": "daemon"|"service", "payload": {...}}` per event.
- `logs --follow --json` prints one
  `{"service_id", "timestamp", "text", "is_stderr"}` per line.
- Colors are disabled automatically when stdout is not a TTY.
- `logs --follow` and `status --watch` exit with code `3` when the daemon
  connection is lost, instead of waiting forever.

## Exit codes

| Code | Name | Meaning |
| --- | --- | --- |
| 0 | `OK` | Success. |
| 1 | `ERROR` | The daemon reported a failure (start failure, I/O, save failure). |
| 2 | `USAGE` | Invalid command line or unknown command. |
| 3 | `DAEMON_UNAVAILABLE` | The daemon is not running or the socket is unreachable. |
| 4 | `NOT_FOUND` | The service or stack does not exist. |
| 5 | `INVALID_STATE` | Already running, not running, or duplicate id. |
| 6 | `INVALID_INPUT` | Invalid service fields, settings, or ambiguous name. |
| 7 | `TIMEOUT` | The daemon did not answer in time. |
| 8 | `INTERNAL` | Unexpected protocol or internal error. |
| 130 | `INTERRUPTED` | `--watch`/`--follow` stopped by SIGINT or SIGTERM. |

## For agents

`daemonettectl schema --json` is the authoritative contract: global options,
per-command arguments and options, output shapes, and exit codes. Prefer
`--json` and rely on exit codes rather than parsing human text.
