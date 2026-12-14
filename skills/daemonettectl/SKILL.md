---
name: daemonettectl
description: Control local services through the Daemonette daemon with daemonettectl. Use when the user asks to register, start, stop, restart, inspect, or read logs of local development services, watchers, or Docker/Compose stacks on Linux.
---

# daemonettectl

`daemonettectl` is the command-line client of the per-user Daemonette daemon.
The daemon owns the service processes, configuration, metrics, and logs; the
CLI only sends JSON-RPC requests over a Unix socket. The Daemonette GUI talks
to the same daemon, so every client sees one shared state.

## When to use this skill

- Register, edit, remove, start, stop, restart, or inspect local services.
- Read service logs or resource usage (CPU / RAM) without the GUI.
- Operate on Docker containers or Docker Compose stacks managed by Daemonette.
- Work on the same services a Daemonette GUI session is showing.

## Preconditions

- `daemonettectl` must be on `PATH`.
- The daemon must be running:
  - Desktop: it usually starts as a systemd user unit:
    `systemctl --user start daemonette.service`
  - Manual: `daemonette-daemon` (add `--allow-shutdown` only if remote
    shutdown is needed).
  - Headless/SSH: `loginctl enable-linger "$USER"` keeps the user manager (and
    therefore the daemon) alive after logout.
- Do not use `sudo`: the daemon runs as the logged-in user, never as root.

If a command exits with code `3`, the daemon is unreachable. Start it; do not
edit configuration files by hand.

## Golden rules

1. Use `--json` whenever the output will be parsed. stdout then carries only
   data; errors are a single JSON object on stderr.
2. Never edit `~/.config/daemonette/services.json` directly: the daemon is the
   only writer. Use `add`, `update`, `remove`, or `duplicate`.
3. Prefer service ids. Names are resolved only when they are unique; an
   ambiguous name fails with exit code `6`.
4. Pass `--yes --non-interactive` when a command could prompt (for example
   `remove`).
5. Use `--dry-run` to print the JSON-RPC request before a risky change.
6. `logs --follow` and `status --watch` block forever by design. In automation
   wrap them in `timeout` or avoid the follow flag.
7. Branch on exit codes, not on message text.

## Discover the contract

```bash
daemonettectl schema --json
```

This prints the authoritative contract of the installed version: commands,
flags, output shapes, and exit codes. Prefer it over guessing.

## Command map

| Command | Purpose |
| --- | --- |
| `status [SERVICE] [--watch] [--stack STACK]` | Daemon summary + service table, or one service in detail (`list` is an alias). |
| `start SERVICE` / `stop SERVICE` / `restart SERVICE` | Per-service lifecycle. |
| `stop-all` | Stop every running service. |
| `stack start\|stop STACK` | Start or stop every service in a stack. |
| `logs SERVICE [-f] [--limit N] [-t]` | Buffered logs, optionally followed live. |
| `top` | Running services sorted by CPU. |
| `add [OPTIONS]` | Register a service. |
| `update SERVICE [OPTIONS]` | Patch fields; only what you pass changes. |
| `remove SERVICE` | Remove a stopped service (`delete` alias). |
| `duplicate SERVICE [--name NAME]` | Clone a service (`clone` alias). |

Global flags: `--json`, `--no-color`, `--quiet`, `--non-interactive`,
`--yes`, `--dry-run`, `--socket PATH`, `--timeout SECONDS`.

## Workflows

### Inspect

```bash
daemonettectl status
daemonettectl --json status
daemonettectl --json status srv_api
daemonettectl top
```

### Register a service

```bash
daemonettectl add \
  --id srv_api \
  --name "API" \
  --stack shop \
  --dir ~/shop/api \
  --command "npm run dev" \
  --env PORT=3000 \
  --autostart
```

- Process services need `--command`.
- Compose services need `--compose-file` or `--dir`.
- Docker services need `--container` or a `docker run ...` command.
- For full-fidelity payloads (variants, Docker fields, ...) use
  `--file payload.json` with a JSON service object.

### Update a service

```bash
daemonettectl update srv_api --command "npm run dev:watch" --env DEBUG=1
```

Only the fields you pass change. `--env` is merged with the current
environment; other `--env` entries are preserved.

### Lifecycle

```bash
daemonettectl start srv_api
daemonettectl restart srv_api
daemonettectl stack start shop
daemonettectl stop srv_api
daemonettectl stop-all
```

`stop` replies immediately with status `stopping`. Poll `status` (or subscribe
to events) until the service is `stopped` before removing or restarting it.

### Logs

```bash
daemonettectl logs srv_api --limit 200
daemonettectl --json logs srv_api --limit 200
timeout 30 daemonettectl --json logs srv_api -f
```

Logs are persisted per service and survive daemon restarts.

### Remove or duplicate

```bash
daemonettectl duplicate srv_api --name "API Copy"
daemonettectl remove srv_api --yes
```

A running service cannot be removed (exit code `5`); stop it first.

## JSON output shapes

| Command | stdout |
| --- | --- |
| `status` | `{"daemon": DaemonStatus, "services": [ServiceSnapshot]}` |
| `status SERVICE` | `{"service": ServiceSnapshot}` |
| `start` / `stop` / `restart` / `add` / `update` / `duplicate` | `{"service": ServiceSnapshot}` |
| `remove` | `{"removed": true}` |
| `logs --json` | NDJSON: `{"service_id", "timestamp", "text", "is_stderr"}` |
| `top` | `{"services": [ServiceSnapshot]}` |
| `stop-all` | `{"stopped": [id], "failed": [id]}` |
| `stack` | `{"services": [ServiceSnapshot]}` |
| `--dry-run` | `{"dry_run": true, "method": "...", "params": {...}}` |
| error (stderr) | `{"error": {"code": int, "message": string, "exit_code": int}}` |

`ServiceSnapshot` includes `id`, `name`, `stack`, `service_type`, `status`,
`url`, `runtime` (pid, uptime, cpu, memory, last exit), `docker` containers,
and `config`.

## Exit codes

| Code | Meaning | Typical reaction |
| --- | --- | --- |
| 0 | Success | Continue. |
| 1 | Daemon reported a failure | Read the message; check logs. |
| 2 | Usage error | Fix the command; see `--help` or `schema --json`. |
| 3 | Daemon unavailable | Start the daemon; do not edit config files. |
| 4 | Service or stack not found | List services and fix the id. |
| 5 | Invalid state (already running, not running, duplicate id) | Stop/start as needed or pick another id. |
| 6 | Invalid input (bad fields, ambiguous name) | Fix the payload or use the service id. |
| 7 | Timeout | Retry once; the daemon may be busy. |
| 8 | Internal/protocol error | Report it with the command output. |
| 130 | Interrupted (SIGINT/SIGTERM) | Expected when stopping `--watch`/`--follow`. |

## Safety notes

- The daemon keeps services running when the CLI exits. Killing the CLI does
  not stop anything.
- Multiple clients share the state: changes are immediately visible to the GUI
  and other agents.
- Docker support expects rootless Docker or Podman. Do not use `sudo`.
- Do not stop services you did not start unless the user asked for it.
