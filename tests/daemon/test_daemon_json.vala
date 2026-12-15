/* tests/daemon/test_daemon_json.vala
 * Unit tests for the JSON payloads exchanged by the daemon layer.
 */

namespace Daemonette.Tests {

    public void register_daemon_json_tests () {
        GLib.Test.add_func ("/daemon/json/service_snapshot", test_service_snapshot);
        GLib.Test.add_func ("/daemon/json/apply_service_config", test_apply_service_config);
        GLib.Test.add_func ("/daemon/json/validate_service", test_validate_service);
        GLib.Test.add_func ("/daemon/json/settings_roundtrip", test_settings_roundtrip);
        GLib.Test.add_func ("/daemon/json/error_codes_match_ipc_contract", test_error_codes_match_ipc_contract);
    }

    /**
     * DaemonError is the daemon-facing alias of the documented IPC error
     * codes; both enums must never drift apart.
     */
    private void test_error_codes_match_ipc_contract () {
        assert_true ((int) Daemonette.Ipc.DaemonError.INVALID_PARAMS == (int) Ipc.ErrorCode.INVALID_PARAMS);
        assert_true ((int) Daemonette.Ipc.DaemonError.INTERNAL_ERROR == (int) Ipc.ErrorCode.INTERNAL_ERROR);
        assert_true ((int) Daemonette.Ipc.DaemonError.SERVICE_NOT_FOUND == (int) Ipc.ErrorCode.SERVICE_NOT_FOUND);
        assert_true ((int) Daemonette.Ipc.DaemonError.SERVICE_NOT_RUNNING == (int) Ipc.ErrorCode.SERVICE_NOT_RUNNING);
        assert_true ((int) Daemonette.Ipc.DaemonError.SERVICE_ALREADY_RUNNING == (int) Ipc.ErrorCode.SERVICE_ALREADY_RUNNING);
        assert_true ((int) Daemonette.Ipc.DaemonError.INVALID_SERVICE == (int) Ipc.ErrorCode.INVALID_SERVICE);
        assert_true ((int) Daemonette.Ipc.DaemonError.STACK_NOT_FOUND == (int) Ipc.ErrorCode.STACK_NOT_FOUND);
        assert_true ((int) Daemonette.Ipc.DaemonError.START_FAILED == (int) Ipc.ErrorCode.START_FAILED);
        assert_true ((int) Daemonette.Ipc.DaemonError.INVALID_SETTINGS == (int) Ipc.ErrorCode.INVALID_SETTINGS);
        assert_true ((int) Daemonette.Ipc.DaemonError.CONFIG_LOAD_FAILED == (int) Ipc.ErrorCode.CONFIG_LOAD_FAILED);
        assert_true ((int) Daemonette.Ipc.DaemonError.CONFIG_SAVE_FAILED == (int) Ipc.ErrorCode.CONFIG_SAVE_FAILED);
        assert_true ((int) Daemonette.Ipc.DaemonError.SERVICE_ALREADY_EXISTS == (int) Ipc.ErrorCode.SERVICE_ALREADY_EXISTS);
    }

    private void test_service_snapshot () {
        var service = new ServiceDefinition (
            "srv_snapshot",
            "Snapshot",
            "/tmp",
            "sleep 10",
            "http://localhost:3000",
            "demo"
        );
        service.status = ServiceStatus.RUNNING;
        service.metrics.pid = 4321;
        service.metrics.pgid = 4321;
        service.metrics.started_at = new GLib.DateTime.now_local ().add_seconds (-5);
        service.metrics.cpu_percent = 2.5;
        service.metrics.memory_rss_bytes = 1048576;
        service.environment.set ("PORT", "3000");
        service.variants.add (new ServiceVariant ("var_one", "One", "sleep 1", "", true, "⚡"));

        var runtime = new Daemonette.Ipc.ServiceRuntime ();
        runtime.last_exit_code = 7;
        runtime.last_exit_at = new GLib.DateTime.now_local ();
        runtime.restart_count = 2;

        var snapshot = Daemonette.Ipc.DaemonJson.service_snapshot (service, runtime, true);
        assert_true (snapshot.get_string_member ("id") == "srv_snapshot");
        assert_true (snapshot.get_string_member ("stack") == "demo");
        assert_true (snapshot.get_string_member ("service_type") == "process");
        assert_true (snapshot.get_string_member ("status") == "running");
        assert_true (snapshot.has_member ("config"));

        var config = snapshot.get_object_member ("config");
        assert_true (config.get_string_member ("command") == "sleep 10");
        assert_true (config.get_object_member ("environment").get_string_member ("PORT") == "3000");
        assert_true (config.get_array_member ("variants").get_length () == 1);

        var runtime_object = snapshot.get_object_member ("runtime");
        assert_true (runtime_object.get_int_member ("pid") == 4321);
        assert_true (runtime_object.get_int_member ("pgid") == 4321);
        assert_true (runtime_object.get_int_member ("last_exit_code") == 7);
        assert_true (runtime_object.get_int_member ("restart_count") == 2);
        assert_true (runtime_object.get_double_member ("cpu_percent") == 2.5);
        assert_true (runtime_object.get_int_member ("memory_rss_bytes") == 1048576);
        assert_true (runtime_object.get_int_member ("uptime_seconds") >= 4);

        var without_config = Daemonette.Ipc.DaemonJson.service_snapshot (service, runtime, false);
        assert_false (without_config.has_member ("config"));
        assert_true (without_config.has_member ("runtime"));
        assert_true (without_config.has_member ("docker"));

        var stopped = new ServiceDefinition ("srv_stopped", "Stopped", "/tmp", "true");
        var stopped_snapshot = Daemonette.Ipc.DaemonJson.service_snapshot (stopped, runtime, false);
        var stopped_runtime = stopped_snapshot.get_object_member ("runtime");
        assert_true (stopped_runtime.get_member ("pid").get_node_type () == Json.NodeType.NULL);
        assert_true (stopped_runtime.get_member ("cpu_percent").get_node_type () == Json.NodeType.NULL);
        assert_true (stopped_runtime.get_member ("memory_rss_bytes").get_node_type () == Json.NodeType.NULL);
        assert_true (stopped_runtime.get_member ("started_at").get_node_type () == Json.NodeType.NULL);
    }

    private void test_apply_service_config () {
        string json = """{
  "id": "srv_parsed",
  "name": "Parsed",
  "stack": "stack_a",
  "service_type": "process",
  "working_directory": "/tmp",
  "command": "sleep 5",
  "url": "http://localhost:9000",
  "use_shell": true,
  "load_dotenv": true,
  "auto_restart": true,
  "autostart": true,
  "environment": { "PORT": "9000" },
  "variants": [
    { "id": "var_parsed", "name": "Worker", "command": "sleep 6", "icon": "⚙", "environment": { "MODE": "worker" } }
  ]
}""";

        var parser = new Json.Parser ();
        try {
            parser.load_from_data (json, -1);
        } catch (GLib.Error e) {
            GLib.error ("Could not parse test JSON: %s", e.message);
        }

        var service = new ServiceDefinition ("", "", "", "");
        try {
            Daemonette.Ipc.DaemonJson.apply_service_config (parser.get_root ().get_object (), service, true);
        } catch (Daemonette.Ipc.DaemonError e) {
            GLib.error ("Unexpected Ipc.DaemonError: %s", e.message);
        }

        assert_true (service.id == "srv_parsed");
        assert_true (service.name == "Parsed");
        assert_true (service.stack == "stack_a");
        assert_true (service.command == "sleep 5");
        assert_true (service.url == "http://localhost:9000");
        assert_true (service.use_shell);
        assert_true (service.load_dotenv);
        assert_true (service.auto_restart);
        assert_true (service.autostart);
        assert_true (service.environment.get ("PORT") == "9000");
        assert_true (service.variants.size == 1);
        assert_true (service.variants.get (0).id == "var_parsed");
        assert_true (service.variants.get (0).environment.get ("MODE") == "worker");

        // Renaming the id of an existing service is rejected.
        var patch = new Json.Object ();
        patch.set_string_member ("id", "srv_other");
        bool rejected = false;
        try {
            Daemonette.Ipc.DaemonJson.apply_service_config (patch, service, false);
        } catch (Daemonette.Ipc.DaemonError e) {
            rejected = e.code == (int) Daemonette.Ipc.DaemonError.INVALID_SERVICE;
        }
        assert_true (rejected);

        // Environment values must remain strings.
        var invalid = new Json.Object ();
        var environment = new Json.Object ();
        environment.set_int_member ("PORT", 1234);
        invalid.set_member ("environment", Daemonette.Ipc.DaemonJson.object_node (environment));
        bool invalid_rejected = false;
        try {
            Daemonette.Ipc.DaemonJson.apply_service_config (invalid, service, false);
        } catch (Daemonette.Ipc.DaemonError e) {
            invalid_rejected = e.code == (int) Daemonette.Ipc.DaemonError.INVALID_SERVICE;
        }
        assert_true (invalid_rejected);

        // Unknown service_type values must be rejected rather than falling back.
        var bad_type = new Json.Object ();
        bad_type.set_string_member ("service_type", "kubernetes");
        bool bad_type_rejected = false;
        try {
            Daemonette.Ipc.DaemonJson.apply_service_config (bad_type, service, false);
        } catch (Daemonette.Ipc.DaemonError e) {
            bad_type_rejected = e.code == (int) Daemonette.Ipc.DaemonError.INVALID_SERVICE;
        }
        assert_true (bad_type_rejected);
    }

    private void test_validate_service () {
        var process = new ServiceDefinition ("srv_proc", "Proc", "/tmp", "true");
        try {
            Daemonette.Ipc.DaemonJson.validate_service (process);
        } catch (Daemonette.Ipc.DaemonError e) {
            GLib.error ("Valid process service was rejected: %s", e.message);
        }

        var invalid_process = new ServiceDefinition ("srv_bad_proc", "Bad", "/tmp", "");
        assert_error_code (invalid_process, Daemonette.Ipc.DaemonError.INVALID_SERVICE);

        var docker = new ServiceDefinition (
            "srv_docker", "Docker", "", "", "", "", ServiceType.DOCKER, "", "", "container"
        );
        try {
            Daemonette.Ipc.DaemonJson.validate_service (docker);
        } catch (Daemonette.Ipc.DaemonError e) {
            GLib.error ("Valid docker service was rejected: %s", e.message);
        }

        var invalid_docker = new ServiceDefinition (
            "srv_bad_docker", "Bad Docker", "", "", "", "", ServiceType.DOCKER
        );
        assert_error_code (invalid_docker, Daemonette.Ipc.DaemonError.INVALID_SERVICE);

        // Both engines are accepted for self-defining run commands (DAE-6).
        var docker_run = new ServiceDefinition (
            "srv_docker_run", "Docker Run", "", "docker run -d nginx", "", "", ServiceType.DOCKER
        );
        try {
            Daemonette.Ipc.DaemonJson.validate_service (docker_run);
        } catch (Daemonette.Ipc.DaemonError e) {
            GLib.error ("docker run service was rejected: %s", e.message);
        }

        var podman_run = new ServiceDefinition (
            "srv_podman_run", "Podman Run", "", "podman run --rm alpine", "", "", ServiceType.DOCKER
        );
        try {
            Daemonette.Ipc.DaemonJson.validate_service (podman_run);
        } catch (Daemonette.Ipc.DaemonError e) {
            GLib.error ("podman run service was rejected: %s", e.message);
        }

        var compose = new ServiceDefinition (
            "srv_compose", "Compose", "/tmp", "", "", "", ServiceType.COMPOSE, "docker-compose.yml"
        );
        try {
            Daemonette.Ipc.DaemonJson.validate_service (compose);
        } catch (Daemonette.Ipc.DaemonError e) {
            GLib.error ("Valid compose service was rejected: %s", e.message);
        }

        var invalid_compose = new ServiceDefinition (
            "srv_bad_compose", "Bad Compose", "", "", "", "", ServiceType.COMPOSE
        );
        assert_error_code (invalid_compose, Daemonette.Ipc.DaemonError.INVALID_SERVICE);

        var no_name = new ServiceDefinition ("srv_no_name", " ", "/tmp", "true");
        assert_error_code (no_name, Daemonette.Ipc.DaemonError.INVALID_SERVICE);

        var no_id = new ServiceDefinition (" ", "No Id", "/tmp", "true");
        assert_error_code (no_id, Daemonette.Ipc.DaemonError.INVALID_SERVICE);
    }

    private static void assert_error_code (ServiceDefinition service, int expected) {
        bool matched = false;
        try {
            Daemonette.Ipc.DaemonJson.validate_service (service);
        } catch (Daemonette.Ipc.DaemonError e) {
            matched = e.code == expected;
        }
        assert_true (matched);
    }

    private void test_settings_roundtrip () {
        var settings = new AppSettings ();
        var object = Daemonette.Ipc.DaemonJson.settings_object (settings);
        assert_true (object.get_int_member ("poll_interval_seconds") == settings.poll_interval_seconds);
        assert_true (object.get_string_member ("language") == "system");
        assert_true (object.get_string_member ("container_runtime") == "auto");

        object.set_int_member ("poll_interval_seconds", 10);
        object.set_int_member ("max_log_lines", 500);
        object.set_string_member ("language", "es");
        object.set_string_member ("container_runtime", "podman");
        object.set_boolean_member ("enable_notifications", false);

        try {
            Daemonette.Ipc.DaemonJson.apply_settings (object, settings);
        } catch (Daemonette.Ipc.DaemonError e) {
            GLib.error ("Unexpected settings error: %s", e.message);
        }

        assert_true (settings.poll_interval_seconds == 10);
        assert_true (settings.max_log_lines == 500);
        assert_true (settings.language == "es");
        assert_true (settings.container_runtime == "podman");
        assert_true (!settings.enable_notifications);

        object.set_int_member ("poll_interval_seconds", 0);
        bool rejected = false;
        try {
            Daemonette.Ipc.DaemonJson.apply_settings (object, settings);
        } catch (Daemonette.Ipc.DaemonError e) {
            rejected = e.code == (int) Daemonette.Ipc.DaemonError.INVALID_SETTINGS;
        }
        assert_true (rejected);
    }
}
