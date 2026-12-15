/* src/gui/main.vala
 * Main Daemonette application (Gtk.Application) and GUI entry point.
 */

namespace Daemonette {

    public class DaemonetteApp : Gtk.Application {
        private DaemonBridge bridge;
        private TrayIndicator tray_indicator;
        private LogViewerWindow? log_window = null;
        private bool daemon_start_attempted = false;

        public DaemonetteApp () {
            Object (
                application_id: "io.github.edpmath.Daemonette",
                flags: GLib.ApplicationFlags.FLAGS_NONE
            );
        }

        protected override void activate () {
            // Keep the application running in the background even if no windows are open
            hold ();

            bridge = new DaemonBridge (null, APP_VERSION);
            bridge.daemon_disconnected.connect (on_daemon_disconnected);
            bridge.action_failed.connect (on_action_failed);

            tray_indicator = new TrayIndicator (bridge);
            connect_tray_requests ();

            bridge.start ();
            stdout.printf ("Daemonette started in system tray (daemon client).\n");
        }

        private void connect_tray_requests () {
            tray_indicator.request_new_service.connect (() => {
                var dialog = new ServiceEditorDialog (null, bridge, null);
                dialog.show ();
            });

            tray_indicator.request_edit_service.connect ((service_id) => {
                var dialog = new ServiceEditorDialog (null, bridge, service_id);
                dialog.show ();
            });

            tray_indicator.request_open_logs.connect ((service_id) => {
                show_log_viewer (service_id, null);
            });

            tray_indicator.request_open_container_logs.connect ((service_id, container_name) => {
                show_log_viewer (service_id, container_name);
            });

            // Closing the UI leaves the daemon and its services running.
            tray_indicator.request_quit.connect (() => {
                release ();
                this.quit ();
            });
        }

        private void on_daemon_disconnected (string message) {
            if (daemon_start_attempted) {
                return;
            }
            daemon_start_attempted = true;
            GLib.warning ("Daemonette daemon unavailable: %s", message);
            start_daemon ();
        }

        private void on_action_failed (string message) {
            GLib.warning ("Daemonette request failed: %s", message);
        }

        /**
         * Starts the per-user daemon: the systemd user unit when available,
         * otherwise the daemon binary shipped next to this executable.
         */
        private void start_daemon () {
            int wait_status = 0;
            try {
                GLib.Process.spawn_command_line_sync (
                    "systemctl --user start daemonette.service",
                    null, null, out wait_status);
                if (GLib.Process.if_exited (wait_status) &&
                    GLib.Process.exit_status (wait_status) == 0) {
                    return;
                }
            } catch (GLib.SpawnError e) {
                GLib.warning ("Could not run systemctl: %s", e.message);
            }

            spawn_daemon_fallback ();
        }

        private void spawn_daemon_fallback () {
            string daemon_binary = GLib.Path.build_filename (
                executable_directory (), "daemonette-daemon");
            if (!GLib.FileUtils.test (daemon_binary, GLib.FileTest.IS_EXECUTABLE)) {
                GLib.warning ("Could not find daemonette-daemon at %s", daemon_binary);
                return;
            }

            try {
                GLib.Process.spawn_command_line_async (GLib.Shell.quote (daemon_binary));
            } catch (GLib.SpawnError e) {
                GLib.warning ("Could not start daemonette-daemon: %s", e.message);
            }
        }

        private static string executable_directory () {
            try {
                string target = GLib.FileUtils.read_link ("/proc/self/exe");
                return GLib.Path.get_dirname (target);
            } catch (GLib.Error e) {
                return GLib.Environment.get_current_dir ();
            }
        }

        private void show_log_viewer (string? service_id, string? container_name = null) {
            if (log_window != null) {
                present_existing_log_viewer (service_id, container_name);
                return;
            }

            create_and_show_log_viewer (service_id, container_name);
        }

        private void present_existing_log_viewer (string? service_id, string? container_name = null) {
            if (service_id != null) {
                log_window.select_service (service_id, container_name);
            }
            log_window.present ();
        }

        private void create_and_show_log_viewer (string? service_id, string? container_name = null) {
            log_window = new LogViewerWindow (bridge, service_id, container_name);
            add_window (log_window);
            log_window.window_closed.connect (() => {
                log_window = null;
            });
            log_window.show_all ();
        }
    }

    /* Version injected as a C macro from meson.build (c_args: -DAPP_VERSION) */
    [CCode (cname = "APP_VERSION")]
    private extern const string APP_VERSION;

    public static int main (string[] args) {
        if ("--version" in args) {
            stdout.printf ("Daemonette %s\n", APP_VERSION);
            return 0;
        }

        if ("--test" in args) {
            stdout.printf ("Daemonette selftest OK\n");
            return 0;
        }

        var app = new DaemonetteApp ();
        return app.run (args);
    }
}
