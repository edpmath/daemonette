/* tests/ipc/test_ipc_protocol.vala
 * Unit tests for JSON-RPC message parsing, ids, and serialization.
 */

namespace Daemonette.Tests {

    public void register_ipc_protocol_tests () {
        GLib.Test.add_func ("/ipc/protocol/request_ids", test_request_ids);
        GLib.Test.add_func ("/ipc/protocol/request_validation", test_request_validation);
        GLib.Test.add_func ("/ipc/protocol/response_roundtrip", test_response_roundtrip);
        GLib.Test.add_func ("/ipc/protocol/error_roundtrip", test_error_roundtrip);
        GLib.Test.add_func ("/ipc/protocol/notification_roundtrip", test_notification_roundtrip);
        GLib.Test.add_func ("/ipc/protocol/serialized_frame_has_no_newline", test_serialized_frame_has_no_newline);
    }

    private static Json.Object parse_object (string json) {
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (json, -1);
        } catch (GLib.Error e) {
            GLib.error ("Could not parse test JSON: %s", e.message);
        }

        var root = parser.get_root ();
        assert_true (root != null);
        return root.dup_object ();
    }

    private static Ipc.RpcRequest parse_request (string json) {
        try {
            return Ipc.RpcRequest.parse (parse_object (json));
        } catch (Ipc.ProtocolError e) {
            GLib.error ("Could not parse test request: %s", e.message);
        }
    }

    private static Ipc.RpcResponse parse_response (string json) {
        try {
            return Ipc.RpcResponse.parse (parse_object (json));
        } catch (Ipc.ProtocolError e) {
            GLib.error ("Could not parse test response: %s", e.message);
        }
    }

    private static Ipc.RpcNotification parse_notification (string json) {
        try {
            return Ipc.RpcNotification.parse (parse_object (json));
        } catch (Ipc.ProtocolError e) {
            GLib.error ("Could not parse test notification: %s", e.message);
        }
    }

    private void test_request_ids () {
        var numeric = parse_request (
            """{"jsonrpc":"2.0","id":7,"method":"system.ping"}"""
        );
        assert_false (numeric.is_notification);
        assert_true (numeric.id != null);
        assert_false (numeric.id.is_string);
        assert_true (numeric.id.int_value == 7);
        assert_true (numeric.id.key == "i:7");

        var text = parse_request (
            """{"jsonrpc":"2.0","id":"abc","method":"system.ping"}"""
        );
        assert_true (text.id != null);
        assert_true (text.id.is_string);
        assert_true (text.id.string_value == "abc");
        assert_true (text.id.key == "s:abc");

        var notification = parse_request (
            """{"jsonrpc":"2.0","method":"system.ping"}"""
        );
        assert_true (notification.is_notification);
        assert_null (notification.id);
    }

    private void test_request_validation () {
        assert_protocol_error ("""{"id":1,"method":"system.ping"}""");
        assert_protocol_error ("""{"jsonrpc":"2.0","id":null,"method":"system.ping"}""");
        assert_protocol_error ("""{"jsonrpc":"2.0","id":1,"method":42}""");
        assert_protocol_error ("""{"jsonrpc":"2.0","id":1,"method":"x","params":[]}""");
    }

    private static void assert_protocol_error (string json) {
        bool failed = false;
        try {
            Ipc.RpcRequest.parse (parse_object (json));
        } catch (Ipc.ProtocolError e) {
            failed = true;
        }
        assert_true (failed);
    }

    private void test_response_roundtrip () {
        var result = new Json.Object ();
        result.set_string_member ("status", "ok");

        var response = new Ipc.RpcResponse.success (new Ipc.RpcId.from_int (3), result);
        string serialized = Ipc.JsonRpc.serialize (response.to_json_node ());

        var parsed = parse_response (serialized);
        assert_false (parsed.is_error);
        assert_true (parsed.id != null);
        assert_true (parsed.id.int_value == 3);
        assert_true (parsed.result != null);
        assert_true (parsed.result.get_string_member ("status") == "ok");

        var string_id = new Ipc.RpcResponse.success (new Ipc.RpcId.from_string ("req-1"), null);
        var parsed_string_id = parse_response (Ipc.JsonRpc.serialize (string_id.to_json_node ()));
        assert_true (parsed_string_id.id != null);
        assert_true (parsed_string_id.id.is_string);
        assert_true (parsed_string_id.id.string_value == "req-1");
    }

    private void test_error_roundtrip () {
        var data = new Json.Object ();
        data.set_string_member ("field", "events");
        var error = new Ipc.RpcError ((int) Ipc.ErrorCode.INVALID_PARAMS, "Invalid params", data);
        var response = new Ipc.RpcResponse.failure (new Ipc.RpcId.from_int (9), error);

        var parsed = parse_response (Ipc.JsonRpc.serialize (response.to_json_node ()));
        assert_true (parsed.is_error);
        assert_true (parsed.error != null);
        assert_true (parsed.error.code == (int) Ipc.ErrorCode.INVALID_PARAMS);
        assert_true (parsed.error.message == "Invalid params");
        assert_true (parsed.error.data != null);
        assert_true (parsed.error.data.get_string_member ("field") == "events");

        var null_id = new Ipc.RpcResponse.failure (null, error);
        var parsed_null_id = parse_response (Ipc.JsonRpc.serialize (null_id.to_json_node ()));
        assert_null (parsed_null_id.id);
        assert_true (parsed_null_id.is_error);
    }

    private void test_notification_roundtrip () {
        var params = new Json.Object ();
        params.set_string_member ("service_id", "srv_1");
        params.set_string_member ("text", "hello");
        params.set_boolean_member ("is_stderr", false);

        var notification = new Ipc.RpcNotification ("event.log", params);
        string serialized = Ipc.JsonRpc.serialize (notification.to_json_node ());
        var parsed = parse_notification (serialized);

        assert_true (parsed.method == "event.log");
        assert_true (parsed.params != null);
        assert_true (parsed.params.get_string_member ("service_id") == "srv_1");
        assert_true (parsed.params.get_string_member ("text") == "hello");
        assert_false (parsed.params.get_boolean_member ("is_stderr"));
    }

    private void test_serialized_frame_has_no_newline () {
        var request = new Ipc.RpcRequest ("system.ping", new Ipc.RpcId.from_int (1));
        string serialized = Ipc.JsonRpc.serialize (request.to_json_node ());
        assert_false (serialized.contains ("\n"));
        assert_true (serialized.has_prefix ("{"));
        assert_true (serialized.has_suffix ("}"));
    }
}
