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

        public bool parse (string[] args) {
            for (int index = 1; index < args.length; index++) {
                string argument = args[index];

                if (argument == "--version") {
                    this.show_version = true;
                    continue;
                }
                if (argument == "--help" || argument == "-h") {
                    this.show_help = true;
                    continue;
                }
                if (argument == "--no-autostart") {
                    this.autostart = false;
                    continue;
                }
                if (argument == "--allow-shutdown") {
                    this.allow_shutdown = true;
                    continue;
                }
                if (argument == "--foreground") {
                    continue;
                }
                if (argument.has_prefix ("--socket=")) {
                    this.socket_path = argument.substring ("--socket=".length);
                    continue;
                }
                if (argument == "--socket") {
                    if (index + 1 >= args.length) {
                        return fail ("--socket requires a path");
                    }
                    this.socket_path = args[++index];
                    continue;
                }
                if (argument.has_prefix ("--config-dir=")) {
                    this.config_dir = argument.substring ("--config-dir=".length);
                    continue;
                }
                if (argument == "--config-dir") {
                    if (index + 1 >= args.length) {
                        return fail ("--config-dir requires a path");
                    }
                    this.config_dir = args[++index];
                    continue;
                }
                if (argument.has_prefix ("--logs-dir=")) {
                    this.logs_dir = argument.substring ("--logs-dir=".length);
                    continue;
                }
                if (argument == "--logs-dir") {
                    if (index + 1 >= args.length) {
                        return fail ("--logs-dir requires a path");
                    }
                    this.logs_dir = args[++index];
                    continue;
                }

                return fail ("unknown option '%s'".printf (argument));
            }
            return true;
        }

        private static bool fail (string message) {
            stderr.printf ("daemonette-daemon: %s\n", message);
            stderr.printf ("Try 'daemonette-daemon --help' for more information.\n");
            return false;
        }
    }
}
