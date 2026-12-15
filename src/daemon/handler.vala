/* src/daemon/handler.vala
 * Dispatches JSON-RPC application methods for the per-user daemon.
 */

namespace Daemonette.Daemon {

    public class DaemonHandler : Object, Ipc.IpcRequestHandler {
        private unowned DaemonController controller;

        public DaemonHandler (DaemonController controller) {
            this.controller = controller;
        }

        public async void handle_request (Ipc.IpcConnection connection, Ipc.RpcRequest request) {
            try {
                switch (request.method) {
                    case Ipc.Methods.DAEMON_STATUS:
                        connection.reply (request, controller.build_status (null));
                        return;
                    case Ipc.Methods.SERVICES_LIST:
                        handle_services_list (connection, request);
                        return;
                    case Ipc.Methods.SERVICES_GET:
                        handle_services_get (connection, request);
                        return;
                    case Ipc.Methods.SERVICES_START:
                        handle_services_start (connection, request);
                        return;
                    case Ipc.Methods.SERVICES_STOP:
                        handle_services_stop (connection, request);
                        return;
                    case Ipc.Methods.SERVICES_RESTART:
                        handle_services_restart (connection, request);
                        return;
                    case Ipc.Methods.SERVICES_STACK_START:
                        handle_stack_start (connection, request);
                        return;
                    case Ipc.Methods.SERVICES_STACK_STOP:
                        handle_stack_stop (connection, request);
                        return;
                    case Ipc.Methods.SERVICES_LOGS:
                        handle_services_logs (connection, request);
                        return;
                    case Ipc.Methods.SERVICES_LOGS_CLEAR:
                        handle_services_logs_clear (connection, request);
                        return;
                    case Ipc.Methods.SERVICES_ADD:
                        handle_services_add (connection, request);
                        return;
                    case Ipc.Methods.SERVICES_UPDATE:
                        handle_services_update (connection, request);
                        return;
                    case Ipc.Methods.SERVICES_REMOVE:
                        handle_services_remove (connection, request);
                        return;
                    case Ipc.Methods.SERVICES_DUPLICATE:
                        handle_services_duplicate (connection, request);
                        return;
                    case Ipc.Methods.CONFIG_GET:
                        handle_config_get (connection, request);
                        return;
                    case Ipc.Methods.CONFIG_SET:
                        handle_config_set (connection, request);
                        return;
                    default:
                        connection.reply_method_not_found (request);
                        return;
                }
            } catch (Ipc.DaemonError e) {
                connection.reply_error (request, e.code, e.message);
            }
        }

        /* -----------------------------------------------------------------
         * Service queries
         * ----------------------------------------------------------------- */

        private void handle_services_list (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            string? stack = optional_string_param (request.params, "stack");
            bool include_config = optional_bool_param (request.params, "include_config", true);

            var services = new Json.Array ();
            foreach (var service in controller.service_manager.services) {
                if (stack != null && stack.strip () != "" && service.stack != stack.strip ()) {
                    continue;
                }
                services.add_element (Ipc.DaemonJson.object_node (
                    controller.build_snapshot (service, include_config)));
            }

            var result = new Json.Object ();
            result.set_array_member ("services", services);
            connection.reply (request, result);
        }

        private void handle_services_get (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            reply_service (connection, request, require_service (request.params));
        }

        /* -----------------------------------------------------------------
         * Lifecycle
         * ----------------------------------------------------------------- */

        private void handle_services_start (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            var service = require_service (request.params);
            string? variant_id = optional_string_param (request.params, "variant_id");
            validate_variant (service, variant_id);

            if (controller.process_runner.is_running (service.id)) {
                throw new Ipc.DaemonError.SERVICE_ALREADY_RUNNING (
                    "Service is already running: " + service.id);
            }
            if (!controller.process_runner.start_service (service, variant_id)) {
                throw new Ipc.DaemonError.START_FAILED ("Could not start service: " + service.id);
            }
            reply_service (connection, request, service);
        }

        private void handle_services_stop (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            var service = require_service (request.params);
            if (!controller.process_runner.is_running (service.id)) {
                throw new Ipc.DaemonError.SERVICE_NOT_RUNNING (
                    "Service is not running: " + service.id);
            }
            controller.process_runner.stop_service (service.id);
            reply_service (connection, request, service);
        }

        private void handle_services_restart (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            var service = require_service (request.params);
            string? variant_id = optional_string_param (request.params, "variant_id");
            validate_variant (service, variant_id);

            if (controller.process_runner.is_running (service.id)) {
                controller.process_runner.restart_service (service, variant_id);
                reply_service (connection, request, service);
                return;
            }
            if (!controller.process_runner.start_service (service, variant_id)) {
                throw new Ipc.DaemonError.START_FAILED ("Could not start service: " + service.id);
            }
            reply_service (connection, request, service);
        }

        private void handle_stack_start (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            string stack = require_stack (request.params);
            var stack_services = controller.service_manager.get_services_by_stack (stack);
            if (stack_services.size == 0) {
                throw new Ipc.DaemonError.STACK_NOT_FOUND ("Stack not found: " + stack);
            }

            var services = new Json.Array ();
            foreach (var service in stack_services) {
                ensure_service_started (service);
                services.add_element (Ipc.DaemonJson.object_node (controller.build_snapshot (service, true)));
            }

            var result = new Json.Object ();
            result.set_array_member ("services", services);
            connection.reply (request, result);
        }

        private void ensure_service_started (ServiceDefinition service) throws Ipc.DaemonError {
            if (controller.process_runner.is_running (service.id)) {
                return;
            }
            if (!controller.process_runner.start_service (service, null)) {
                throw new Ipc.DaemonError.START_FAILED ("Could not start service: " + service.id);
            }
        }

        private void handle_stack_stop (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            string stack = require_stack (request.params);
            var stack_services = controller.service_manager.get_services_by_stack (stack);
            if (stack_services.size == 0) {
                throw new Ipc.DaemonError.STACK_NOT_FOUND ("Stack not found: " + stack);
            }

            var services = new Json.Array ();
            foreach (var service in stack_services) {
                if (controller.process_runner.is_running (service.id)) {
                    controller.process_runner.stop_service (service.id);
                }
                services.add_element (Ipc.DaemonJson.object_node (controller.build_snapshot (service, true)));
            }

            var result = new Json.Object ();
            result.set_array_member ("services", services);
            connection.reply (request, result);
        }

        /* -----------------------------------------------------------------
         * Logs
         * ----------------------------------------------------------------- */

        private void handle_services_logs (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            var service = require_service (request.params);
            int limit = parse_logs_limit (request.params);

            var buffer = controller.process_runner.get_log_buffer (service.id);
            var entries = buffer.get_entries ();
            int start = limit == 0 ? entries.size : (entries.size > limit ? entries.size - limit : 0);

            var lines = new Json.Array ();
            for (int index = start; index < entries.size; index++) {
                var entry = entries[index];
                var line = new Json.Object ();
                line.set_string_member ("timestamp", entry.timestamp.to_string ());
                line.set_string_member ("text", entry.text);
                line.set_boolean_member ("is_stderr", entry.is_stderr);
                lines.add_element (Ipc.DaemonJson.object_node (line));
            }

            var result = new Json.Object ();
            result.set_array_member ("lines", lines);
            connection.reply (request, result);
        }

        private static int parse_logs_limit (Json.Object? params) throws Ipc.DaemonError {
            var requested_limit = Ipc.DaemonJson.optional_int (params, "limit");
            if (requested_limit == null) {
                return 200;
            }
            int value = requested_limit;
            if (value < 0) {
                throw new Ipc.DaemonError.INVALID_PARAMS ("'limit' must be zero or greater");
            }
            return value;
        }

        private void handle_services_logs_clear (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            var service = require_service (request.params);
            controller.process_runner.get_log_buffer (service.id).clear ();
            controller.log_store.clear (service);

            var result = new Json.Object ();
            result.set_boolean_member ("cleared", true);
            connection.reply (request, result);
        }

        /* -----------------------------------------------------------------
         * Configuration mutations
         * ----------------------------------------------------------------- */

        private void handle_services_add (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            var payload = require_object_param (request.params, "service");
            var candidate = new ServiceDefinition ("", "", "", "");
            Ipc.DaemonJson.apply_service_config (payload, candidate, true);

            if (candidate.id.strip () == "") {
                candidate.id = "srv_" + GLib.Uuid.string_random ();
            }
            if (controller.service_manager.get_service (candidate.id) != null) {
                throw new Ipc.DaemonError.SERVICE_ALREADY_EXISTS (
                    "Service id already exists: " + candidate.id);
            }
            Ipc.DaemonJson.validate_service (candidate);

            if (!controller.service_manager.try_add_service (candidate)) {
                throw new Ipc.DaemonError.CONFIG_SAVE_FAILED ("Could not save the service configuration");
            }
            reply_service (connection, request, candidate);
        }

        private void handle_services_update (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            var payload = require_object_param (request.params, "service");
            string? service_id = optional_string_param (payload, "id");
            if (service_id == null || service_id.strip () == "") {
                service_id = optional_string_param (request.params, "id");
            }
            if (service_id == null || service_id.strip () == "") {
                throw new Ipc.DaemonError.INVALID_PARAMS ("'id' is required");
            }

            var service = controller.service_manager.get_service (service_id.strip ());
            if (service == null) {
                throw new Ipc.DaemonError.SERVICE_NOT_FOUND ("Service not found: " + service_id);
            }
            if (controller.process_runner.is_running (service.id)) {
                throw new Ipc.DaemonError.SERVICE_ALREADY_RUNNING (
                    "Stop the service before updating it: " + service.id);
            }

            // Parse into a copy first so a malformed patch cannot leave the
            // live ServiceDefinition half-updated. clone_as_is () keeps the
            // service and variant ids stable across the edit.
            var candidate = service.clone_as_is ();
            Ipc.DaemonJson.apply_service_config (payload, candidate, false);
            Ipc.DaemonJson.validate_service (candidate);

            var backup = service.clone_as_is ();
            service.copy_config_from (candidate);

            if (!controller.service_manager.try_update_service (service)) {
                service.copy_config_from (backup);
                throw new Ipc.DaemonError.CONFIG_SAVE_FAILED ("Could not save the service configuration");
            }
            reply_service (connection, request, service);
        }

        private void handle_services_remove (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            var service = require_service (request.params);
            if (controller.process_runner.is_running (service.id)) {
                throw new Ipc.DaemonError.SERVICE_ALREADY_RUNNING (
                    "Stop the service before removing it: " + service.id);
            }
            if (!controller.service_manager.try_delete_service (service.id)) {
                throw new Ipc.DaemonError.CONFIG_SAVE_FAILED ("Could not save the service configuration");
            }

            var result = new Json.Object ();
            result.set_boolean_member ("removed", true);
            connection.reply (request, result);
        }

        private void handle_services_duplicate (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            var service = require_service (request.params);
            string? name = optional_string_param (request.params, "name");
            var copy = controller.service_manager.duplicate_service (service.id, name);
            if (copy == null) {
                throw new Ipc.DaemonError.CONFIG_SAVE_FAILED ("Could not duplicate the service");
            }
            reply_service (connection, request, copy);
        }

        /* -----------------------------------------------------------------
         * Configuration API
         * ----------------------------------------------------------------- */

        private void handle_config_get (Ipc.IpcConnection connection, Ipc.RpcRequest request) {
            var result = new Json.Object ();
            result.set_member ("settings", Ipc.DaemonJson.object_node (
                Ipc.DaemonJson.settings_object (controller.service_manager.settings)));

            var services = new Json.Array ();
            foreach (var service in controller.service_manager.services) {
                services.add_element (Ipc.DaemonJson.object_node (Ipc.DaemonJson.service_config (service)));
            }
            result.set_array_member ("services", services);
            connection.reply (request, result);
        }

        /**
         * Validated payload of one config.set request. services is null when
         * the request only changes settings.
         */
        private class ConfigSetPlan : Object {
            public AppSettings settings = new AppSettings ();
            public Gee.ArrayList<ServiceDefinition>? services = null;
        }

        private void handle_config_set (Ipc.IpcConnection connection, Ipc.RpcRequest request) throws Ipc.DaemonError {
            var plan = parse_config_set (request.params);
            apply_config_set (plan);

            var result = new Json.Object ();
            result.set_member ("settings", Ipc.DaemonJson.object_node (
                Ipc.DaemonJson.settings_object (controller.service_manager.settings)));
            connection.reply (request, result);
        }

        private ConfigSetPlan parse_config_set (Json.Object? params) throws Ipc.DaemonError {
            if (params == null) {
                throw new Ipc.DaemonError.INVALID_PARAMS ("config.set requires settings or services");
            }

            bool has_settings = params.has_member ("settings");
            bool has_services = params.has_member ("services");
            if (!has_settings && !has_services) {
                throw new Ipc.DaemonError.INVALID_PARAMS ("config.set requires settings or services");
            }

            var plan = new ConfigSetPlan ();
            plan.settings.copy_from (controller.service_manager.settings);
            if (has_settings) {
                Ipc.DaemonJson.apply_settings (require_object_param (params, "settings"), plan.settings);
            }

            if (has_services) {
                plan.services = parse_service_array (require_array_param (params, "services"));
                require_all_services_stopped ();
            }
            return plan;
        }

        private void require_all_services_stopped () throws Ipc.DaemonError {
            foreach (var service in controller.service_manager.services) {
                if (!controller.process_runner.is_running (service.id)) {
                    continue;
                }
                throw new Ipc.DaemonError.SERVICE_ALREADY_RUNNING (
                    "Stop all services before replacing the configuration");
            }
        }

        /**
         * Applies a validated plan and restores the previous settings when the
         * configuration cannot be persisted.
         */
        private void apply_config_set (ConfigSetPlan plan) throws Ipc.DaemonError {
            var previous_settings = new AppSettings ();
            previous_settings.copy_from (controller.service_manager.settings);
            controller.service_manager.settings.copy_from (plan.settings);

            bool saved;
            var services = plan.services;
            if (services != null) {
                saved = controller.service_manager.replace_services (services);
            } else {
                saved = controller.service_manager.save_to_json ();
            }

            if (!saved) {
                controller.service_manager.settings.copy_from (previous_settings);
                throw new Ipc.DaemonError.CONFIG_SAVE_FAILED ("Could not save the service configuration");
            }

            controller.apply_container_runtime_settings ();
        }

        private Gee.ArrayList<ServiceDefinition> parse_service_array (Json.Array array) throws Ipc.DaemonError {
            var services = new Gee.ArrayList<ServiceDefinition> ();
            var identifiers = new Gee.HashSet<string> ();

            foreach (var element in array.get_elements ()) {
                if (element == null || element.get_node_type () != Json.NodeType.OBJECT) {
                    throw new Ipc.DaemonError.INVALID_SERVICE ("Each service must be an object");
                }

                var service = new ServiceDefinition ("", "", "", "");
                Ipc.DaemonJson.apply_service_config (element.get_object (), service, true);
                if (service.id.strip () == "") {
                    service.id = "srv_" + GLib.Uuid.string_random ();
                }
                if (identifiers.contains (service.id)) {
                    throw new Ipc.DaemonError.INVALID_SERVICE ("Duplicate service id: " + service.id);
                }
                identifiers.add (service.id);
                Ipc.DaemonJson.validate_service (service);
                services.add (service);
            }
            return services;
        }

        /* -----------------------------------------------------------------
         * Helpers
         * ----------------------------------------------------------------- */

        private ServiceDefinition require_service (Json.Object? params) throws Ipc.DaemonError {
            string? id = optional_string_param (params, "id");
            if (id == null || id.strip () == "") {
                throw new Ipc.DaemonError.INVALID_PARAMS ("'id' is required");
            }

            var service = controller.service_manager.get_service (id.strip ());
            if (service == null) {
                throw new Ipc.DaemonError.SERVICE_NOT_FOUND ("Service not found: " + id);
            }
            return service;
        }

        private static string require_stack (Json.Object? params) throws Ipc.DaemonError {
            string? stack = optional_string_param (params, "stack");
            if (stack == null || stack.strip () == "") {
                throw new Ipc.DaemonError.INVALID_PARAMS ("'stack' is required");
            }
            return stack.strip ();
        }

        private static void validate_variant (ServiceDefinition service, string? variant_id) throws Ipc.DaemonError {
            if (variant_id == null || variant_id.strip () == "") {
                return;
            }
            if (service.find_variant (variant_id) == null) {
                throw new Ipc.DaemonError.INVALID_SERVICE (
                    "Unknown variant '%s' for service '%s'".printf (variant_id, service.id));
            }
        }

        private void reply_service (Ipc.IpcConnection connection, Ipc.RpcRequest request,
                                    ServiceDefinition service) {
            var result = new Json.Object ();
            result.set_member ("service", Ipc.DaemonJson.object_node (
                controller.build_snapshot (service, true)));
            connection.reply (request, result);
        }

        private static string? optional_string_param (Json.Object? params, string member) throws Ipc.DaemonError {
            if (params == null || !params.has_member (member)) {
                return null;
            }
            var node = params.get_member (member);
            if (node == null || node.get_node_type () == Json.NodeType.NULL) {
                return null;
            }
            if (node.get_node_type () != Json.NodeType.VALUE || node.get_value_type () != typeof (string)) {
                throw new Ipc.DaemonError.INVALID_PARAMS ("'%s' must be a string".printf (member));
            }
            return node.get_string ();
        }

        private static bool optional_bool_param (Json.Object? params, string member,
                                                 bool fallback) throws Ipc.DaemonError {
            if (params == null || !params.has_member (member)) {
                return fallback;
            }
            var node = params.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.VALUE ||
                node.get_value_type () != typeof (bool)) {
                throw new Ipc.DaemonError.INVALID_PARAMS ("'%s' must be a boolean".printf (member));
            }
            return node.get_boolean ();
        }

        private static Json.Object require_object_param (Json.Object? params, string member) throws Ipc.DaemonError {
            if (params == null) {
                throw new Ipc.DaemonError.INVALID_PARAMS ("'%s' is required".printf (member));
            }
            var node = params.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.OBJECT) {
                throw new Ipc.DaemonError.INVALID_PARAMS ("'%s' must be an object".printf (member));
            }
            return node.get_object ();
        }

        private static Json.Array require_array_param (Json.Object? params, string member) throws Ipc.DaemonError {
            if (params == null) {
                throw new Ipc.DaemonError.INVALID_PARAMS ("'%s' is required".printf (member));
            }
            var node = params.get_member (member);
            if (node == null || node.get_node_type () != Json.NodeType.ARRAY) {
                throw new Ipc.DaemonError.INVALID_PARAMS ("'%s' must be an array".printf (member));
            }
            return node.get_array ();
        }

    }
}
