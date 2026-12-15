/* src/cli/cli_output.vala
 * Human and machine output for daemonettectl. JSON goes to stdout, errors go
 * to stderr as a single JSON object or a plain actionable message.
 */

namespace Daemonette.Cli {

    public class CliOutput : Object {
        private const string RESET = "\x1b[0m";
        private const string BOLD = "\x1b[1m";
        private const string DIM = "\x1b[2m";
        private const string RED = "\x1b[31m";
        private const string GREEN = "\x1b[32m";
        private const string YELLOW = "\x1b[33m";
        private const string CYAN = "\x1b[36m";

        public bool json_output { get; private set; }
        public bool quiet { get; private set; }
        public bool color_enabled { get; private set; }
        public bool is_tty { get; private set; }

        public CliOutput (bool json_output, bool no_color, bool quiet) {
            this.json_output = json_output;
            this.quiet = quiet;
            this.is_tty = Posix.isatty (1);
            string? term = GLib.Environment.get_variable ("TERM");
            this.color_enabled = !no_color && is_tty && term != "dumb";
        }

        /* -----------------------------------------------------------------
         * JSON and diagnostics
         * ----------------------------------------------------------------- */

        public void print_json (Json.Object object) {
            stdout.printf ("%s\n", Ipc.JsonRpc.serialize (Ipc.JsonRpc.object_to_node (object)));
        }

        public void print_error (int code, string message, ExitCode exit_code) {
            if (json_output) {
                var error = new Json.Object ();
                error.set_int_member ("code", code);
                error.set_string_member ("message", message);
                error.set_int_member ("exit_code", (int) exit_code);

                var root = new Json.Object ();
                root.set_member ("error", Ipc.JsonRpc.object_to_node (error));
                stderr.printf ("%s\n", Ipc.JsonRpc.serialize (Ipc.JsonRpc.object_to_node (root)));
                return;
            }

            if (color_enabled) {
                stderr.printf ("%sdaemonettectl:%s %s\n", RED, RESET, message);
                return;
            }
            stderr.printf ("daemonettectl: %s\n", message);
        }

        public void notice (string message) {
            if (quiet) {
                return;
            }
            stderr.printf ("daemonettectl: %s\n", message);
        }

        public void info (string message) {
            if (quiet || json_output) {
                return;
            }
            stdout.printf ("%s\n", message);
        }

        /* -----------------------------------------------------------------
         * Human tables and details
         * ----------------------------------------------------------------- */

        public void print_status (Json.Object status, Json.Array services) {
            if (json_output) {
                print_status_json (status, services);
                return;
            }

            print_daemon_header (status);
            stdout.printf ("\n");
            print_services (services);
        }

        private void print_daemon_header (Json.Object status) {
            string version = json_string (status, "version", "");
            string protocol = json_string (status, "protocol", "");
            bool shutting_down = json_bool (status, "shutting_down", false);
            string state = shutting_down ? "shutting down" : "running";

            var counts = json_object (status, "services");
            int64 total = counts != null ? json_int (counts, "total", 0) : 0;
            int64 running = counts != null ? json_int (counts, "running", 0) : 0;
            int64 stopped = counts != null ? json_int (counts, "stopped", 0) : 0;
            int64 failed = counts != null ? json_int (counts, "failed", 0) : 0;

            stdout.printf ("%s (protocol %s)\n",
                styled (BOLD, "Daemonette daemon " + version), protocol);
            stdout.printf ("State: %s  PID: %lld  UID: %lld  Clients: %lld  Uptime: %s\n",
                state,
                json_int (status, "pid", 0),
                json_int (status, "uid", 0),
                json_int (status, "clients", 0),
                format_uptime (json_int (status, "uptime_seconds", 0)));
            stdout.printf ("Socket: %s\n", json_string (status, "socket", ""));
            stdout.printf ("Config: %s\n", json_string (status, "config_path", ""));
            stdout.printf ("Logs: %s\n", json_string (status, "logs_dir", ""));
            stdout.printf ("Services: %lld total, %lld running, %lld stopped, %lld failed\n",
                total, running, stopped, failed);
        }

        public void print_status_json (Json.Object status, Json.Array services) {
            var result = new Json.Object ();
            result.set_member ("daemon", Ipc.JsonRpc.object_to_node (status));
            result.set_array_member ("services", services);
            print_json (result);
        }

        public void print_service_detail (Json.Object service) {
            if (json_output) {
                var result = new Json.Object ();
                result.set_member ("service", Ipc.JsonRpc.object_to_node (service));
                print_json (result);
                return;
            }

            string id = json_string (service, "id", "");
            string name = json_string (service, "name", "");
            string stack = json_string (service, "stack", "");
            string service_type = json_string (service, "service_type", "process");
            string status = json_string (service, "status", "stopped");
            string url = json_string (service, "url", "");

            stdout.printf ("%s (%s)\n", styled (BOLD, name), id);
            stdout.printf ("Stack: %s  Type: %s  Status: %s\n",
                stack == "" ? "-" : stack, service_type, status);
            if (url != "") {
                stdout.printf ("URL: %s\n", url);
            }

            var runtime = json_object (service, "runtime");
            if (runtime != null) {
                print_runtime_detail (runtime);
            }

            var config = json_object (service, "config");
            if (config != null) {
                print_config_detail (config);
            }
        }

        private void print_runtime_detail (Json.Object runtime) {
            var pid = json_int_or_null (runtime, "pid");
            var cpu = json_double_or_null (runtime, "cpu_percent");
            var memory = json_int_or_null (runtime, "memory_rss_bytes");
            var uptime = json_int_or_null (runtime, "uptime_seconds");
            var last_exit = json_int_or_null (runtime, "last_exit_code");

            string pid_text = int64_text (pid);
            string cpu_text = double_text (cpu);
            string memory_text = memory != null ? format_bytes (int64_value (memory)) : "-";
            string uptime_text = uptime != null ? format_uptime (int64_value (uptime)) : "-";
            string exit_text = int64_text (last_exit);

            stdout.printf ("PID: %s  CPU: %s  Memory: %s  Uptime: %s  Last exit: %s\n",
                pid_text, cpu_text, memory_text, uptime_text, exit_text);
        }

        private void print_config_detail (Json.Object config) {
            string directory = json_string (config, "working_directory", "");
            string command = json_string (config, "command", "");
            var environment = json_object (config, "environment");
            var variants = json_array (config, "variants");

            if (directory != "") {
                stdout.printf ("Working directory: %s\n", directory);
            }
            if (command != "") {
                stdout.printf ("Command: %s\n", command);
            }
            if (environment != null) {
                stdout.printf ("Environment entries: %u\n", environment.get_size ());
            }
            if (variants != null) {
                stdout.printf ("Variants: %u\n", variants.get_length ());
            }
        }

        public void print_services (Json.Array services) {
            int count = (int) services.get_length ();
            if (count == 0) {
                if (!quiet && !json_output) {
                    stdout.printf ("No services.\n");
                }
                return;
            }

            int[] widths = measure_columns (services);
            stdout.printf ("%s\n", styled (BOLD, columns_header (widths)));

            foreach (var node in services.get_elements ()) {
                var service = node_object (node);
                if (service == null) {
                    continue;
                }
                print_service_row (service, widths);
            }
        }

        /**
         * Column widths in order: id, name, stack, status, pid, cpu, memory,
         * uptime.
         */
        private static int[] measure_columns (Json.Array services) {
            int[] widths = { 2, 4, 5, 6, 3, 4, 4, 6 };
            foreach (var node in services.get_elements ()) {
                var service = node_object (node);
                if (service == null) {
                    continue;
                }

                widths[0] = int_max (widths[0], truncate (json_string (service, "id", ""), 28).length);
                widths[1] = int_max (widths[1], truncate (json_string (service, "name", ""), 28).length);
                widths[2] = int_max (widths[2], truncate (json_string (service, "stack", ""), 16).length);

                var runtime = json_object (service, "runtime");
                if (runtime == null) {
                    continue;
                }
                widths[4] = int_max (widths[4], runtime_value (runtime, "pid").length);
                widths[5] = int_max (widths[5], runtime_value (runtime, "cpu_percent").length);
                widths[6] = int_max (widths[6], runtime_value (runtime, "memory_rss_bytes").length);
                widths[7] = int_max (widths[7], runtime_value (runtime, "uptime_seconds").length);
            }
            return widths;
        }

        private static string columns_header (int[] widths) {
            return join_columns ({
                pad ("ID", widths[0]),
                pad ("NAME", widths[1]),
                pad ("STACK", widths[2]),
                pad ("STATUS", widths[3]),
                pad_right ("PID", widths[4]),
                pad_right ("CPU", widths[5]),
                pad_right ("MEM", widths[6]),
                pad_right ("UPTIME", widths[7])
            });
        }

        private void print_service_row (Json.Object service, int[] widths) {
            string id = pad (truncate (json_string (service, "id", ""), 28), widths[0]);
            string name = pad (truncate (json_string (service, "name", ""), 28), widths[1]);
            string stack = pad (truncate (json_string (service, "stack", ""), 16), widths[2]);
            string status_raw = json_string (service, "status", "stopped");
            string status = pad (status_raw, widths[3]);

            var runtime = json_object (service, "runtime");
            string pid = pad_right (runtime != null ? runtime_value (runtime, "pid") : "-", widths[4]);
            string cpu = pad_right (runtime != null ? runtime_value (runtime, "cpu_percent") : "-", widths[5]);
            string memory = pad_right (runtime != null ? runtime_value (runtime, "memory_rss_bytes") : "-", widths[6]);
            string uptime = pad_right (runtime != null ? runtime_value (runtime, "uptime_seconds") : "-", widths[7]);

            if (color_enabled) {
                status = colorize_status (status_raw, status);
            }

            stdout.printf ("%s  %s  %s  %s  %s  %s  %s  %s\n",
                id, name, stack, status, pid, cpu, memory, uptime);
        }

        public void print_top (Json.Array services) {
            print_services (services);
        }

        public void print_action (string verb, Json.Object result) {
            if (json_output) {
                print_json (result);
                return;
            }
            if (quiet) {
                return;
            }

            var service = json_object (result, "service");
            if (service == null) {
                stdout.printf ("%s\n", verb);
                return;
            }

            string name = json_string (service, "name", "");
            string id = json_string (service, "id", "");
            string status = json_string (service, "status", "");
            stdout.printf ("%s %s (%s) - %s\n", verb, name, id, status);
        }

        public void print_removed (Json.Object result) {
            if (json_output) {
                print_json (result);
                return;
            }
            if (quiet) {
                return;
            }
            stdout.printf ("Removed service.\n");
        }

        public void print_logs (Json.Array lines, string service_id, bool timestamps) {
            foreach (var node in lines.get_elements ()) {
                var line = node_object (node);
                if (line == null) {
                    continue;
                }
                print_log_line (line, service_id, timestamps);
            }
        }

        public void print_log_line (Json.Object line, string service_id, bool timestamps) {
            if (json_output) {
                var event = new Json.Object ();
                event.set_string_member ("service_id", service_id);
                event.set_string_member ("timestamp", json_string (line, "timestamp", ""));
                event.set_string_member ("text", json_string (line, "text", ""));
                event.set_boolean_member ("is_stderr", json_bool (line, "is_stderr", false));
                print_json (event);
                return;
            }

            string text = json_string (line, "text", "");
            if (!timestamps) {
                stdout.printf ("%s\n", text);
                return;
            }
            stdout.printf ("[%s] %s\n", json_string (line, "timestamp", ""), text);
        }

        public void print_log_event (string service_id, string timestamp, string text,
                                     bool is_stderr, bool timestamps) {
            if (json_output) {
                var event = new Json.Object ();
                event.set_string_member ("service_id", service_id);
                event.set_string_member ("timestamp", timestamp);
                event.set_string_member ("text", text);
                event.set_boolean_member ("is_stderr", is_stderr);
                print_json (event);
                return;
            }

            if (!timestamps) {
                stdout.printf ("%s\n", text);
                return;
            }
            stdout.printf ("[%s] %s\n", timestamp, text);
        }

        /* -----------------------------------------------------------------
         * Helpers
         * ----------------------------------------------------------------- */

        public static string truncate (string value, int max_length) {
            if (max_length <= 0 || value.length <= max_length) {
                return value;
            }
            if (max_length <= 3) {
                return value.substring (0, max_length);
            }
            return value.substring (0, max_length - 3) + "...";
        }

        public static string pad (string value, int width) {
            if (value.length >= width) {
                return value;
            }
            return value + string.nfill (width - value.length, ' ');
        }

        public static string pad_right (string value, int width) {
            if (value.length >= width) {
                return value;
            }
            return string.nfill (width - value.length, ' ') + value;
        }

        private static string join_columns (string[] columns) {
            var builder = new GLib.StringBuilder ();
            for (int index = 0; index < columns.length; index++) {
                if (index > 0) {
                    builder.append ("  ");
                }
                builder.append (columns[index]);
            }
            return builder.str;
        }

        private static int int_max (int left, int right) {
            return left > right ? left : right;
        }

        /**
         * Wraps text in an ANSI style only when color output is enabled, so
         * redirected output and --no-color stay free of escape sequences.
         */
        private string styled (string ansi_code, string text) {
            if (!color_enabled) {
                return text;
            }
            return ansi_code + text + RESET;
        }

        private string colorize_status (string raw, string padded) {
            switch (raw) {
                case "running":
                    return GREEN + padded + RESET;
                case "starting":
                case "stopping":
                    return YELLOW + padded + RESET;
                case "failed":
                    return RED + padded + RESET;
                default:
                    return DIM + padded + RESET;
            }
        }

        private static string runtime_value (Json.Object runtime, string member) {
            switch (member) {
                case "pid":
                    return int64_text (json_int_or_null (runtime, member));
                case "cpu_percent":
                    return double_text (json_double_or_null (runtime, member));
                case "memory_rss_bytes":
                    var memory = json_int_or_null (runtime, member);
                    return memory != null ? format_bytes (int64_value (memory)) : "-";
                case "uptime_seconds":
                    var uptime = json_int_or_null (runtime, member);
                    return uptime != null ? format_uptime (int64_value (uptime)) : "-";
                default:
                    return "-";
            }
        }

        public static int64 int64_value (int64? value) {
            if (value == null) {
                return 0;
            }
            int64 actual = value;
            return actual;
        }

        public static string int64_text (int64? value) {
            if (value == null) {
                return "-";
            }
            int64 actual = value;
            return actual.to_string ();
        }

        public static string double_text (double? value) {
            if (value == null) {
                return "-";
            }
            double actual = value;
            return "%.1f%%".printf (actual);
        }

        public static string format_uptime (int64 seconds) {
            if (seconds < 0) {
                seconds = 0;
            }
            int64 hours = seconds / 3600;
            int64 minutes = (seconds % 3600) / 60;
            int64 remaining = seconds % 60;
            if (hours > 0) {
                return "%lldh%02lldm".printf (hours, minutes);
            }
            return "%02lldm%02llds".printf (minutes, remaining);
        }

        public static string format_bytes (int64 bytes) {
            if (bytes < 1024) {
                return "%lldB".printf (bytes);
            }
            if (bytes < 1024 * 1024) {
                return "%.0fKB".printf ((double) bytes / 1024.0);
            }
            if (bytes < 1024LL * 1024LL * 1024LL) {
                return "%.1fMB".printf ((double) bytes / (1024.0 * 1024.0));
            }
            return "%.2fGB".printf ((double) bytes / (1024.0 * 1024.0 * 1024.0));
        }

        public static Json.Object? json_object (Json.Object object, string member) {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.OBJECT) {
                return null;
            }
            return node.get_object ();
        }

        public static Json.Array? json_array (Json.Object object, string member) {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.ARRAY) {
                return null;
            }
            return node.get_array ();
        }

        public static string json_string (Json.Object object, string member, string fallback = "") {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) {
                return fallback;
            }
            if (node.get_value_type () != typeof (string)) {
                return fallback;
            }
            return node.get_string ();
        }

        public static int64 json_int (Json.Object object, string member, int64 fallback = 0) {
            var value = json_int_or_null (object, member);
            if (value == null) {
                return fallback;
            }
            int64 actual = value;
            return actual;
        }

        public static int64? json_int_or_null (Json.Object object, string member) {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) {
                return null;
            }
            if (!node.get_value_type ().is_a (typeof (int64))) {
                return null;
            }
            return node.get_int ();
        }

        public static double? json_double_or_null (Json.Object object, string member) {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) {
                return null;
            }
            if (node.get_value_type ().is_a (typeof (double))) {
                return node.get_double ();
            }
            if (node.get_value_type ().is_a (typeof (int64))) {
                return (double) node.get_int ();
            }
            return null;
        }

        public static bool json_bool (Json.Object object, string member, bool fallback = false) {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) {
                return fallback;
            }
            if (node.get_value_type () != typeof (bool)) {
                return fallback;
            }
            return node.get_boolean ();
        }

        public static Json.Object? node_object (Json.Node? node) {
            if (node == null || node.get_node_type () != Json.NodeType.OBJECT) {
                return null;
            }
            return node.get_object ();
        }

        public void print_global_help () {
            stdout.printf ("Usage: daemonettectl [GLOBAL OPTIONS] COMMAND [ARGS]\n");
            stdout.printf ("\n");
            stdout.printf ("Control the per-user Daemonette daemon.\n");
            stdout.printf ("\n");
            stdout.printf ("Commands:\n");
            stdout.printf ("  status [SERVICE]     Daemon summary and services (alias: list)\n");
            stdout.printf ("  list                 List configured services\n");
            stdout.printf ("  start SERVICE        Start a service by id or unique name\n");
            stdout.printf ("  stop SERVICE         Stop a service\n");
            stdout.printf ("  restart SERVICE      Restart a service\n");
            stdout.printf ("  stop-all             Stop every running service\n");
            stdout.printf ("  stack start|stop STACK\n");
            stdout.printf ("                       Start or stop every service in a stack\n");
            stdout.printf ("  logs SERVICE [-f]    Show logs, optionally follow new lines\n");
            stdout.printf ("  top                  Running services with CPU and memory\n");
            stdout.printf ("  add                  Register a service\n");
            stdout.printf ("  update SERVICE       Update service fields\n");
            stdout.printf ("  remove SERVICE       Remove a stopped service\n");
            stdout.printf ("  duplicate SERVICE    Clone a service\n");
            stdout.printf ("  schema               Print the machine-readable command contract\n");
            stdout.printf ("\n");
            stdout.printf ("Global options:\n");
            stdout.printf ("  --socket PATH        Control socket (default: XDG runtime dir)\n");
            stdout.printf ("  --json               Stable JSON output; errors as JSON on stderr\n");
            stdout.printf ("  --no-color           Disable ANSI colors\n");
            stdout.printf ("  --quiet, -q          Suppress informational messages\n");
            stdout.printf ("  --non-interactive    Never prompt\n");
            stdout.printf ("  --yes, -y            Assume yes for destructive actions\n");
            stdout.printf ("  --dry-run            Show the request without changing state\n");
            stdout.printf ("  --timeout SECONDS    Request timeout (default: 30)\n");
            stdout.printf ("  --version            Print version and exit\n");
            stdout.printf ("  --help, -h           Print this help and exit\n");
            stdout.printf ("\n");
            stdout.printf ("Use 'daemonettectl schema --json' for commands, flags, output shapes,\n");
            stdout.printf ("and exit codes.\n");
        }
    }
}
