/* src/ipc/server.vala
 * Per-user Unix-socket JSON-RPC server with peer credential checks,
 * subscription filtering, and asynchronous request dispatch.
 */

namespace Daemonette.Ipc {

    public interface IpcRequestHandler : Object {
        public abstract async void handle_request (IpcConnection connection, RpcRequest request);
    }

    public class IpcConnection : JsonLineConnection {
        public uint peer_uid { get; private set; }
        public string? client_name { get; set; default = null; }
        public string? client_version { get; set; default = null; }

        public IpcConnection (GLib.SocketConnection socket, uint peer_uid) {
            base (socket);
            this.peer_uid = peer_uid;
        }

        public void send_response (RpcId? id, Json.Object? result) {
            if (id == null) {
                return;
            }

            var response = new RpcResponse.success (id, result);
            send_json (response.to_json_node ());
        }

        public void send_error (RpcId? id, int code, string message, Json.Object? data = null) {
            var response = new RpcResponse.failure (id, new RpcError (code, message, data));
            send_json (response.to_json_node ());
        }

        public void reply (RpcRequest request, Json.Object? result) {
            if (request.is_notification || request.id == null) {
                return;
            }
            send_response (request.id, result);
        }

        public void reply_error (RpcRequest request, int code, string message, Json.Object? data = null) {
            if (request.is_notification) {
                return;
            }
            send_error (request.id, code, message, data);
        }

        public void reply_method_not_found (RpcRequest request) {
            reply_error (request, (int) ErrorCode.METHOD_NOT_FOUND,
                "Method not found: " + request.method);
        }

        public void send_notification (string method, Json.Object? params) {
            var notification = new RpcNotification (method, params);
            send_json (notification.to_json_node ());
        }
    }

    public class IpcServer : Object {
        public const int MAX_SOCKET_PATH_BYTES = 107;

        public signal void client_connected (IpcConnection connection);
        public signal void client_disconnected (IpcConnection connection);
        public signal void shutdown_requested ();

        public string socket_path { get; private set; }
        public string server_name { get; set; default = SERVER_NAME; }
        public string server_version { get; set; default = ""; }
        public bool allow_shutdown { get; set; default = false; }
        public bool running { get; private set; default = false; }
        public IpcRequestHandler? handler { get; set; default = null; }

        private GLib.SocketService? service = null;
        private Gee.ArrayList<IpcConnection> clients = new Gee.ArrayList<IpcConnection> ();
        private Gee.HashMap<IpcConnection, Gee.ArrayList<Subscription>> subscriptions = new Gee.HashMap<IpcConnection, Gee.ArrayList<Subscription>> ();
        private GLib.DateTime started_at = new GLib.DateTime.now_local ();
        private bool owns_socket = false;

        private class Subscription : Object {
            public string event_name;
            public string? service_id;

            public Subscription (string event_name, string? service_id) {
                this.event_name = event_name;
                this.service_id = service_id;
            }
        }

        public IpcServer (string? custom_socket_path = null) {
            this.socket_path = resolve_socket_path (custom_socket_path);
        }

        private static string resolve_socket_path (string? custom_socket_path) {
            if (custom_socket_path != null && custom_socket_path.strip () != "") {
                return custom_socket_path.strip ();
            }
            return Paths.control_socket_path ();
        }

        public int client_count {
            get {
                return clients.size;
            }
        }

        public bool start () throws GLib.Error {
            if (running) {
                return true;
            }

            validate_socket_path ();
            string directory = GLib.Path.get_dirname (socket_path);
            if (!Paths.ensure_private_directory (directory)) {
                throw new GLib.IOError.FAILED ("Could not create private runtime directory: " + directory);
            }

            remove_stale_socket ();

            service = new GLib.SocketService ();
            service.set_backlog (32);
            service.incoming.connect ((connection, source_object) => accept_connection (connection));

            try {
                bind_socket (service);
            } catch (GLib.Error e) {
                cleanup_failed_start ();
                throw e;
            }

            running = true;
            owns_socket = true;
            return true;
        }

        private void bind_socket (GLib.SocketService socket_service) throws GLib.Error {
            var address = new GLib.UnixSocketAddress (socket_path);
            GLib.SocketAddress effective_address;
            bool added = socket_service.add_address (
                address,
                GLib.SocketType.STREAM,
                GLib.SocketProtocol.DEFAULT,
                null,
                out effective_address
            );
            if (!added) {
                throw new GLib.IOError.FAILED ("Could not bind control socket: " + socket_path);
            }

            if (GLib.FileUtils.chmod (socket_path, 0600) != 0) {
                throw new GLib.IOError.PERMISSION_DENIED (
                    "Could not restrict control socket permissions: " + socket_path
                );
            }

            socket_service.start ();
        }

        private void cleanup_failed_start () {
            if (service != null) {
                service.close ();
                service = null;
            }

            if (GLib.FileUtils.test (socket_path, GLib.FileTest.EXISTS)) {
                GLib.FileUtils.unlink (socket_path);
            }
        }

        private void validate_socket_path () throws GLib.Error {
            if (socket_path.length == 0) {
                throw new GLib.IOError.INVALID_ARGUMENT ("Control socket path is empty");
            }
            if (socket_path.length > MAX_SOCKET_PATH_BYTES) {
                throw new GLib.IOError.INVALID_ARGUMENT (
                    "Control socket path exceeds %d bytes: %s".printf (MAX_SOCKET_PATH_BYTES, socket_path)
                );
            }
        }

        private void remove_stale_socket () throws GLib.Error {
            if (!GLib.FileUtils.test (socket_path, GLib.FileTest.EXISTS)) {
                return;
            }

            Posix.Stat stat_buffer;
            if (Posix.stat (socket_path, out stat_buffer) != 0) {
                throw new GLib.IOError.FAILED ("Could not inspect existing socket path: " + socket_path);
            }

            if (!Posix.S_ISSOCK (stat_buffer.st_mode)) {
                throw new GLib.IOError.EXISTS (
                    "Socket path exists and is not a Unix socket: " + socket_path
                );
            }

            if (is_socket_alive ()) {
                throw new GLib.IOError.EXISTS (
                    "Another Daemonette daemon is already listening on " + socket_path
                );
            }

            if (GLib.FileUtils.unlink (socket_path) != 0) {
                throw new GLib.IOError.FAILED ("Could not remove stale control socket: " + socket_path);
            }
        }

        private bool is_socket_alive () {
            var socket_client = new GLib.SocketClient ();
            socket_client.set_family (GLib.SocketFamily.UNIX);
            socket_client.set_timeout (1);

            try {
                var connection = socket_client.connect (new GLib.UnixSocketAddress (socket_path));
                try {
                    connection.close (null);
                } catch (GLib.Error e) {
                    // The probe already proved that another process accepts connections.
                }
                return true;
            } catch (GLib.Error e) {
                return false;
            }
        }

        private bool accept_connection (GLib.SocketConnection socket) {
            uint peer_uid = 0;
            try {
                peer_uid = socket.get_socket ().get_credentials ().get_unix_user ();
            } catch (GLib.Error e) {
                GLib.warning ("Could not read IPC peer credentials: %s", e.message);
                close_socket (socket);
                return false;
            }

            if (peer_uid != Posix.getuid ()) {
                GLib.warning ("Rejected IPC connection from unexpected UID %u", peer_uid);
                close_socket (socket);
                return false;
            }

            var client = new IpcConnection (socket, peer_uid);
            clients.add (client);
            // Method delegates keep the connection weakly referenced; a
            // capturing lambda would create a reference cycle per client.
            client.closed.connect (on_client_closed);
            client.frame_received.connect (on_client_frame_received);
            client.start ();

            client_connected (client);
            return true;
        }

        private static void close_socket (GLib.SocketConnection socket) {
            try {
                socket.close (null);
            } catch (GLib.Error e) {
                // The peer may have vanished before credentials were checked.
            }
        }

        // The signal delegates are declared on JsonLineConnection, so these
        // handlers take the base type and narrow back to IpcConnection.
        private void on_client_closed (JsonLineConnection source) {
            remove_client ((IpcConnection) source);
        }

        private void on_client_frame_received (JsonLineConnection source, string line) {
            handle_frame ((IpcConnection) source, line);
        }

        private void remove_client (IpcConnection client) {
            subscriptions.unset (client);
            if (clients.remove (client)) {
                client_disconnected (client);
            }
        }

        private void handle_frame (IpcConnection client, string line) {
            var parser = new Json.Parser ();
            try {
                parser.load_from_data (line, -1);
            } catch (GLib.Error e) {
                client.send_error (null, (int) ErrorCode.PARSE_ERROR, "Invalid JSON: " + e.message);
                return;
            }

            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                client.send_error (null, (int) ErrorCode.INVALID_REQUEST,
                    "Expected a JSON-RPC request object");
                return;
            }

            var object = root.get_object ();
            if (!object.has_member ("method")) {
                client.send_error (null, (int) ErrorCode.INVALID_REQUEST,
                    "Missing JSON-RPC method member");
                return;
            }

            RpcRequest request;
            try {
                request = RpcRequest.parse (object);
            } catch (ProtocolError e) {
                client.send_error (null, request_error_code (e), e.message);
                return;
            }

            dispatch (client, request);
        }

        private static int request_error_code (ProtocolError error) {
            if (error.code == ProtocolError.INVALID_PARAMS) {
                return (int) ErrorCode.INVALID_PARAMS;
            }
            return (int) ErrorCode.INVALID_REQUEST;
        }

        private void dispatch (IpcConnection client, RpcRequest request) {
            if (request.method.has_prefix ("system.")) {
                handle_system (client, request);
                return;
            }

            var active_handler = handler;
            if (active_handler == null) {
                client.reply_method_not_found (request);
                return;
            }

            active_handler.handle_request.begin (client, request, (object, result) => {
                active_handler.handle_request.end (result);
            });
        }

        private void handle_system (IpcConnection client, RpcRequest request) {
            switch (request.method) {
                case Methods.HANDSHAKE:
                    handle_handshake (client, request);
                    return;
                case Methods.PING:
                    client.reply (request, build_ping_result ());
                    return;
                case Methods.SUBSCRIBE:
                    handle_subscribe (client, request);
                    return;
                case Methods.UNSUBSCRIBE:
                    handle_unsubscribe (client, request);
                    return;
                case Methods.SHUTDOWN:
                    handle_shutdown (client, request);
                    return;
                default:
                    client.reply_method_not_found (request);
                    return;
            }
        }

        private void handle_handshake (IpcConnection client, RpcRequest request) {
            string client_protocol = JsonRpc.optional_string (request.params, "protocol") ?? PROTOCOL_VERSION;
            if (client_protocol != PROTOCOL_VERSION) {
                var data = new Json.Object ();
                data.set_string_member ("supported", PROTOCOL_VERSION);
                client.reply_error (request, (int) ErrorCode.PROTOCOL_MISMATCH,
                    "Unsupported IPC protocol version", data);
                return;
            }

            client.client_name = JsonRpc.optional_string (request.params, "client");
            client.client_version = JsonRpc.optional_string (request.params, "version");
            client.reply (request, build_server_info (client));
        }

        private Json.Object build_server_info (IpcConnection client) {
            var info = new Json.Object ();
            info.set_string_member ("server", server_name);
            info.set_string_member ("version", server_version);
            info.set_string_member ("protocol", PROTOCOL_VERSION);
            info.set_int_member ("pid", Posix.getpid ());
            info.set_string_member ("started_at", started_at.to_string ());
            info.set_int_member ("uid", Posix.getuid ());
            info.set_int_member ("peer_uid", client.peer_uid);
            info.set_string_member ("socket", socket_path);
            return info;
        }

        private static Json.Object build_ping_result () {
            var result = new Json.Object ();
            result.set_boolean_member ("pong", true);
            result.set_string_member ("timestamp", new GLib.DateTime.now_local ().to_string ());
            return result;
        }

        private void handle_subscribe (IpcConnection client, RpcRequest request) {
            if (request.params == null) {
                client.reply_error (request, (int) ErrorCode.INVALID_PARAMS,
                    "system.subscribe requires an 'events' array");
                return;
            }

            var event_names = parse_event_names (request.params);
            if (event_names == null) {
                client.reply_error (request, (int) ErrorCode.INVALID_PARAMS,
                    "'events' must be a non-empty array of daemon, service, or log");
                return;
            }

            string? service_id = normalize_service_id (request.params);
            foreach (var event_name in event_names) {
                add_subscription (client, event_name, service_id);
            }

            var result = new Json.Object ();
            result.set_string_member ("status", "subscribed");
            result.set_array_member ("events", event_names_to_array (event_names));
            if (service_id != null) {
                result.set_string_member ("service_id", service_id);
            }
            client.reply (request, result);
        }

        private Gee.ArrayList<string>? parse_event_names (Json.Object params) {
            if (!params.has_member ("events")) {
                return null;
            }

            var events_node = params.get_member ("events");
            if (events_node == null || events_node.get_node_type () != Json.NodeType.ARRAY) {
                return null;
            }

            var events_array = events_node.get_array ();
            if (events_array == null || events_array.get_length () == 0) {
                return null;
            }

            var result = new Gee.ArrayList<string> ();
            foreach (var element in events_array.get_elements ()) {
                if (element == null || element.get_node_type () != Json.NodeType.VALUE) {
                    return null;
                }
                string? event_name = JsonRpc.optional_string_from_node (element);
                if (event_name == null || !Events.is_valid (event_name)) {
                    return null;
                }
                result.add (event_name);
            }
            return result;
        }

        private static string? normalize_service_id (Json.Object params) {
            string? service_id = JsonRpc.optional_string (params, "service_id");
            if (service_id == null || service_id.strip () == "") {
                return null;
            }
            return service_id.strip ();
        }

        private static Json.Array event_names_to_array (Gee.Collection<string> event_names) {
            var array = new Json.Array ();
            foreach (var event_name in event_names) {
                array.add_string_element (event_name);
            }
            return array;
        }

        private void handle_unsubscribe (IpcConnection client, RpcRequest request) {
            if (request.params == null) {
                subscriptions.unset (client);
                reply_unsubscribed (client, request);
                return;
            }

            string? service_id = normalize_service_id (request.params);
            if (!request.params.has_member ("events")) {
                remove_client_subscriptions (client, service_id);
                reply_unsubscribed (client, request);
                return;
            }

            var event_names = parse_event_names (request.params);
            if (event_names == null) {
                client.reply_error (request, (int) ErrorCode.INVALID_PARAMS,
                    "'events' must be a non-empty array of daemon, service, or log");
                return;
            }

            foreach (var event_name in event_names) {
                remove_subscription (client, event_name, service_id);
            }
            reply_unsubscribed (client, request);
        }

        private static void reply_unsubscribed (IpcConnection client, RpcRequest request) {
            var result = new Json.Object ();
            result.set_string_member ("status", "unsubscribed");
            client.reply (request, result);
        }

        private void add_subscription (IpcConnection client, string event_name, string? service_id) {
            string? effective_service_id = effective_filter (event_name, service_id);
            var filters = subscriptions.get (client);
            if (filters == null) {
                filters = new Gee.ArrayList<Subscription> ();
                subscriptions.set (client, filters);
            }

            foreach (var existing in filters) {
                if (existing.event_name != event_name) {
                    continue;
                }
                if (existing.service_id != effective_service_id) {
                    continue;
                }
                return;
            }

            filters.add (new Subscription (event_name, effective_service_id));
        }

        /**
         * Only service and log events can be narrowed to a service. A service
         * filter on daemon events would silently drop every daemon update.
         */
        private static string? effective_filter (string event_name, string? service_id) {
            if (event_name == Events.DAEMON) {
                return null;
            }
            return service_id;
        }

        private void remove_subscription (IpcConnection client, string event_name, string? service_id) {
            var filters = subscriptions.get (client);
            if (filters == null) {
                return;
            }

            string? effective_service_id = effective_filter (event_name, service_id);
            for (int index = filters.size - 1; index >= 0; index--) {
                var existing = filters[index];
                if (existing.event_name != event_name) {
                    continue;
                }
                if (effective_service_id != null && existing.service_id != effective_service_id) {
                    continue;
                }
                filters.remove_at (index);
            }
        }

        private void remove_client_subscriptions (IpcConnection client, string? service_id) {
            if (service_id == null) {
                subscriptions.unset (client);
                return;
            }
            remove_service_subscriptions (client, service_id);
        }

        private void remove_service_subscriptions (IpcConnection client, string service_id) {
            var filters = subscriptions.get (client);
            if (filters == null) {
                return;
            }

            for (int index = filters.size - 1; index >= 0; index--) {
                if (filters[index].service_id != service_id) {
                    continue;
                }
                filters.remove_at (index);
            }
        }

        private bool is_subscribed (IpcConnection client, string event_name, string? service_id) {
            var filters = subscriptions.get (client);
            if (filters == null) {
                return false;
            }

            foreach (var existing in filters) {
                if (existing.event_name != event_name) {
                    continue;
                }
                if (existing.service_id == null) {
                    return true;
                }
                if (service_id != null && existing.service_id == service_id) {
                    return true;
                }
            }
            return false;
        }

        /**
         * Sends a notification to every client subscribed to event_name.
         * When service_id is not null, only global subscriptions and
         * subscriptions for that exact service receive the event.
         */
        public void publish (string event_name, string? service_id, Json.Object params) {
            if (!Events.is_valid (event_name)) {
                GLib.warning ("Ignoring unknown IPC event '%s'", event_name);
                return;
            }

            string method = "event." + event_name;
            foreach (var client in clients) {
                if (!is_subscribed (client, event_name, service_id)) {
                    continue;
                }
                client.send_notification (method, params);
            }
        }

        private void handle_shutdown (IpcConnection client, RpcRequest request) {
            if (!allow_shutdown) {
                client.reply_error (request, (int) ErrorCode.SHUTDOWN_DISABLED,
                    "Remote shutdown is disabled");
                return;
            }

            var result = new Json.Object ();
            result.set_boolean_member ("shutting_down", true);
            client.reply (request, result);

            GLib.Idle.add (() => {
                shutdown_requested ();
                return GLib.Source.REMOVE;
            });
        }

        public void stop () {
            if (!running) {
                return;
            }

            running = false;
            if (service != null) {
                service.stop ();
                service.close ();
                service = null;
            }

            var active_clients = new Gee.ArrayList<IpcConnection> ();
            active_clients.add_all (clients);
            foreach (var client in active_clients) {
                client.close ();
            }

            clients.clear ();
            subscriptions.clear ();

            if (owns_socket && GLib.FileUtils.test (socket_path, GLib.FileTest.EXISTS)) {
                GLib.FileUtils.unlink (socket_path);
            }
            owns_socket = false;
        }
    }
}
