/* src/daemon/main.vala
 * daemonette-daemon entry point: a per-user supervisor with no GTK or
 * display dependencies.
 */

namespace Daemonette.Daemon {

    [CCode (cname = "APP_VERSION")]
    private extern const string APP_VERSION;

    private class DaemonOptions : Object {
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

    public static int main (string[] args) {
        var options = new DaemonOptions ();
        if (!options.parse (args)) {
            return 2;
        }

        if (options.show_version) {
            stdout.printf ("daemonette-daemon %s\n", APP_VERSION);
            return 0;
        }
        if (options.show_help) {
            print_help ();
            return 0;
        }

        var service_manager = new ServiceManager (options.config_dir);
        var process_runner = new ProcessRunner (service_manager);
        var resource_monitor = new ResourceMonitor (service_manager, process_runner);
        var server = new Ipc.IpcServer (options.socket_path);
        var log_store = new LogStore (options.logs_dir);
        var controller = new DaemonController (
            service_manager,
            process_runner,
            resource_monitor,
            server,
            log_store,
            APP_VERSION
        );
        controller.autostart_services = options.autostart;
        server.allow_shutdown = options.allow_shutdown;

        var loop = new GLib.MainLoop ();
        controller.shutdown_completed.connect (() => {
            if (loop.is_running ()) {
                loop.quit ();
            }
        });

        try {
            controller.start ();
        } catch (GLib.Error e) {
            stderr.printf ("daemonette-daemon: %s\n", e.message);
            resource_monitor.stop_monitoring ();
            log_store.close ();
            return 1;
        }

        GLib.Unix.signal_add (Posix.Signal.TERM, () => {
            trigger_shutdown (controller);
            return GLib.Source.REMOVE;
        });
        GLib.Unix.signal_add (Posix.Signal.INT, () => {
            trigger_shutdown (controller);
            return GLib.Source.REMOVE;
        });

        stdout.printf ("daemonette-daemon %s listening on %s\n", APP_VERSION, server.socket_path);
        loop.run ();
        return 0;
    }

    private static void trigger_shutdown (DaemonController controller) {
        if (controller.is_shutting_down ()) {
            return;
        }
        controller.shutdown.begin ((object, result) => {
            controller.shutdown.end (result);
        });
    }

    private static void print_help () {
        stdout.printf ("Usage: daemonette-daemon [OPTION]\n");
        stdout.printf ("\n");
        stdout.printf ("Per-user daemon that owns service processes, configuration,\n");
        stdout.printf ("metrics, and logs. Clients talk to it over a Unix socket.\n");
        stdout.printf ("\n");
        stdout.printf ("  --socket PATH        Control socket path (default: XDG runtime dir)\n");
        stdout.printf ("  --config-dir PATH    Override the configuration directory\n");
        stdout.printf ("  --logs-dir PATH      Override the persistent log directory\n");
        stdout.printf ("  --no-autostart       Do not start services marked autostart\n");
        stdout.printf ("  --allow-shutdown     Allow system.shutdown over the control socket\n");
        stdout.printf ("  --foreground         Run in the foreground (default)\n");
        stdout.printf ("  --version            Print version and exit\n");
        stdout.printf ("  --help               Print this help and exit\n");
    }
}
