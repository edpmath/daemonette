/* src/gui/daemon_bridge.vala
 * Client-side mirror of the daemon state for the GTK UI.
 *
 * The GUI never owns service processes or the configuration file: it keeps
 * ServiceDefinition objects built from daemon snapshots and sends every
 * mutation through the IPC client. Widgets keep working with the familiar
 * model API while the daemon remains the single source of truth.
 */

namespace Daemonette {

    public delegate void BridgeActionCallback (bool success, Json.Object? result);

    public class DaemonBridge : Object {
        public signal void services_reloaded ();
        public signal void service_added (ServiceDefinition service);
        public signal void service_updated (ServiceDefinition service);
        public signal void service_removed (string service_id);
        public signal void status_changed (string service_id, ServiceStatus status);
        public signal void service_failed (string service_id);
        public signal void service_recovered (string service_id);
        public signal void metrics_updated ();
        public signal void output_received (string service_id, string line, bool is_stderr);
        public signal void action_failed (string message);
        public signal void daemon_connected ();
        public signal void daemon_disconnected (string message);
        public signal void logs_loaded (string service_id);
        public signal void logs_cleared (string service_id);

        public Ipc.IpcClient client { get; private set; }
        public string client_version { get; private set; }
        public AppSettings settings { get; private set; }
        public Gee.ArrayList<ServiceDefinition> services { get; private set; }
        public string? last_action_error { get; private set; }

        private Gee.HashMap<string, ServiceDefinition> services_by_id;
        private Gee.HashMap<string, LogRingBuffer> log_buffers;
        private Gee.HashMap<string, string> config_signatures;
        private Gee.HashSet<string> loaded_logs;
        private bool subscriptions_ready = false;

        public DaemonBridge (string? socket_path = null, string client_version = "") {
            this.client_version = client_version;
            settings = new AppSettings ();
            services = new Gee.ArrayList<ServiceDefinition> ();
            services_by_id = new Gee.HashMap<string, ServiceDefinition> ();
            log_buffers = new Gee.HashMap<string, LogRingBuffer> ();
            config_signatures = new Gee.HashMap<string, string> ();
            loaded_logs = new Gee.HashSet<string> ();

            client = new Ipc.IpcClient (socket_path);
            client.auto_reconnect = true;
            client.connected.connect (on_connected);
            client.disconnected.connect (() => {
                daemon_disconnected ("Control socket closed");
            });
            client.connection_failed.connect ((message) => {
                daemon_disconnected (message);
            });
            client.event_received.connect (on_event);
            client.log_event.connect (on_log_event);
        }

        public void start () {
            client.start ();
        }

        /* -----------------------------------------------------------------
         * Connection and initial snapshot
         * ----------------------------------------------------------------- */

        private void on_connected () {
            // Announce the GUI before subscribing so the daemon can log the
            // client and validate the protocol version.
            client.handshake ("daemonette-gui", client_version, (node, error) => {
                if (error != null) {
                    action_failed ("Daemon handshake failed: " + error.message);
                }
                ensure_subscriptions ();
                refresh_all ();
                daemon_connected ();
            });
        }

        private void ensure_subscriptions () {
            if (subscriptions_ready) {
                // IpcClient re-sends its subscriptions after a reconnect.
                return;
            }

            // Mark optimistically so overlapping calls do not duplicate the
            // requests; a failure clears it so the next reconnect retries.
            subscriptions_ready = true;
            client.subscribe_events ({ Ipc.Events.SERVICE, Ipc.Events.DAEMON }, null,
                on_subscription_reply);
            client.subscribe_events ({ Ipc.Events.LOG }, null, on_subscription_reply);
        }

        private void on_subscription_reply (Json.Node? node, Ipc.RpcError? error) {
            if (error != null) {
                subscriptions_ready = false;
            }
        }

        public void refresh_all () {
            client.call (Ipc.Methods.SERVICES_LIST, null, (node, error) => {
                if (error != null) {
                    action_failed (error.message);
                    return;
                }
                apply_service_list_response (node);
            });

            client.call (Ipc.Methods.CONFIG_GET, null, (node, error) => {
                if (error != null || node == null) {
                    return;
                }
                var result = node.get_object ();
                var settings_object = get_object (result, "settings");
                if (settings_object == null) {
                    return;
                }
                try {
                    Daemonette.Ipc.DaemonJson.apply_settings (settings_object, settings);
                } catch (Daemonette.Ipc.DaemonError e) {
                    GLib.warning ("Invalid daemon settings: %s", e.message);
                }
                I18n.get_instance ().set_language_mode (settings.language);
                ContainerRuntime.configure (settings.container_runtime);
                ContainerRuntime.export_default_socket_environment ();
            });
        }

        private void apply_service_list_response(Json.Node? node) {
            if (node == null || node.get_node_type () != Json.NodeType.OBJECT) {
                return;
            }
            var result = node.get_object ();
            var array = get_array (result, "services");
            if (array == null) {
                return;
            }

            var seen = new Gee.HashSet<string> ();
            foreach (var element in array.get_elements ()) {
                if (element == null || element.get_node_type () != Json.NodeType.OBJECT) {
                    continue;
                }
                var snapshot = element.get_object ();
                string id = get_string (snapshot, "id", "");
                if (id == "") {
                    continue;
                }
                seen.add (id);
                ingest_snapshot (snapshot, false);
            }

            var removed = new Gee.ArrayList<string> ();
            foreach (var id in services_by_id.keys) {
                if (!seen.contains (id)) {
                    removed.add (id);
                }
            }
            foreach (var id in removed) {
                drop_service (id);
            }

            services_reloaded ();
            metrics_updated ();
        }

        /**
         * Feeds one daemon event into the model, exactly as the IPC client
         * would. Public so tests and future transports can drive the bridge
         * without a socket.
         */
        public void ingest_event (string event_name, Json.Object event_params) {
            on_event (event_name, event_params);
        }

        /**
         * Feeds one log event into the model. Public for the same reason as
         * ingest_event ().
         */
        public void ingest_log (string service_id, string text, bool is_stderr,
                                string timestamp) {
            on_log_event (service_id, text, is_stderr, timestamp);
        }

        private void on_event (string event_name, Json.Object event_params) {
            if (event_name == Ipc.Events.SERVICE) {
                handle_service_event (event_params);
                return;
            }
            if (event_name == Ipc.Events.DAEMON) {
                return;
            }
        }

        private void handle_service_event (Json.Object event_params) {
            string service_id = get_string (event_params, "service_id", "");
            if (service_id == "") {
                return;
            }
            if (get_bool (event_params, "removed", false)) {
                drop_service (service_id);
                return;
            }

            var snapshot = get_object (event_params, "service");
            if (snapshot == null) {
                return;
            }
            ingest_snapshot (snapshot, true);
        }

        private void drop_service (string service_id) {
            var service = services_by_id.get (service_id);
            if (service == null) {
                return;
            }
            services_by_id.unset (service_id);
            services.remove (service);
            log_buffers.unset (service_id);
            config_signatures.unset (service_id);
            loaded_logs.remove (service_id);
            service_removed (service_id);
        }

        /* -----------------------------------------------------------------
         * Snapshot ingestion
         * ----------------------------------------------------------------- */

        /**
         * Applies one ServiceSnapshot. Public so tests and future clients can
         * seed the model without a daemon connection.
         */
        public void ingest_snapshot (Json.Object snapshot, bool announce) {
            string id = get_string (snapshot, "id", "");
            if (id == "") {
                return;
            }

            bool is_new = !services_by_id.has_key (id);
            var service = services_by_id.get (id);
            if (service == null) {
                service = new ServiceDefinition (id, "", "", "");
                services_by_id.set (id, service);
                services.add (service);
            }

            var previous_status = service.status;
            bool config_changed = apply_snapshot (service, snapshot);

            metrics_updated ();
            if (!announce) {
                return;
            }
            if (is_new) {
                service_added (service);
                return;
            }
            if (previous_status == service.status && !config_changed) {
                return;
            }
            if (previous_status != service.status) {
                status_changed (id, service.status);
                if (service.status == ServiceStatus.FAILED) {
                    service_failed (id);
                } else if (previous_status == ServiceStatus.FAILED &&
                           service.status == ServiceStatus.RUNNING) {
                    service_recovered (id);
                }
            }
            service_updated (service);
        }

        /**
         * Returns true when the service configuration changed, so callers can
         * tell a metrics-only refresh from a real model update.
         */
        private bool apply_snapshot (ServiceDefinition service, Json.Object snapshot) {
            bool config_changed = false;
            var config = get_object (snapshot, "config");
            if (config != null) {
                string signature = Ipc.JsonRpc.serialize (Ipc.JsonRpc.object_to_node (config));
                string? previous = config_signatures.get (service.id);
                config_changed = (previous != signature);
                config_signatures.set (service.id, signature);

                try {
                    Daemonette.Ipc.DaemonJson.apply_service_config (config, service, true);
                } catch (Daemonette.Ipc.DaemonError e) {
                    GLib.warning ("Invalid service snapshot for %s: %s", service.id, e.message);
                }
            }

            service.status = parse_status (get_string (snapshot, "status", "stopped"));
            service.active_variant_id = nullable_string (snapshot, "active_variant_id");

            service.metrics.reset ();
            var runtime = get_object (snapshot, "runtime");
            if (runtime != null) {
                apply_runtime (service, runtime);
            }
            apply_docker (service, get_object (snapshot, "docker"));
            return config_changed;
        }

        private void apply_runtime (ServiceDefinition service, Json.Object runtime) {
            var pid = nullable_int (runtime, "pid");
            if (pid != null) {
                service.metrics.pid = (int) int64_value (pid);
            }
            var pgid = nullable_int (runtime, "pgid");
            if (pgid != null) {
                service.metrics.pgid = (int) int64_value (pgid);
            }
            var cpu = nullable_double (runtime, "cpu_percent");
            if (cpu != null) {
                service.metrics.cpu_percent = double_value (cpu);
            }
            var memory = nullable_int (runtime, "memory_rss_bytes");
            if (memory != null) {
                service.metrics.memory_rss_bytes = (uint64) int64_value (memory);
            }

            string started_at = get_string (runtime, "started_at", "");
            if (started_at != "") {
                service.metrics.started_at = parse_timestamp (started_at);
                return;
            }

            var uptime = nullable_int (runtime, "uptime_seconds");
            if (uptime == null) {
                return;
            }
            int64 seconds = int64_value (uptime);
            if (seconds <= 0) {
                return;
            }
            service.metrics.started_at = new GLib.DateTime.now_local ().add (-(seconds * GLib.TimeSpan.SECOND));
        }

        private void apply_docker (ServiceDefinition service, Json.Object? docker) {
            service.docker_containers.clear ();
            if (docker == null) {
                return;
            }
            var containers = get_array (docker, "containers");
            if (containers == null) {
                return;
            }

            foreach (var element in containers.get_elements ()) {
                if (element == null || element.get_node_type () != Json.NodeType.OBJECT) {
                    continue;
                }
                var object = element.get_object ();
                var info = new DockerContainerInfo (
                    get_string (object, "id", ""),
                    get_string (object, "name", ""),
                    get_string (object, "service_name", ""),
                    get_string (object, "image", ""),
                    get_string (object, "state", ""),
                    get_string (object, "status", ""),
                    get_string (object, "health", ""),
                    get_string (object, "ports", ""),
                    (int) get_int (object, "exit_code", 0)
                );
                info.memory_bytes = (uint64) get_int (object, "memory_bytes", 0);
                info.cpu_percent = get_double (object, "cpu_percent", 0.0);
                service.docker_containers.add (info);
            }
        }

        private static ServiceStatus parse_status (string value) {
            switch (value) {
                case "starting":
                    return ServiceStatus.STARTING;
                case "running":
                    return ServiceStatus.RUNNING;
                case "stopping":
                    return ServiceStatus.STOPPING;
                case "failed":
                    return ServiceStatus.FAILED;
                default:
                    return ServiceStatus.STOPPED;
            }
        }

        /* -----------------------------------------------------------------
         * Model queries (the same surface the widgets used from ServiceManager)
         * ----------------------------------------------------------------- */

        public ServiceDefinition? get_service (string service_id) {
            return services_by_id.get (service_id);
        }

        public Gee.ArrayList<string> get_stacks () {
            var set = new Gee.TreeSet<string> ();
            foreach (var service in services) {
                if (service.stack != null && service.stack.strip () != "") {
                    set.add (service.stack.strip ());
                }
            }
            var list = new Gee.ArrayList<string> ();
            foreach (var name in set) {
                list.add (name);
            }
            return list;
        }

        public Gee.ArrayList<ServiceDefinition> get_services_by_stack (string stack_name) {
            var result = new Gee.ArrayList<ServiceDefinition> ();
            string trimmed = stack_name.strip ();
            foreach (var service in services) {
                if (service.stack != null && service.stack.strip () == trimmed) {
                    result.add (service);
                }
            }
            return result;
        }

        public Gee.ArrayList<ServiceDefinition> get_ungrouped_services () {
            var result = new Gee.ArrayList<ServiceDefinition> ();
            foreach (var service in services) {
                if (service.stack == null || service.stack.strip () == "") {
                    result.add (service);
                }
            }
            return result;
        }

        /* -----------------------------------------------------------------
         * Lifecycle actions
         * ----------------------------------------------------------------- */

        public void start_service (ServiceDefinition service, string? variant_id = null) {
            var params = service_params (service.id);
            if (variant_id != null) {
                params.set_string_member ("variant_id", variant_id);
            }
            send_action (Ipc.Methods.SERVICES_START, params);
        }

        public void stop_service (string service_id) {
            send_action (Ipc.Methods.SERVICES_STOP, service_params (service_id));
        }

        public void restart_service (ServiceDefinition service, string? variant_id = null) {
            var params = service_params (service.id);
            if (variant_id != null) {
                params.set_string_member ("variant_id", variant_id);
            }
            send_action (Ipc.Methods.SERVICES_RESTART, params);
        }

        public void start_stack (string stack) {
            send_action (Ipc.Methods.SERVICES_STACK_START, stack_params (stack));
        }

        public void stop_stack (string stack) {
            send_action (Ipc.Methods.SERVICES_STACK_STOP, stack_params (stack));
        }

        public void restart_stack (string stack) {
            stop_stack (stack);
            start_stack (stack);
        }

        public void stop_all () {
            foreach (var service in services) {
                if (service.status != ServiceStatus.RUNNING && service.status != ServiceStatus.STARTING) {
                    continue;
                }
                stop_service (service.id);
            }
        }

        /* -----------------------------------------------------------------
         * Configuration mutations (used by the editor dialog)
         * ----------------------------------------------------------------- */

        public void add_service (ServiceDefinition service, BridgeActionCallback? callback = null) {
            var params = new Json.Object ();
            params.set_member ("service", Ipc.JsonRpc.object_to_node (Daemonette.Ipc.DaemonJson.service_config (service)));
            send_action (Ipc.Methods.SERVICES_ADD, params, callback);
        }

        public void update_service (ServiceDefinition service, BridgeActionCallback? callback = null) {
            var params = new Json.Object ();
            params.set_member ("service", Ipc.JsonRpc.object_to_node (Daemonette.Ipc.DaemonJson.service_config (service)));
            send_action (Ipc.Methods.SERVICES_UPDATE, params, callback);
        }

        public void delete_service (string service_id, BridgeActionCallback? callback = null) {
            send_action (Ipc.Methods.SERVICES_REMOVE, service_params (service_id), callback);
        }

        public void duplicate_service (string service_id, BridgeActionCallback? callback = null) {
            send_action (Ipc.Methods.SERVICES_DUPLICATE, service_params (service_id), callback);
        }

        private void send_action (string method, Json.Object? params,
                                  BridgeActionCallback? callback = null) {
            client.call (method, params, (node, error) => {
                if (error != null) {
                    last_action_error = error.message;
                    action_failed (error.message);
                    invoke_action_callback (callback, false, null);
                    return;
                }

                last_action_error = null;
                Json.Object? result = null;
                if (node != null && node.get_node_type () == Json.NodeType.OBJECT) {
                    result = node.get_object ();
                }
                invoke_action_callback (callback, true, result);
            });
        }

        private static void invoke_action_callback (BridgeActionCallback? callback,
                                                    bool success, Json.Object? result) {
            if (callback != null) {
                callback (success, result);
            }
        }

        private static Json.Object service_params (string service_id) {
            var params = new Json.Object ();
            params.set_string_member ("id", service_id);
            return params;
        }

        private static Json.Object stack_params (string stack) {
            var params = new Json.Object ();
            params.set_string_member ("stack", stack);
            return params;
        }

        /* -----------------------------------------------------------------
         * Logs
         * ----------------------------------------------------------------- */

        public LogRingBuffer get_log_buffer (string service_id) {
            var buffer = log_buffers.get (service_id);
            if (buffer != null) {
                return buffer;
            }

            int max_lines = settings.max_log_lines > 50 ? settings.max_log_lines : 2000;
            buffer = new LogRingBuffer (max_lines);
            log_buffers.set (service_id, buffer);
            return buffer;
        }

        /**
         * Loads the daemon's persisted tail into the local buffer once per
         * service. Live events keep appending afterwards.
         */
        public void ensure_logs_loaded (string service_id) {
            if (loaded_logs.contains (service_id)) {
                return;
            }
            loaded_logs.add (service_id);

            var params = new Json.Object ();
            params.set_string_member ("id", service_id);
            params.set_int_member ("limit", 0);
            client.call (Ipc.Methods.SERVICES_LOGS, params, (node, error) => {
                if (error != null || node == null) {
                    loaded_logs.remove (service_id);
                    return;
                }
                var result = node.get_object ();
                var lines = get_array (result, "lines");
                var buffer = get_log_buffer (service_id);
                if (lines != null) {
                    foreach (var element in lines.get_elements ()) {
                        append_log_json (buffer, element);
                    }
                }
                logs_loaded (service_id);
            });
        }

        public void clear_logs (string service_id) {
            get_log_buffer (service_id).clear ();
            loaded_logs.add (service_id);
            send_action (Ipc.Methods.SERVICES_LOGS_CLEAR, service_params (service_id));
            logs_cleared (service_id);
        }

        private void on_log_event (string service_id, string text, bool is_stderr,
                                   string timestamp) {
            var buffer = get_log_buffer (service_id);
            buffer.append_entry (new LogEntry (text, is_stderr,
                parse_timestamp (timestamp) ?? new GLib.DateTime.now_local ()));
            output_received (service_id, text, is_stderr);
        }

        private void append_log_json (LogRingBuffer buffer, Json.Node? element) {
            if (element == null || element.get_node_type () != Json.NodeType.OBJECT) {
                return;
            }
            var line = element.get_object ();
            buffer.append_entry (new LogEntry (
                get_string (line, "text", ""),
                get_bool (line, "is_stderr", false),
                parse_timestamp (get_string (line, "timestamp", ""))
                    ?? new GLib.DateTime.now_local ()));
        }

        /* -----------------------------------------------------------------
         * Settings and GUI autostart
         * ----------------------------------------------------------------- */

        public void set_language (string mode) {
            settings.language = mode;
            I18n.get_instance ().set_language_mode (mode);

            var language = new Json.Object ();
            language.set_string_member ("language", mode);
            var params = new Json.Object ();
            params.set_member ("settings", Ipc.JsonRpc.object_to_node (language));
            send_action (Ipc.Methods.CONFIG_SET, params);
        }

        public void set_notifications (bool enabled) {
            settings.enable_notifications = enabled;

            var notifications = new Json.Object ();
            notifications.set_boolean_member ("enable_notifications", enabled);
            var params = new Json.Object ();
            params.set_member ("settings", Ipc.JsonRpc.object_to_node (notifications));
            send_action (Ipc.Methods.CONFIG_SET, params);
        }

        public void set_container_runtime (string mode) {
            settings.container_runtime = mode;
            ContainerRuntime.configure (mode);
            ContainerRuntime.export_default_socket_environment ();

            var runtime = new Json.Object ();
            runtime.set_string_member ("container_runtime", mode);
            var params = new Json.Object ();
            params.set_member ("settings", Ipc.JsonRpc.object_to_node (runtime));
            send_action (Ipc.Methods.CONFIG_SET, params);
        }

        public string autostart_desktop_path () {
            return GLib.Path.build_filename (GLib.Environment.get_user_config_dir (),
                "autostart", "io.github.edpmath.Daemonette.desktop");
        }

        public bool is_autostart_configured () {
            return GLib.FileUtils.test (autostart_desktop_path (), GLib.FileTest.EXISTS);
        }

        public bool set_autostart_configured (bool enable) {
            settings.autostart_on_login = enable;
            persist_autostart_setting (enable);

            if (!enable) {
                return remove_autostart_file ();
            }
            return write_autostart_file ();
        }

        private void persist_autostart_setting (bool enabled) {
            var autostart = new Json.Object ();
            autostart.set_boolean_member ("autostart_on_login", enabled);
            var params = new Json.Object ();
            params.set_member ("settings", Ipc.JsonRpc.object_to_node (autostart));
            send_action (Ipc.Methods.CONFIG_SET, params);
        }

        private bool remove_autostart_file () {
            string path = autostart_desktop_path ();
            if (!GLib.FileUtils.test (path, GLib.FileTest.EXISTS)) {
                return true;
            }
            return GLib.FileUtils.unlink (path) == 0;
        }

        private bool write_autostart_file () {
            string path = autostart_desktop_path ();
            string directory = GLib.Path.get_dirname (path);
            if (GLib.DirUtils.create_with_parents (directory, 0755) != 0 &&
                !GLib.FileUtils.test (directory, GLib.FileTest.IS_DIR)) {
                GLib.warning ("Could not create autostart directory %s", directory);
                return false;
            }

            string content = """[Desktop Entry]
Type=Application
Name=Daemonette
Comment=Background service manager for local development
Exec=daemonette
Icon=daemonette
Terminal=false
Categories=Development;Utility;
X-GNOME-Autostart-enabled=true
""";
            try {
                GLib.FileUtils.set_contents (path, content);
                return true;
            } catch (GLib.FileError e) {
                GLib.warning ("Could not write autostart file at %s: %s", path, e.message);
                return false;
            }
        }

        /* -----------------------------------------------------------------
         * JSON helpers
         * ----------------------------------------------------------------- */

        /**
         * Parses an ISO-8601 timestamp. Returns null for empty or malformed
         * values; callers decide on a fallback.
         */
        private static GLib.DateTime? parse_timestamp (string timestamp) {
            if (timestamp.strip () == "") {
                return null;
            }
            return new GLib.DateTime.from_iso8601 (timestamp, new GLib.TimeZone.local ());
        }

        private static int64 int64_value (int64? value) {
            if (value == null) {
                return 0;
            }
            int64 actual = value;
            return actual;
        }

        private static double double_value (double? value) {
            if (value == null) {
                return 0.0;
            }
            double actual = value;
            return actual;
        }

        private static Json.Object? get_object (Json.Object object, string member) {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.OBJECT) {
                return null;
            }
            return node.get_object ();
        }

        private static Json.Array? get_array (Json.Object object, string member) {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.ARRAY) {
                return null;
            }
            return node.get_array ();
        }

        private static string get_string (Json.Object object, string member,
                                          string fallback = "") {
            var node = object.get_member (member);
            if (node == null || node.get_node_type() != Json.NodeType.VALUE) {
                return fallback;
            }
            if (node.get_value_type () != typeof (string)) {
                return fallback;
            }
            return node.get_string ();
        }

        private static string? nullable_string (Json.Object object, string member) {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) {
                return null;
            }
            if (node.get_value_type () != typeof (string)) {
                return null;
            }
            return node.get_string ();
        }

        private static bool get_bool (Json.Object object, string member,
                                      bool fallback = false) {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) {
                return fallback;
            }
            if (node.get_value_type () != typeof (bool)) {
                return fallback;
            }
            return node.get_boolean ();
        }

        private static int64 get_int (Json.Object object, string member,
                                      int64 fallback = 0) {
            var value = nullable_int (object, member);
            if (value == null) {
                return fallback;
            }
            return int64_value (value);
        }

        private static int64? nullable_int (Json.Object object, string member) {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE) {
                return null;
            }
            if (!node.get_value_type ().is_a (typeof (int64))) {
                return null;
            }
            return node.get_int ();
        }

        private static double get_double (Json.Object object, string member,
                                          double fallback = 0.0) {
            var value = nullable_double (object, member);
            if (value == null) {
                return fallback;
            }
            return double_value (value);
        }

        private static double? nullable_double (Json.Object object, string member) {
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
    }
}
