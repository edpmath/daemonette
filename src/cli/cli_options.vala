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

        private enum OptionMatch {
            NONE,
            MATCHED,
            ERROR
        }

        public string? parse (string[] args) {
            // args[0] is the program name, as in the daemon entry point.
            for (int index = 1; index < args.length; index++) {
                if (handle_flag_option (args[index])) {
                    continue;
                }
                string? error;
                bool handled = handle_value_options (args, ref index, out error);
                if (error != null) {
                    return error;
                }
                if (handled) {
                    continue;
                }
                remaining.add (args[index]);
            }
            return null;
        }

        private bool handle_flag_option (string argument) {
            if (argument == "--json") {
                json_output = true;
                return true;
            }
            if (argument == "--no-color") {
                no_color = true;
                return true;
            }
            if (argument == "--quiet" || argument == "-q") {
                quiet = true;
                return true;
            }
            if (argument == "--non-interactive") {
                non_interactive = true;
                return true;
            }
            if (argument == "--yes" || argument == "-y") {
                assume_yes = true;
                return true;
            }
            if (argument == "--dry-run") {
                dry_run = true;
                return true;
            }
            if (argument == "--version") {
                show_version = true;
                return true;
            }
            if (argument == "--help" || argument == "-h") {
                show_help = true;
                return true;
            }
            return false;
        }

        private bool handle_value_options (string[] args, ref int index, out string? error) {
            error = null;
            string? value;
            var socket_match = try_read_value_option (args, ref index, "--socket",
                "--socket requires a path", out value, out error);
            if (socket_match != OptionMatch.NONE) {
                socket_path = value;
                return true;
            }

            var timeout_match = try_read_value_option (args, ref index, "--timeout",
                "--timeout requires a number of seconds", out value, out error);
            if (timeout_match == OptionMatch.NONE) {
                return false;
            }
            if (timeout_match == OptionMatch.MATCHED && value != null) {
                error = parse_timeout (value);
            }
            return true;
        }

        private static OptionMatch try_read_value_option (string[] args, ref int index,
                                                          string name, string missing_message,
                                                          out string? value, out string? error) {
            value = null;
            error = null;
            string argument = args[index];
            string prefix = name + "=";
            if (argument.has_prefix (prefix)) {
                value = argument.substring (prefix.length);
                return OptionMatch.MATCHED;
            }
            if (argument != name) {
                return OptionMatch.NONE;
            }
            if (index + 1 >= args.length) {
                error = missing_message;
                return OptionMatch.ERROR;
            }
            value = args[++index];
            return OptionMatch.MATCHED;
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
