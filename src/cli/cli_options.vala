/* src/cli/cli_options.vala
 * Global option parsing and stable exit codes for daemonettectl.
 */

namespace Daemonette.Cli {

    public enum ExitCode {
        OK = 0,
        ERROR = 1,
        USAGE = 2,
        DAEMON_UNAVAILABLE = 3,
        NOT_FOUND = 4,
        INVALID_STATE = 5,
        INVALID_INPUT = 6,
        TIMEOUT = 7,
        INTERNAL = 8,
        INTERRUPTED = 130
    }

    public class GlobalOptions : Object {
        public bool json_output = false;
        public bool no_color = false;
        public bool quiet = false;
        public bool non_interactive = false;
        public bool assume_yes = false;
        public bool dry_run = false;
        public bool show_version = false;
        public bool show_help = false;
        public string? socket_path = null;
        public int timeout_seconds = 30;

        public Gee.ArrayList<string> remaining { get; private set; }

        public GlobalOptions () {
            remaining = new Gee.ArrayList<string> ();
        }

        public string? parse (string[] args) {
            // args[0] is the program name, as in the daemon entry point.
            for (int index = 1; index < args.length; index++) {
                string argument = args[index];

                if (argument == "--json") {
                    json_output = true;
                    continue;
                }
                if (argument == "--no-color") {
                    no_color = true;
                    continue;
                }
                if (argument == "--quiet" || argument == "-q") {
                    quiet = true;
                    continue;
                }
                if (argument == "--non-interactive") {
                    non_interactive = true;
                    continue;
                }
                if (argument == "--yes" || argument == "-y") {
                    assume_yes = true;
                    continue;
                }
                if (argument == "--dry-run") {
                    dry_run = true;
                    continue;
                }
                if (argument == "--version") {
                    show_version = true;
                    continue;
                }
                if (argument == "--help" || argument == "-h") {
                    show_help = true;
                    continue;
                }
                if (argument.has_prefix ("--socket=")) {
                    socket_path = argument.substring ("--socket=".length);
                    continue;
                }
                if (argument == "--socket") {
                    if (index + 1 >= args.length) {
                        return "--socket requires a path";
                    }
                    socket_path = args[++index];
                    continue;
                }
                if (argument.has_prefix ("--timeout=")) {
                    string? error = parse_timeout (argument.substring ("--timeout=".length));
                    if (error != null) {
                        return error;
                    }
                    continue;
                }
                if (argument == "--timeout") {
                    if (index + 1 >= args.length) {
                        return "--timeout requires a number of seconds";
                    }
                    string? error = parse_timeout (args[++index]);
                    if (error != null) {
                        return error;
                    }
                    continue;
                }

                remaining.add (argument);
            }
            return null;
        }

        private string? parse_timeout (string raw) {
            string trimmed = raw.strip ();
            if (trimmed == "") {
                return "--timeout requires a whole number of seconds";
            }
            for (int index = 0; index < trimmed.length; index++) {
                char value = trimmed[index];
                if (value < '0' || value > '9') {
                    return "--timeout requires a whole number of seconds";
                }
            }

            int seconds = int.parse (trimmed);
            if (seconds < 1 || seconds > 3600) {
                return "--timeout must be between 1 and 3600 seconds";
            }
            timeout_seconds = seconds;
            return null;
        }
    }
}
