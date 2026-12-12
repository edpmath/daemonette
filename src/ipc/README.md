# IPC layer

Reserved for the JSON-RPC 2.0 protocol, NDJSON framing, Unix-socket server, and
client used by `daemonette-daemon`, `daemonettectl`, and the GUI.

Implemented in DAE-10. Keep this layer free of GTK so it can be reused by the
headless daemon and CLI.
