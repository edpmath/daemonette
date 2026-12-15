/* src/daemon/controller.vala
 * Owns configuration, process lifecycle, metrics, logs, and IPC events for
 * the per-user daemon. All methods run on the GLib main loop.
 */

namespace Daemonette.Daemon {

    public class DaemonController : Object {
        public signal void shutdown_completed ();

        public bool autostart_services { get; set; default = true; }

        public ServiceManager service_manager { get; private set; }
        public ProcessRunner process_runner { get; private set; }
        public ResourceMonitor resource_monitor { get; private set; }
        public Ipc.IpcServer server { get; private set; }
        public LogStore log_store { get; private set; }
        public string version { get; private set; }

        private Gee.HashMap<string, Ipc.ServiceRuntime> runtimes;
        private GLib.DateTime started_at;
        private bool signals_connected = false;
        private bool running = false;
        private bool shutting_down = false;

        public DaemonController (ServiceManager service_manager,
                                 ProcessRunner process_runner,
                                 ResourceMonitor resource_monitor,
                                 Ipc.IpcServer server,
                                 LogStore log_store,
                                 string version) {
            this.service_manager = service_manager;
            this.process_runner = process_runner;
            this.resource_monitor = resource_monitor;
            this.server = server;
            this.log_store = log_store;
            this.version = version;
            this.runtimes = new Gee.HashMap<string, Ipc.ServiceRuntime> ();
            this.started_at = new GLib.DateTime.now_local ();
        }

        public bool is_running () {
            return running;
        }

        /**
         * Applies the persisted container runtime choice (Docker, Podman, or
         * auto) and exports the rootless Podman socket when relevant.
         */
        public void apply_container_runtime_settings () {
            ContainerRuntime.configure (service_manager.settings.container_runtime);
            ContainerRuntime.export_default_socket_environment ();
        }

        public bool is_shutting_down () {
            return shutting_down;
        }

        public bool start () throws GLib.Error {
            if (running) {
                return true;
            }

            started_at = new GLib.DateTime.now_local ();
            if (!service_manager.load_from_json () && service_manager.has_config_file ()) {
                throw new Ipc.DaemonError.CONFIG_LOAD_FAILED (
                    "Could not load service configuration from " + service_manager.config_path);
            }

            I18n.get_instance ().set_language_mode (service_manager.settings.language);
            apply_container_runtime_settings ();
            load_persisted_logs ();
            connect_signals ();

            server.server_version = version;
            server.handler = new DaemonHandler (this);
            if (!server.start ()) {
                throw new Ipc.DaemonError.INTERNAL_ERROR ("Could not start the control socket server");
            }

            running = true;
            if (autostart_services) {
                start_autostart_services ();
            }
            publish_daemon_event ("started");
            GLib.message ("Daemonette daemon listening on %s", server.socket_path);
            return true;
        }

        public Ipc.ServiceRuntime runtime_for (string service_id) {
            var runtime = runtimes.get (service_id);
            if (runtime != null) {
                return runtime;
            }
            runtime = new Ipc.ServiceRuntime ();
            runtimes.set (service_id, runtime);
            return runtime;
        }

        public void forget_runtime (string service_id) {
            runtimes.unset (service_id);
        }

        public Json.Object build_snapshot (ServiceDefinition service, bool include_config = true) {
            return Ipc.DaemonJson.service_snapshot (service, runtime_for (service.id), include_config);
        }

        public Json.Object build_status (string? reason = null) {
            var status = new Json.Object ();
            status.set_string_member ("server", Ipc.SERVER_NAME);
            status.set_string_member ("version", version);
            status.set_string_member ("protocol", Ipc.PROTOCOL_VERSION);
            status.set_int_member ("pid", (int) Posix.getpid ());
            status.set_int_member ("uid", (int) Posix.getuid ());
            status.set_string_member ("socket", server.socket_path);
            status.set_string_member ("config_path", service_manager.config_path);
            status.set_string_member ("logs_dir", log_store.base_dir);
            status.set_string_member ("started_at", started_at.to_string ());

            int64 uptime = (new GLib.DateTime.now_local ()).difference (started_at) / GLib.TimeSpan.SECOND;
            status.set_int_member ("uptime_seconds", uptime > 0 ? uptime : 0);
            status.set_int_member ("clients", server.client_count);
            status.set_boolean_member ("shutting_down", shutting_down);
            status.set_boolean_member ("autostart_enabled", autostart_services);
            status.set_int_member ("stacks", service_manager.get_stacks ().size);

            var counts = new Json.Object ();
            int running_count = 0;
            int starting_count = 0;
            int stopping_count = 0;
            int failed_count = 0;
            int stopped_count = 0;

            foreach (var service in service_manager.services) {
                switch (service.status) {
                    case ServiceStatus.RUNNING:
                        running_count++;
                        break;
                    case ServiceStatus.STARTING:
                        starting_count++;
                        break;
                    case ServiceStatus.STOPPING:
                        stopping_count++;
                        break;
                    case ServiceStatus.FAILED:
                        failed_count++;
                        break;
                    case ServiceStatus.STOPPED:
                    default:
                        stopped_count++;
                        break;
                }
            }

            counts.set_int_member ("total", service_manager.services.size);
            counts.set_int_member ("running", running_count);
            counts.set_int_member ("starting", starting_count);
            counts.set_int_member ("stopping", stopping_count);
            counts.set_int_member ("failed", failed_count);
            counts.set_int_member ("stopped", stopped_count);
            status.set_member ("services", Ipc.DaemonJson.object_node (counts));

            if (reason != null) {
                status.set_string_member ("reason", reason);
            }
            return status;
        }

        public void publish_daemon_event (string reason) {
            server.publish (Ipc.Events.DAEMON, null, build_status (reason));
        }

        public void publish_service_event (ServiceDefinition service) {
            var params = new Json.Object ();
            params.set_string_member ("service_id", service.id);
            params.set_member ("service", Ipc.DaemonJson.object_node (build_snapshot (service, true)));
            server.publish (Ipc.Events.SERVICE, service.id, params);
        }

        public void publish_service_removed (string service_id) {
            var params = new Json.Object ();
            params.set_string_member ("service_id", service_id);
            params.set_boolean_member ("removed", true);
            server.publish (Ipc.Events.SERVICE, service_id, params);
        }

        public async void shutdown () {
            if (shutting_down) {
                return;
            }
            shutting_down = true;
            publish_daemon_event ("shutting_down");

            process_runner.stop_all ();
            for (int attempt = 0; attempt < 60 && any_service_running (); attempt++) {
                yield wait_ms (100);
            }

            resource_monitor.stop_monitoring ();
            log_store.close ();
            server.stop ();
            running = false;
            GLib.message ("Daemonette daemon stopped");
            shutdown_completed ();
        }

        private bool any_service_running () {
            foreach (var service in service_manager.services) {
                if (process_runner.is_running (service.id)) {
                    return true;
                }
            }
            return false;
        }

        private async void wait_ms (uint milliseconds) {
            GLib.Timeout.add (milliseconds, () => {
                wait_ms.callback ();
                return GLib.Source.REMOVE;
            });
            yield;
        }

        private void start_autostart_services () {
            foreach (var service in service_manager.services) {
                if (!service.autostart) {
                    continue;
                }
                if (process_runner.start_service (service, null)) {
                    GLib.message ("Autostarted service '%s'", service.name);
                    continue;
                }
                GLib.warning ("Could not autostart service '%s'", service.name);
            }
        }

        private void load_persisted_logs () {
            foreach (var service in service_manager.services) {
                load_service_logs (service);
            }
        }

        private void load_service_logs (ServiceDefinition service) {
            var buffer = process_runner.get_log_buffer (service.id);
            if (buffer.size () > 0) {
                return;
            }
            log_store.load_into (service, buffer, service_manager.settings.max_log_lines);
        }

        private void connect_signals () {
            if (signals_connected) {
                return;
            }
            signals_connected = true;

            process_runner.output_received.connect (on_output_received);
            process_runner.status_changed.connect (on_status_changed);
            process_runner.service_exited.connect (on_service_exited);
            resource_monitor.metrics_updated.connect (on_metrics_updated);

            service_manager.service_added.connect (on_service_added);
            service_manager.service_updated.connect (on_service_updated);
            service_manager.service_removed.connect (on_service_removed);
            service_manager.services_reloaded.connect (on_services_reloaded);

            server.client_connected.connect ((connection) => {
                publish_daemon_event ("client_connected");
            });
            server.client_disconnected.connect ((connection) => {
                publish_daemon_event ("client_disconnected");
            });
            server.shutdown_requested.connect (() => {
                shutdown.begin ();
            });
        }

        private void on_output_received (string service_id, string line, bool is_stderr) {
            var service = service_manager.get_service (service_id);
            string stack = service != null ? service.stack : "";
            var timestamp = new GLib.DateTime.now_local ();
            log_store.append (service_id, stack, line, is_stderr, timestamp);

            var params = new Json.Object ();
            params.set_string_member ("service_id", service_id);
            params.set_string_member ("timestamp", timestamp.to_string ());
            params.set_string_member ("text", line);
            params.set_boolean_member ("is_stderr", is_stderr);
            server.publish (Ipc.Events.LOG, service_id, params);
        }

        private void on_status_changed (string service_id, ServiceStatus new_status) {
            var service = service_manager.get_service (service_id);
            if (service == null) {
                return;
            }
            publish_service_event (service);
            publish_daemon_event ("service_status");
        }

        private void on_service_exited (string service_id, int exit_code, int term_signal, bool crashed) {
            var service = service_manager.get_service (service_id);
            if (service == null) {
                return;
            }

            var runtime = runtime_for (service_id);
            runtime.last_exit_code = exit_code;
            runtime.last_exit_at = new GLib.DateTime.now_local ();
            if (crashed && service.auto_restart) {
                runtime.restart_count++;
            }
            publish_service_event (service);
        }

        private void on_metrics_updated () {
            foreach (var service in service_manager.services) {
                if (service.status == ServiceStatus.RUNNING) {
                    publish_service_event (service);
                }
            }
        }

        private void on_service_added (ServiceDefinition service) {
            runtime_for (service.id);
            load_service_logs (service);
            publish_service_event (service);
            publish_daemon_event ("service_added");
        }

        private void on_service_updated (ServiceDefinition service) {
            runtime_for (service.id);
            publish_service_event (service);
            publish_daemon_event ("service_updated");
        }

        private void on_service_removed (string service_id) {
            forget_runtime (service_id);
            log_store.close_service (service_id);
            publish_service_removed (service_id);
            publish_daemon_event ("service_removed");
        }

        private void on_services_reloaded () {
            var active_ids = new Gee.HashSet<string> ();
            foreach (var service in service_manager.services) {
                active_ids.add (service.id);
                runtime_for (service.id);
                load_service_logs (service);
                publish_service_event (service);
            }

            var removed = new Gee.ArrayList<string> ();
            foreach (var service_id in runtimes.keys) {
                if (!active_ids.contains (service_id)) {
                    removed.add (service_id);
                }
            }
            foreach (var service_id in removed) {
                forget_runtime (service_id);
                log_store.close_service (service_id);
                publish_service_removed (service_id);
            }
            publish_daemon_event ("services_reloaded");
        }
    }
}
