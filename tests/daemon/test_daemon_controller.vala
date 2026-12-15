/* tests/daemon/test_daemon_controller.vala
 * End-to-end tests for the per-user daemon over its Unix control socket.
 */

namespace Daemonette.Tests {

    public void register_daemon_controller_tests () {
        GLib.Test.add_func ("/daemon/controller/status_and_settings", test_status_and_settings);
        GLib.Test.add_func ("/daemon/controller/service_crud", test_service_crud);
        GLib.Test.add_func ("/daemon/controller/update_preserves_variant_ids", test_update_preserves_variant_ids);
        GLib.Test.add_func ("/daemon/controller/lifecycle_and_logs", test_lifecycle_and_logs);
        GLib.Test.add_func ("/daemon/controller/stack_operations", test_stack_operations);
        GLib.Test.add_func ("/daemon/controller/config_set", test_config_set);
        GLib.Test.add_func ("/daemon/controller/persistence_across_restart", test_persistence_across_restart);
        GLib.Test.add_func ("/daemon/controller/autostart", test_autostart);
        GLib.Test.add_func ("/daemon/controller/remote_shutdown", test_remote_shutdown);
        GLib.Test.add_func ("/daemon/controller/corrupt_config", test_corrupt_config);
    }

    private delegate bool DaemonTestCondition ();

    private static void run_daemon_loop (GLib.MainLoop loop, uint timeout_ms) {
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

    private static bool wait_for_condition (DaemonTestCondition condition, uint timeout_ms) {
        if (condition ()) {
            return true;
        }

        bool satisfied = false;
        var loop = new GLib.MainLoop ();
        uint check_id = GLib.Timeout.add (20, () => {
            if (!condition ()) {
                return GLib.Source.CONTINUE;
            }
            satisfied = true;
            loop.quit ();
            return GLib.Source.REMOVE;
        });
        uint timeout_id = GLib.Timeout.add (timeout_ms, () => {
            loop.quit ();
            return GLib.Source.REMOVE;
        });

        loop.run ();

        if (satisfied) {
            GLib.Source.remove (timeout_id);
        } else {
            GLib.Source.remove (check_id);
        }
        return satisfied;
    }

    private static void pump_daemon_loop (uint duration_ms) {
        var loop = new GLib.MainLoop ();
        GLib.Timeout.add (duration_ms, () => {
            loop.quit ();
            return GLib.Source.REMOVE;
        });
        loop.run ();
    }

    private class DaemonTestHarness : Object {
        public string root_dir;
        public string config_dir;
        public string logs_dir;
        public string socket_path;
        public ServiceManager service_manager;
        public ProcessRunner process_runner;
        public ResourceMonitor resource_monitor;
        public Ipc.IpcServer server;
        public Daemonette.Daemon.LogStore log_store;
        public Daemonette.Daemon.DaemonController controller;

        public DaemonTestHarness (string prefix, bool autostart = false, string? existing_root = null) {
            if (existing_root != null && existing_root.strip () != "") {
                root_dir = existing_root;
            } else {
                root_dir = TestUtils.make_test_directory (prefix);
            }

            config_dir = GLib.Path.build_filename (root_dir, "config");
            logs_dir = GLib.Path.build_filename (root_dir, "logs");
            socket_path = GLib.Path.build_filename (root_dir, "control.sock");

            service_manager = new ServiceManager (config_dir);
            process_runner = new ProcessRunner (service_manager);
            resource_monitor = new ResourceMonitor (service_manager, process_runner);
            server = new Ipc.IpcServer (socket_path);
            log_store = new Daemonette.Daemon.LogStore (logs_dir);
            controller = new Daemonette.Daemon.DaemonController (
                service_manager,
                process_runner,
                resource_monitor,
                server,
                log_store,
                "test"
            );
            controller.autostart_services = autostart;
            server.allow_shutdown = true;
        }

        public GLib.Error? try_start () {
            try {
                controller.start ();
                return null;
            } catch (GLib.Error e) {
                return e;
            }
        }

        public void start_daemon () {
            var error = try_start ();
            if (error != null) {
                GLib.error ("Could not start test daemon: %s", error.message);
            }
            assert_true (controller.is_running ());
        }

        public bool shutdown_daemon () {
            if (!controller.is_running ()) {
                return true;
            }

            bool completed = false;
            var loop = new GLib.MainLoop ();
            ulong handler = controller.shutdown_completed.connect (() => {
                completed = true;
                loop.quit ();
            });
            controller.shutdown.begin ();

            // With no running services the async method can complete
            // synchronously, before the loop below starts.
            if (!completed) {
                bool timed_out = false;
                uint timeout_id = GLib.Timeout.add (8000, () => {
                    timed_out = true;
                    loop.quit ();
                    return GLib.Source.REMOVE;
                });
                loop.run ();
                if (!timed_out) {
                    GLib.Source.remove (timeout_id);
                }
            }
            controller.disconnect (handler);
            return completed;
        }

        public void abandon () {
            resource_monitor.stop_monitoring ();
            log_store.close ();
        }

        public void destroy () {
            if (controller.is_running ()) {
                shutdown_daemon ();
            }
            abandon ();
            TestUtils.remove_test_directory_and_contents (root_dir);
        }
    }

    private static Ipc.IpcClient connect_daemon_client (string socket_path) {
        var client = new Ipc.IpcClient (socket_path);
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

        run_daemon_loop (loop, 5000);
        assert_true (connected);
        return client;
    }

    private static Json.Object? daemon_call (Ipc.IpcClient client, string method,
                                             Json.Object? params) {
        Json.Object? result = null;
        Ipc.RpcError? call_error = null;
        bool replied = false;
        var loop = new GLib.MainLoop ();

        client.call (method, params, (node, error) => {
            call_error = error;
            if (node != null && node.get_node_type () == Json.NodeType.OBJECT) {
                result = node.dup_object ();
            }
            replied = true;
            loop.quit ();
        });

        run_daemon_loop (loop, 5000);
        assert_true (replied);
        if (call_error != null) {
            GLib.error ("IPC call %s failed: %s (%d)", method, call_error.message, call_error.code);
        }
        return result;
    }

    private static Ipc.RpcError? daemon_call_error (Ipc.IpcClient client, string method,
                                                    Json.Object? params) {
        Ipc.RpcError? call_error = null;
        bool replied = false;
        var loop = new GLib.MainLoop ();

        client.call (method, params, (node, error) => {
            call_error = error;
            replied = true;
            loop.quit ();
        });

        run_daemon_loop (loop, 5000);
        assert_true (replied);
        return call_error;
    }

    private static void expect_rpc_error (Ipc.IpcClient client, string method,
                                          Json.Object? params, int expected_code) {
        var error = daemon_call_error (client, method, params);
        assert_nonnull (error);
        if (error == null) {
            return;
        }
        assert_true (error.code == expected_code);
    }

    private static void subscribe_daemon_events (Ipc.IpcClient client, string[] events,
                                                 string? service_id = null) {
        bool subscribed = false;
        Ipc.RpcError? call_error = null;
        var loop = new GLib.MainLoop ();

        client.subscribe_events (events, service_id, (node, error) => {
            call_error = error;
            subscribed = (error == null);
            loop.quit ();
        });

        run_daemon_loop (loop, 5000);
        assert_true (subscribed);
        assert_null (call_error);
    }

    private class DaemonEventRecorder : Object {
        public Gee.ArrayList<Json.Object> daemon_events { get; private set; }
        public Gee.ArrayList<Json.Object> service_events { get; private set; }
        public Gee.ArrayList<Json.Object> log_events { get; private set; }

        public DaemonEventRecorder (Ipc.IpcClient client) {
            daemon_events = new Gee.ArrayList<Json.Object> ();
            service_events = new Gee.ArrayList<Json.Object> ();
            log_events = new Gee.ArrayList<Json.Object> ();

            client.event_received.connect ((event_name, event_data) => {
                if (event_name == Ipc.Events.DAEMON) {
                    daemon_events.add (event_data);
                    return;
                }
                if (event_name == Ipc.Events.SERVICE) {
                    service_events.add (event_data);
                    return;
                }
                if (event_name == Ipc.Events.LOG) {
                    log_events.add (event_data);
                }
            });
        }

        public void clear () {
            daemon_events.clear ();
            service_events.clear ();
            log_events.clear ();
        }

        public bool has_log (string needle) {
            foreach (var event in log_events) {
                if (event.get_string_member ("text").contains (needle)) {
                    return true;
                }
            }
            return false;
        }

        public bool wait_for_log (string needle, uint timeout_ms) {
            return wait_for_condition (() => {
                return has_log (needle);
            }, timeout_ms);
        }

        public bool has_service_status (string service_id, string status) {
            foreach (var event in service_events) {
                if (event.get_string_member ("service_id") != service_id) {
                    continue;
                }
                if (event.get_object_member ("service").get_string_member ("status") == status) {
                    return true;
                }
            }
            return false;
        }

        public bool wait_for_service_status (string service_id, string status, uint timeout_ms) {
            return wait_for_condition (() => {
                return has_service_status (service_id, status);
            }, timeout_ms);
        }
    }

    private static Json.Object service_payload (string id, string name, string stack,
                                                string command, bool autostart = false) {
        var service = new Json.Object ();
        service.set_string_member ("id", id);
        service.set_string_member ("name", name);
        service.set_string_member ("stack", stack);
        service.set_string_member ("service_type", "process");
        service.set_string_member ("working_directory", "/tmp");
        service.set_string_member ("command", command);
        service.set_boolean_member ("use_shell", true);
        service.set_boolean_member ("autostart", autostart);

        var params = new Json.Object ();
        params.set_member ("service", Daemonette.Ipc.DaemonJson.object_node (service));
        return params;
    }

    private static string add_service (Ipc.IpcClient client, string id, string name,
                                       string stack, string command,
                                       bool autostart = false) {
        var params = service_payload (id, name, stack, command, autostart);
        var result = daemon_call (client, Ipc.Methods.SERVICES_ADD, params);
        assert_nonnull (result);
        if (result == null) {
            return "";
        }
        return result.get_object_member ("service").get_string_member ("id");
    }

    private static Json.Object service_id_params (string service_id) {
        var params = new Json.Object ();
        params.set_string_member ("id", service_id);
        return params;
    }

    private static Json.Object? get_service (Ipc.IpcClient client, string service_id) {
        var result = daemon_call (client, Ipc.Methods.SERVICES_GET, service_id_params (service_id));
        assert_nonnull (result);
        if (result == null) {
            return null;
        }
        return result.get_object_member ("service");
    }

    private void test_status_and_settings () {
        var harness = new DaemonTestHarness ("daemonette_test_daemon_status_XXXXXX");
        harness.start_daemon ();

        var client = connect_daemon_client (harness.socket_path);
        var status = daemon_call (client, Ipc.Methods.DAEMON_STATUS, null);
        assert_nonnull (status);
        if (status == null) {
            GLib.error ("daemon.status returned no object");
        }

        assert_true (status.get_string_member ("server") == Ipc.SERVER_NAME);
        assert_true (status.get_string_member ("version") == "test");
        assert_true (status.get_string_member ("protocol") == Ipc.PROTOCOL_VERSION);
        assert_true (status.get_int_member ("pid") == (int) Posix.getpid ());
        assert_true (status.get_int_member ("uid") == (int) Posix.getuid ());
        assert_true (status.get_string_member ("socket") == harness.socket_path);
        assert_true (status.get_string_member ("config_path") == harness.service_manager.config_path);
        assert_true (status.get_string_member ("logs_dir") == harness.logs_dir);
        assert_true (status.get_int_member ("clients") == 1);
        assert_true (!status.get_boolean_member ("shutting_down"));

        var counts = status.get_object_member ("services");
        assert_true (counts.get_int_member ("total") == 0);

        add_service (client, "srv_status_a", "Status A", "", "sleep 20");
        add_service (client, "srv_status_b", "Status B", "", "sleep 20");
        status = daemon_call (client, Ipc.Methods.DAEMON_STATUS, null);
        assert_nonnull (status);
        if (status == null) {
            GLib.error ("daemon.status returned no object");
        }
        counts = status.get_object_member ("services");
        assert_true (counts.get_int_member ("total") == 2);
        assert_true (counts.get_int_member ("stopped") == 2);

        var config = daemon_call (client, Ipc.Methods.CONFIG_GET, null);
        assert_nonnull (config);
        if (config == null) {
            GLib.error ("config.get returned no object");
        }
        var settings = config.get_object_member ("settings");
        assert_true (settings.get_int_member ("poll_interval_seconds") == 2);
        assert_true (config.get_array_member ("services").get_length () == 2);

        var new_settings = new Json.Object ();
        new_settings.set_int_member ("poll_interval_seconds", 7);
        new_settings.set_int_member ("max_log_lines", 500);
        new_settings.set_boolean_member ("enable_notifications", false);
        new_settings.set_boolean_member ("autostart_on_login", true);
        new_settings.set_string_member ("language", "en");
        new_settings.set_string_member ("container_runtime", "podman");
        var set_params = new Json.Object ();
        set_params.set_member ("settings", Daemonette.Ipc.DaemonJson.object_node (new_settings));

        var set_result = daemon_call (client, Ipc.Methods.CONFIG_SET, set_params);
        assert_nonnull (set_result);
        if (set_result == null) {
            GLib.error ("config.set returned no object");
        }
        assert_true (set_result.get_object_member ("settings").get_int_member ("poll_interval_seconds") == 7);

        config = daemon_call (client, Ipc.Methods.CONFIG_GET, null);
        assert_nonnull (config);
        if (config == null) {
            GLib.error ("config.get returned no object");
        }
        settings = config.get_object_member ("settings");
        assert_true (settings.get_int_member ("poll_interval_seconds") == 7);
        assert_true (settings.get_int_member ("max_log_lines") == 500);
        assert_true (!settings.get_boolean_member ("enable_notifications"));
        assert_true (settings.get_boolean_member ("autostart_on_login"));
        assert_true (settings.get_string_member ("language") == "en");
        assert_true (settings.get_string_member ("container_runtime") == "podman");

        var invalid_runtime = new Json.Object ();
        invalid_runtime.set_string_member ("container_runtime", "lxc");
        var invalid_runtime_params = new Json.Object ();
        invalid_runtime_params.set_member ("settings",
            Daemonette.Ipc.DaemonJson.object_node (invalid_runtime));
        expect_rpc_error (client, Ipc.Methods.CONFIG_SET, invalid_runtime_params,
            -32016);

        var invalid_settings = new Json.Object ();
        invalid_settings.set_int_member ("poll_interval_seconds", 0);
        var invalid_params = new Json.Object ();
        invalid_params.set_member ("settings",
            Daemonette.Ipc.DaemonJson.object_node (invalid_settings));
        expect_rpc_error (client, Ipc.Methods.CONFIG_SET, invalid_params,
            -32016);

        config = daemon_call (client, Ipc.Methods.CONFIG_GET, null);
        assert_nonnull (config);
        if (config == null) {
            GLib.error ("config.get returned no object");
        }
        assert_true (config.get_object_member ("settings").get_int_member ("poll_interval_seconds") == 7);

        client.close ();
        assert_true (harness.shutdown_daemon ());
        harness.destroy ();
    }

    private void test_service_crud () {
        var harness = new DaemonTestHarness ("daemonette_test_daemon_crud_XXXXXX");
        harness.start_daemon ();
        var client = connect_daemon_client (harness.socket_path);

        add_service (client, "srv_crud_a", "Crud A", "stack_a", "sleep 20");

        var list = daemon_call (client, Ipc.Methods.SERVICES_LIST, null);
        assert_nonnull (list);
        if (list == null) {
            GLib.error ("services.list returned no object");
        }
        assert_true (list.get_array_member ("services").get_length () == 1);
        assert_true (list.get_array_member ("services").get_object_element (0).has_member ("config"));

        var no_config_params = new Json.Object ();
        no_config_params.set_boolean_member ("include_config", false);
        list = daemon_call (client, Ipc.Methods.SERVICES_LIST, no_config_params);
        assert_nonnull (list);
        if (list == null) {
            GLib.error ("services.list returned no object");
        }
        assert_false (list.get_array_member ("services").get_object_element (0).has_member ("config"));

        var stack_params = new Json.Object ();
        stack_params.set_string_member ("stack", "stack_a");
        list = daemon_call (client, Ipc.Methods.SERVICES_LIST, stack_params);
        assert_nonnull (list);
        if (list == null) {
            GLib.error ("services.list returned no object");
        }
        assert_true (list.get_array_member ("services").get_length () == 1);

        stack_params.set_string_member ("stack", "missing");
        list = daemon_call (client, Ipc.Methods.SERVICES_LIST, stack_params);
        assert_nonnull (list);
        if (list == null) {
            GLib.error ("services.list returned no object");
        }
        assert_true (list.get_array_member ("services").get_length () == 0);

        var fetched = get_service (client, "srv_crud_a");
        assert_nonnull (fetched);
        if (fetched == null) {
            GLib.error ("services.get returned no service");
        }
        assert_true (fetched.get_string_member ("name") == "Crud A");
        assert_true (fetched.get_object_member ("config").get_string_member ("command") == "sleep 20");

        var patch = new Json.Object ();
        patch.set_string_member ("id", "srv_crud_a");
        patch.set_string_member ("name", "Crud A Updated");
        var update_params = new Json.Object ();
        update_params.set_member ("service", Daemonette.Ipc.DaemonJson.object_node (patch));
        var updated = daemon_call (client, Ipc.Methods.SERVICES_UPDATE, update_params);
        assert_nonnull (updated);
        if (updated == null) {
            GLib.error ("services.update returned no object");
        }
        var updated_service = updated.get_object_member ("service");
        assert_true (updated_service.get_string_member ("name") == "Crud A Updated");
        assert_true (updated_service.get_object_member ("config").get_string_member ("command") == "sleep 20");

        var duplicate_params = new Json.Object ();
        duplicate_params.set_string_member ("id", "srv_crud_a");
        duplicate_params.set_string_member ("name", "Crud Copy");
        var duplicated = daemon_call (client, Ipc.Methods.SERVICES_DUPLICATE, duplicate_params);
        assert_nonnull (duplicated);
        if (duplicated == null) {
            GLib.error ("services.duplicate returned no object");
        }
        var copy = duplicated.get_object_member ("service");
        string copy_id = copy.get_string_member ("id");
        assert_true (copy_id != "srv_crud_a");
        assert_true (copy.get_string_member ("name") == "Crud Copy");

        var removed = daemon_call (client, Ipc.Methods.SERVICES_REMOVE, service_id_params (copy_id));
        assert_nonnull (removed);
        if (removed == null) {
            GLib.error ("services.remove returned no object");
        }
        assert_true (removed.get_boolean_member ("removed"));

        expect_rpc_error (client, Ipc.Methods.SERVICES_GET, service_id_params ("srv_missing"),
            -32010);
        expect_rpc_error (client, Ipc.Methods.SERVICES_STOP, service_id_params ("srv_crud_a"),
            -32011);
        expect_rpc_error (client, Ipc.Methods.SERVICES_GET, null,
            -32602);

        var duplicate_add = service_payload ("srv_crud_a", "Again", "", "sleep 20");
        expect_rpc_error (client, Ipc.Methods.SERVICES_ADD, duplicate_add,
            -32019);

        var invalid_add = service_payload ("srv_invalid", "", "", "sleep 20");
        expect_rpc_error (client, Ipc.Methods.SERVICES_ADD, invalid_add,
            -32013);

        var unknown_update = new Json.Object ();
        unknown_update.set_string_member ("id", "srv_missing");
        unknown_update.set_string_member ("name", "Missing");
        var unknown_params = new Json.Object ();
        unknown_params.set_member ("service", Daemonette.Ipc.DaemonJson.object_node (unknown_update));
        expect_rpc_error (client, Ipc.Methods.SERVICES_UPDATE, unknown_params,
            -32010);

        // A malformed update must not partially mutate the live service.
        var malformed = new Json.Object ();
        malformed.set_string_member ("id", "srv_crud_a");
        malformed.set_string_member ("name", "Should Not Apply");
        var bad_environment = new Json.Object ();
        bad_environment.set_int_member ("PORT", 1234);
        malformed.set_member ("environment",
            Daemonette.Ipc.DaemonJson.object_node (bad_environment));
        var malformed_params = new Json.Object ();
        malformed_params.set_member ("service", Daemonette.Ipc.DaemonJson.object_node (malformed));
        expect_rpc_error (client, Ipc.Methods.SERVICES_UPDATE, malformed_params,
            -32013);

        fetched = get_service (client, "srv_crud_a");
        assert_nonnull (fetched);
        if (fetched == null) {
            GLib.error ("services.get returned no service");
        }
        assert_true (fetched.get_string_member ("name") == "Crud A Updated");
        assert_true (fetched.get_object_member ("config").get_object_member ("environment").get_size () == 0);

        // Remove a running service is rejected.
        var started = daemon_call (client, Ipc.Methods.SERVICES_START, service_id_params ("srv_crud_a"));
        assert_nonnull (started);
        expect_rpc_error (client, Ipc.Methods.SERVICES_REMOVE, service_id_params ("srv_crud_a"),
            -32012);
        expect_rpc_error (client, Ipc.Methods.SERVICES_START, service_id_params ("srv_crud_a"),
            -32012);

        // Editing a running service is rejected: the process keeps the old config.
        var running_patch = new Json.Object ();
        running_patch.set_string_member ("id", "srv_crud_a");
        running_patch.set_string_member ("name", "Should Not Apply");
        var running_update_params = new Json.Object ();
        running_update_params.set_member ("service",
            Daemonette.Ipc.DaemonJson.object_node (running_patch));
        expect_rpc_error (client, Ipc.Methods.SERVICES_UPDATE, running_update_params,
            -32012);
        fetched = get_service (client, "srv_crud_a");
        assert_true (fetched != null && fetched.get_string_member ("name") == "Crud A Updated");

        daemon_call (client, Ipc.Methods.SERVICES_STOP, service_id_params ("srv_crud_a"));
        assert_true (wait_for_condition (() => {
            return harness.process_runner.get_pid ("srv_crud_a") == 0;
        }, 5000));

        removed = daemon_call (client, Ipc.Methods.SERVICES_REMOVE, service_id_params ("srv_crud_a"));
        assert_nonnull (removed);
        if (removed == null) {
            GLib.error ("services.remove returned no object");
        }
        assert_true (removed.get_boolean_member ("removed"));

        client.close ();
        assert_true (harness.shutdown_daemon ());
        harness.destroy ();
    }

    private void test_update_preserves_variant_ids () {
        var harness = new DaemonTestHarness ("daemonette_test_daemon_variant_update_XXXXXX");
        harness.start_daemon ();
        var client = connect_daemon_client (harness.socket_path);

        var add_params = service_payload ("srv_variant", "Variant", "", "sleep 20");
        var service_object = add_params.get_object_member ("service");
        var variants = new Json.Array ();
        var variant = new Json.Object ();
        variant.set_string_member ("id", "var_keep");
        variant.set_string_member ("name", "Original");
        variant.set_string_member ("command", "sleep 20");
        variants.add_element (Daemonette.Ipc.DaemonJson.object_node (variant));
        service_object.set_array_member ("variants", variants);
        assert_nonnull (daemon_call (client, Ipc.Methods.SERVICES_ADD, add_params));

        // Updating unrelated fields must not regenerate ids (A-1 regression).
        var patch = new Json.Object ();
        patch.set_string_member ("id", "srv_variant");
        patch.set_string_member ("name", "Variant Renamed");
        var update_params = new Json.Object ();
        update_params.set_member ("service", Daemonette.Ipc.DaemonJson.object_node (patch));
        assert_nonnull (daemon_call (client, Ipc.Methods.SERVICES_UPDATE, update_params));

        var service = get_service (client, "srv_variant");
        assert_nonnull (service);
        if (service == null) {
            GLib.error ("services.get returned no service");
        }
        assert_true (service.get_string_member ("name") == "Variant Renamed");
        var config = service.get_object_member ("config");
        assert_true (config.get_array_member ("variants").get_length () == 1);
        assert_true (config.get_array_member ("variants")
            .get_object_element (0).get_string_member ("id") == "var_keep");

        // Starting by variant id must still resolve after the update.
        var start_params = service_id_params ("srv_variant");
        start_params.set_string_member ("variant_id", "var_keep");
        assert_nonnull (daemon_call (client, Ipc.Methods.SERVICES_START, start_params));

        service = get_service (client, "srv_variant");
        assert_nonnull (service);
        if (service == null) {
            GLib.error ("services.get returned no service");
        }
        assert_true (service.get_string_member ("active_variant_id") == "var_keep");

        daemon_call (client, Ipc.Methods.SERVICES_STOP, service_id_params ("srv_variant"));
        assert_true (wait_for_condition (() => {
            return harness.process_runner.get_pid ("srv_variant") == 0;
        }, 8000));

        client.close ();
        assert_true (harness.shutdown_daemon ());
        harness.destroy ();
    }

    private void test_lifecycle_and_logs () {
        var harness = new DaemonTestHarness ("daemonette_test_daemon_lifecycle_XXXXXX");
        harness.start_daemon ();
        var client = connect_daemon_client (harness.socket_path);
        var recorder = new DaemonEventRecorder (client);
        subscribe_daemon_events (client, { Ipc.Events.SERVICE, Ipc.Events.LOG });

        add_service (client, "srv_life", "Lifecycle", "", "echo LIFECYCLE_MARKER; sleep 20");

        var start_result = daemon_call (client, Ipc.Methods.SERVICES_START,
            service_id_params ("srv_life"));
        assert_nonnull (start_result);
        if (start_result == null) {
            GLib.error ("services.start returned no object");
        }
        assert_true (start_result.get_object_member ("service").get_string_member ("status") == "running");
        assert_true (recorder.wait_for_log ("LIFECYCLE_MARKER", 5000));

        var service = get_service (client, "srv_life");
        assert_nonnull (service);
        if (service == null) {
            GLib.error ("services.get returned no service");
        }
        int first_pid = (int) service.get_object_member ("runtime").get_int_member ("pid");
        assert_true (first_pid > 0);
        assert_true (service.get_object_member ("runtime").get_member ("started_at").get_node_type () == Json.NodeType.VALUE);

        var logs_params = service_id_params ("srv_life");
        logs_params.set_int_member ("limit", 100);
        var logs = daemon_call (client, Ipc.Methods.SERVICES_LOGS, logs_params);
        assert_nonnull (logs);
        if (logs == null) {
            GLib.error ("services.logs returned no object");
        }
        bool marker_found = false;
        foreach (var line_node in logs.get_array_member ("lines").get_elements ()) {
            var line = line_node.get_object ();
            assert_true (line.has_member ("timestamp"));
            assert_true (line.has_member ("text"));
            assert_true (line.has_member ("is_stderr"));
            if (line.get_string_member ("text").contains ("LIFECYCLE_MARKER")) {
                marker_found = true;
            }
        }
        assert_true (marker_found);

        // Restart produces a new PID and keeps the process under daemon control.
        var restart_result = daemon_call (client, Ipc.Methods.SERVICES_RESTART,
            service_id_params ("srv_life"));
        assert_nonnull (restart_result);
        assert_true (wait_for_condition (() => {
            int pid = harness.process_runner.get_pid ("srv_life");
            return harness.process_runner.is_running ("srv_life") && pid > 0 && pid != first_pid;
        }, 8000));

        service = get_service (client, "srv_life");
        assert_nonnull (service);
        if (service == null) {
            GLib.error ("services.get returned no service");
        }
        int second_pid = (int) service.get_object_member ("runtime").get_int_member ("pid");
        assert_true (second_pid > 0 && second_pid != first_pid);

        recorder.clear ();
        daemon_call (client, Ipc.Methods.SERVICES_STOP, service_id_params ("srv_life"));
        assert_true (recorder.wait_for_service_status ("srv_life", "stopped", 8000));

        service = get_service (client, "srv_life");
        assert_nonnull (service);
        if (service == null) {
            GLib.error ("services.get returned no service");
        }
        var runtime = service.get_object_member ("runtime");
        assert_true (service.get_string_member ("status") == "stopped");
        assert_true (runtime.get_int_member ("last_exit_code") == 143);
        assert_true (runtime.get_member ("last_exit_at").get_node_type () == Json.NodeType.VALUE);
        assert_true (runtime.get_member ("pid").get_node_type () == Json.NodeType.NULL);

        var clear_result = daemon_call (client, Ipc.Methods.SERVICES_LOGS_CLEAR,
            service_id_params ("srv_life"));
        assert_nonnull (clear_result);
        if (clear_result == null) {
            GLib.error ("services.logs.clear returned no object");
        }
        assert_true (clear_result.get_boolean_member ("cleared"));

        logs = daemon_call (client, Ipc.Methods.SERVICES_LOGS, service_id_params ("srv_life"));
        assert_nonnull (logs);
        if (logs == null) {
            GLib.error ("services.logs returned no object");
        }
        assert_true (logs.get_array_member ("lines").get_length () == 0);

        client.close ();
        assert_true (harness.shutdown_daemon ());
        harness.destroy ();
    }

    private void test_stack_operations () {
        var harness = new DaemonTestHarness ("daemonette_test_daemon_stack_XXXXXX");
        harness.start_daemon ();
        var client = connect_daemon_client (harness.socket_path);
        var recorder = new DaemonEventRecorder (client);
        subscribe_daemon_events (client, { Ipc.Events.SERVICE });

        add_service (client, "srv_stack_a", "Stack A", "demo", "sleep 20");
        add_service (client, "srv_stack_b", "Stack B", "demo", "sleep 20");

        var stack_params = new Json.Object ();
        stack_params.set_string_member ("stack", "demo");

        var started = daemon_call (client, Ipc.Methods.SERVICES_STACK_START, stack_params);
        assert_nonnull (started);
        if (started == null) {
            GLib.error ("services.stack.start returned no object");
        }
        var started_services = started.get_array_member ("services");
        assert_true (started_services.get_length () == 2);
        assert_true (harness.process_runner.is_running ("srv_stack_a"));
        assert_true (harness.process_runner.is_running ("srv_stack_b"));

        recorder.clear ();
        var stopped = daemon_call (client, Ipc.Methods.SERVICES_STACK_STOP, stack_params);
        assert_nonnull (stopped);
        if (stopped == null) {
            GLib.error ("services.stack.stop returned no object");
        }
        assert_true (recorder.wait_for_service_status ("srv_stack_a", "stopped", 8000));
        assert_true (recorder.wait_for_service_status ("srv_stack_b", "stopped", 8000));

        var missing_params = new Json.Object ();
        missing_params.set_string_member ("stack", "missing");
        expect_rpc_error (client, Ipc.Methods.SERVICES_STACK_START, missing_params,
            -32014);
        expect_rpc_error (client, Ipc.Methods.SERVICES_STACK_STOP, missing_params,
            -32014);
        expect_rpc_error (client, Ipc.Methods.SERVICES_STACK_START, null,
            -32602);

        client.close ();
        assert_true (harness.shutdown_daemon ());
        harness.destroy ();
    }

    private void test_config_set () {
        var harness = new DaemonTestHarness ("daemonette_test_daemon_config_XXXXXX");
        harness.start_daemon ();
        var client = connect_daemon_client (harness.socket_path);
        var recorder = new DaemonEventRecorder (client);
        subscribe_daemon_events (client, { Ipc.Events.SERVICE });

        add_service (client, "srv_config_a", "Config A", "", "sleep 20");
        add_service (client, "srv_config_b", "Config B", "", "sleep 20");
        daemon_call (client, Ipc.Methods.SERVICES_START, service_id_params ("srv_config_a"));
        assert_true (recorder.wait_for_service_status ("srv_config_a", "running", 5000));

        var replacement = new Json.Object ();
        replacement.set_string_member ("id", "srv_config_c");
        replacement.set_string_member ("name", "Config C");
        replacement.set_string_member ("service_type", "process");
        replacement.set_string_member ("working_directory", "/tmp");
        replacement.set_string_member ("command", "sleep 20");
        var replacement_services = new Json.Array ();
        replacement_services.add_element (Daemonette.Ipc.DaemonJson.object_node (replacement));

        var settings = new Json.Object ();
        settings.set_int_member ("max_log_lines", 300);

        var set_params = new Json.Object ();
        set_params.set_member ("settings", Daemonette.Ipc.DaemonJson.object_node (settings));
        set_params.set_array_member ("services", replacement_services);

        expect_rpc_error (client, Ipc.Methods.CONFIG_SET, set_params,
            -32012);

        recorder.clear ();
        daemon_call (client, Ipc.Methods.SERVICES_STOP, service_id_params ("srv_config_a"));
        assert_true (recorder.wait_for_service_status ("srv_config_a", "stopped", 8000));

        var set_result = daemon_call (client, Ipc.Methods.CONFIG_SET, set_params);
        assert_nonnull (set_result);
        if (set_result == null) {
            GLib.error ("config.set returned no object");
        }
        assert_true (set_result.get_object_member ("settings").get_int_member ("max_log_lines") == 300);

        var config = daemon_call (client, Ipc.Methods.CONFIG_GET, null);
        assert_nonnull (config);
        if (config == null) {
            GLib.error ("config.get returned no object");
        }
        var services = config.get_array_member ("services");
        assert_true (services.get_length () == 1);
        assert_true (services.get_object_element (0).get_string_member ("id") == "srv_config_c");

        expect_rpc_error (client, Ipc.Methods.CONFIG_SET, null,
            -32602);
        expect_rpc_error (client, Ipc.Methods.CONFIG_SET, new Json.Object (),
            -32602);

        var duplicate_services = new Json.Array ();
        duplicate_services.add_element (Daemonette.Ipc.DaemonJson.object_node (replacement));
        duplicate_services.add_element (Daemonette.Ipc.DaemonJson.object_node (replacement));
        var duplicate_params = new Json.Object ();
        duplicate_params.set_array_member ("services", duplicate_services);
        expect_rpc_error (client, Ipc.Methods.CONFIG_SET, duplicate_params,
            -32013);

        var invalid_language = new Json.Object ();
        invalid_language.set_string_member ("language", "fr");
        var invalid_language_params = new Json.Object ();
        invalid_language_params.set_member ("settings",
            Daemonette.Ipc.DaemonJson.object_node (invalid_language));
        expect_rpc_error (client, Ipc.Methods.CONFIG_SET, invalid_language_params,
            -32016);

        config = daemon_call (client, Ipc.Methods.CONFIG_GET, null);
        assert_nonnull (config);
        if (config == null) {
            GLib.error ("config.get returned no object");
        }
        assert_true (config.get_array_member ("services").get_length () == 1);
        assert_true (config.get_object_member ("settings").get_int_member ("max_log_lines") == 300);
        assert_true (config.get_object_member ("settings").get_string_member ("language") == "system");

        client.close ();
        assert_true (harness.shutdown_daemon ());
        harness.destroy ();
    }

    private void test_persistence_across_restart () {
        var harness = new DaemonTestHarness ("daemonette_test_daemon_persist_XXXXXX");
        harness.start_daemon ();

        var client = connect_daemon_client (harness.socket_path);
        var recorder = new DaemonEventRecorder (client);
        subscribe_daemon_events (client, { Ipc.Events.LOG });

        add_service (client, "srv_persist", "Persist", "persist_stack",
            "echo PERSIST_MARKER; sleep 20");
        daemon_call (client, Ipc.Methods.SERVICES_START, service_id_params ("srv_persist"));
        assert_true (recorder.wait_for_log ("PERSIST_MARKER", 5000));

        harness.log_store.flush ();
        string persisted_path = harness.log_store.path_for ("srv_persist", "persist_stack");
        assert_true (GLib.FileUtils.test (persisted_path, GLib.FileTest.EXISTS));

        // A client disconnect must not stop the service.
        client.close ();
        pump_daemon_loop (300);
        assert_true (harness.process_runner.is_running ("srv_persist"));

        var client_again = connect_daemon_client (harness.socket_path);
        var service = get_service (client_again, "srv_persist");
        assert_nonnull (service);
        if (service == null) {
            GLib.error ("services.get returned no service");
        }
        assert_true (service.get_string_member ("status") == "running");
        assert_true (service.get_object_member ("runtime").get_int_member ("pid") > 0);

        var logs = daemon_call (client_again, Ipc.Methods.SERVICES_LOGS,
            service_id_params ("srv_persist"));
        assert_nonnull (logs);
        if (logs == null) {
            GLib.error ("services.logs returned no object");
        }
        bool marker_found = false;
        foreach (var line_node in logs.get_array_member ("lines").get_elements ()) {
            if (line_node.get_object ().get_string_member ("text").contains ("PERSIST_MARKER")) {
                marker_found = true;
            }
        }
        assert_true (marker_found);

        client_again.close ();
        assert_true (harness.shutdown_daemon ());
        assert_false (GLib.FileUtils.test (harness.socket_path, GLib.FileTest.EXISTS));
        harness.abandon ();

        var restarted = new DaemonTestHarness (
            "daemonette_test_daemon_persist_XXXXXX",
            false,
            harness.root_dir
        );
        restarted.start_daemon ();

        var restarted_client = connect_daemon_client (restarted.socket_path);
        var list = daemon_call (restarted_client, Ipc.Methods.SERVICES_LIST, null);
        assert_nonnull (list);
        if (list == null) {
            GLib.error ("services.list returned no object");
        }
        assert_true (list.get_array_member ("services").get_length () == 1);
        var restored = list.get_array_member ("services").get_object_element (0);
        assert_true (restored.get_string_member ("id") == "srv_persist");
        assert_true (restored.get_string_member ("status") == "stopped");

        logs = daemon_call (restarted_client, Ipc.Methods.SERVICES_LOGS,
            service_id_params ("srv_persist"));
        assert_nonnull (logs);
        if (logs == null) {
            GLib.error ("services.logs returned no object");
        }
        marker_found = false;
        foreach (var line_node in logs.get_array_member ("lines").get_elements ()) {
            if (line_node.get_object ().get_string_member ("text").contains ("PERSIST_MARKER")) {
                marker_found = true;
            }
        }
        assert_true (marker_found);

        restarted_client.close ();
        assert_true (restarted.shutdown_daemon ());
        restarted.destroy ();
    }

    private void test_autostart () {
        var harness = new DaemonTestHarness (
            "daemonette_test_daemon_autostart_XXXXXX",
            true
        );

        var seed = new ServiceDefinition (
            "srv_auto",
            "Auto",
            "/tmp",
            "echo AUTOSTART_MARKER; sleep 20"
        );
        seed.use_shell = true;
        seed.autostart = true;
        assert_true (harness.service_manager.try_add_service (seed));

        harness.start_daemon ();

        assert_true (wait_for_condition (() => {
            var buffer = harness.process_runner.get_log_buffer ("srv_auto");
            foreach (var entry in buffer.get_entries ()) {
                if (entry.text.contains ("AUTOSTART_MARKER")) {
                    return true;
                }
            }
            return false;
        }, 5000));

        var service = harness.service_manager.get_service ("srv_auto");
        assert_nonnull (service);
        if (service == null) {
            GLib.error ("Autostart service disappeared");
        }
        assert_true (service.status == ServiceStatus.RUNNING);
        assert_true (harness.process_runner.get_pid ("srv_auto") > 0);

        assert_true (harness.shutdown_daemon ());
        harness.destroy ();
    }

    private void test_remote_shutdown () {
        var harness = new DaemonTestHarness ("daemonette_test_daemon_shutdown_XXXXXX");
        harness.start_daemon ();
        var client = connect_daemon_client (harness.socket_path);

        bool completed = false;
        harness.controller.shutdown_completed.connect (() => {
            completed = true;
        });

        var result = daemon_call (client, Ipc.Methods.SHUTDOWN, null);
        assert_nonnull (result);
        if (result == null) {
            GLib.error ("system.shutdown returned no object");
        }
        assert_true (result.get_boolean_member ("shutting_down"));

        assert_true (wait_for_condition (() => {
            return completed;
        }, 8000));
        assert_false (harness.controller.is_running ());
        assert_false (GLib.FileUtils.test (harness.socket_path, GLib.FileTest.EXISTS));

        client.close ();
        harness.destroy ();
    }

    private void test_corrupt_config () {
        var harness = new DaemonTestHarness ("daemonette_test_daemon_corrupt_XXXXXX");
        GLib.DirUtils.create_with_parents (harness.config_dir, 0700);

        string corrupt = "{ this is not valid json";
        string config_path = GLib.Path.build_filename (harness.config_dir, "services.json");
        try {
            GLib.FileUtils.set_contents (config_path, corrupt);
        } catch (GLib.FileError e) {
            GLib.error ("Could not write corrupt config: %s", e.message);
        }

        GLib.Test.expect_message (null, GLib.LogLevelFlags.LEVEL_WARNING,
            "*Failed to read JSON configuration*");
        var error = harness.try_start ();
        GLib.Test.assert_expected_messages ();

        assert_true (error != null);
        if (error != null) {
            assert_true (error.code == -32017);
        }
        assert_false (harness.controller.is_running ());
        assert_true (read_text_file (config_path) == corrupt);
        assert_false (GLib.FileUtils.test (harness.socket_path, GLib.FileTest.EXISTS));

        harness.destroy ();
    }

    private static string read_text_file (string path) {
        string contents = "";
        try {
            GLib.FileUtils.get_contents (path, out contents);
        } catch (GLib.FileError e) {
            GLib.error ("Could not read %s: %s", path, e.message);
        }
        return contents;
    }
}
