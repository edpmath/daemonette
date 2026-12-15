/* src/cli/cli_client.vala
 * Synchronous command-line bridge over the asynchronous IPC client. The CLI
 * is short-lived: one connection, one request, then exit.
 */

namespace Daemonette.Cli {

    public class CliClient : Object {
        public Ipc.IpcClient client { get; private set; }
        public string socket_path { get; private set; }

        private int timeout_seconds;

        private Json.Object? last_result = null;
        private Ipc.RpcError? last_error = null;
        private string? connect_error = null;
        private bool completed = false;

        public CliClient (string? socket_path, int timeout_seconds) {
            this.client = new Ipc.IpcClient (socket_path);
            this.socket_path = this.client.socket_path;
            this.timeout_seconds = timeout_seconds;
            this.client.request_timeout_ms = (uint) timeout_seconds * 1000;
        }

        public bool connect_to_daemon (out string error_message) {
            error_message = "";
            completed = false;
            connect_error = null;
            var loop = new GLib.MainLoop ();

            client.connect_to_daemon.begin ((object, result) => {
                try {
                    client.connect_to_daemon.end (result);
                } catch (GLib.Error e) {
                    connect_error = e.message;
                }
                completed = true;
                if (loop.is_running ()) {
                    loop.quit ();
                }
            });

            if (!completed) {
                run_loop (loop, loop_timeout_ms ());
            }

            if (!completed) {
                error_message = "connection timed out";
                return false;
            }
            if (connect_error != null) {
                error_message = connect_error;
                return false;
            }
            if (client.state != Ipc.ClientState.CONNECTED) {
                return false;
            }
            return send_handshake (out error_message);
        }

        /**
         * Announces this client to the daemon (name, version, protocol) so the
         * server can log who is connected and reject incompatible clients.
         */
        private bool send_handshake (out string error_message) {
            error_message = "";
            last_error = null;
            completed = false;
            var loop = new GLib.MainLoop ();

            client.handshake ("daemonettectl", APP_VERSION, (node, call_error) => {
                last_error = call_error;
                completed = true;
                if (loop.is_running ()) {
                    loop.quit ();
                }
            });

            if (!completed) {
                run_loop (loop, loop_timeout_ms ());
            }
            if (last_error == null) {
                return true;
            }
            error_message = last_error.message;
            return false;
        }

        public bool call (string method, Json.Object? params,
                          out Json.Object? result, out Ipc.RpcError? error) {
            result = null;
            error = null;
            last_result = null;
            last_error = null;
            completed = false;
            var loop = new GLib.MainLoop ();

            client.call (method, params, (node, call_error) => {
                last_error = call_error;
                if (node != null && node.get_node_type () == Json.NodeType.OBJECT) {
                    last_result = node.dup_object ();
                }
                completed = true;
                if (loop.is_running ()) {
                    loop.quit ();
                }
            });

            if (!completed) {
                run_loop (loop, loop_timeout_ms ());
            }

            if (!completed && last_error == null) {
                last_error = new Ipc.RpcError ((int) Ipc.ErrorCode.CLIENT_TIMEOUT,
                    "Timed out waiting for the daemon");
            }
            result = last_result;
            error = last_error;
            return error == null;
        }

        public bool subscribe (string[] events, string? service_id, out Ipc.RpcError? error) {
            error = null;
            last_error = null;
            completed = false;
            var loop = new GLib.MainLoop ();

            client.subscribe_events (events, service_id, (node, call_error) => {
                last_error = call_error;
                completed = true;
                if (loop.is_running ()) {
                    loop.quit ();
                }
            });

            if (!completed) {
                run_loop (loop, loop_timeout_ms ());
            }
            error = last_error;
            return error == null;
        }

        /**
         * Runs the main loop until SIGINT/SIGTERM or until the daemon
         * connection drops. Used by --watch and --follow. Returns
         * DAEMON_UNAVAILABLE when the connection was lost.
         */
        public int run_until_interrupted () {
            var loop = new GLib.MainLoop ();
            bool daemon_lost = false;
            ulong disconnect_handler = client.disconnected.connect (() => {
                daemon_lost = true;
                loop.quit ();
            });
            GLib.Unix.signal_add (Posix.Signal.INT, () => {
                loop.quit ();
                return GLib.Source.REMOVE;
            });
            GLib.Unix.signal_add (Posix.Signal.TERM, () => {
                loop.quit ();
                return GLib.Source.REMOVE;
            });
            loop.run ();
            client.disconnect (disconnect_handler);
            return daemon_lost ? (int) ExitCode.DAEMON_UNAVAILABLE : (int) ExitCode.INTERRUPTED;
        }

        public void close () {
            client.close ();
        }

        private uint loop_timeout_ms () {
            return (uint) timeout_seconds * 1000 + 1000;
        }

        public static bool run_loop (GLib.MainLoop loop, uint timeout_ms) {
            bool timed_out = false;
            uint timeout_id = GLib.Timeout.add (timeout_ms, () => {
                timed_out = true;
                loop.quit ();
                return GLib.Source.REMOVE;
            });

            loop.run ();

            if (!timed_out) {
                GLib.Source.remove (timeout_id);
            }
            return !timed_out;
        }
    }
}
