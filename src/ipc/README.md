# IPC layer

JSON-RPC 2.0 over NDJSON on the per-user control socket. This layer is free of
GTK so the daemon, CLI, GUI, and the future MCP bridge can share it.

| File | Responsibility |
| --- | --- |
| `protocol.vala` | JSON-RPC message model, ids, errors, method and event names |
| `framing.vala` | Incremental NDJSON framing with a 1 MiB frame limit |
| `json_line_connection.vala` | Asynchronous framing, read loop, and serialized writes |
| `server.vala` | Unix socket server, peer UID validation, dispatch, subscriptions |
| `client.vala` | Async client, request correlation, timeouts, reconnection |

The wire contract is documented in [`docs/ipc-protocol.md`](../../docs/ipc-protocol.md).
