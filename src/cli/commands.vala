/* src/cli/commands.vala
 * daemonettectl command implementations. Every command is a thin client of
 * the daemon JSON-RPC API; nothing is supervised in this process.
 */

namespace Daemonette.Cli {

    public class CommandRunner : Object {
        private GlobalOptions options;
        private CliOutput output;
        private CliClient? client = null;

        public CommandRunner (GlobalOptions options, CliOutput output) {
            this.options = options;
            this.output = output;
        }

        public int run (Gee.ArrayList<string> args) {
            if (args.size == 0) {
                output.print_global_help ();
                return (int) ExitCode.USAGE;
            }

            string command = args[0];
            switch (command) {
                case "status":
                case "list":
                    return run_status (args);
                case "start":
                    return run_start (args);
                case "stop":
                    return run_stop (args);
                case "restart":
                    return run_restart (args);
                case "stop-all":
                    return run_stop_all (args);
                case "stack":
                    return run_stack (args);
                case "logs":
                    return run_logs (args);
                case "top":
                    return run_top (args);
                case "add":
                    return run_add (args);
                case "update":
                    return run_update (args);
                case "remove":
                case "delete":
                    return run_remove (args);
                case "duplicate":
                case "clone":
                    return run_duplicate (args);
                case "schema":
                    return run_schema (args);
                case "version":
                    stdout.printf ("daemonettectl %s\n", APP_VERSION);
                    return 0;
                case "help":
                    output.print_global_help ();
                    return 0;
                default:
                    output.print_error ((int) Ipc.ErrorCode.INVALID_PARAMS,
                        "Unknown command '%s'. Run 'daemonettectl --help'.".printf (command),
                        ExitCode.USAGE);
                    return (int) ExitCode.USAGE;
            }
        }

        /* -----------------------------------------------------------------
         * Status and listing
         * ----------------------------------------------------------------- */

        private int run_status (Gee.ArrayList<string> args) {
            bool watch = take_flag (args, "--watch") || take_flag (args, "-w");
            bool present;
            string? stack = take_option (args, "--stack", out present);
            if (present && stack == null) {
                return usage_error ("--stack requires a name");
            }
            string? reference = positional (args, 0);
            int unknown = check_unknown_flags (args, "status");
            if (unknown != 0) {
                return unknown;
            }

            if (reference != null) {
                return validate_single_status (reference, stack, watch);
            }
            return run_status_all (stack, watch);
        }

        private int validate_single_status (string reference, string? stack, bool watch) {
            if (stack != null && stack.strip () != "") {
                return usage_error ("--stack cannot be combined with a single service");
            }
            return run_status_single (reference, watch);
        }

        private int run_status_all (string? stack, bool watch) {
            int exit_code;
            var status = call_daemon (Ipc.Methods.DAEMON_STATUS, null, out exit_code);
            if (status == null) {
                return exit_code;
            }

            Json.Object? list_params = null;
            if (stack != null && stack.strip () != "") {
                list_params = new Json.Object ();
                list_params.set_string_member ("stack", stack.strip ());
                list_params.set_boolean_member ("include_config", false);
            }

            var list = call_daemon (Ipc.Methods.SERVICES_LIST, list_params, out exit_code);
            if (list == null) {
                return exit_code;
            }
            var services = CliOutput.json_array (list, "services") ?? new Json.Array ();
            if (!watch) {
                output.print_status (status, services);
                return 0;
            }
            return watch_status (status, services);
        }

        private int run_status_single (string reference, bool watch) {
            if (watch) {
                return usage_error ("--watch cannot be combined with a single service");
            }

            int exit_code;
            var id = resolve_service (reference, out exit_code);
            if (id == null) {
                return exit_code;
            }

            var params = new Json.Object ();
            params.set_string_member ("id", id);
            var result = call_daemon (Ipc.Methods.SERVICES_GET, params, out exit_code);
            if (result == null) {
                return exit_code;
            }
            var service = CliOutput.json_object (result, "service");
            if (service == null) {
                return protocol_error ("services.get returned no service object");
            }
            output.print_service_detail (service);
            return 0;
        }

        private int watch_status (Json.Object status, Json.Array services) {
            var cli = client;
            if (cli == null) {
                return (int) ExitCode.DAEMON_UNAVAILABLE;
            }

            Ipc.RpcError? subscribe_error;
            if (!cli.subscribe ({ Ipc.Events.DAEMON, Ipc.Events.SERVICE }, null, out subscribe_error)) {
                return report_rpc_error (subscribe_error);
            }

            output.print_status (status, services);
            stdout.flush ();

            cli.client.event_received.connect ((event_name, event_params) => {
                if (event_name != Ipc.Events.DAEMON && event_name != Ipc.Events.SERVICE) {
                    return;
                }

                if (options.json_output) {
                    var wrapper = new Json.Object ();
                    wrapper.set_string_member ("event", event_name);
                    wrapper.set_member ("payload", Ipc.JsonRpc.object_to_node (event_params));
                    output.print_json (wrapper);
                } else {
                    output.info (describe_event (event_name, event_params));
                }
                stdout.flush ();
            });

            return run_following (cli);
        }

        /**
         * Waits for events until interrupted and reports a lost daemon
         * connection instead of hanging forever.
         */
        private int run_following (CliClient cli) {
            int exit_code = cli.run_until_interrupted ();
            if (exit_code == (int) ExitCode.DAEMON_UNAVAILABLE) {
                output.print_error ((int) Ipc.ErrorCode.CLIENT_CLOSED,
                    "The daemon connection was lost.", ExitCode.DAEMON_UNAVAILABLE);
            }
            return exit_code;
        }

        private static string describe_event (string event_name, Json.Object params) {
            if (event_name == Ipc.Events.SERVICE) {
                return describe_service_event (params);
            }

            string reason = CliOutput.json_string (params, "reason", "");
            return reason != "" ? "daemon: %s".printf (reason) : "daemon: updated";
        }

        private static string describe_service_event (Json.Object params) {
            string service_id = CliOutput.json_string (params, "service_id", "?");
            if (CliOutput.json_bool (params, "removed")) {
                return "service %s: removed".printf (service_id);
            }

            var service = CliOutput.json_object (params, "service");
            string status = service != null ? CliOutput.json_string (service, "status", "?") : "?";
            return "service %s: %s".printf (service_id, status);
        }

        /* -----------------------------------------------------------------
         * Lifecycle
         * ----------------------------------------------------------------- */

        private int run_start (Gee.ArrayList<string> args) {
            return run_single_service_action (args, "start", Ipc.Methods.SERVICES_START, "Started");
        }

        private int run_stop (Gee.ArrayList<string> args) {
            return run_single_service_action (args, "stop", Ipc.Methods.SERVICES_STOP, "Stopped");
        }

        private int run_restart (Gee.ArrayList<string> args) {
            return run_single_service_action (args, "restart", Ipc.Methods.SERVICES_RESTART, "Restarted");
        }

        private int run_single_service_action (Gee.ArrayList<string> args, string command,
                                               string method, string verb) {
            string? reference = positional (args, 0);
            if (reference == null) {
                return usage_error ("%s requires a service id or name".printf (command));
            }
            int unknown = check_unknown_flags (args, command);
            if (unknown != 0) {
                return unknown;
            }

            int exit_code;
            var id = resolve_service (reference, out exit_code);
            if (id == null) {
                return exit_code;
            }

            var params = new Json.Object ();
            params.set_string_member ("id", id);
            if (options.dry_run) {
                return print_dry_run (method, params);
            }

            var result = call_daemon (method, params, out exit_code);
            if (result == null) {
                return exit_code;
            }
            output.print_action (verb, result);
            return 0;
        }

        private int run_stop_all (Gee.ArrayList<string> args) {
            int unknown = check_unknown_flags (args, "stop-all");
            if (unknown != 0) {
                return unknown;
            }

            int exit_code;
            var params = new Json.Object ();
            params.set_boolean_member ("include_config", false);
            var list = call_daemon (Ipc.Methods.SERVICES_LIST, params, out exit_code);
            if (list == null) {
                return exit_code;
            }

            var services = CliOutput.json_array (list, "services");
            var stopped = new Json.Array ();
            var failed = new Json.Array ();
            if (services != null) {
                stop_running_services (services, stopped, failed);
            }

            print_stop_all_summary (stopped, failed);
            return failed.get_length () == 0 ? 0 : (int) ExitCode.ERROR;
        }

        private void stop_running_services (Json.Array services, Json.Array stopped, Json.Array failed) {
            foreach (var node in services.get_elements ()) {
                stop_one_running_service (CliOutput.node_object (node), stopped, failed);
            }
        }

        private void stop_one_running_service (Json.Object? service, Json.Array stopped, Json.Array failed) {
            if (service == null) {
                return;
            }
            string status = CliOutput.json_string (service, "status", "stopped");
            if (status != "running" && status != "starting") {
                return;
            }
            string id = CliOutput.json_string (service, "id", "");
            if (id == "") {
                return;
            }
            if (options.dry_run) {
                stopped.add_string_element (id);
                return;
            }

            var stop_params = new Json.Object ();
            stop_params.set_string_member ("id", id);
            Json.Object? result;
            Ipc.RpcError? error = null;
            var cli = client;
            if (cli != null && cli.call (Ipc.Methods.SERVICES_STOP, stop_params, out result, out error)) {
                stopped.add_string_element (id);
                return;
            }

            failed.add_string_element (id);
            if (error != null) {
                output.print_error (error.code, error.message, map_rpc_error (error));
            }
        }

        private void print_stop_all_summary (Json.Array stopped, Json.Array failed) {
            if (options.json_output) {
                var result = new Json.Object ();
                result.set_array_member ("stopped", stopped);
                result.set_array_member ("failed", failed);
                output.print_json (result);
                return;
            }
            if (stopped.get_length () == 0 && failed.get_length () == 0) {
                output.info ("No running services.");
                return;
            }
            output.info ("Stopped %u service(s).".printf (stopped.get_length ()));
        }

        private int run_stack (Gee.ArrayList<string> args) {
            string? action = positional (args, 0);
            string? stack = positional (args, 1);
            if (action == null || stack == null) {
                return usage_error ("stack requires an action and a stack name: stack start|stop STACK");
            }

            int unknown = check_unknown_flags (args, "stack");
            if (unknown != 0) {
                return unknown;
            }

            string method;
            switch (action) {
                case "start":
                    method = Ipc.Methods.SERVICES_STACK_START;
                    break;
                case "stop":
                    method = Ipc.Methods.SERVICES_STACK_STOP;
                    break;
                default:
                    return usage_error ("Unknown stack action '%s'; use start or stop".printf (action));
            }

            var params = stack_params (stack);
            if (options.dry_run) {
                return print_dry_run (method, params);
            }

            int exit_code;
            var result = call_daemon (method, params, out exit_code);
            if (result == null) {
                return exit_code;
            }
            if (options.json_output) {
                output.print_json (result);
                return 0;
            }

            var services = CliOutput.json_array (result, "services");
            int count = services != null ? (int) services.get_length () : 0;
            output.info ("%s stack '%s' (%d service(s)).".printf (
                action == "start" ? "Started" : "Stopped", stack, count));
            return 0;
        }

        /* -----------------------------------------------------------------
         * Logs and top
         * ----------------------------------------------------------------- */

        private int run_logs (Gee.ArrayList<string> args) {
            bool follow = take_flag (args, "--follow") || take_flag (args, "-f");
            bool timestamps = take_flag (args, "--timestamps") || take_flag (args, "-t");

            bool present;
            string? limit_raw = take_option (args, "--limit", out present);
            int limit = 200;
            if (present && !parse_non_negative_int (limit_raw ?? "", out limit)) {
                return usage_error ("--limit requires a non-negative integer");
            }

            string? reference = positional (args, 0);
            if (reference == null) {
                return usage_error ("logs requires a service id or name");
            }
            int unknown = check_unknown_flags (args, "logs");
            if (unknown != 0) {
                return unknown;
            }

            int exit_code;
            var id = resolve_service (reference, out exit_code);
            if (id == null) {
                return exit_code;
            }

            var params = new Json.Object ();
            params.set_string_member ("id", id);
            params.set_int_member ("limit", limit);

            var result = call_daemon (Ipc.Methods.SERVICES_LOGS, params, out exit_code);
            if (result == null) {
                return exit_code;
            }
            var lines = CliOutput.json_array (result, "lines");
            if (lines != null) {
                output.print_logs (lines, id, timestamps);
                stdout.flush ();
            }

            if (!follow) {
                return 0;
            }
            return follow_logs (id, timestamps);
        }

        private int follow_logs (string service_id, bool timestamps) {
            var cli = client;
            if (cli == null) {
                return (int) ExitCode.DAEMON_UNAVAILABLE;
            }

            Ipc.RpcError? subscribe_error;
            if (!cli.subscribe ({ Ipc.Events.LOG }, service_id, out subscribe_error)) {
                return report_rpc_error (subscribe_error);
            }

            cli.client.log_event.connect ((event_service_id, text, is_stderr, timestamp) => {
                if (event_service_id != service_id) {
                    return;
                }
                output.print_log_event (event_service_id, timestamp, text, is_stderr, timestamps);
                stdout.flush ();
            });

            return run_following (cli);
        }

        private int run_top (Gee.ArrayList<string> args) {
            int unknown = check_unknown_flags (args, "top");
            if (unknown != 0) {
                return unknown;
            }

            int exit_code;
            var params = new Json.Object ();
            params.set_boolean_member ("include_config", false);
            var list = call_daemon (Ipc.Methods.SERVICES_LIST, params, out exit_code);
            if (list == null) {
                return exit_code;
            }

            var services = CliOutput.json_array (list, "services");
            var running = collect_running_services (services);
            running.sort ((left, right) => {
                double left_cpu = service_cpu (left);
                double right_cpu = service_cpu (right);
                if (left_cpu < right_cpu) {
                    return 1;
                }
                if (left_cpu > right_cpu) {
                    return -1;
                }
                return 0;
            });

            var array = new Json.Array ();
            foreach (var service in running) {
                array.add_element (Ipc.JsonRpc.object_to_node (service));
            }

            if (options.json_output) {
                var result = new Json.Object ();
                result.set_array_member ("services", array);
                output.print_json (result);
                return 0;
            }
            output.print_top (array);
            return 0;
        }

        private static Gee.ArrayList<Json.Object> collect_running_services (Json.Array? services) {
            var running = new Gee.ArrayList<Json.Object> ();
            if (services == null) {
                return running;
            }
            foreach (var node in services.get_elements ()) {
                var service = CliOutput.node_object (node);
                if (service == null || CliOutput.json_string (service, "status", "stopped") != "running") {
                    continue;
                }
                running.add (service);
            }
            return running;
        }

        private static double service_cpu (Json.Object service) {
            var runtime = CliOutput.json_object (service, "runtime");
            if (runtime == null) {
                return 0.0;
            }
            var cpu = CliOutput.json_double_or_null (runtime, "cpu_percent");
            if (cpu == null) {
                return 0.0;
            }
            double actual = cpu;
            return actual;
        }

        /* -----------------------------------------------------------------
         * Configuration mutations
         * ----------------------------------------------------------------- */

        private int run_add (Gee.ArrayList<string> args) {
            int file_exit;
            var service = load_json_file_option (args, out file_exit);
            if (service == null) {
                return file_exit;
            }

            var env_assignments = take_all_options (args, "--env");
            apply_service_options (args, service, true);

            int unknown = check_unknown_flags (args, "add");
            if (unknown != 0) {
                return unknown;
            }
            if (positional (args, 0) != null) {
                return usage_error ("add does not take positional arguments; use flags or --file");
            }

            apply_add_environment (env_assignments, service);
            var params = new Json.Object ();
            params.set_member ("service", Ipc.JsonRpc.object_to_node (service));
            if (options.dry_run) {
                return print_dry_run (Ipc.Methods.SERVICES_ADD, params);
            }

            int exit_code;
            var result = call_daemon (Ipc.Methods.SERVICES_ADD, params, out exit_code);
            if (result == null) {
                return exit_code;
            }
            output.print_action ("Added", result);
            return 0;
        }

        private int run_update (Gee.ArrayList<string> args) {
            int file_exit;
            var patch = load_json_file_option (args, out file_exit);
            if (patch == null) {
                return file_exit;
            }

            // Consume every option before resolving the positional reference
            // so "update --name X SERVICE" works like "update SERVICE --name X".
            var env_assignments = take_all_options (args, "--env");
            apply_service_options (args, patch, false);

            string? reference = positional (args, 0);
            if (reference == null) {
                return usage_error ("update requires a service id or name");
            }
            int unknown = check_unknown_flags (args, "update");
            if (unknown != 0) {
                return unknown;
            }

            int exit_code;
            var id = resolve_service (reference, out exit_code);
            if (id == null) {
                return exit_code;
            }

            merge_environment (env_assignments, patch, id);
            patch.set_string_member ("id", id);

            var params = new Json.Object ();
            params.set_member ("service", Ipc.JsonRpc.object_to_node (patch));
            if (options.dry_run) {
                return print_dry_run (Ipc.Methods.SERVICES_UPDATE, params);
            }

            var result = call_daemon (Ipc.Methods.SERVICES_UPDATE, params, out exit_code);
            if (result == null) {
                return exit_code;
            }
            output.print_action ("Updated", result);
            return 0;
        }

        private Json.Object? load_json_file_option (Gee.ArrayList<string> args, out int exit_code) {
            exit_code = 0;
            bool present;
            string? file = take_option (args, "--file", out present);
            if (!present) {
                return new Json.Object ();
            }
            if (file == null) {
                exit_code = usage_error ("--file requires a path");
                return null;
            }
            var parsed = read_json_file (file);
            if (parsed == null) {
                exit_code = (int) ExitCode.INVALID_INPUT;
            }
            return parsed;
        }

        private int run_remove (Gee.ArrayList<string> args) {
            string? reference = positional (args, 0);
            if (reference == null) {
                return usage_error ("remove requires a service id or name");
            }
            int unknown = check_unknown_flags (args, "remove");
            if (unknown != 0) {
                return unknown;
            }

            int exit_code;
            var id = resolve_service (reference, out exit_code);
            if (id == null) {
                return exit_code;
            }

            var params = new Json.Object ();
            params.set_string_member ("id", id);
            if (options.dry_run) {
                return print_dry_run (Ipc.Methods.SERVICES_REMOVE, params);
            }
            if (!confirm ("Remove service '%s'?".printf (id))) {
                output.print_error ((int) Ipc.ErrorCode.OPERATION_CANCELLED,
                    "Aborted.", ExitCode.ERROR);
                return (int) ExitCode.ERROR;
            }

            var result = call_daemon (Ipc.Methods.SERVICES_REMOVE, params, out exit_code);
            if (result == null) {
                return exit_code;
            }
            output.print_removed (result);
            return 0;
        }

        private int run_duplicate (Gee.ArrayList<string> args) {
            bool present;
            string? name = take_option (args, "--name", out present);
            if (present && name == null) {
                return usage_error ("--name requires a value");
            }

            // Resolve the positional reference only after options were removed.
            string? reference = positional (args, 0);
            if (reference == null) {
                return usage_error ("duplicate requires a service id or name");
            }
            int unknown = check_unknown_flags (args, "duplicate");
            if (unknown != 0) {
                return unknown;
            }

            int exit_code;
            var id = resolve_service (reference, out exit_code);
            if (id == null) {
                return exit_code;
            }

            var params = new Json.Object ();
            params.set_string_member ("id", id);
            if (name != null) {
                params.set_string_member ("name", name);
            }
            if (options.dry_run) {
                return print_dry_run (Ipc.Methods.SERVICES_DUPLICATE, params);
            }

            var result = call_daemon (Ipc.Methods.SERVICES_DUPLICATE, params, out exit_code);
            if (result == null) {
                return exit_code;
            }
            output.print_action ("Duplicated", result);
            return 0;
        }

        private void apply_add_environment (Gee.ArrayList<string> assignments, Json.Object service) {
            if (assignments.size == 0) {
                return;
            }
            var environment = new Json.Object ();
            copy_string_members (CliOutput.json_object (service, "environment"), environment);
            apply_env_assignments (assignments, environment);
            service.set_member ("environment", Ipc.JsonRpc.object_to_node (environment));
        }

        private void merge_environment (Gee.ArrayList<string> assignments, Json.Object patch,
                                        string service_id) {
            if (assignments.size == 0) {
                return;
            }

            // Merge with the live environment so --env only changes what it names.
            var environment = new Json.Object ();
            merge_current_environment (environment, service_id);
            copy_string_members (CliOutput.json_object (patch, "environment"), environment);
            apply_env_assignments (assignments, environment);
            patch.set_member ("environment", Ipc.JsonRpc.object_to_node (environment));
        }

        private void apply_env_assignments (Gee.ArrayList<string> assignments, Json.Object environment) {
            foreach (var assignment in assignments) {
                int separator = assignment.index_of ("=");
                if (separator <= 0) {
                    output.notice ("Ignoring --env '%s': expected KEY=VALUE".printf (assignment));
                    continue;
                }
                environment.set_string_member (
                    assignment.substring (0, separator),
                    assignment.substring (separator + 1));
            }
        }

        private static void copy_string_members (Json.Object? source, Json.Object target) {
            if (source == null) {
                return;
            }
            foreach (var member in source.get_members ()) {
                var node = source.get_member (member);
                if (node == null || node.get_node_type () != Json.NodeType.VALUE ||
                    node.get_value_type () != typeof (string)) {
                    continue;
                }
                target.set_string_member (member, node.get_string ());
            }
        }

        private void merge_current_environment (Json.Object environment, string service_id) {
            int exit_code;
            var params = new Json.Object ();
            params.set_string_member ("id", service_id);
            var current = call_daemon (Ipc.Methods.SERVICES_GET, params, out exit_code);
            if (current == null) {
                return;
            }

            var service = CliOutput.json_object (current, "service");
            if (service == null) {
                return;
            }
            var config = CliOutput.json_object (service, "config");
            if (config == null) {
                return;
            }
            var existing = CliOutput.json_object (config, "environment");
            if (existing == null) {
                return;
            }

            foreach (var member in existing.get_members ()) {
                environment.set_string_member (member, existing.get_string_member (member));
            }
        }

        private void apply_service_options (Gee.ArrayList<string> args, Json.Object service, bool allow_id) {
            apply_string_service_options (args, service, allow_id);
            apply_boolean_service_options (args, service);
        }

        private static void apply_string_service_options (Gee.ArrayList<string> args,
                                                          Json.Object service, bool allow_id) {
            if (allow_id) {
                take_string_member (args, "--id", service, "id");
            }
            take_string_member (args, "--name", service, "name");
            take_string_member (args, "--stack", service, "stack");
            take_string_member (args, "--type", service, "service_type");
            if (!take_string_member (args, "--dir", service, "working_directory")) {
                take_string_member (args, "--working-directory", service, "working_directory");
            }
            take_string_member (args, "--command", service, "command");
            take_string_member (args, "--url", service, "url");
            take_string_member (args, "--container", service, "container_name");
            take_string_member (args, "--compose-file", service, "compose_file");
            take_string_member (args, "--compose-service", service, "compose_service");
        }

        private static bool take_string_member (Gee.ArrayList<string> args, string option_name,
                                                Json.Object service, string member) {
            bool present;
            string? value = take_option (args, option_name, out present);
            if (!present || value == null) {
                return present;
            }
            service.set_string_member (member, value);
            return true;
        }

        private static void apply_boolean_service_options (Gee.ArrayList<string> args,
                                                           Json.Object service) {
            if (take_flag (args, "--autostart")) {
                service.set_boolean_member ("autostart", true);
            }
            if (take_flag (args, "--no-autostart")) {
                service.set_boolean_member ("autostart", false);
            }
            if (take_flag (args, "--auto-restart")) {
                service.set_boolean_member ("auto_restart", true);
            }
            if (take_flag (args, "--no-auto-restart")) {
                service.set_boolean_member ("auto_restart", false);
            }
            if (take_flag (args, "--no-shell")) {
                service.set_boolean_member ("use_shell", false);
            }
            if (take_flag (args, "--shell")) {
                service.set_boolean_member ("use_shell", true);
            }
            if (take_flag (args, "--dotenv")) {
                service.set_boolean_member ("load_dotenv", true);
            }
            if (take_flag (args, "--no-dotenv")) {
                service.set_boolean_member ("load_dotenv", false);
            }
        }

        /* -----------------------------------------------------------------
         * Schema
         * ----------------------------------------------------------------- */

        private int run_schema (Gee.ArrayList<string> args) {
            int unknown = check_unknown_flags (args, "schema");
            if (unknown != 0) {
                return unknown;
            }

            var schema = Schema.build (APP_VERSION);
            if (options.json_output) {
                output.print_json (schema);
                return 0;
            }
            Schema.print_human (schema);
            return 0;
        }

        /* -----------------------------------------------------------------
         * Daemon access and error mapping
         * ----------------------------------------------------------------- */

        private CliClient? ensure_client () {
            if (client != null) {
                return client;
            }

            var cli = new CliClient (options.socket_path, options.timeout_seconds);
            string message;
            if (!cli.connect_to_daemon (out message)) {
                output.print_error ((int) Ipc.ErrorCode.CLIENT_NOT_CONNECTED,
                    "Cannot reach the Daemonette daemon at %s: %s. Start it with 'systemctl --user start daemonette.service' or run 'daemonette-daemon'.".printf (cli.socket_path, message),
                    ExitCode.DAEMON_UNAVAILABLE);
                return null;
            }
            client = cli;
            return client;
        }

        private Json.Object? call_daemon (string method, Json.Object? params, out int exit_code) {
            exit_code = (int) ExitCode.OK;
            var cli = ensure_client ();
            if (cli == null) {
                exit_code = (int) ExitCode.DAEMON_UNAVAILABLE;
                return null;
            }

            Json.Object? result;
            Ipc.RpcError? error;
            cli.call (method, params, out result, out error);
            if (error == null) {
                return result;
            }

            exit_code = report_rpc_error (error);
            return null;
        }

        private int report_rpc_error (Ipc.RpcError? error) {
            Ipc.RpcError actual;
            if (error == null) {
                actual = new Ipc.RpcError ((int) Ipc.ErrorCode.INTERNAL_ERROR, "Unknown daemon error");
            } else {
                actual = error;
            }

            var exit_code = map_rpc_error (actual);
            output.print_error (actual.code, actual.message, exit_code);
            return (int) exit_code;
        }

        private static ExitCode map_rpc_error (Ipc.RpcError error) {
            var code = (Ipc.ErrorCode) error.code;
            switch (code) {
                case Ipc.ErrorCode.CLIENT_NOT_CONNECTED:
                case Ipc.ErrorCode.CLIENT_CLOSED:
                    return ExitCode.DAEMON_UNAVAILABLE;
                case Ipc.ErrorCode.CLIENT_TIMEOUT:
                    return ExitCode.TIMEOUT;
                case Ipc.ErrorCode.SERVICE_NOT_FOUND:
                case Ipc.ErrorCode.STACK_NOT_FOUND:
                    return ExitCode.NOT_FOUND;
                case Ipc.ErrorCode.SERVICE_NOT_RUNNING:
                case Ipc.ErrorCode.SERVICE_ALREADY_RUNNING:
                case Ipc.ErrorCode.SERVICE_ALREADY_EXISTS:
                    return ExitCode.INVALID_STATE;
                case Ipc.ErrorCode.INVALID_PARAMS:
                case Ipc.ErrorCode.INVALID_SERVICE:
                case Ipc.ErrorCode.INVALID_SETTINGS:
                    return ExitCode.INVALID_INPUT;
                default:
                    return ExitCode.ERROR;
            }
        }

        private string? resolve_service (string reference, out int exit_code) {
            exit_code = (int) ExitCode.OK;
            string trimmed = reference.strip ();

            var params = new Json.Object ();
            params.set_boolean_member ("include_config", false);
            var list = call_daemon (Ipc.Methods.SERVICES_LIST, params, out exit_code);
            if (list == null) {
                return null;
            }

            var services = CliOutput.json_array (list, "services");
            var exact_names = new Gee.ArrayList<string> ();
            var folded_names = new Gee.ArrayList<string> ();
            string? exact_id = collect_service_matches (services, trimmed, exact_names, folded_names);
            if (exact_id != null) {
                return exact_id;
            }

            var matches = exact_names.size > 0 ? exact_names : folded_names;
            if (matches.size == 1) {
                return matches[0];
            }
            if (matches.size > 1) {
                output.print_error ((int) Ipc.ErrorCode.INVALID_PARAMS,
                    "Service name '%s' is ambiguous; use an id: %s".printf (trimmed, join_ids (matches)),
                    ExitCode.INVALID_INPUT);
                exit_code = (int) ExitCode.INVALID_INPUT;
                return null;
            }

            output.print_error (-32010, "Service not found: %s".printf (trimmed), ExitCode.NOT_FOUND);
            exit_code = (int) ExitCode.NOT_FOUND;
            return null;
        }

        private static string? collect_service_matches (Json.Array? services, string trimmed,
                                                        Gee.ArrayList<string> exact_names,
                                                        Gee.ArrayList<string> folded_names) {
            if (services == null) {
                return null;
            }
            foreach (var node in services.get_elements ()) {
                var service = CliOutput.node_object (node);
                if (service == null) {
                    continue;
                }

                string id = CliOutput.json_string (service, "id");
                if (id == trimmed) {
                    return id;
                }
                string name = CliOutput.json_string (service, "name");
                if (name == trimmed) {
                    exact_names.add (id);
                    continue;
                }
                if (name.down () == trimmed.down ()) {
                    folded_names.add (id);
                }
            }
            return null;
        }

        private static string join_ids (Gee.ArrayList<string> values) {
            var builder = new GLib.StringBuilder ();
            for (int index = 0; index < values.size; index++) {
                if (index > 0) {
                    builder.append (", ");
                }
                builder.append (values[index]);
            }
            return builder.str;
        }

        /* -----------------------------------------------------------------
         * Helpers
         * ----------------------------------------------------------------- */

        private int usage_error (string message) {
            output.print_error ((int) Ipc.ErrorCode.INVALID_PARAMS, message, ExitCode.USAGE);
            return (int) ExitCode.USAGE;
        }

        private int protocol_error (string message) {
            output.print_error ((int) Ipc.ErrorCode.INTERNAL_ERROR, message, ExitCode.INTERNAL);
            return (int) ExitCode.INTERNAL;
        }

        private int check_unknown_flags (Gee.ArrayList<string> args, string command) {
            for (int index = 1; index < args.size; index++) {
                if (!args[index].has_prefix ("-")) {
                    continue;
                }
                return usage_error ("Unknown option '%s' for '%s'".printf (args[index], command));
            }
            return 0;
        }

        private int print_dry_run (string method, Json.Object? params) {
            var request = new Json.Object ();
            request.set_boolean_member ("dry_run", true);
            request.set_string_member ("method", method);
            if (params != null) {
                request.set_member ("params", Ipc.JsonRpc.object_to_node (params));
            }
            output.print_json (request);
            return 0;
        }

        private bool confirm (string prompt) {
            if (options.assume_yes) {
                return true;
            }
            if (options.non_interactive || !Posix.isatty (0)) {
                return true;
            }

            // The prompt goes to stderr so --json keeps stdout parseable.
            stderr.printf ("%s [y/N] ", prompt);
            stderr.flush ();
            string? line = stdin.read_line ();
            if (line == null) {
                return false;
            }
            string answer = line.strip ().down ();
            return answer == "y" || answer == "yes";
        }

        private Json.Object? read_json_file (string path) {
            var parser = new Json.Parser ();
            try {
                parser.load_from_file (path);
            } catch (GLib.Error e) {
                output.print_error ((int) Ipc.ErrorCode.INVALID_PARAMS,
                    "Could not read %s: %s".printf (path, e.message), ExitCode.INVALID_INPUT);
                return null;
            }

            var object = CliOutput.node_object (parser.get_root ());
            if (object == null) {
                output.print_error ((int) Ipc.ErrorCode.INVALID_PARAMS,
                    "%s must contain a JSON object".printf (path), ExitCode.INVALID_INPUT);
            }
            return object;
        }

        private static Json.Object stack_params (string stack) {
            var params = new Json.Object ();
            params.set_string_member ("stack", stack);
            return params;
        }

        private static bool parse_non_negative_int (string raw, out int value) {
            value = 0;
            string trimmed = raw.strip ();
            if (trimmed == "") {
                return false;
            }
            for (int index = 0; index < trimmed.length; index++) {
                char character = trimmed[index];
                if (character < '0' || character > '9') {
                    return false;
                }
            }
            value = int.parse (trimmed);
            return true;
        }

        private static bool take_flag (Gee.ArrayList<string> args, string flag) {
            for (int index = 1; index < args.size; index++) {
                if (args[index] != flag) {
                    continue;
                }
                args.remove_at (index);
                return true;
            }
            return false;
        }

        private static string? take_option (Gee.ArrayList<string> args, string name, out bool present) {
            present = false;
            string prefix = name + "=";
            for (int index = 1; index < args.size; index++) {
                string argument = args[index];
                if (argument == name) {
                    present = true;
                    return consume_option_value (args, index);
                }
                if (argument.has_prefix (prefix)) {
                    present = true;
                    string value = argument.substring (prefix.length);
                    args.remove_at (index);
                    return value;
                }
            }
            return null;
        }

        private static string? consume_option_value (Gee.ArrayList<string> args, int index) {
            if (index + 1 >= args.size) {
                return null;
            }
            string value = args[index + 1];
            args.remove_at (index + 1);
            args.remove_at (index);
            return value;
        }

        private static Gee.ArrayList<string> take_all_options (Gee.ArrayList<string> args, string name) {
            var values = new Gee.ArrayList<string> ();
            bool present;
            while (true) {
                string? value = take_option (args, name, out present);
                if (!present) {
                    break;
                }
                if (value != null) {
                    values.add (value);
                }
            }
            return values;
        }

        private static string? positional (Gee.ArrayList<string> args, int wanted) {
            int seen = 0;
            for (int index = 1; index < args.size; index++) {
                if (args[index].has_prefix ("-")) {
                    continue;
                }
                if (seen == wanted) {
                    return args[index];
                }
                seen++;
            }
            return null;
        }
    }
}
