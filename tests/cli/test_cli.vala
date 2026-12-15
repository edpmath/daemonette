/* tests/cli/test_cli.vala
 * Subprocess tests: the real daemonettectl binary talks to the real
 * daemonette-daemon binary over a temporary Unix socket.
 */

namespace Daemonette.Tests {

    public void register_cli_tests () {
        GLib.Test.add_func ("/cli/schema_json", test_schema_json);
        GLib.Test.add_func ("/cli/daemon_unavailable", test_daemon_unavailable);
        GLib.Test.add_func ("/cli/service_workflow", test_service_workflow);
    }

    private class CliResult : Object {
        public int exit_status = -1;
        public string stdout_text = "";
        public string stderr_text = "";
    }

    private class DaemonProcess : Object {
        public string root_dir;
        public string config_dir;
        public string logs_dir;
        public string socket_path;
        private GLib.Subprocess? process = null;

        public DaemonProcess (string prefix) {
            root_dir = TestUtils.make_test_directory (prefix);
            config_dir = GLib.Path.build_filename (root_dir, "config");
            logs_dir = GLib.Path.build_filename (root_dir, "logs");
            socket_path = GLib.Path.build_filename (root_dir, "control.sock");
        }

        public void start () {
            string binary = GLib.Environment.get_variable ("DAEMONETTE_DAEMON_BIN") ?? "daemonette-daemon";
            string[] argv = {
                binary,
                "--socket", socket_path,
                "--config-dir", config_dir,
                "--logs-dir", logs_dir,
                "--no-autostart",
                "--allow-shutdown",
                (string) null
            };

            var launcher = new GLib.SubprocessLauncher (
                GLib.SubprocessFlags.STDOUT_SILENCE | GLib.SubprocessFlags.STDERR_SILENCE);
            try {
                process = launcher.spawnv (argv);
            } catch (GLib.Error e) {
                GLib.error ("Could not start %s: %s", binary, e.message);
            }

            for (int attempt = 0; attempt < 100; attempt++) {
                if (GLib.FileUtils.test (socket_path, GLib.FileTest.EXISTS)) {
                    return;
                }
                GLib.Thread.usleep (50 * 1000);
            }
            GLib.error ("The daemon did not create its socket at %s", socket_path);
        }

        public void stop () {
            if (process == null) {
                return;
            }

            process.send_signal (Posix.Signal.TERM);
            try {
                process.wait ();
            } catch (GLib.Error e) {
                GLib.warning ("Could not wait for the test daemon: %s", e.message);
            }
            process = null;
        }

        public void destroy () {
            stop ();
            TestUtils.remove_test_directory_and_contents (root_dir);
        }
    }

    private static CliResult run_cli (string[] arguments) {
        var result = new CliResult ();
        string binary = GLib.Environment.get_variable ("DAEMONETTECTL_BIN") ?? "daemonettectl";

        var command_line = new GLib.StringBuilder ();
        command_line.append (GLib.Shell.quote (binary));
        foreach (var argument in arguments) {
            command_line.append_c (' ');
            command_line.append (GLib.Shell.quote (argument));
        }

        int wait_status = 0;
        string out_text = "";
        string err_text = "";
        try {
            GLib.Process.spawn_command_line_sync (command_line.str,
                out out_text, out err_text, out wait_status);
        } catch (GLib.SpawnError e) {
            GLib.error ("Could not run %s: %s", binary, e.message);
        }

        result.stdout_text = out_text;
        result.stderr_text = err_text;
        result.exit_status = GLib.Process.exit_status (wait_status);
        return result;
    }

    private static void assert_exit (CliResult result, int expected) {
        if (result.exit_status == expected) {
            return;
        }
        GLib.error ("Expected exit %d but got %d.\nstdout: %s\nstderr: %s",
            expected, result.exit_status, result.stdout_text, result.stderr_text);
    }

    private static Json.Object parse_json (string text) {
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (text, -1);
        } catch (GLib.Error e) {
            GLib.error ("Invalid JSON output: %s\n%s", e.message, text);
        }

        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
            GLib.error ("Expected a JSON object, got: %s", text);
        }
        return root.get_object ();
    }

    private static string? service_status (string socket, string service_id) {
        var result = run_cli ({ "--socket", socket, "--json", "status", service_id });
        if (result.exit_status != 0) {
            return null;
        }

        var reply = parse_json (result.stdout_text);
        var service = reply.get_object_member ("service");
        return service.get_string_member ("status");
    }

    private static bool wait_for_status (string socket, string service_id,
                                         string expected, int attempts = 100) {
        for (int attempt = 0; attempt < attempts; attempt++) {
            string? status = service_status (socket, service_id);
            if (status == expected) {
                return true;
            }
            GLib.Thread.usleep (100 * 1000);
        }
        return false;
    }

    /* ---------------------------------------------------------------------
     * Tests
     * --------------------------------------------------------------------- */

    private void test_schema_json () {
        var result = run_cli ({ "schema", "--json" });
        assert_exit (result, 0);

        var schema = parse_json (result.stdout_text);
        assert_true (schema.get_string_member ("name") == "daemonettectl");
        assert_true (schema.get_string_member ("protocol") == "1");
        assert_true (schema.get_array_member ("commands").get_length () >= 10);

        bool status_documented = false;
        foreach (var node in schema.get_array_member ("commands").get_elements ()) {
            if (node.get_object ().get_string_member ("name") == "status") {
                status_documented = true;
            }
        }
        assert_true (status_documented);

        bool exit_three_documented = false;
        foreach (var node in schema.get_array_member ("exit_codes").get_elements ()) {
            if (node.get_object ().get_int_member ("code") == 3) {
                exit_three_documented = true;
            }
        }
        assert_true (exit_three_documented);
    }

    private void test_daemon_unavailable () {
        string socket = GLib.Path.build_filename (
            TestUtils.make_test_directory ("daemonette_test_cli_down_XXXXXX"),
            "missing.sock");

        var result = run_cli ({ "--socket", socket, "status" });
        assert_exit (result, 3);
        assert_true (result.stderr_text.contains ("Cannot reach"));

        var json_result = run_cli ({ "--socket", socket, "--json", "status" });
        assert_exit (json_result, 3);
        var error = parse_json (json_result.stderr_text).get_object_member ("error");
        assert_true (error.get_int_member ("code") == -32090);
        assert_true (error.get_int_member ("exit_code") == 3);

        TestUtils.remove_test_directory_and_contents (GLib.Path.get_dirname (socket));
    }

    private void test_service_workflow () {
        var daemon = new DaemonProcess ("daemonette_test_cli_XXXXXX");
        daemon.start ();
        string socket = daemon.socket_path;

        add_test_service (socket);
        assert_status_snapshot (socket);
        // update/duplicate require a stopped service.
        update_and_duplicate_with_flags_first (socket);
        start_and_check_logs (socket);
        stop_all_and_remove (socket);

        daemon.destroy ();
    }

    private static void add_test_service (string socket) {
        var result = run_cli ({ "--socket", socket, "--json", "add",
            "--id", "srv_cli_test",
            "--name", "CLI Test",
            "--stack", "cli",
            "--env", "PORT=3000",
            "--env", "MODE=test",
            "--command", "echo CLI_SUBPROCESS_MARKER; sleep 20" });
        assert_exit (result, 0);

        var env = parse_json (result.stdout_text)
            .get_object_member ("service")
            .get_object_member ("config")
            .get_object_member ("environment");
        assert_true (env.get_string_member ("PORT") == "3000");
        assert_true (env.get_string_member ("MODE") == "test");

        // Invalid --type must fail with INVALID_INPUT (exit 6), not become process.
        var bad_type = run_cli ({ "--socket", socket, "add",
            "--name", "Bad Type",
            "--type", "kubernetes",
            "--command", "true" });
        assert_exit (bad_type, 6);
    }

    private static void assert_status_snapshot (string socket) {
        var result = run_cli ({ "--socket", socket, "--json", "status" });
        assert_exit (result, 0);

        // Piped output is not a TTY, so it must not contain ANSI escapes.
        assert_false (result.stdout_text.contains ("\x1b"));

        var status = parse_json (result.stdout_text);
        assert_true (status.get_object_member ("daemon").get_string_member ("socket") == socket);
        assert_true (status.get_array_member ("services").get_length () == 1);

        // --stack is meaningless with a single service reference.
        var stack_single = run_cli ({ "--socket", socket, "status",
            "srv_cli_test", "--stack", "cli" });
        assert_exit (stack_single, 2);
    }

    private static void start_and_check_logs (string socket) {
        var result = run_cli ({ "--socket", socket, "start", "srv_cli_test" });
        assert_exit (result, 0);

        bool marker_found = false;
        for (int attempt = 0; attempt < 50 && !marker_found; attempt++) {
            var logs = run_cli ({ "--socket", socket, "--json", "logs", "srv_cli_test",
                "--limit", "50" });
            assert_exit (logs, 0);
            marker_found = logs.stdout_text.contains ("CLI_SUBPROCESS_MARKER");
            if (!marker_found) {
                GLib.Thread.usleep (100 * 1000);
            }
        }
        assert_true (marker_found);

        var top = run_cli ({ "--socket", socket, "--json", "top" });
        assert_exit (top, 0);
        assert_true (top.stdout_text.contains ("srv_cli_test"));

        var limited = run_cli ({ "--socket", socket, "--json", "logs", "srv_cli_test",
            "--limit", "5" });
        assert_exit (limited, 0);

        var stamped = run_cli ({ "--socket", socket, "logs", "srv_cli_test", "--timestamps" });
        assert_exit (stamped, 0);
        assert_true (stamped.stdout_text.contains ("["));

        var dry_start = run_cli ({ "--socket", socket, "--dry-run", "start", "srv_cli_test" });
        assert_exit (dry_start, 0);
        assert_true (dry_start.stdout_text.contains ("services.start"));

        var dry_stop = run_cli ({ "--socket", socket, "--dry-run", "stop", "srv_cli_test" });
        assert_exit (dry_stop, 0);
        assert_true (dry_stop.stdout_text.contains ("services.stop"));
    }

    /**
     * Options placed before the positional service reference must still be
     * parsed as options (A-2 regression).
     */
    private static void update_and_duplicate_with_flags_first (string socket) {
        var update = run_cli ({ "--socket", socket, "update",
            "--name", "CLI Renamed", "srv_cli_test" });
        assert_exit (update, 0);

        var duplicate = run_cli ({ "--socket", socket, "--json", "duplicate",
            "--name", "CLI Copy", "srv_cli_test" });
        assert_exit (duplicate, 0);

        var reply = parse_json (duplicate.stdout_text);
        string copy_id = reply.get_object_member ("service").get_string_member ("id");
        assert_true (copy_id != "srv_cli_test");

        var removed = run_cli ({ "--socket", socket, "--yes", "remove", copy_id });
        assert_exit (removed, 0);
    }

    private static void stop_all_and_remove (string socket) {
        var stack_stop = run_cli ({ "--socket", socket, "stack", "stop", "cli" });
        assert_exit (stack_stop, 0);
        assert_true (wait_for_status (socket, "srv_cli_test", "stopped"));

        var stack_start = run_cli ({ "--socket", socket, "--json", "stack", "start", "cli" });
        assert_exit (stack_start, 0);
        assert_true (wait_for_status (socket, "srv_cli_test", "running"));

        var bad_stack = run_cli ({ "--socket", socket, "stack", "bounce", "cli" });
        assert_exit (bad_stack, 2);

        var stop_all = run_cli ({ "--socket", socket, "--json", "stop-all" });
        assert_exit (stop_all, 0);
        assert_true (stop_all.stdout_text.contains ("srv_cli_test"));
        assert_true (wait_for_status (socket, "srv_cli_test", "stopped"));

        var patch_file = GLib.Path.build_filename (GLib.Environment.get_tmp_dir (),
            "daemonette_cli_patch_%d.json".printf ((int) Posix.getpid ()));
        try {
            GLib.FileUtils.set_contents (patch_file, "{\"name\":\"CLI From File\"}");
        } catch (GLib.FileError e) {
            GLib.error ("Could not write the CLI patch file: %s", e.message);
        }
        var updated = run_cli ({ "--socket", socket, "--json", "update",
            "srv_cli_test", "--file", patch_file });
        assert_exit (updated, 0);
        assert_true (parse_json (updated.stdout_text)
            .get_object_member ("service").get_string_member ("name") == "CLI From File");
        GLib.FileUtils.unlink (patch_file);

        var dry_run = run_cli ({ "--socket", socket, "--dry-run",
            "remove", "srv_cli_test" });
        assert_exit (dry_run, 0);
        assert_true (dry_run.stdout_text.contains ("services.remove"));

        var still_there = run_cli ({ "--socket", socket, "--json", "status", "srv_cli_test" });
        assert_exit (still_there, 0);

        var dry_env = run_cli ({ "--dry-run", "add",
            "--name", "Env Dry",
            "--command", "true",
            "--env", "ALPHA=1",
            "--env", "BETA=two=2" });
        assert_exit (dry_env, 0);
        var dry_env_json = parse_json (dry_env.stdout_text)
            .get_object_member ("params")
            .get_object_member ("service")
            .get_object_member ("environment");
        assert_true (dry_env_json.get_string_member ("ALPHA") == "1");
        assert_true (dry_env_json.get_string_member ("BETA") == "two=2");

        var removed = run_cli ({ "--socket", socket, "--yes", "remove", "srv_cli_test" });
        assert_exit (removed, 0);

        var missing = run_cli ({ "--socket", socket, "--json", "start", "srv_cli_test" });
        assert_exit (missing, 4);
        assert_true (missing.stderr_text.contains ("-32010"));
    }
}
