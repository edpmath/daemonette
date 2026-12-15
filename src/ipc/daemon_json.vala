/* src/ipc/daemon_json.vala
 * JSON-RPC payloads, error domain, and validation shared by the daemon and
 * its clients (GUI, CLI). It never depends on GTK.
 */

namespace Daemonette.Ipc {

    /**
     * Application errors raised by the daemon. Every code maps to its
     * Ipc.ErrorCode counterpart, which is the documented wire contract.
     */
    public errordomain DaemonError {
        INVALID_PARAMS = Daemonette.Ipc.ErrorCode.INVALID_PARAMS,
        INTERNAL_ERROR = Daemonette.Ipc.ErrorCode.INTERNAL_ERROR,
        SERVICE_NOT_FOUND = Daemonette.Ipc.ErrorCode.SERVICE_NOT_FOUND,
        SERVICE_NOT_RUNNING = Daemonette.Ipc.ErrorCode.SERVICE_NOT_RUNNING,
        SERVICE_ALREADY_RUNNING = Daemonette.Ipc.ErrorCode.SERVICE_ALREADY_RUNNING,
        INVALID_SERVICE = Daemonette.Ipc.ErrorCode.INVALID_SERVICE,
        STACK_NOT_FOUND = Daemonette.Ipc.ErrorCode.STACK_NOT_FOUND,
        START_FAILED = Daemonette.Ipc.ErrorCode.START_FAILED,
        INVALID_SETTINGS = Daemonette.Ipc.ErrorCode.INVALID_SETTINGS,
        CONFIG_LOAD_FAILED = Daemonette.Ipc.ErrorCode.CONFIG_LOAD_FAILED,
        CONFIG_SAVE_FAILED = Daemonette.Ipc.ErrorCode.CONFIG_SAVE_FAILED,
        SERVICE_ALREADY_EXISTS = Daemonette.Ipc.ErrorCode.SERVICE_ALREADY_EXISTS
    }

    /**
     * Runtime-only state owned by the daemon. It is deliberately kept out of
     * ServiceDefinition so it is never serialized into services.json.
     */
    public class ServiceRuntime : Object {
        public int last_exit_code { get; set; default = 0; }
        public GLib.DateTime? last_exit_at { get; set; default = null; }
        public int restart_count { get; set; default = 0; }
    }

    public class DaemonJson : Object {

        /* -----------------------------------------------------------------
         * Service snapshots
         * ----------------------------------------------------------------- */

        public static Json.Object service_snapshot (ServiceDefinition service,
                                                    ServiceRuntime runtime,
                                                    bool include_config) {
            var snapshot = new Json.Object ();
            snapshot.set_string_member ("id", service.id);
            snapshot.set_string_member ("name", service.name);
            snapshot.set_string_member ("stack", service.stack ?? "");
            snapshot.set_string_member ("service_type", service.service_type.to_string_id ());
            snapshot.set_string_member ("status", service.status.to_string_id ());
            snapshot.set_string_member ("url", service.url ?? "");

            if (service.active_variant_id != null) {
                snapshot.set_string_member ("active_variant_id", service.active_variant_id);
            } else {
                snapshot.set_null_member ("active_variant_id");
            }

            if (include_config) {
                snapshot.set_member ("config", object_node (service_config (service)));
            }

            snapshot.set_member ("runtime", object_node (runtime_object (service, runtime)));
            snapshot.set_member ("docker", object_node (docker_object (service)));
            return snapshot;
        }

        public static Json.Object service_config (ServiceDefinition service) {
            var config = new Json.Object ();
            config.set_string_member ("id", service.id);
            config.set_string_member ("name", service.name);
            config.set_string_member ("stack", service.stack ?? "");
            config.set_string_member ("service_type", service.service_type.to_string_id ());
            config.set_string_member ("working_directory", service.working_directory ?? "");
            config.set_string_member ("command", service.command ?? "");
            config.set_string_member ("url", service.url ?? "");
            config.set_string_member ("compose_file", service.compose_file ?? "");
            config.set_string_member ("compose_service", service.compose_service ?? "");
            config.set_string_member ("container_name", service.container_name ?? "");
            config.set_boolean_member ("use_shell", service.use_shell);
            config.set_boolean_member ("load_dotenv", service.load_dotenv);
            config.set_boolean_member ("auto_restart", service.auto_restart);
            config.set_boolean_member ("autostart", service.autostart);

            var environment = new Json.Object ();
            foreach (var entry in service.environment.entries) {
                environment.set_string_member (entry.key, entry.value);
            }
            config.set_member ("environment", object_node (environment));

            var variants = new Json.Array ();
            foreach (var variant in service.variants) {
                variants.add_element (object_node (variant_object (variant)));
            }
            config.set_array_member ("variants", variants);
            return config;
        }

        private static Json.Object variant_object (ServiceVariant variant) {
            var object = new Json.Object ();
            object.set_string_member ("id", variant.id);
            object.set_string_member ("name", variant.name);
            object.set_string_member ("command", variant.command ?? "");
            object.set_string_member ("url", variant.url ?? "");
            object.set_string_member ("icon", variant.icon ?? "");
            object.set_boolean_member ("use_shell", variant.use_shell);

            var environment = new Json.Object ();
            foreach (var entry in variant.environment.entries) {
                environment.set_string_member (entry.key, entry.value);
            }
            object.set_member ("environment", object_node (environment));
            return object;
        }

        private static Json.Object runtime_object (ServiceDefinition service, ServiceRuntime runtime) {
            var object = new Json.Object ();
            var metrics = service.metrics;

            bool running = service.status == ServiceStatus.RUNNING;
            if (metrics.pid > 0) {
                object.set_int_member ("pid", metrics.pid);
            } else {
                object.set_null_member ("pid");
            }
            if (metrics.pgid > 0) {
                object.set_int_member ("pgid", metrics.pgid);
            } else {
                object.set_null_member ("pgid");
            }

            if (metrics.started_at != null) {
                object.set_string_member ("started_at", metrics.started_at.to_string ());
            } else {
                object.set_null_member ("started_at");
            }

            int64? uptime = null;
            if (metrics.started_at != null) {
                int64 seconds = (new GLib.DateTime.now_local ()).difference (metrics.started_at) / GLib.TimeSpan.SECOND;
                uptime = seconds > 0 ? seconds : 0;
            }
            set_nullable_int64_member (object, "uptime_seconds", uptime);
            if (running) {
                object.set_double_member ("cpu_percent", metrics.cpu_percent);
                object.set_int_member ("memory_rss_bytes", (int64) metrics.memory_rss_bytes);
            } else {
                object.set_null_member ("cpu_percent");
                object.set_null_member ("memory_rss_bytes");
            }

            if (runtime != null && runtime.last_exit_at != null) {
                object.set_int_member ("last_exit_code", runtime.last_exit_code);
            } else {
                object.set_null_member ("last_exit_code");
            }
            if (runtime != null && runtime.last_exit_at != null) {
                object.set_string_member ("last_exit_at", runtime.last_exit_at.to_string ());
            } else {
                object.set_null_member ("last_exit_at");
            }
            object.set_int_member ("restart_count", runtime != null ? runtime.restart_count : 0);
            return object;
        }

        private static Json.Object docker_object (ServiceDefinition service) {
            var object = new Json.Object ();
            var containers = new Json.Array ();
            foreach (var container in service.docker_containers) {
                var item = new Json.Object ();
                item.set_string_member ("id", container.id ?? "");
                item.set_string_member ("name", container.name ?? "");
                item.set_string_member ("service_name", container.service_name ?? "");
                item.set_string_member ("image", container.image ?? "");
                item.set_string_member ("state", container.state ?? "");
                item.set_string_member ("status", container.status_text ?? "");
                item.set_string_member ("health", container.health ?? "");
                item.set_string_member ("ports", container.ports ?? "");
                item.set_int_member ("exit_code", container.exit_code);
                item.set_int_member ("memory_bytes", (int64) container.memory_bytes);
                item.set_double_member ("cpu_percent", container.cpu_percent);
                containers.add_element (object_node (item));
            }
            object.set_array_member ("containers", containers);
            return object;
        }

        /* -----------------------------------------------------------------
         * Service configuration parsing (services.add / services.update)
         * ----------------------------------------------------------------- */

        public static void apply_service_config (Json.Object object, ServiceDefinition service,
                                                 bool is_new) throws DaemonError {
            apply_identity_config (object, service, is_new);
            apply_process_config (object, service);
            apply_container_config (object, service);
            apply_flags_config (object, service);

            if (object.has_member ("environment")) {
                apply_environment (object, service);
            }
            if (object.has_member ("variants")) {
                apply_variants (object, service);
            }
        }

        private static void apply_identity_config (Json.Object object, ServiceDefinition service,
                                                   bool is_new) throws DaemonError {
            if (object.has_member ("id")) {
                apply_service_id (object, service, is_new);
            }
            if (object.has_member ("name")) {
                service.name = require_string (object, "name");
            }
            if (object.has_member ("stack")) {
                service.stack = optional_string (object, "stack") ?? "";
            }
            if (object.has_member ("service_type")) {
                apply_service_type (object, service);
            }
        }

        private static void apply_service_id (Json.Object object, ServiceDefinition service,
                                              bool is_new) throws DaemonError {
            string id = require_string (object, "id");
            if (!is_new && service.id != id) {
                throw new DaemonError.INVALID_SERVICE ("Service id cannot be changed");
            }
            service.id = id.strip ();
        }

        private static void apply_service_type (Json.Object object, ServiceDefinition service) throws DaemonError {
            string raw_type = require_string (object, "service_type");
            ServiceType parsed;
            if (!ServiceType.try_parse (raw_type, out parsed)) {
                throw new DaemonError.INVALID_SERVICE (
                    "service_type must be process, docker, or compose");
            }
            service.service_type = parsed;
        }

        private static void apply_process_config (Json.Object object, ServiceDefinition service) throws DaemonError {
            if (object.has_member ("working_directory")) {
                service.working_directory = optional_string (object, "working_directory") ?? "";
            }
            if (object.has_member ("command")) {
                service.command = optional_string (object, "command") ?? "";
            }
            if (object.has_member ("url")) {
                service.url = optional_string (object, "url") ?? "";
            }
        }

        private static void apply_container_config (Json.Object object, ServiceDefinition service) throws DaemonError {
            if (object.has_member ("compose_file")) {
                service.compose_file = optional_string (object, "compose_file") ?? "";
            }
            if (object.has_member ("compose_service")) {
                service.compose_service = optional_string (object, "compose_service") ?? "";
            }
            if (object.has_member ("container_name")) {
                service.container_name = optional_string (object, "container_name") ?? "";
            }
        }

        private static void apply_flags_config (Json.Object object, ServiceDefinition service) throws DaemonError {
            if (object.has_member ("use_shell")) {
                service.use_shell = optional_bool (object, "use_shell");
            }
            if (object.has_member ("load_dotenv")) {
                service.load_dotenv = optional_bool (object, "load_dotenv");
            }
            if (object.has_member ("auto_restart")) {
                service.auto_restart = optional_bool (object, "auto_restart");
            }
            if (object.has_member ("autostart")) {
                service.autostart = optional_bool (object, "autostart");
            }
        }

        private static void apply_environment (Json.Object object, ServiceDefinition service) throws DaemonError {
            var environment = require_object_member (object, "environment");
            var parsed = new Gee.HashMap<string, string> ();
            foreach (var member in environment.get_members ()) {
                var node = environment.get_member (member);
                if (node == null || node.get_node_type () != Json.NodeType.VALUE ||
                    node.get_value_type () != typeof (string)) {
                    throw new DaemonError.INVALID_SERVICE ("Environment value '%s' must be a string".printf (member));
                }
                parsed.set (member, node.get_string ());
            }
            service.environment.clear ();
            foreach (var entry in parsed.entries) {
                service.environment.set (entry.key, entry.value);
            }
        }

        private static void apply_variants (Json.Object object, ServiceDefinition service) throws DaemonError {
            var variants = require_array_member (object, "variants");
            var parsed = new Gee.ArrayList<ServiceVariant> ();
            foreach (var element in variants.get_elements ()) {
                if (element == null || element.get_node_type () != Json.NodeType.OBJECT) {
                    throw new DaemonError.INVALID_SERVICE ("Service variants must be objects");
                }
                parsed.add (parse_variant (element.get_object ()));
            }
            service.variants.clear ();
            service.variants.add_all (parsed);
        }

        private static ServiceVariant parse_variant (Json.Object object) throws DaemonError {
            string id = "var_" + GLib.Uuid.string_random ();
            if (object.has_member ("id")) {
                id = require_string (object, "id");
            }

            string name = "Variant";
            if (object.has_member ("name")) {
                name = require_string (object, "name");
            }

            string command = require_string (object, "command");
            string url = optional_string (object, "url") ?? "";
            bool use_shell = object.has_member ("use_shell") ? optional_bool (object, "use_shell") : true;
            string icon = optional_string (object, "icon") ?? "⚡";

            var variant = new ServiceVariant (id, name, command, url, use_shell, icon);
            if (object.has_member ("environment")) {
                apply_variant_environment (object, variant);
            }
            return variant;
        }

        private static void apply_variant_environment (Json.Object object,
                                                       ServiceVariant variant) throws DaemonError {
            var environment = require_object_member (object, "environment");
            foreach (var member in environment.get_members ()) {
                var node = environment.get_member (member);
                if (node == null || node.get_node_type () != Json.NodeType.VALUE ||
                    node.get_value_type () != typeof (string)) {
                    throw new DaemonError.INVALID_SERVICE (
                        "Variant environment value '%s' must be a string".printf (member));
                }
                variant.environment.set (member, node.get_string ());
            }
        }

        public static void validate_service (ServiceDefinition service) throws DaemonError {
            if (service.id.strip () == "") {
                throw new DaemonError.INVALID_SERVICE ("Service id is required");
            }
            if (service.name.strip () == "") {
                throw new DaemonError.INVALID_SERVICE ("Service name is required");
            }

            switch (service.service_type) {
                case ServiceType.DOCKER:
                    if (service.container_name.strip () == "" &&
                        !ContainerRuntime.is_run_command (service.command)) {
                        throw new DaemonError.INVALID_SERVICE (
                            "Docker services require container_name or a 'docker run'/'podman run' command");
                    }
                    return;
                case ServiceType.COMPOSE:
                    if (service.compose_file.strip () == "" && service.working_directory.strip () == "") {
                        throw new DaemonError.INVALID_SERVICE (
                            "Compose services require compose_file or working_directory");
                    }
                    return;
                case ServiceType.PROCESS:
                default:
                    if (service.command.strip () == "") {
                        throw new DaemonError.INVALID_SERVICE ("Process services require a command");
                    }
                    return;
            }
        }

        /* -----------------------------------------------------------------
         * Settings
         * ----------------------------------------------------------------- */

        public static Json.Object settings_object (AppSettings settings) {
            var object = new Json.Object ();
            object.set_int_member ("poll_interval_seconds", settings.poll_interval_seconds);
            object.set_int_member ("max_log_lines", settings.max_log_lines);
            object.set_boolean_member ("enable_notifications", settings.enable_notifications);
            object.set_boolean_member ("autostart_on_login", settings.autostart_on_login);
            object.set_string_member ("language", settings.language);
            object.set_string_member ("container_runtime", settings.container_runtime);
            return object;
        }

        public static void apply_settings (Json.Object object, AppSettings settings) throws DaemonError {
            apply_settings_int_range (object, "poll_interval_seconds", 1, 3600,
                (value) => { settings.poll_interval_seconds = value; });
            apply_settings_int_range (object, "max_log_lines", 50, 100000,
                (value) => { settings.max_log_lines = value; });

            if (object.has_member ("enable_notifications")) {
                settings.enable_notifications = optional_bool (object, "enable_notifications");
            }
            if (object.has_member ("autostart_on_login")) {
                settings.autostart_on_login = optional_bool (object, "autostart_on_login");
            }
            if (object.has_member ("language")) {
                settings.language = validate_language_setting (object);
            }
            if (object.has_member ("container_runtime")) {
                settings.container_runtime = validate_runtime_setting (object);
            }
        }

        private delegate void IntSettingSetter (int value);

        private static void apply_settings_int_range (Json.Object object, string member,
                                                      int min_val, int max_val,
                                                      IntSettingSetter setter) throws DaemonError {
            var parsed = optional_int (object, member);
            if (parsed == null) {
                return;
            }
            int value = parsed;
            if (value < min_val || value > max_val) {
                throw new DaemonError.INVALID_SETTINGS (
                    "%s must be between %d and %d".printf (member, min_val, max_val));
            }
            setter (value);
        }

        private static string validate_language_setting (Json.Object object) throws DaemonError {
            string language = require_string (object, "language");
            if (language != "system" && language != "en" && language != "es") {
                throw new DaemonError.INVALID_SETTINGS ("language must be system, en, or es");
            }
            return language;
        }

        private static string validate_runtime_setting (Json.Object object) throws DaemonError {
            string runtime = require_string (object, "container_runtime");
            if (runtime != "auto" && runtime != "docker" && runtime != "podman") {
                throw new DaemonError.INVALID_SETTINGS ("container_runtime must be auto, docker, or podman");
            }
            return runtime;
        }

        /* -----------------------------------------------------------------
         * Strict JSON accessors
         * ----------------------------------------------------------------- */

        public static Json.Node object_node (Json.Object object) {
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (object);
            return node;
        }

        public static string require_string (Json.Object object, string member) throws DaemonError {
            string? value = optional_string (object, member);
            if (value == null || value.strip () == "") {
                throw new DaemonError.INVALID_SERVICE ("'%s' must be a non-empty string".printf (member));
            }
            return value;
        }

        public static string? optional_string (Json.Object? object, string member) throws DaemonError {
            if (object == null || !object.has_member (member)) {
                return null;
            }

            var node = object.get_member (member);
            if (node == null || node.get_node_type () == Json.NodeType.NULL) {
                return null;
            }
            if (node.get_node_type () != Json.NodeType.VALUE || node.get_value_type () != typeof (string)) {
                throw new DaemonError.INVALID_SERVICE ("'%s' must be a string".printf (member));
            }
            return node.get_string ();
        }

        public static bool optional_bool (Json.Object object, string member) throws DaemonError {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE ||
                node.get_value_type () != typeof (bool)) {
                throw new DaemonError.INVALID_SERVICE ("'%s' must be a boolean".printf (member));
            }
            return node.get_boolean ();
        }

        public static int? optional_int (Json.Object object, string member) throws DaemonError {
            if (!object.has_member (member)) {
                return null;
            }

            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE ||
                node.get_value_type () != typeof (int64)) {
                throw new DaemonError.INVALID_PARAMS ("'%s' must be an integer".printf (member));
            }
            return (int) node.get_int ();
        }

        public static Json.Object require_object_member (Json.Object object, string member) throws DaemonError {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.OBJECT) {
                throw new DaemonError.INVALID_SERVICE ("'%s' must be an object".printf (member));
            }
            return node.get_object ();
        }

        public static Json.Array require_array_member (Json.Object object, string member) throws DaemonError {
            var node = object.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.ARRAY) {
                throw new DaemonError.INVALID_SERVICE ("'%s' must be an array".printf (member));
            }
            return node.get_array ();
        }

        private static void set_nullable_int64_member (Json.Object object, string member, int64? value) {
            if (value == null) {
                object.set_null_member (member);
                return;
            }
            int64 actual = value;
            object.set_int_member (member, actual);
        }

    }
}
