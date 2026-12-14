/* src/cli/schema.vala
 * Machine-readable description of daemonettectl: commands, flags, output
 * shapes, and exit codes. It is the contract agents and skills rely on.
 */

namespace Daemonette.Cli {

    public class Schema : Object {

        public static Json.Object build (string version) {
            var root = new Json.Object ();
            root.set_string_member ("name", "daemonettectl");
            root.set_string_member ("version", version);
            root.set_string_member ("protocol", Ipc.PROTOCOL_VERSION);
            root.set_string_member ("description",
                "Command-line client for the per-user Daemonette daemon. It never supervises services itself.");
            root.set_string_member ("socket", "Unix socket, $XDG_RUNTIME_DIR/daemonette/control.sock by default.");
            root.set_array_member ("global_options", global_options ());
            root.set_array_member ("exit_codes", exit_codes ());
            root.set_array_member ("commands", commands ());
            return root;
        }

        public static void print_human (Json.Object schema) {
            stdout.printf ("%s %s\n", schema.get_string_member ("name"),
                schema.get_string_member ("version"));
            stdout.printf ("%s\n\n", schema.get_string_member ("description"));

            stdout.printf ("Commands:\n");
            foreach (var node in schema.get_array_member ("commands").get_elements ()) {
                var command = node.get_object ();
                stdout.printf ("  %-12s %s\n", command.get_string_member ("name"),
                    command.get_string_member ("summary"));
            }

            stdout.printf ("\nExit codes:\n");
            foreach (var node in schema.get_array_member ("exit_codes").get_elements ()) {
                var code = node.get_object ();
                stdout.printf ("  %-4lld %s\n", code.get_int_member ("code"),
                    code.get_string_member ("description"));
            }

            stdout.printf ("\nRun 'daemonettectl schema --json' for the full contract.\n");
        }

        /* -----------------------------------------------------------------
         * Contract sections
         * ----------------------------------------------------------------- */

        private static Json.Array global_options () {
            var array = new Json.Array ();
            array.add_element (node (option ("--json", null,
                "Stable JSON output on stdout; errors are a JSON object on stderr.")));
            array.add_element (node (option ("--no-color", null,
                "Disable ANSI colors (also disabled when stdout is not a TTY).")));
            array.add_element (node (option ("--quiet", "-q",
                "Suppress informational messages.")));
            array.add_element (node (option ("--non-interactive", null,
                "Never prompt for confirmation.")));
            array.add_element (node (option ("--yes", "-y",
                "Assume yes for confirmation prompts.")));
            array.add_element (node (option ("--dry-run", null,
                "Print the JSON-RPC request that would be sent and exit without changing state.")));
            array.add_element (node (option ("--socket", "PATH",
                "Control socket path (default: XDG runtime directory).")));
            array.add_element (node (option ("--timeout", "SECONDS",
                "Request timeout, 1-3600 (default: 30).")));
            array.add_element (node (option ("--version", null,
                "Print the version and exit.")));
            array.add_element (node (option ("--help", "-h",
                "Print global help and exit.")));
            return array;
        }

        private static Json.Array exit_codes () {
            var array = new Json.Array ();
            add_exit_code (array, ExitCode.OK, "Success.");
            add_exit_code (array, ExitCode.ERROR, "The daemon reported a failure (start failure, I/O, save failure).");
            add_exit_code (array, ExitCode.USAGE, "Invalid command line or unknown command.");
            add_exit_code (array, ExitCode.DAEMON_UNAVAILABLE, "The daemon is not running or the socket is unreachable.");
            add_exit_code (array, ExitCode.NOT_FOUND, "The service or stack does not exist.");
            add_exit_code (array, ExitCode.INVALID_STATE, "The action is invalid for the current state (already running, not running, duplicate id).");
            add_exit_code (array, ExitCode.INVALID_INPUT, "Invalid service fields, settings, or ambiguous service name.");
            add_exit_code (array, ExitCode.TIMEOUT, "The daemon did not answer in time.");
            add_exit_code (array, ExitCode.INTERNAL, "Unexpected protocol or internal error.");
            add_exit_code (array, ExitCode.INTERRUPTED, "Stopped by SIGINT/SIGTERM (watch/follow).");
            return array;
        }

        private static Json.Array commands () {
            var array = new Json.Array ();

            var status = command ("status", { "list" },
                "Show daemon status and the service table, or one service in detail.",
                "daemonettectl status [SERVICE] [--watch] [--stack STACK]", true, false);
            add_argument (status, "SERVICE", false, "Service id or unique name. Omit for the full table.");
            add_option (status, "--watch", "-w", null, "Keep printing daemon and service events until interrupted.");
            add_option (status, "--stack", null, "STACK", "Only list services in this stack.");
            set_output (status,
                "Header with daemon details, then an aligned service table.",
                "One object: {\"daemon\": DaemonStatus, \"services\": [ServiceSnapshot]}. With --watch, the first line is that snapshot and every following line is {\"event\": \"daemon\"|\"service\", \"payload\": {...}} as NDJSON.");

            var start = command ("start", {},
                "Start a service.", "daemonettectl start SERVICE", true, true);
            add_argument (start, "SERVICE", true, "Service id or unique name.");
            set_output (start, "One line with the service name, id, and status.",
                "{\"service\": ServiceSnapshot}");

            var stop = command ("stop", {},
                "Stop a service gracefully (SIGTERM to its process group, SIGKILL after the grace period).",
                "daemonettectl stop SERVICE", true, true);
            add_argument (stop, "SERVICE", true, "Service id or unique name.");
            set_output (stop, "One line with the service name, id, and status.",
                "{\"service\": ServiceSnapshot}");

            var restart = command ("restart", {},
                "Restart a service.", "daemonettectl restart SERVICE", true, true);
            add_argument (restart, "SERVICE", true, "Service id or unique name.");
            set_output (restart, "One line with the service name, id, and status.",
                "{\"service\": ServiceSnapshot}");

            var stop_all = command ("stop-all", {},
                "Stop every running service.", "daemonettectl stop-all", true, true);
            set_output (stop_all, "A summary line.",
                "{\"stopped\": [id], \"failed\": [id]}");

            var stack = command ("stack", {},
                "Start or stop every service in a stack.",
                "daemonettectl stack start|stop STACK", true, true);
            add_argument (stack, "ACTION", true, "start or stop.");
            add_argument (stack, "STACK", true, "Stack (project) name.");
            set_output (stack, "A summary line.",
                "{\"services\": [ServiceSnapshot]}");

            var logs = command ("logs", {},
                "Print buffered logs, optionally following new lines.",
                "daemonettectl logs SERVICE [-f|--follow] [--limit N] [-t|--timestamps]", true, false);
            add_argument (logs, "SERVICE", true, "Service id or unique name.");
            add_option (logs, "--follow", "-f", null, "Follow new log lines until interrupted.");
            add_option (logs, "--limit", null, "N", "Number of buffered lines to print (default 200, 0 = all).");
            add_option (logs, "--timestamps", "-t", null, "Prefix each line with its timestamp.");
            set_output (logs, "Log lines, optionally with timestamps.",
                "With --json or --follow --json: NDJSON, one object per line: {\"service_id\", \"timestamp\", \"text\", \"is_stderr\"}.");

            var top = command ("top", {},
                "List running services sorted by CPU usage.", "daemonettectl top", true, false);
            set_output (top, "An aligned service table with CPU and memory.",
                "{\"services\": [ServiceSnapshot]}");

            var add = command ("add", {},
                "Register a new service.", "daemonettectl add [OPTIONS]", true, true);
            add_service_options (add, true);
            add_option (add, "--file", null, "PATH", "Read the service object from a JSON file.");
            set_output (add, "One line with the service name, id, and status.",
                "{\"service\": ServiceSnapshot}");

            var update = command ("update", {},
                "Update fields of an existing service. Only the given fields change.",
                "daemonettectl update SERVICE [OPTIONS]", true, true);
            add_argument (update, "SERVICE", true, "Service id or unique name.");
            add_service_options (update, false);
            add_option (update, "--file", null, "PATH", "Read the patch object from a JSON file.");
            set_output (update, "One line with the service name, id, and status.",
                "{\"service\": ServiceSnapshot}");

            var remove = command ("remove", { "delete" },
                "Remove a stopped service and its configuration.",
                "daemonettectl remove SERVICE", true, true);
            add_argument (remove, "SERVICE", true, "Service id or unique name.");
            set_output (remove, "A confirmation line.", "{\"removed\": true}");

            var duplicate = command ("duplicate", { "clone" },
                "Clone a service.", "daemonettectl duplicate SERVICE [--name NAME]", true, true);
            add_argument (duplicate, "SERVICE", true, "Service id or unique name.");
            add_option (duplicate, "--name", null, "NAME", "Name for the copy.");
            set_output (duplicate, "One line with the copy's name, id, and status.",
                "{\"service\": ServiceSnapshot}");

            var schema = command ("schema", {},
                "Print this machine-readable contract.",
                "daemonettectl schema [--json]", false, false);
            set_output (schema, "A short summary of commands and exit codes.",
                "The full contract object (this document).");

            array.add_element (node (status));
            array.add_element (node (start));
            array.add_element (node (stop));
            array.add_element (node (restart));
            array.add_element (node (stop_all));
            array.add_element (node (stack));
            array.add_element (node (logs));
            array.add_element (node (top));
            array.add_element (node (add));
            array.add_element (node (update));
            array.add_element (node (remove));
            array.add_element (node (duplicate));
            array.add_element (node (schema));
            return array;
        }

        private static void add_service_options (Json.Object command, bool allow_id) {
            if (allow_id) {
                add_option (command, "--id", null, "ID", "Service id (generated when omitted).");
            }
            add_option (command, "--name", null, "NAME", "Display name.");
            add_option (command, "--stack", null, "STACK", "Project or stack grouping.");
            add_option (command, "--type", null, "TYPE", "process, docker, or compose (default process).");
            add_option (command, "--dir", null, "PATH", "Working directory (alias --working-directory).");
            add_option (command, "--command", null, "CMD", "Command to run.");
            add_option (command, "--url", null, "URL", "Service URL opened by the GUI.");
            add_option (command, "--container", null, "NAME", "Docker container name.");
            add_option (command, "--compose-file", null, "PATH", "Docker Compose file.");
            add_option (command, "--compose-service", null, "NAME", "Docker Compose service name.");
            add_option (command, "--env", null, "KEY=VALUE", "Environment entry (repeatable; update merges with the current environment).");
            add_option (command, "--autostart", null, null, "Start the service with the daemon.");
            add_option (command, "--no-autostart", null, null, "Do not start the service with the daemon.");
            add_option (command, "--auto-restart", null, null, "Restart the service after a crash.");
            add_option (command, "--no-auto-restart", null, null, "Do not restart after a crash.");
            add_option (command, "--shell", null, null, "Run the command through the user shell (default).");
            add_option (command, "--no-shell", null, null, "Execute the command without a shell.");
            add_option (command, "--dotenv", null, null, "Load .env from the working directory.");
            add_option (command, "--no-dotenv", null, null, "Do not load .env.");
        }

        /* -----------------------------------------------------------------
         * Builders
         * ----------------------------------------------------------------- */

        private static Json.Object command (string name, string[] aliases, string summary,
                                            string usage, bool requires_daemon, bool mutating) {
            var object = new Json.Object ();
            object.set_string_member ("name", name);

            var alias_array = new Json.Array ();
            foreach (var alias in aliases) {
                alias_array.add_string_element (alias);
            }
            object.set_array_member ("aliases", alias_array);
            object.set_string_member ("summary", summary);
            object.set_string_member ("usage", usage);
            object.set_boolean_member ("requires_daemon", requires_daemon);
            object.set_boolean_member ("mutating", mutating);
            object.set_array_member ("arguments", new Json.Array ());
            object.set_array_member ("options", new Json.Array ());
            return object;
        }

        private static void add_argument (Json.Object command, string name, bool required,
                                          string description) {
            var object = new Json.Object ();
            object.set_string_member ("name", name);
            object.set_boolean_member ("required", required);
            object.set_string_member ("description", description);
            command.get_array_member ("arguments").add_element (node (object));
        }

        private static void add_option (Json.Object command, string name, string? alias,
                                        string? argument, string description) {
            var object = option (name, argument, description);
            if (alias != null) {
                object.set_string_member ("alias", alias);
            }
            command.get_array_member ("options").add_element (node (object));
        }

        private static void set_output (Json.Object command, string human, string json) {
            var output = new Json.Object ();
            output.set_string_member ("human", human);
            output.set_string_member ("json", json);
            command.set_member ("output", node (output));
        }

        private static Json.Object option (string name, string? argument, string description) {
            var object = new Json.Object ();
            object.set_string_member ("name", name);
            if (argument != null) {
                object.set_string_member ("argument", argument);
            }
            object.set_string_member ("description", description);
            return object;
        }

        private static void add_exit_code (Json.Array array, ExitCode code, string description) {
            var object = new Json.Object ();
            object.set_int_member ("code", (int) code);
            object.set_string_member ("name", code.to_string ());
            object.set_string_member ("description", description);
            array.add_element (node (object));
        }

        private static Json.Node node (Json.Object object) {
            return Ipc.JsonRpc.object_to_node (object);
        }
    }
}
