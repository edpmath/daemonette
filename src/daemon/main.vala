/* src/daemon/main.vala
 * daemonette-daemon entry point: a per-user supervisor with no GTK or
 * display dependencies.
 */

namespace Daemonette.Daemon {

    [CCode (cname = "APP_VERSION")]
    private extern const string APP_VERSION;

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
