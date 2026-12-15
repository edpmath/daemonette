# Daemonette IPC protocol

Version: 1 (JSON-RPC 2.0 over NDJSON on a per-user Unix socket)

This document is the contract between `daemonette-daemon` and its clients:
`daemonette` (GUI), `daemonettectl` (CLI), and the future MCP bridge.
The daemon is the only process allowed to write `services.json` or manage
service processes. Clients observe and control state exclusively through this
protocol.

## Transport

* Unix stream socket at `$XDG_RUNTIME_DIR/daemonette/control.sock`.
* Fallback when `XDG_RUNTIME_DIR` is unavailable:
  `$XDG_STATE_HOME/daemonette/run/control.sock` (or
  `~/.local/state/daemonette/run/control.sock`).
* The runtime directory is created with mode `0700` and the socket with mode
  `0600`.
* The server reads `SO_PEERCRED` and rejects connections from any UID other
  than the daemon user.
* The socket path must fit the Linux `sun_path` limit (107 bytes). The daemon
  refuses to start with a longer path.

## Framing

Every message is one UTF-8 JSON object followed by a single `\n`:

```
{"jsonrpc":"2.0","id":1,"method":"system.ping"}\n
```

Rules:

* LF (`\n`) terminates a frame; a preceding CR (`\r\n`) is accepted.
* Empty lines are ignored.
* A frame larger than 1 MiB (`MAX_FRAME_BYTES`) closes the connection.
* JSON-RPC batches (top-level arrays) are not supported and return
  `-32600`.
* `params` must be a JSON object or omitted. Array params are rejected with
  `-32602`.
* Request and response `id` values must be strings or integers. Notifications
  omit `id`. The server echoes the original id type.
* Results are JSON objects or `null`. This keeps client and server payloads
  explicit and evolvable.

## Message flow

A client normally:

1. Connects to the socket.
2. Sends `system.handshake`.
3. Sends requests (for example `services.list` or `services.start`).
4. Optionally subscribes to events with `system.subscribe`.
5. Sends `system.unsubscribe` or simply disconnects.

Requests can be sent without a handshake for simple probes, but GUI and CLI
clients send it so the daemon can log the client name and version.

## Handshake

`system.handshake`

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "method": "system.handshake",
  "params": {
    "client": "daemonettectl",
    "version": "1.4.3",
    "protocol": "1"
  }
}
```

Result:

```json
{
  "jsonrpc": "2.0",
  "id": 1,
  "result": {
    "server": "daemonette-daemon",
    "version": "1.4.3",
    "protocol": "1",
    "pid": 12345,
    "uid": 1000,
    "peer_uid": 1000,
    "started_at": "2026-12-12T10:00:00+0000",
    "socket": "/run/user/1000/daemonette/control.sock"
  }
}
```

If `protocol` is present and differs from `"1"`, the server replies with
`-32002` (`PROTOCOL_MISMATCH`) and a `data.supported` field.

## System methods

| Method | Params | Result |
| --- | --- | --- |
| `system.ping` | none | `{ "pong": true, "timestamp": "..." }` |
| `system.handshake` | optional `client`, `version`, `protocol` | server info object |
| `system.subscribe` | `events` (array), optional `service_id` | `{ "status": "subscribed", "events": [...] }` |
| `system.unsubscribe` | optional `events`, optional `service_id` | `{ "status": "unsubscribed" }` |
| `system.shutdown` | none | `{ "shutting_down": true }` if enabled |

`events` accepts `daemon`, `service`, and `log`. The optional `service_id`
narrows `service` and `log` events to one service. A subscription without
`service_id` receives events for every service in that category.

`system.unsubscribe` without `events` clears every subscription. With only a
`service_id` it removes that service's subscriptions, and with `events` it
removes the matching event filters (optionally narrowed by `service_id`).

`system.shutdown` is disabled by default and returns `-32003` unless the
daemon was started with remote shutdown enabled.

## Daemon methods

These methods are implemented by the daemon layer (DAE-11). They are listed
here so CLI, GUI, and MCP clients share one contract.

| Method | Params | Result |
| --- | --- | --- |
| `daemon.status` | none | daemon summary with uptime and service counts |
| `services.list` | optional `stack`, optional `include_config` | `{ "services": [ServiceSnapshot] }` |
| `services.get` | `id` | `{ "service": ServiceSnapshot }` |
| `services.start` | `id`, optional `variant_id` | `{ "service": ServiceSnapshot }` |
| `services.stop` | `id` | `{ "service": ServiceSnapshot }` |
| `services.restart` | `id`, optional `variant_id` | `{ "service": ServiceSnapshot }` |
| `services.stack.start` | `stack` | `{ "services": [ServiceSnapshot] }` |
| `services.stack.stop` | `stack` | `{ "services": [ServiceSnapshot] }` |
| `services.logs` | `id`, optional `limit` | `{ "lines": [LogLine] }` |
| `services.logs.clear` | `id` | `{ "cleared": true }` |
| `services.add` | `service` object | `{ "service": ServiceSnapshot }` |
| `services.update` | `service` object | `{ "service": ServiceSnapshot }` |
| `services.remove` | `id` | `{ "removed": true }` |
| `services.duplicate` | `id`, optional `name` | `{ "service": ServiceSnapshot }` |
| `config.get` | none | `{ "settings": Settings, "services": [ServiceConfig] }` |
| `config.set` | optional `settings`, optional `services` | `{ "settings": Settings }` |

Service errors use application codes in the `-32000..-32099` range, for
example `SERVICE_NOT_FOUND`, `SERVICE_NOT_RUNNING`, or `INVALID_SERVICE`.
See [Error codes](#error-codes) for the complete list.

`services.update` is rejected with `SERVICE_ALREADY_RUNNING` while the service
is running: the live process keeps its old command and environment, so an
edit would be misleading. Stop the service first. `config.set` with a
`services` array likewise requires every service to be stopped.

### ServiceSnapshot

```json
{
  "id": "srv_front",
  "name": "Frontend",
  "stack": "shop",
  "service_type": "process",
  "status": "running",
  "active_variant_id": null,
  "url": "http://localhost:5173",
  "config": {
    "working_directory": "/home/me/shop/front",
    "command": "npm run dev",
    "use_shell": true,
    "load_dotenv": true,
    "auto_restart": false,
    "autostart": false,
    "environment": {},
    "variants": []
  },
  "runtime": {
    "pid": 4321,
    "pgid": 4321,
    "started_at": "2026-12-12T10:01:00+0000",
    "uptime_seconds": 42,
    "cpu_percent": 1.5,
    "memory_rss_bytes": 104857600,
    "last_exit_code": null,
    "last_exit_at": null,
    "restart_count": 0
  },
  "docker": {
    "containers": []
  }
}
```

`config` is omitted when `include_config` is false. `runtime` is always
present and uses `null` for values that do not apply to stopped services or
Docker-backed services.

### LogLine

```json
{
  "timestamp": "2026-12-12T10:01:05+0000",
  "text": "ready in 320 ms",
  "is_stderr": false
}
```

## Events

Events are JSON-RPC notifications pushed by the daemon. Their method names
use the `event.` prefix.

| Method | Params |
| --- | --- |
| `event.daemon` | daemon state object |
| `event.service` | `{ "service_id": "...", "service": ServiceSnapshot }`, or `{ "service_id": "...", "removed": true }` after a removal |
| `event.log` | `{ "service_id": "...", "timestamp": "...", "text": "...", "is_stderr": false }` |

Example log event:

```json
{
  "jsonrpc": "2.0",
  "method": "event.log",
  "params": {
    "service_id": "srv_front",
    "timestamp": "2026-12-12T10:01:05+0000",
    "text": "ready in 320 ms",
    "is_stderr": false
  }
}
```

`logs -f` is implemented by subscribing to `log` for one service and printing
each `event.log` payload. The daemon may coalesce lines only when the client
subscribes without a service id; the CLI always subscribes per service.

`services.logs` returns the daemon's in-memory tail. At startup the daemon
reloads the newest persisted JSON Lines (bounded by `settings.max_log_lines`)
into that buffer, so history survives daemon restarts. When `limit` is omitted
the daemon returns at most 200 lines; `limit: 0` returns the whole buffer.

## Error codes

| Code | Name | Meaning |
| --- | --- | --- |
| -32700 | `PARSE_ERROR` | Frame is not valid JSON |
| -32600 | `INVALID_REQUEST` | Not a valid JSON-RPC request |
| -32601 | `METHOD_NOT_FOUND` | Unknown method |
| -32602 | `INVALID_PARAMS` | Invalid or missing params |
| -32603 | `INTERNAL_ERROR` | Unexpected server failure |
| -32002 | `PROTOCOL_MISMATCH` | Unsupported protocol version |
| -32003 | `SHUTDOWN_DISABLED` | Remote shutdown is disabled |
| -32010 | `SERVICE_NOT_FOUND` | Unknown service id |
| -32011 | `SERVICE_NOT_RUNNING` | The service is not running |
| -32012 | `SERVICE_ALREADY_RUNNING` | The service is already running (also used when a configuration change requires all services stopped) |
| -32013 | `INVALID_SERVICE` | Service fields or type are invalid |
| -32014 | `STACK_NOT_FOUND` | Unknown stack name |
| -32015 | `START_FAILED` | The process or container could not be started |
| -32016 | `INVALID_SETTINGS` | Settings are outside their allowed range |
| -32017 | `CONFIG_LOAD_FAILED` | `services.json` exists but could not be parsed |
| -32018 | `CONFIG_SAVE_FAILED` | The configuration could not be persisted |
| -32019 | `SERVICE_ALREADY_EXISTS` | A service with that id already exists |
| -32090 | `CLIENT_NOT_CONNECTED` | Client-side: no socket connection |
| -32091 | `CLIENT_TIMEOUT` | Client-side: request timed out |
| -32092 | `CLIENT_CLOSED` | Client-side: connection closed |
| -32093 | `CLIENT_PROTOCOL_ERROR` | Client-side: malformed server message |
| -32094 | `OPERATION_CANCELLED` | Client-side: the user aborted a confirmed action |

Error responses use the standard JSON-RPC shape:

```json
{
  "jsonrpc": "2.0",
  "id": 7,
  "error": {
    "code": -32601,
    "message": "Method not found: services.nope",
    "data": {}
  }
}
```

## Reconnection

Clients should treat the socket as disposable:

* Pending requests fail with `CLIENT_CLOSED` when the socket drops.
* A reconnecting client re-sends its desired subscriptions after the new
  connection is established.
* Subscriptions are per connection; the server discards them on disconnect.
* The CLI uses short-lived connections. The GUI keeps one connection and
  reconnects with exponential backoff (250 ms to 5 s by default).

## Security

The daemon runs as the logged-in user, never as root. The socket directory
and peer UID checks prevent other local users from issuing commands. Service
processes inherit the user's privileges, and Docker support is expected to use
rootless Docker or Podman; no part of this protocol requires root.
