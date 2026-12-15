/* src/ipc/client.vala
 * Asynchronous JSON-RPC client for the Daemonette control socket with
 * request correlation, timeouts, subscriptions, and optional reconnection.
 */

namespace Daemonette.Ipc {

    public enum ClientState {
        DISCONNECTED,
        CONNECTING,
        CONNECTED
    }

    public delegate void ClientCallCallback (Json.Node? result, RpcError? error);

    public class IpcClient : Object {
        public signal void state_changed (ClientState state);
        public signal void connected ();
        public signal void disconnected ();
        public signal void reconnected ();
        public signal void connection_failed (string message);
        public signal void protocol_error (string message);
        public signal void server_error (RpcError error);
        public signal void event_received (string event_name, Json.Object params);
        public signal void log_event (string service_id, string text, bool is_stderr, string timestamp);
        public signal void service_event (string service_id, Json.Object params);
        public signal void daemon_event (Json.Object params);

        public string socket_path { get; private set; }
        public ClientState state { get; private set; default = ClientState.DISCONNECTED; }
        public bool auto_reconnect { get; set; default = false; }
        public uint request_timeout_ms { get; set; default = 30000; }
        public uint reconnect_initial_delay_ms { get; set; default = 250; }
        public uint reconnect_max_delay_ms { get; set; default = 5000; }

        private JsonLineConnection? connection = null;
        private GLib.Cancellable? connect_cancellable = null;
        private Gee.HashMap<string, PendingCall> pending_calls = new Gee.HashMap<string, PendingCall> ();
        private Gee.ArrayList<ClientSubscription> desired_subscriptions = new Gee.ArrayList<ClientSubscription> ();
        private int64 next_request_id = 0;
        private bool closing = false;
        private bool ever_connected = false;
        private uint reconnect_source_id = 0;
        private uint reconnect_attempts = 0;

        private class PendingCall : Object {
            public RpcId id;
            public ClientCallCallback? callback;
            public uint timeout_id = 0;

            public PendingCall (RpcId id, owned ClientCallCallback? callback) {
                this.id = id;
                this.callback = (owned) callback;
            }
        }

        private class ClientSubscription : Object {
            public Gee.ArrayList<string> events;
            public string? service_id;

            public ClientSubscription (Gee.Collection<string> events, string? service_id) {
                this.events = new Gee.ArrayList<string> ();
                this.events.add_all (events);
                this.service_id = service_id;
            }

            public bool matches (Gee.Collection<string> other_events, string? other_service_id) {
                if (service_id != other_service_id) {
                    return false;
                }
                if (events.size != other_events.size) {
                    return false;
                }

                foreach (var event_name in other_events) {
                    if (!events.contains (event_name)) {
                        return false;
                    }
                }
                return true;
            }
        }

        public IpcClient (string? custom_socket_path = null) {
            if (custom_socket_path != null && custom_socket_path.strip () != "") {
                socket_path = custom_socket_path.strip ();
            } else {
                socket_path = Paths.control_socket_path ();
            }
        }

        public void start () {
            if (state != ClientState.DISCONNECTED) {
                return;
            }

            auto_reconnect = true;
            closing = false;
            reconnect_attempts = 0;
            attempt_connect.begin ();
        }

        public async bool connect_to_daemon () throws GLib.Error {
            if (state == ClientState.CONNECTED) {
                return true;
            }
            if (state == ClientState.CONNECTING) {
                throw new GLib.IOError.BUSY ("An IPC connection attempt is already in progress");
            }

            closing = false;
            cancel_reconnect ();
            update_state (ClientState.CONNECTING);

            var socket_client = new GLib.SocketClient ();
            socket_client.set_family (GLib.SocketFamily.UNIX);
            socket_client.set_timeout (5);

            connect_cancellable = new GLib.Cancellable ();
            GLib.SocketConnection socket;
            try {
                socket = yield socket_client.connect_async (
                    new GLib.UnixSocketAddress (socket_path),
                    connect_cancellable
                );
            } catch (GLib.Error e) {
                connect_cancellable = null;
                update_state (ClientState.DISCONNECTED);
                throw e;
            }

            connect_cancellable = null;
            if (closing) {
                close_socket (socket);
                update_state (ClientState.DISCONNECTED);
                return false;
            }

            attach_connection (socket);
            update_state (ClientState.CONNECTED);

            bool was_reconnect = ever_connected;
            ever_connected = true;
            reconnect_attempts = 0;

            connected ();
            if (was_reconnect) {
                reconnected ();
            }
            resubscribe_all ();
            return true;
        }

        private void attach_connection (GLib.SocketConnection socket) {
            var line_connection = new JsonLineConnection (socket);
            // Method delegates keep the connection weakly referenced; a
            // capturing lambda would create a reference cycle.
            line_connection.frame_received.connect (on_line_frame_received);
            line_connection.closed.connect (on_line_closed);
            line_connection.framing_failed.connect (on_line_framing_failed);
            line_connection.io_error.connect (on_line_io_error);

            connection = line_connection;
            line_connection.start ();
        }

        private void on_line_frame_received (JsonLineConnection source, string line) {
            handle_frame (line);
        }

        private void on_line_closed (JsonLineConnection source) {
            handle_connection_closed (source);
        }

        private void on_line_framing_failed (JsonLineConnection source, string reason) {
            protocol_error (reason);
        }

        private void on_line_io_error (JsonLineConnection source, string message) {
            connection_failed (message);
        }

        private void handle_connection_closed (JsonLineConnection source) {
            if (connection != source) {
                return;
            }

            connection = null;
            if (closing) {
                return;
            }

            update_state (ClientState.DISCONNECTED);
            fail_pending (new RpcError ((int) ErrorCode.CLIENT_CLOSED,
                "Control socket connection closed"));
            disconnected ();

            if (auto_reconnect) {
                schedule_reconnect ();
            }
        }

        public void close () {
            bool was_active = (state != ClientState.DISCONNECTED);

            closing = true;
            auto_reconnect = false;
            cancel_reconnect ();

            if (connect_cancellable != null) {
                connect_cancellable.cancel ();
                connect_cancellable = null;
            }

            var active_connection = connection;
            connection = null;
            if (active_connection != null) {
                active_connection.close ();
            }

            fail_pending (new RpcError ((int) ErrorCode.CLIENT_CLOSED, "IPC client closed"));
            update_state (ClientState.DISCONNECTED);

            if (was_active) {
                disconnected ();
            }
        }

        public void call (string method, Json.Object? params, owned ClientCallCallback? callback = null) {
            if (state != ClientState.CONNECTED || connection == null) {
                deliver_error ((owned) callback, new RpcError ((int) ErrorCode.CLIENT_NOT_CONNECTED,
                    "IPC client is not connected"));
                return;
            }

            next_request_id++;
            var id = new RpcId.from_int (next_request_id);
            var pending = new PendingCall (id, (owned) callback);
            pending_calls.set (id.key, pending);

            if (request_timeout_ms > 0) {
                pending.timeout_id = GLib.Timeout.add (request_timeout_ms, () => {
                    handle_request_timeout (pending);
                    return GLib.Source.REMOVE;
                });
            }

            var request = new RpcRequest (method, id, params);
            connection.send_json (request.to_json_node ());
        }

        /**
         * Announces this client to the daemon (name, version, protocol).
         * The callback receives the server info object, or a
         * PROTOCOL_MISMATCH error when the daemon speaks another protocol.
         */
        public void handshake (string client_name, string client_version,
                               owned ClientCallCallback? callback = null) {
            var params = new Json.Object ();
            params.set_string_member ("client", client_name);
            params.set_string_member ("version", client_version);
            params.set_string_member ("protocol", PROTOCOL_VERSION);
            call (Methods.HANDSHAKE, params, (owned) callback);
        }

        private void handle_request_timeout (PendingCall pending) {
            pending.timeout_id = 0;
            if (!pending_calls.has_key (pending.id.key)) {
                return;
            }

            pending_calls.unset (pending.id.key);
            if (pending.callback == null) {
                return;
            }

            pending.callback (null, new RpcError ((int) ErrorCode.CLIENT_TIMEOUT,
                "IPC request timed out: " + pending.id.key));
        }

        public void subscribe_events (string[] events, string? service_id = null,
                                      owned ClientCallCallback? callback = null) {
            var event_list = new Gee.ArrayList<string> ();
            foreach (var event_name in events) {
                event_list.add (event_name);
            }

            var subscription = new ClientSubscription (event_list, service_id);
            if (!has_desired_subscription (event_list, service_id)) {
                desired_subscriptions.add (subscription);
            }

            if (state != ClientState.CONNECTED) {
                deliver_error ((owned) callback, new RpcError ((int) ErrorCode.CLIENT_NOT_CONNECTED,
                    "IPC client is not connected"));
                return;
            }

            send_subscription_request (subscription, (result, error) => {
                if (error != null) {
                    remove_desired_subscription (event_list, service_id);
                }
                if (callback != null) {
                    callback (result, error);
                }
            });
        }

        public void unsubscribe_events (string[] events, string? service_id = null,
                                        owned ClientCallCallback? callback = null) {
            var event_list = new Gee.ArrayList<string> ();
            foreach (var event_name in events) {
                event_list.add (event_name);
            }

            remove_desired_subscription (event_list, service_id);
            if (state != ClientState.CONNECTED) {
                deliver_error ((owned) callback, new RpcError ((int) ErrorCode.CLIENT_NOT_CONNECTED,
                    "IPC client is not connected"));
                return;
            }

            var params = build_subscription_params (event_list, service_id);
            call (Methods.UNSUBSCRIBE, params, (owned) callback);
        }

        private void send_subscription_request (ClientSubscription subscription,
                                                owned ClientCallCallback? callback) {
            var params = build_subscription_params (subscription.events, subscription.service_id);
            call (Methods.SUBSCRIBE, params, (owned) callback);
        }

        private static Json.Object build_subscription_params (Gee.Collection<string> events,
                                                              string? service_id) {
            var params = new Json.Object ();
            var array = new Json.Array ();
            foreach (var event_name in events) {
                array.add_string_element (event_name);
            }
            params.set_array_member ("events", array);

            if (service_id != null) {
                params.set_string_member ("service_id", service_id);
            }
            return params;
        }

        private void resubscribe_all () {
            foreach (var subscription in desired_subscriptions) {
                send_subscription_request (subscription, null);
            }
        }

        private bool has_desired_subscription (Gee.Collection<string> events, string? service_id) {
            foreach (var subscription in desired_subscriptions) {
                if (subscription.matches (events, service_id)) {
                    return true;
                }
            }
            return false;
        }

        private void remove_desired_subscription (Gee.Collection<string> events, string? service_id) {
            for (int index = desired_subscriptions.size - 1; index >= 0; index--) {
                if (!desired_subscriptions[index].matches (events, service_id)) {
                    continue;
                }
                desired_subscriptions.remove_at (index);
            }
        }

        private void handle_frame (string line) {
            var parser = new Json.Parser ();
            try {
                parser.load_from_data (line, -1);
            } catch (GLib.Error e) {
                protocol_error ("Invalid JSON from daemon: " + e.message);
                return;
            }

            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                protocol_error ("Expected a JSON-RPC object from daemon");
                return;
            }

            var object = root.get_object ();
            if (object.has_member ("method")) {
                handle_notification (object);
                return;
            }

            RpcResponse response;
            try {
                response = RpcResponse.parse (object);
            } catch (ProtocolError e) {
                protocol_error (e.message);
                return;
            }

            handle_response (response);
        }

        private void handle_notification (Json.Object object) {
            RpcNotification notification;
            try {
                notification = RpcNotification.parse (object);
            } catch (ProtocolError e) {
                protocol_error (e.message);
                return;
            }

            if (!notification.method.has_prefix ("event.")) {
                return;
            }

            var params = notification.params;
            if (params == null) {
                return;
            }

            string event_name = notification.method.substring (6);
            event_received (event_name, params);

            switch (event_name) {
                case Events.LOG:
                    emit_log_event (params);
                    return;
                case Events.SERVICE:
                    emit_service_event (params);
                    return;
                case Events.DAEMON:
                    daemon_event (params);
                    return;
                default:
                    return;
            }
        }

        private void emit_log_event (Json.Object params) {
            string service_id = JsonRpc.optional_string (params, "service_id") ?? "";
            string text = JsonRpc.optional_string (params, "text") ?? "";
            bool is_stderr = JsonRpc.optional_bool (params, "is_stderr");
            string timestamp = JsonRpc.optional_string (params, "timestamp") ?? "";
            log_event (service_id, text, is_stderr, timestamp);
        }

        private void emit_service_event (Json.Object params) {
            string service_id = JsonRpc.optional_string (params, "service_id") ?? "";
            service_event (service_id, params);
        }

        private void handle_response (RpcResponse response) {
            var error = response.error;
            if (error != null) {
                handle_error_response (response.id, error);
                return;
            }

            if (response.id == null) {
                protocol_error ("Response without a matching id");
                return;
            }

            var pending = take_pending (response.id);
            if (pending == null || pending.callback == null) {
                return;
            }

            Json.Node? result = null;
            if (response.result != null) {
                result = JsonRpc.object_to_node (response.result);
            }
            pending.callback (result, null);
        }

        private void handle_error_response (RpcId? id, RpcError error) {
            if (id == null) {
                server_error (error);
                return;
            }

            var pending = take_pending (id);
            if (pending == null || pending.callback == null) {
                return;
            }
            pending.callback (null, error);
        }

        private PendingCall? take_pending (RpcId id) {
            var pending = pending_calls.get (id.key);
            if (pending == null) {
                return null;
            }

            pending_calls.unset (id.key);
            cancel_pending_timeout (pending);
            return pending;
        }

        private static void cancel_pending_timeout (PendingCall pending) {
            if (pending.timeout_id == 0) {
                return;
            }
            GLib.Source.remove (pending.timeout_id);
            pending.timeout_id = 0;
        }

        private void fail_pending (RpcError error) {
            if (pending_calls.is_empty) {
                return;
            }

            var calls = new Gee.ArrayList<PendingCall> ();
            foreach (var pending in pending_calls.values) {
                calls.add (pending);
            }
            pending_calls.clear ();

            foreach (var pending in calls) {
                cancel_pending_timeout (pending);
                if (pending.callback == null) {
                    continue;
                }
                pending.callback (null, error);
            }
        }

        private void update_state (ClientState new_state) {
            if (state == new_state) {
                return;
            }
            state = new_state;
            state_changed (new_state);
        }

        private void schedule_reconnect () {
            if (!auto_reconnect || closing || reconnect_source_id != 0 || connect_cancellable != null) {
                return;
            }

            uint delay = reconnect_delay_for_attempt ();
            reconnect_attempts++;
            reconnect_source_id = GLib.Timeout.add (delay, () => {
                reconnect_source_id = 0;
                attempt_connect.begin ();
                return GLib.Source.REMOVE;
            });
        }

        private uint reconnect_delay_for_attempt () {
            uint max_delay = reconnect_max_delay_ms > 0 ? reconnect_max_delay_ms : 1;
            uint delay = reconnect_initial_delay_ms > 0 ? reconnect_initial_delay_ms : 1;
            for (uint attempt = 0; attempt < reconnect_attempts; attempt++) {
                if (delay >= max_delay) {
                    return max_delay;
                }
                delay *= 2;
            }
            return delay < max_delay ? delay : max_delay;
        }

        private void cancel_reconnect () {
            if (reconnect_source_id == 0) {
                return;
            }
            GLib.Source.remove (reconnect_source_id);
            reconnect_source_id = 0;
        }

        private async void attempt_connect () {
            try {
                yield connect_to_daemon ();
            } catch (GLib.Error e) {
                if (!closing) {
                    connection_failed (e.message);
                }
                schedule_reconnect ();
            }
        }

        private static void close_socket (GLib.SocketConnection socket) {
            try {
                socket.close (null);
            } catch (GLib.Error e) {
                // The socket may already be gone after a failed connect.
            }
        }

        private static void deliver_error (owned ClientCallCallback? callback, RpcError error) {
            if (callback == null) {
                return;
            }
            callback (null, error);
        }
    }
}
