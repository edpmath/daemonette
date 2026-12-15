/* src/daemon/daemon_options.vala
 * Command-line options of the per-user daemon entry point.
 */

namespace Daemonette.Daemon {

    public class DaemonOptions : Object {
        public string? socket_path = null;
        public string? config_dir = null;
        public string? logs_dir = null;
        public bool autostart = true;
        public bool allow_shutdown = false;
        public bool show_version = false;
        public bool show_help = false;

        private enum OptionMatch {
            NONE,
            MATCHED,
            ERROR
        }

        public bool parse (string[] args) {
            for (int index = 1; index < args.length; index++) {
                if (handle_flag_option (args[index])) {
                    continue;
                }
                if (!handle_value_options (args, ref index)) {
                    return false;
                }
            }
            return true;
        }

        private bool handle_value_options (string[] args, ref int index) {
            string? value;
            var match = try_read_value_option (args, ref index, "--socket", out value);
            if (match != OptionMatch.NONE) {
                socket_path = value;
                return match == OptionMatch.MATCHED;
            }
            match = try_read_value_option (args, ref index, "--config-dir", out value);
            if (match != OptionMatch.NONE) {
                config_dir = value;
                return match == OptionMatch.MATCHED;
            }
            match = try_read_value_option (args, ref index, "--logs-dir", out value);
            if (match != OptionMatch.NONE) {
                logs_dir = value;
                return match == OptionMatch.MATCHED;
            }
            return fail ("unknown option '%s'".printf (args[index]));
        }

        private bool handle_flag_option (string argument) {
            if (argument == "--version") {
                show_version = true;
                return true;
            }
            if (argument == "--help" || argument == "-h") {
                show_help = true;
                return true;
            }
            if (argument == "--no-autostart") {
                autostart = false;
                return true;
            }
            if (argument == "--allow-shutdown") {
                allow_shutdown = true;
                return true;
            }
            return argument == "--foreground";
        }

        private static OptionMatch try_read_value_option (string[] args, ref int index,
                                                          string name, out string? value) {
            value = null;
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
                fail ("%s requires a path".printf (name));
                return OptionMatch.ERROR;
            }
            value = args[++index];
            return OptionMatch.MATCHED;
        }

        private static bool fail (string message) {
            stderr.printf ("daemonette-daemon: %s\n", message);
            stderr.printf ("Try 'daemonette-daemon --help' for more information.\n");
            return false;
        }
    }
}
