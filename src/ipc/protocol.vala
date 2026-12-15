/* src/ipc/protocol.vala
 * JSON-RPC 2.0 message model, error codes, method names, and event names
 * for the Daemonette control socket.
 */

namespace Daemonette.Ipc {

    public const string JSONRPC_VERSION = "2.0";
    public const string PROTOCOL_VERSION = "1";
    public const string SERVER_NAME = "daemonette-daemon";
    public const uint MAX_FRAME_BYTES = 1024 * 1024;

    public errordomain ProtocolError {
        INVALID_MESSAGE,
        INVALID_REQUEST,
        INVALID_PARAMS
    }

    /**
     * Every JSON-RPC code in the Daemonette contract: the standard JSON-RPC
     * codes, the protocol-level codes, the application codes used by the
     * daemon, and the client-side transport codes. This enum is the single
     * source of truth; DaemonError and the CLI map onto it.
     */
    public enum ErrorCode {
        PARSE_ERROR = -32700,
        INVALID_REQUEST = -32600,
        METHOD_NOT_FOUND = -32601,
        INVALID_PARAMS = -32602,
        INTERNAL_ERROR = -32603,
        PROTOCOL_MISMATCH = -32002,
        SHUTDOWN_DISABLED = -32003,
        SERVICE_NOT_FOUND = -32010,
        SERVICE_NOT_RUNNING = -32011,
        SERVICE_ALREADY_RUNNING = -32012,
        INVALID_SERVICE = -32013,
        STACK_NOT_FOUND = -32014,
        START_FAILED = -32015,
        INVALID_SETTINGS = -32016,
        CONFIG_LOAD_FAILED = -32017,
        CONFIG_SAVE_FAILED = -32018,
        SERVICE_ALREADY_EXISTS = -32019,
        CLIENT_NOT_CONNECTED = -32090,
        CLIENT_TIMEOUT = -32091,
        CLIENT_CLOSED = -32092,
        CLIENT_PROTOCOL_ERROR = -32093,
        OPERATION_CANCELLED = -32094
    }

    public class Methods : Object {
        public const string HANDSHAKE = "system.handshake";
        public const string PING = "system.ping";
        public const string SUBSCRIBE = "system.subscribe";
        public const string UNSUBSCRIBE = "system.unsubscribe";
        public const string SHUTDOWN = "system.shutdown";

        public const string DAEMON_STATUS = "daemon.status";

        public const string SERVICES_LIST = "services.list";
        public const string SERVICES_GET = "services.get";
        public const string SERVICES_START = "services.start";
        public const string SERVICES_STOP = "services.stop";
        public const string SERVICES_RESTART = "services.restart";
        public const string SERVICES_STACK_START = "services.stack.start";
        public const string SERVICES_STACK_STOP = "services.stack.stop";
        public const string SERVICES_LOGS = "services.logs";
        public const string SERVICES_LOGS_CLEAR = "services.logs.clear";
        public const string SERVICES_ADD = "services.add";
        public const string SERVICES_UPDATE = "services.update";
        public const string SERVICES_REMOVE = "services.remove";
        public const string SERVICES_DUPLICATE = "services.duplicate";

        public const string CONFIG_GET = "config.get";
        public const string CONFIG_SET = "config.set";
    }

    public class Events : Object {
        public const string DAEMON = "daemon";
        public const string SERVICE = "service";
        public const string LOG = "log";

        public static bool is_valid (string event_name) {
            switch (event_name) {
                case DAEMON:
                case SERVICE:
                case LOG:
                    return true;
                default:
                    return false;
            }
        }
    }

    /**
     * JSON-RPC identifiers are strings or signed integers. RpcId normalizes
     * both forms into a stable key used to correlate responses with requests.
     */
    public class RpcId : Object {
        public bool is_string { get; private set; }
        public int64 int_value { get; private set; }
        public string string_value { get; private set; }
        public string key { get; private set; }

        public RpcId.from_int (int64 value) {
            this.is_string = false;
            this.int_value = value;
            this.string_value = "";
            this.key = "i:" + value.to_string ();
        }

        public RpcId.from_string (string value) {
            this.is_string = true;
            this.int_value = 0;
            this.string_value = value;
            this.key = "s:" + value;
        }

        public static RpcId? from_node (Json.Node? node) {
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) {
                return null;
            }

            GLib.Type value_type = node.get_value_type ();
            if (value_type == typeof (int64)) {
                return new RpcId.from_int (node.get_int ());
            }

            if (value_type != typeof (string)) {
                return null;
            }

            string? value = node.get_string ();
            if (value == null) {
                return null;
            }

            return new RpcId.from_string (value);
        }

        public Json.Node to_node () {
            var node = new Json.Node (Json.NodeType.VALUE);
            if (is_string) {
                node.set_string (string_value);
            } else {
                node.set_int (int_value);
            }
            return node;
        }
    }

    public class RpcError : Object {
        public int code { get; private set; }
        public string message { get; private set; }
        public Json.Object? data { get; private set; }

        public RpcError (int code, string message, Json.Object? data = null) {
            this.code = code;
            this.message = message;
            this.data = data;
        }

        public Json.Object to_json_object () {
            var object = new Json.Object ();
            object.set_int_member ("code", code);
            object.set_string_member ("message", message);
            if (data != null) {
                object.set_member ("data", JsonRpc.object_to_node (data));
            }
            return object;
        }

        public static RpcError from_json_object (Json.Object object) throws ProtocolError {
            if (!object.has_member ("code") || !object.has_member ("message")) {
                throw new ProtocolError.INVALID_MESSAGE ("JSON-RPC error requires code and message");
            }

            var code_node = object.get_member ("code");
            if (code_node == null || code_node.get_node_type () != Json.NodeType.VALUE ||
                code_node.get_value_type () != typeof (int64)) {
                throw new ProtocolError.INVALID_MESSAGE ("JSON-RPC error code must be an integer");
            }

            string? message = JsonRpc.optional_string_from_node (object.get_member ("message"));
            if (message == null) {
                throw new ProtocolError.INVALID_MESSAGE ("JSON-RPC error message must be a string");
            }

            Json.Object? data = null;
            var data_node = object.get_member ("data");
            if (data_node != null && data_node.get_node_type () == Json.NodeType.OBJECT) {
                data = data_node.dup_object ();
            }

            return new RpcError ((int) code_node.get_int (), message, data);
        }
    }

    public class RpcRequest : Object {
        public RpcId? id { get; private set; }
        public bool is_notification { get; private set; }
        public string method { get; private set; }
        public Json.Object? params { get; private set; }

        public RpcRequest (string method, RpcId? id = null, Json.Object? params = null) {
            this.method = method;
            this.id = id;
            this.is_notification = (id == null);
            this.params = params;
        }

        public static RpcRequest parse (Json.Object object) throws ProtocolError {
            JsonRpc.require_version (object);
            string method = JsonRpc.require_string (object, "method");
            Json.Object? params = JsonRpc.optional_object (object, "params");

            if (!object.has_member ("id")) {
                return new RpcRequest (method, null, params);
            }

            RpcId? id = RpcId.from_node (object.get_member ("id"));
            if (id == null) {
                throw new ProtocolError.INVALID_REQUEST ("JSON-RPC id must be a string or an integer");
            }

            return new RpcRequest (method, id, params);
        }

        public Json.Node to_json_node () {
            var builder = new Json.Builder ();
            builder.begin_object ();
            builder.set_member_name ("jsonrpc");
            builder.add_string_value (JSONRPC_VERSION);

            if (id != null) {
                builder.set_member_name ("id");
                builder.add_value (id.to_node ());
            }

            builder.set_member_name ("method");
            builder.add_string_value (method);

            if (params != null) {
                builder.set_member_name ("params");
                builder.add_value (JsonRpc.object_to_node (params));
            }

            builder.end_object ();
            return JsonRpc.builder_root (builder);
        }
    }

    public class RpcNotification : Object {
        public string method { get; private set; }
        public Json.Object? params { get; private set; }

        public RpcNotification (string method, Json.Object? params = null) {
            this.method = method;
            this.params = params;
        }

        public static RpcNotification parse (Json.Object object) throws ProtocolError {
            JsonRpc.require_version (object);
            if (object.has_member ("id")) {
                throw new ProtocolError.INVALID_MESSAGE ("Notifications must not include an id");
            }

            string method = JsonRpc.require_string (object, "method");
            Json.Object? params = JsonRpc.optional_object (object, "params");
            return new RpcNotification (method, params);
        }

        public Json.Node to_json_node () {
            var builder = new Json.Builder ();
            builder.begin_object ();
            builder.set_member_name ("jsonrpc");
            builder.add_string_value (JSONRPC_VERSION);
            builder.set_member_name ("method");
            builder.add_string_value (method);

            if (params != null) {
                builder.set_member_name ("params");
                builder.add_value (JsonRpc.object_to_node (params));
            }

            builder.end_object ();
            return JsonRpc.builder_root (builder);
        }
    }

    public class RpcResponse : Object {
        public RpcId? id { get; private set; }
        public Json.Object? result { get; private set; }
        public RpcError? error { get; private set; }

        public RpcResponse.success (RpcId? id, Json.Object? result = null) {
            this.id = id;
            this.result = result;
            this.error = null;
        }

        public RpcResponse.failure (RpcId? id, RpcError error) {
            this.id = id;
            this.result = null;
            this.error = error;
        }

        public bool is_error {
            get {
                return error != null;
            }
        }

        public static RpcResponse parse (Json.Object object) throws ProtocolError {
            JsonRpc.require_version (object);
            RpcId? id = parse_id (object);

            if (object.has_member ("error")) {
                return parse_error_response (id, object);
            }

            if (!object.has_member ("result")) {
                throw new ProtocolError.INVALID_MESSAGE ("Response requires result or error");
            }

            var result_node = object.get_member ("result");
            Json.Object? result = null;
            if (result_node != null && result_node.get_node_type () == Json.NodeType.OBJECT) {
                result = result_node.dup_object ();
            } else if (result_node != null && result_node.get_node_type () != Json.NodeType.NULL) {
                throw new ProtocolError.INVALID_MESSAGE ("Response result must be an object or null");
            }

            return new RpcResponse.success (id, result);
        }

        private static RpcResponse parse_error_response (RpcId? id, Json.Object object) throws ProtocolError {
            var error_node = object.get_member ("error");
            if (error_node == null || error_node.get_node_type () != Json.NodeType.OBJECT) {
                throw new ProtocolError.INVALID_MESSAGE ("Response error must be an object");
            }
            return new RpcResponse.failure (id, RpcError.from_json_object (error_node.get_object ()));
        }

        private static RpcId? parse_id (Json.Object object) throws ProtocolError {
            if (!object.has_member ("id")) {
                return null;
            }

            var id_node = object.get_member ("id");
            if (id_node == null || id_node.get_node_type () == Json.NodeType.NULL) {
                return null;
            }

            var id = RpcId.from_node (id_node);
            if (id == null) {
                throw new ProtocolError.INVALID_MESSAGE ("Response id must be a string, integer, or null");
            }
            return id;
        }

        public Json.Node to_json_node () {
            var builder = new Json.Builder ();
            builder.begin_object ();
            builder.set_member_name ("jsonrpc");
            builder.add_string_value (JSONRPC_VERSION);

            builder.set_member_name ("id");
            if (id != null) {
                builder.add_value (id.to_node ());
            } else {
                builder.add_null_value ();
            }

            if (error != null) {
                builder.set_member_name ("error");
                builder.add_value (JsonRpc.object_to_node (error.to_json_object ()));
            } else {
                append_result_member (builder);
            }

            builder.end_object ();
            return JsonRpc.builder_root (builder);
        }

        private void append_result_member (Json.Builder builder) {
            builder.set_member_name ("result");
            if (result != null) {
                builder.add_value (JsonRpc.object_to_node (result));
                return;
            }
            builder.add_null_value ();
        }
    }

    public class JsonRpc : Object {
        public static Json.Node object_to_node (Json.Object object) {
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (object);
            return node;
        }

        public static Json.Node builder_root (Json.Builder builder) {
            var node = builder.get_root ();
            if (node == null) {
                GLib.error ("JSON builder did not produce a root node");
            }
            return node;
        }

        public static string serialize (Json.Node root) {
            var generator = new Json.Generator ();
            generator.set_pretty (false);
            generator.set_root (root);

            size_t length = 0;
            string data = generator.to_data (out length);
            if (data.has_suffix ("\n")) {
                data = data.substring (0, data.length - 1);
            }
            return data;
        }

        public static void require_version (Json.Object object) throws ProtocolError {
            string? version = optional_string_from_node (object.get_member ("jsonrpc"));
            if (version != JSONRPC_VERSION) {
                throw new ProtocolError.INVALID_REQUEST ("Missing or unsupported jsonrpc version");
            }
        }

        public static string require_string (Json.Object object, string member) throws ProtocolError {
            string? value = optional_string_from_node (object.get_member (member));
            if (value == null || value.strip () == "") {
                throw new ProtocolError.INVALID_REQUEST ("Missing or invalid '%s' member".printf (member));
            }
            return value;
        }

        public static string? optional_string (Json.Object? object, string member) {
            if (object == null) {
                return null;
            }
            return optional_string_from_node (object.get_member (member));
        }

        public static string? optional_string_from_node (Json.Node? node) {
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) {
                return null;
            }
            if (node.get_value_type () != typeof (string)) {
                return null;
            }
            return node.get_string ();
        }

        public static bool optional_bool (Json.Object? object, string member, bool fallback = false) {
            if (object == null || !object.has_member (member)) {
                return fallback;
            }

            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) {
                return fallback;
            }
            if (node.get_value_type () != typeof (bool)) {
                return fallback;
            }
            return node.get_boolean ();
        }

        public static Json.Object? optional_object (Json.Object object, string member) throws ProtocolError {
            if (!object.has_member (member)) {
                return null;
            }

            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.OBJECT) {
                throw new ProtocolError.INVALID_PARAMS ("'%s' must be an object".printf (member));
            }
            return node.dup_object ();
        }
    }
}
