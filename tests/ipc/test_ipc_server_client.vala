/* tests/ipc/test_ipc_server_client.vala
 * End-to-end tests for the Unix-socket JSON-RPC server and client.
 */

namespace Daemonette.Tests {

    public void register_ipc_server_client_tests () {
        GLib.Test.add_func ("/ipc/server_client/handshake_and_requests", test_handshake_and_requests);
        GLib.Test.add_func ("/ipc/server_client/method_not_found", test_method_not_found);
        GLib.Test.add_func ("/ipc/server_client/system_methods", test_system_methods);
        GLib.Test.add_func ("/ipc/server_client/raw_ndjson_client", test_raw_ndjson_client);
        GLib.Test.add_func ("/ipc/server_client/subscriptions_and_log_events", test_subscriptions_and_log_events);
        GLib.Test.add_func ("/ipc/server_client/daemon_events_ignore_service_filter", test_daemon_events_ignore_service_filter);
        GLib.Test.add_func ("/ipc/server_client/service_events_are_filtered", test_service_events_are_filtered);
        GLib.Test.add_func ("/ipc/server_client/unsubscribe_stops_events", test_unsubscribe_stops_events);
        GLib.Test.add_func ("/ipc/server_client/unsubscribe_by_service", test_unsubscribe_by_service);
        GLib.Test.add_func ("/ipc/server_client/client_disconnect", test_client_disconnect);
        GLib.Test.add_func ("/ipc/server_client/reconnect_and_resubscribe", test_reconnect_and_resubscribe);
        GLib.Test.add_func ("/ipc/server_client/handshake_records_client_info", test_handshake_records_client_info);
        GLib.Test.add_func ("/ipc/server_client/connection_is_released", test_connection_is_released);
        GLib.Test.add_func ("/ipc/server_client/client_timeout", test_client_timeout);
        GLib.Test.add_func ("/ipc/server_client/oversized_frame_closes_connection", test_oversized_frame_closes_connection);
        GLib.Test.add_func ("/ipc/server_client/stale_socket_is_replaced", test_stale_socket_is_replaced);
        GLib.Test.add_func ("/ipc/server_client/socket_path_too_long", test_socket_path_too_long);
        GLib.Test.add_func ("/ipc/server_client/call_without_connection", test_call_without_connection);
    }

    private void test_client_timeout () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_timeout_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);
        var client = new Ipc.IpcClient (socket_path);
        assert_true (connect_client (client));
        client.request_timeout_ms = 50;

        Ipc.RpcError? call_error = null;
        bool replied = false;
        var loop = new GLib.MainLoop ();
        client.call ("test.slow", null, (node, error) => {
            call_error = error;
            replied = true;
            loop.quit ();
        });
        run_loop_with_timeout (loop, 5000);

        assert_true (replied);
        assert_true (call_error != null);
        if (call_error != null) {
            assert_true (call_error.code == (int) Ipc.ErrorCode.CLIENT_TIMEOUT);
        }

        // The late reply must be ignored without a protocol error.
        bool protocol_failed = false;
        client.protocol_error.connect (() => {
            protocol_failed = true;
        });
        pump_main_loop (400);
        assert_false (protocol_failed);

        client.close ();
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_oversized_frame_closes_connection () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_oversize_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);

        var socket_client = new GLib.SocketClient ();
        socket_client.set_family (GLib.SocketFamily.UNIX);
        socket_client.set_timeout (5);

        GLib.SocketConnection socket;
        try {
            socket = socket_client.connect (new GLib.UnixSocketAddress (socket_path));
        } catch (GLib.Error e) {
            GLib.error ("Could not open oversized-frame socket: %s", e.message);
        }

        var payload = new uint8[Ipc.MAX_FRAME_BYTES + 16];
        for (uint index = 0; index < payload.length; index++) {
            payload[index] = 'a';
        }

        // The server reads on the same main loop, so the write must be async
        // too; a blocking write could deadlock before the overflow is seen.
        var input = new GLib.DataInputStream (socket.get_input_stream ());
        string? line = null;
        var loop = new GLib.MainLoop ();
        write_payload.begin (socket.get_output_stream (), payload, () => {
            read_raw_line.begin (input, (object, result) => {
                line = read_raw_line.end (result);
                loop.quit ();
            });
        });
        run_loop_with_timeout (loop, 5000);
        assert_null (line);

        try {
            socket.close (null);
        } catch (GLib.Error e) {
            // Already closed by the server.
        }
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_stale_socket_is_replaced () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_stale_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);

        // Bind without listening, then close: the socket file stays behind.
        try {
            var stale = new GLib.Socket (GLib.SocketFamily.UNIX, GLib.SocketType.STREAM,
                GLib.SocketProtocol.DEFAULT);
            stale.bind (new GLib.UnixSocketAddress (socket_path), true);
            stale.close ();
        } catch (GLib.Error e) {
            GLib.error ("Could not create a stale socket: %s", e.message);
        }
        assert_true (GLib.FileUtils.test (socket_path, GLib.FileTest.EXISTS));

        var server = start_test_server (socket_path);
        assert_true (server.running);

        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_socket_path_too_long () {
        string long_path = "/tmp/" + string.nfill (120, 'x') + ".sock";
        var server = new Ipc.IpcServer (long_path);

        bool failed = false;
        try {
            server.start ();
        } catch (GLib.Error e) {
            failed = e.message.contains ("exceeds");
        }
        assert_true (failed);
    }

    private void test_call_without_connection () {
        var client = new Ipc.IpcClient ("/tmp/daemonette-does-not-exist.sock");
        Ipc.RpcError? call_error = null;
        bool replied = false;
        client.call ("system.ping", null, (node, error) => {
            call_error = error;
            replied = true;
        });

        // The error is delivered synchronously, without a main loop.
        assert_true (replied);
        assert_true (call_error != null);
        if (call_error != null) {
            assert_true (call_error.code == (int) Ipc.ErrorCode.CLIENT_NOT_CONNECTED);
        }
    }

    /**
     * Keeps a weak reference (g_weak_ref) to the server-side connection. The
     * signal handler is a method delegate so no closure captures the object.
     * Vala only supports weak locals, not weak fields, hence GLib.WeakRef.
     */
    private class ConnectionProbe : Object {
        private GLib.WeakRef reference;

        public ConnectionProbe () {
            reference = GLib.WeakRef (null);
        }

        public void record (Ipc.IpcConnection sender) {
            reference.set (sender);
        }

        public Ipc.IpcConnection? peek () {
            GLib.Object? object = reference.get ();
            if (object == null) {
                return null;
            }
            return (Ipc.IpcConnection) object;
        }
    }

    private void test_connection_is_released () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_release_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);

        var probe = new ConnectionProbe ();
        server.client_connected.connect (probe.record);

        var client = new Ipc.IpcClient (socket_path);
        assert_true (connect_client (client));
        assert_true (probe.peek () != null);

        client.close ();
        pump_main_loop (500);

        // A reference cycle would keep the server-side connection alive.
        assert_null (probe.peek ());

        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_handshake_records_client_info () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_handshake_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);

        Ipc.IpcConnection? server_connection = null;
        server.client_connected.connect ((connection) => {
            server_connection = connection;
        });

        var client = new Ipc.IpcClient (socket_path);
        assert_true (connect_client (client));

        bool replied = false;
        Ipc.RpcError? call_error = null;
        Json.Object? info = null;
        var loop = new GLib.MainLoop ();
        client.handshake ("daemonette-tests", "9.9.9", (node, error) => {
            call_error = error;
            if (node != null && node.get_node_type () == Json.NodeType.OBJECT) {
                info = node.dup_object ();
            }
            replied = true;
            loop.quit ();
        });
        run_loop_with_timeout (loop, 5000);

        assert_true (replied);
        assert_null (call_error);
        assert_true (info != null);
        if (info != null) {
            assert_true (info.get_string_member ("protocol") == Ipc.PROTOCOL_VERSION);
        }
        assert_true (server_connection != null);
        if (server_connection != null) {
            assert_true (server_connection.client_name == "daemonette-tests");
            assert_true (server_connection.client_version == "9.9.9");
        }

        client.close ();
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private class EchoRequestHandler : Object, Ipc.IpcRequestHandler {
        public async void handle_request (Ipc.IpcConnection connection, Ipc.RpcRequest request) {
            if (request.method == "test.echo") {
                var result = new Json.Object ();
                result.set_string_member ("value",
                    Ipc.JsonRpc.optional_string (request.params, "value") ?? "");
                connection.reply (request, result);
                return;
            }

            // Replies after a delay so tests can exercise client timeouts.
            if (request.method == "test.slow") {
                GLib.Timeout.add (300, () => {
                    var result = new Json.Object ();
                    result.set_string_member ("late", "reply");
                    connection.reply (request, result);
                    return GLib.Source.REMOVE;
                });
                return;
            }

            connection.reply_method_not_found (request);
        }
    }

    private static string make_socket_path (string tmp_dir) {
        return GLib.Path.build_filename (tmp_dir, "control.sock");
    }

    private static Ipc.IpcServer start_test_server (string socket_path) {
        var server = new Ipc.IpcServer (socket_path);
        server.server_version = "test";
        server.handler = new EchoRequestHandler ();
        try {
            assert_true (server.start ());
        } catch (GLib.Error e) {
            GLib.error ("Could not start test IPC server: %s", e.message);
        }
        return server;
    }

    private static bool connect_client (Ipc.IpcClient client) {
        bool connected = false;
        var loop = new GLib.MainLoop ();

        client.connect_to_daemon.begin ((object, result) => {
            try {
                connected = client.connect_to_daemon.end (result);
            } catch (GLib.Error e) {
                connected = false;
            }
            loop.quit ();
        });

        run_loop_with_timeout (loop, 5000);
        return connected;
    }

    private static Json.Object? call_object (Ipc.IpcClient client, string method,
                                             Json.Object? params) {
        Json.Object? response = null;
        Ipc.RpcError? call_error = null;
        var loop = new GLib.MainLoop ();

        client.call (method, params, (result, error) => {
            call_error = error;
            if (result != null && result.get_node_type () == Json.NodeType.OBJECT) {
                response = result.dup_object ();
            }
            loop.quit ();
        });

        run_loop_with_timeout (loop, 5000);
        assert_null (call_error);
        return response;
    }

    private static Ipc.RpcError? call_error (Ipc.IpcClient client, string method,
                                             Json.Object? params) {
        Ipc.RpcError? call_error = null;
        bool replied = false;
        var loop = new GLib.MainLoop ();

        client.call (method, params, (result, error) => {
            call_error = error;
            replied = true;
            loop.quit ();
        });

        run_loop_with_timeout (loop, 5000);
        assert_true (replied);
        return call_error;
    }

    private static bool subscribe_to (Ipc.IpcClient client, string[] events, string? service_id) {
        bool subscribed = false;
        var loop = new GLib.MainLoop ();

        client.subscribe_events (events, service_id, (result, error) => {
            subscribed = (error == null);
            loop.quit ();
        });

        run_loop_with_timeout (loop, 5000);
        return subscribed;
    }

    private static bool subscribe_logs (Ipc.IpcClient client, string service_id) {
        return subscribe_to (client, { Ipc.Events.LOG }, service_id);
    }

    private static bool unsubscribe_logs (Ipc.IpcClient client, string service_id) {
        bool unsubscribed = false;
        var loop = new GLib.MainLoop ();

        client.unsubscribe_events ({ Ipc.Events.LOG }, service_id, (result, error) => {
            unsubscribed = (error == null);
            loop.quit ();
        });

        run_loop_with_timeout (loop, 5000);
        return unsubscribed;
    }

    private static Json.Object build_log_params (string service_id, string text) {
        var params = new Json.Object ();
        params.set_string_member ("service_id", service_id);
        params.set_string_member ("text", text);
        params.set_boolean_member ("is_stderr", false);
        params.set_string_member ("timestamp", "2026-12-12T10:00:00+0000");
        return params;
    }

    private static bool restart_server (Ipc.IpcServer server) {
        try {
            return server.start ();
        } catch (GLib.Error e) {
            return false;
        }
    }

    private static void run_loop_with_timeout (GLib.MainLoop loop, uint timeout_ms) {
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
        assert_false (timed_out);
    }

    private static void pump_main_loop (uint duration_ms) {
        var loop = new GLib.MainLoop ();
        GLib.Timeout.add (duration_ms, () => {
            loop.quit ();
            return GLib.Source.REMOVE;
        });
        loop.run ();
    }

    private void test_handshake_and_requests () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);
        var client = new Ipc.IpcClient (socket_path);

        assert_true (connect_client (client));
        assert_true (client.state == Ipc.ClientState.CONNECTED);

        var handshake_params = new Json.Object ();
        handshake_params.set_string_member ("client", "daemonette-tests");
        handshake_params.set_string_member ("protocol", Ipc.PROTOCOL_VERSION);
        var handshake = call_object (client, Ipc.Methods.HANDSHAKE, handshake_params);
        assert_true (handshake != null);
        assert_true (handshake.get_string_member ("server") == Ipc.SERVER_NAME);
        assert_true (handshake.get_string_member ("protocol") == Ipc.PROTOCOL_VERSION);

        var echo_params = new Json.Object ();
        echo_params.set_string_member ("value", "hello-ipc");
        var echo = call_object (client, "test.echo", echo_params);
        assert_true (echo != null);
        assert_true (echo.get_string_member ("value") == "hello-ipc");

        Posix.Stat stat_buffer;
        assert_true (Posix.stat (socket_path, out stat_buffer) == 0);
        assert_true ((stat_buffer.st_mode & 0777) == 0600);

        string runtime_dir = GLib.Path.get_dirname (socket_path);
        assert_true (Posix.stat (runtime_dir, out stat_buffer) == 0);
        assert_true ((stat_buffer.st_mode & 0777) == 0700);

        client.close ();
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_method_not_found () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_404_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);
        var client = new Ipc.IpcClient (socket_path);

        assert_true (connect_client (client));
        var error = call_error (client, "test.missing", null);
        assert_true (error != null);
        assert_true (error.code == (int) Ipc.ErrorCode.METHOD_NOT_FOUND);

        client.close ();
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_system_methods () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_system_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);
        var client = new Ipc.IpcClient (socket_path);

        assert_true (connect_client (client));

        var pong = call_object (client, Ipc.Methods.PING, null);
        assert_true (pong != null);
        assert_true (pong.get_boolean_member ("pong"));

        var mismatch_params = new Json.Object ();
        mismatch_params.set_string_member ("protocol", "999");
        var mismatch = call_error (client, Ipc.Methods.HANDSHAKE, mismatch_params);
        assert_true (mismatch != null);
        assert_true (mismatch.code == (int) Ipc.ErrorCode.PROTOCOL_MISMATCH);
        assert_true (mismatch.data != null);
        assert_true (mismatch.data.get_string_member ("supported") == Ipc.PROTOCOL_VERSION);

        var shutdown_error = call_error (client, Ipc.Methods.SHUTDOWN, null);
        assert_true (shutdown_error != null);
        assert_true (shutdown_error.code == (int) Ipc.ErrorCode.SHUTDOWN_DISABLED);

        var bad_params = new Json.Object ();
        var bad_events = new Json.Array ();
        bad_events.add_string_element ("unknown_event");
        bad_params.set_array_member ("events", bad_events);
        var invalid = call_error (client, Ipc.Methods.SUBSCRIBE, bad_params);
        assert_true (invalid != null);
        assert_true (invalid.code == (int) Ipc.ErrorCode.INVALID_PARAMS);

        client.close ();
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private static async void write_payload (GLib.OutputStream output, uint8[] payload) {
        size_t written = 0;
        try {
            yield output.write_all_async (payload, GLib.Priority.DEFAULT, null, out written);
        } catch (GLib.Error e) {
            // The server closes the connection once the frame overflows.
        }
    }

    private static async string? read_raw_line (GLib.DataInputStream input) {
        try {
            return yield input.read_line_async (GLib.Priority.DEFAULT, null);
        } catch (GLib.IOError e) {
            return null;
        }
    }

    private void test_raw_ndjson_client () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_raw_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);

        var socket_client = new GLib.SocketClient ();
        socket_client.set_family (GLib.SocketFamily.UNIX);
        socket_client.set_timeout (5);

        GLib.SocketConnection socket;
        try {
            socket = socket_client.connect (new GLib.UnixSocketAddress (socket_path));
        } catch (GLib.Error e) {
            GLib.error ("Could not open raw IPC socket: %s", e.message);
        }

        string request = "{\"jsonrpc\":\"2.0\",\"id\":\"raw-1\",\"method\":\"system.ping\"}\n";
        size_t written = 0;
        try {
            socket.get_output_stream ().write_all (request.data[0:request.length], out written, null);
        } catch (GLib.Error e) {
            GLib.error ("Could not write raw IPC request: %s", e.message);
        }

        var input = new GLib.DataInputStream (socket.get_input_stream ());
        string? line = null;
        var loop = new GLib.MainLoop ();
        read_raw_line.begin (input, (object, result) => {
            line = read_raw_line.end (result);
            loop.quit ();
        });
        run_loop_with_timeout (loop, 5000);
        assert_true (line != null);

        var parser = new Json.Parser ();
        try {
            parser.load_from_data (line, -1);
        } catch (GLib.Error e) {
            GLib.error ("Raw IPC response is not JSON: %s", e.message);
        }

        var root = parser.get_root ();
        assert_true (root != null);
        var object = root.get_object ();
        assert_true (object.get_string_member ("jsonrpc") == Ipc.JSONRPC_VERSION);
        assert_true (object.get_string_member ("id") == "raw-1");
        var result = object.get_object_member ("result");
        assert_true (result.get_boolean_member ("pong"));

        try {
            socket.close (null);
        } catch (GLib.Error e) {
            // The server may have closed the raw socket first.
        }
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_subscriptions_and_log_events () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_logs_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);
        var client = new Ipc.IpcClient (socket_path);

        assert_true (connect_client (client));
        assert_true (subscribe_logs (client, "srv_logs"));

        bool received = false;
        string received_text = "";
        string received_service = "";
        var loop = new GLib.MainLoop ();
        ulong handler_id = client.log_event.connect ((service_id, text, is_stderr, timestamp) => {
            received = true;
            received_text = text;
            received_service = service_id;
            loop.quit ();
        });

        server.publish (Ipc.Events.LOG, "srv_logs", build_log_params ("srv_logs", "ready in 320 ms"));
        run_loop_with_timeout (loop, 5000);
        client.disconnect (handler_id);

        assert_true (received);
        assert_true (received_service == "srv_logs");
        assert_true (received_text == "ready in 320 ms");

        client.close ();
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_daemon_events_ignore_service_filter () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_daemon_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);
        var client = new Ipc.IpcClient (socket_path);

        assert_true (connect_client (client));
        assert_true (subscribe_to (client, { Ipc.Events.DAEMON }, "ignored_service"));

        bool received = false;
        var loop = new GLib.MainLoop ();
        ulong handler_id = client.daemon_event.connect ((event_params) => {
            received = true;
            loop.quit ();
        });

        var params = new Json.Object ();
        params.set_string_member ("status", "running");
        server.publish (Ipc.Events.DAEMON, null, params);
        run_loop_with_timeout (loop, 5000);
        client.disconnect (handler_id);

        assert_true (received);

        client.close ();
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_service_events_are_filtered () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_filter_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);
        var client = new Ipc.IpcClient (socket_path);

        assert_true (connect_client (client));
        assert_true (subscribe_to (client, { Ipc.Events.SERVICE }, "srv_a"));

        bool received = false;
        string received_service = "";
        var loop = new GLib.MainLoop ();
        ulong handler_id = client.service_event.connect ((service_id, event_params) => {
            received = true;
            received_service = service_id;
            loop.quit ();
        });

        var other = new Json.Object ();
        other.set_string_member ("service_id", "srv_b");
        server.publish (Ipc.Events.SERVICE, "srv_b", other);
        pump_main_loop (300);
        assert_false (received);

        var matching = new Json.Object ();
        matching.set_string_member ("service_id", "srv_a");
        server.publish (Ipc.Events.SERVICE, "srv_a", matching);
        run_loop_with_timeout (loop, 5000);
        client.disconnect (handler_id);

        assert_true (received);
        assert_true (received_service == "srv_a");

        client.close ();
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_unsubscribe_stops_events () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_unsub_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);
        var client = new Ipc.IpcClient (socket_path);

        assert_true (connect_client (client));
        assert_true (subscribe_logs (client, "srv_unsub"));
        assert_true (unsubscribe_logs (client, "srv_unsub"));

        bool received = false;
        ulong handler_id = client.log_event.connect ((service_id, text, is_stderr, timestamp) => {
            received = true;
        });

        server.publish (Ipc.Events.LOG, "srv_unsub", build_log_params ("srv_unsub", "should not arrive"));
        pump_main_loop (200);
        client.disconnect (handler_id);

        assert_false (received);

        client.close ();
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_unsubscribe_by_service () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_unsub_service_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);
        var client = new Ipc.IpcClient (socket_path);

        assert_true (connect_client (client));
        assert_true (subscribe_logs (client, "srv_a"));
        assert_true (subscribe_logs (client, "srv_b"));

        var params = new Json.Object ();
        params.set_string_member ("service_id", "srv_a");
        var error = call_error (client, Ipc.Methods.UNSUBSCRIBE, params);
        assert_true (error == null);

        var services = new Gee.ArrayList<string> ();
        var loop = new GLib.MainLoop ();
        ulong handler_id = client.log_event.connect ((service_id, text, is_stderr, timestamp) => {
            services.add (service_id);
            if (service_id == "srv_b") {
                loop.quit ();
            }
        });

        server.publish (Ipc.Events.LOG, "srv_a", build_log_params ("srv_a", "must not arrive"));
        server.publish (Ipc.Events.LOG, "srv_b", build_log_params ("srv_b", "must arrive"));
        run_loop_with_timeout (loop, 5000);
        client.disconnect (handler_id);

        assert_true (services.size == 1);
        assert_true (services[0] == "srv_b");

        client.close ();
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_client_disconnect () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_disconnect_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);
        var client = new Ipc.IpcClient (socket_path);

        assert_true (connect_client (client));
        assert_true (server.client_count == 1);

        client.close ();
        pump_main_loop (300);
        assert_true (server.client_count == 0);

        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_reconnect_and_resubscribe () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_ipc_reconnect_XXXXXX");
        string socket_path = make_socket_path (tmp_dir);
        var server = start_test_server (socket_path);
        var client = new Ipc.IpcClient (socket_path);
        client.reconnect_initial_delay_ms = 50;

        bool connected_once = false;
        client.connected.connect (() => {
            connected_once = true;
        });
        client.start ();
        pump_main_loop (500);
        assert_true (connected_once);
        assert_true (client.state == Ipc.ClientState.CONNECTED);
        assert_true (subscribe_logs (client, "srv_reconnect"));

        server.stop ();
        pump_main_loop (300);
        assert_true (client.state == Ipc.ClientState.DISCONNECTED);

        bool reconnected = false;
        var reconnect_loop = new GLib.MainLoop ();
        ulong reconnect_handler = client.reconnected.connect (() => {
            reconnected = true;
            reconnect_loop.quit ();
        });

        assert_true (restart_server (server));
        run_loop_with_timeout (reconnect_loop, 5000);
        client.disconnect (reconnect_handler);
        assert_true (reconnected);

        // Allow the automatic resubscribe request to reach the new server.
        pump_main_loop (200);

        bool received = false;
        var event_loop = new GLib.MainLoop ();
        ulong event_handler = client.log_event.connect ((service_id, text, is_stderr, timestamp) => {
            received = (service_id == "srv_reconnect");
            event_loop.quit ();
        });

        server.publish (Ipc.Events.LOG, "srv_reconnect",
            build_log_params ("srv_reconnect", "after reconnect"));
        run_loop_with_timeout (event_loop, 5000);
        client.disconnect (event_handler);
        assert_true (received);

        client.close ();
        server.stop ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }
}
