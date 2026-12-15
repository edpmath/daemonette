/* src/core/config/service_manager.vala
 * Manager for JSON persistence, .env file parsing, and configuration lifecycle.
 */

namespace Daemonette {

    public class ServiceManager : Object {
        private string config_dir;
        public string config_path { get; private set; }
        private string autostart_path;

        public AppSettings settings { get; private set; }
        public Gee.ArrayList<ServiceDefinition> services { get; private set; }

        public signal void service_added (ServiceDefinition service);
        public signal void service_updated (ServiceDefinition service);
        public signal void service_removed (string service_id);
        public signal void services_reloaded ();

        public ServiceManager (string? custom_config_dir = null) {
            this.settings = new AppSettings ();
            this.services = new Gee.ArrayList<ServiceDefinition> ();

            this.config_dir = resolve_config_dir (custom_config_dir);
            this.config_path = GLib.Path.build_filename (this.config_dir, "services.json");
            this.autostart_path = GLib.Path.build_filename (GLib.Environment.get_user_config_dir (), "autostart", "io.github.edpmath.Daemonette.desktop");

            ensure_config_dir ();
        }

        private static string resolve_config_dir (string? custom_dir) {
            if (custom_dir != null && custom_dir.strip () != "") {
                return custom_dir.strip ();
            }
            return GLib.Path.build_filename (GLib.Environment.get_user_config_dir (), "daemonette");
        }

        private void ensure_config_dir () {
            GLib.File dir = GLib.File.new_for_path (this.config_dir);
            if (dir.query_exists ()) {
                return;
            }

            try {
                dir.make_directory_with_parents ();
            } catch (GLib.Error e) {
                GLib.warning ("Could not create config directory %s: %s", this.config_dir, e.message);
            }
        }

        public bool has_config_file () {
            return GLib.FileUtils.test (config_path, GLib.FileTest.EXISTS);
        }

        public ServiceDefinition? get_service (string service_id) {
            foreach (var s in services) {
                if (s.id == service_id) {
                    return s;
                }
            }
            return null;
        }

        public void add_service (ServiceDefinition service) {
            try_add_service (service);
        }

        /**
         * Adds a service and keeps the in-memory list unchanged when the
         * configuration cannot be persisted.
         */
        public bool try_add_service (ServiceDefinition service) {
            services.add (service);
            if (!save_to_json ()) {
                services.remove (service);
                return false;
            }
            service_added (service);
            return true;
        }

        public bool update_service (ServiceDefinition updated) {
            return try_update_service (updated);
        }

        /**
         * Replaces a service and rolls back the in-memory list on save failure.
         */
        public bool try_update_service (ServiceDefinition updated) {
            for (int i = 0; i < services.size; i++) {
                if (services[i].id != updated.id) {
                    continue;
                }

                var previous = services[i];
                services[i] = updated;
                if (!save_to_json ()) {
                    services[i] = previous;
                    return false;
                }
                service_updated (updated);
                return true;
            }
            return false;
        }

        public bool delete_service (string service_id) {
            return try_delete_service (service_id);
        }

        /**
         * Deletes a service and restores it when the configuration save fails.
         */
        public bool try_delete_service (string service_id) {
            for (int i = 0; i < services.size; i++) {
                if (services[i].id != service_id) {
                    continue;
                }

                var previous = services[i];
                services.remove_at (i);
                if (!save_to_json ()) {
                    services.insert (i, previous);
                    return false;
                }
                service_removed (service_id);
                return true;
            }
            return false;
        }

        /**
         * Replaces the whole service list (used by config.set) and emits a
         * single reload signal after a successful save.
         */
        public bool replace_services (Gee.Collection<ServiceDefinition> replacement) {
            var previous = new Gee.ArrayList<ServiceDefinition> ();
            previous.add_all (services);

            services.clear ();
            services.add_all (replacement);
            if (!save_to_json ()) {
                services.clear ();
                services.add_all (previous);
                return false;
            }

            services_reloaded ();
            return true;
        }

        public ServiceDefinition? duplicate_service (string service_id, string? requested_name = null) {
            var original = get_service (service_id);
            if (original == null) return null;

            string copy_suffix = I18n.get_instance ().is_spanish () ? "Copia" : "Copy";
            string copy_name = "%s (%s)".printf (original.name, copy_suffix);
            if (requested_name != null && requested_name.strip () != "") {
                copy_name = requested_name.strip ();
            }

            var cloned = original.clone_as_new (copy_name);
            if (!try_add_service (cloned)) {
                return null;
            }
            return cloned;
        }

        /**
         * Returns a sorted list of unique stack names.
         */
        public Gee.ArrayList<string> get_stacks () {
            var set = new Gee.TreeSet<string> ();
            foreach (var s in services) {
                if (s.stack != null && s.stack.strip () != "") {
                    set.add (s.stack.strip ());
                }
            }
            var list = new Gee.ArrayList<string> ();
            foreach (var name in set) {
                list.add (name);
            }
            return list;
        }

        /**
         * Returns all services belonging to the specified stack.
         */
        public Gee.ArrayList<ServiceDefinition> get_services_by_stack (string stack_name) {
            var result = new Gee.ArrayList<ServiceDefinition> ();
            string trimmed = stack_name.strip ();
            foreach (var s in services) {
                if (s.stack != null && s.stack.strip () == trimmed) {
                    result.add (s);
                }
            }
            return result;
        }

        /**
         * Returns all services that do not belong to any stack.
         */
        public Gee.ArrayList<ServiceDefinition> get_ungrouped_services () {
            var result = new Gee.ArrayList<ServiceDefinition> ();
            foreach (var s in services) {
                if (s.stack == null || s.stack.strip () == "") {
                    result.add (s);
                }
            }
            return result;
        }

        public void set_language (string lang) {
            if (settings.language != lang) {
                settings.language = lang;
                save_to_json ();
                I18n.get_instance ().set_language_mode (lang);
            }
        }

        /* -------------------------------------------------------------
         * JSON Persistence: Loading and Saving
         * ------------------------------------------------------------- */

        public bool load_from_json () {
            GLib.File file = GLib.File.new_for_path (this.config_path);
            if (!file.query_exists ()) {
                return false;
            }

            try {
                var parser = new Json.Parser ();
                parser.load_from_file (this.config_path);

                var root_node = parser.get_root ();
                if (root_node == null || root_node.get_node_type () != Json.NodeType.OBJECT) {
                    GLib.warning ("Invalid JSON configuration file: %s", config_path);
                    return false;
                }

                var root_obj = root_node.get_object ();
                deserialize_settings (root_obj);
                I18n.get_instance ().set_language_mode (settings.language);
                deserialize_services (root_obj);

                services_reloaded ();
                return true;
            } catch (GLib.Error e) {
                GLib.warning ("Failed to read JSON configuration: %s", e.message);
                return false;
            }
        }

        private void deserialize_settings (Json.Object root_obj) {
            if (!root_obj.has_member ("settings")) {
                return;
            }

            var set_obj = root_obj.get_object_member ("settings");
            if (set_obj.has_member ("poll_interval_seconds")) {
                settings.poll_interval_seconds = (int) set_obj.get_int_member ("poll_interval_seconds");
            }
            if (set_obj.has_member ("max_log_lines")) {
                settings.max_log_lines = (int) set_obj.get_int_member ("max_log_lines");
            }
            if (set_obj.has_member ("enable_notifications")) {
                settings.enable_notifications = set_obj.get_boolean_member ("enable_notifications");
            }
            if (set_obj.has_member ("autostart_on_login")) {
                settings.autostart_on_login = set_obj.get_boolean_member ("autostart_on_login");
            }
            if (set_obj.has_member ("language")) {
                settings.language = set_obj.get_string_member ("language");
            }
            if (set_obj.has_member ("container_runtime")) {
                settings.container_runtime = set_obj.get_string_member ("container_runtime");
            }
        }

        private void deserialize_services (Json.Object root_obj) {
            services.clear ();
            if (!root_obj.has_member ("services")) {
                return;
            }

            var srv_array = root_obj.get_array_member ("services");
            foreach (var srv_elem in srv_array.get_elements ()) {
                if (srv_elem.get_node_type () != Json.NodeType.OBJECT) {
                    continue;
                }
                var service = deserialize_single_service (srv_elem.get_object ());
                services.add (service);
            }
        }

        private ServiceDefinition deserialize_single_service (Json.Object s_obj) {
            string id = s_obj.has_member ("id") ? s_obj.get_string_member ("id") : "srv_" + GLib.Uuid.string_random ();
            string name = s_obj.has_member ("name") ? s_obj.get_string_member ("name") : "Unnamed";
            string working_dir = s_obj.has_member ("working_directory") ? s_obj.get_string_member ("working_directory") : "";
            string command = s_obj.has_member ("command") ? s_obj.get_string_member ("command") : "";
            string url = s_obj.has_member ("url") ? s_obj.get_string_member ("url") : "";
            string stack = "";
            if (s_obj.has_member ("stack")) {
                stack = s_obj.get_string_member ("stack");
            } else if (s_obj.has_member ("group")) {
                stack = s_obj.get_string_member ("group");
            }

            var service = new ServiceDefinition (id, name, working_dir, command, url, stack);

            if (s_obj.has_member ("service_type")) {
                service.service_type = ServiceType.from_string_id (s_obj.get_string_member ("service_type"));
            } else if (s_obj.has_member ("type")) {
                service.service_type = ServiceType.from_string_id (s_obj.get_string_member ("type"));
            }

            if (s_obj.has_member ("compose_file")) {
                service.compose_file = s_obj.get_string_member ("compose_file");
            }
            if (s_obj.has_member ("compose_service")) {
                service.compose_service = s_obj.get_string_member ("compose_service");
            }
            if (s_obj.has_member ("container_name")) {
                service.container_name = s_obj.get_string_member ("container_name");
            }

            if (s_obj.has_member ("use_shell")) {
                service.use_shell = s_obj.get_boolean_member ("use_shell");
            }
            if (s_obj.has_member ("load_dotenv")) {
                service.load_dotenv = s_obj.get_boolean_member ("load_dotenv");
            }
            if (s_obj.has_member ("auto_restart")) {
                service.auto_restart = s_obj.get_boolean_member ("auto_restart");
            }
            if (s_obj.has_member ("autostart")) {
                service.autostart = s_obj.get_boolean_member ("autostart");
            }

            if (s_obj.has_member ("environment")) {
                var env_obj = s_obj.get_object_member ("environment");
                foreach (var member in env_obj.get_members ()) {
                    service.environment.set (member, env_obj.get_string_member (member));
                }
            }

            if (s_obj.has_member ("variants")) {
                var var_array = s_obj.get_array_member ("variants");
                foreach (var var_elem in var_array.get_elements ()) {
                    if (var_elem.get_node_type () != Json.NodeType.OBJECT) {
                        continue;
                    }
                    service.variants.add (deserialize_single_variant (var_elem.get_object ()));
                }
            }

            return service;
        }

        private ServiceVariant deserialize_single_variant (Json.Object v_obj) {
            string v_id = v_obj.has_member ("id") ? v_obj.get_string_member ("id") : "var_" + GLib.Uuid.string_random ();
            string v_name = v_obj.has_member ("name") ? v_obj.get_string_member ("name") : "Variant";
            string v_cmd = v_obj.has_member ("command") ? v_obj.get_string_member ("command") : "";
            string v_url = v_obj.has_member ("url") ? v_obj.get_string_member ("url") : "";
            bool v_shell = v_obj.has_member ("use_shell") ? v_obj.get_boolean_member ("use_shell") : true;
            string v_icon = v_obj.has_member ("icon") ? v_obj.get_string_member ("icon") : "⚡";

            var variant = new ServiceVariant (v_id, v_name, v_cmd, v_url, v_shell, v_icon);

            if (v_obj.has_member ("environment")) {
                var v_env_obj = v_obj.get_object_member ("environment");
                foreach (var member in v_env_obj.get_members ()) {
                    variant.environment.set (member, v_env_obj.get_string_member (member));
                }
            }

            return variant;
        }

        public bool save_to_json () {
            ensure_config_dir ();

            var builder = new Json.Builder ();
            builder.begin_object ();

            builder.set_member_name ("version");
            builder.add_int_value (1);

            serialize_settings (builder);
            serialize_services (builder);

            builder.end_object ();

            var generator = new Json.Generator ();
            generator.pretty = true;
            generator.set_root (builder.get_root ());
            size_t data_length = 0;
            string config_data = generator.to_data (out data_length);

            // Write to a sibling file first and rename it into place so a
            // crash can never leave a truncated services.json behind.
            string temp_path = "%s.tmp.%d".printf (this.config_path, (int) Posix.getpid ());
            try {
                GLib.FileUtils.set_contents_full (
                    temp_path,
                    config_data,
                    -1,
                    GLib.FileSetContentsFlags.CONSISTENT | GLib.FileSetContentsFlags.DURABLE,
                    0600
                );
            } catch (GLib.FileError e) {
                GLib.warning ("Failed to write temporary JSON configuration %s: %s", temp_path, e.message);
                return false;
            }

            if (GLib.FileUtils.rename (temp_path, this.config_path) != 0) {
                GLib.FileUtils.unlink (temp_path);
                GLib.warning ("Failed to replace JSON configuration %s", this.config_path);
                return false;
            }

            return true;
        }

        private void serialize_settings (Json.Builder builder) {
            builder.set_member_name ("settings");
            builder.begin_object ();
            builder.set_member_name ("poll_interval_seconds");
            builder.add_int_value (settings.poll_interval_seconds);
            builder.set_member_name ("max_log_lines");
            builder.add_int_value (settings.max_log_lines);
            builder.set_member_name ("enable_notifications");
            builder.add_boolean_value (settings.enable_notifications);
            builder.set_member_name ("autostart_on_login");
            builder.add_boolean_value (settings.autostart_on_login);
            builder.set_member_name ("language");
            builder.add_string_value (settings.language);
            builder.set_member_name ("container_runtime");
            builder.add_string_value (settings.container_runtime);
            builder.end_object ();
        }

        private void serialize_services (Json.Builder builder) {
            builder.set_member_name ("services");
            builder.begin_array ();

            foreach (var s in services) {
                serialize_single_service (builder, s);
            }

            builder.end_array ();
        }

        private void serialize_single_service (Json.Builder builder, ServiceDefinition s) {
            builder.begin_object ();

            add_string_member (builder, "id", s.id);
            add_string_member (builder, "name", s.name);
            add_string_member (builder, "working_directory", s.working_directory);
            add_string_member (builder, "command", s.command);
            add_string_member (builder, "url", s.url);
            if (s.stack != null && s.stack.strip () != "") {
                add_string_member (builder, "stack", s.stack.strip ());
            }
            add_string_member (builder, "service_type", s.service_type.to_string_id ());

            serialize_container_fields (builder, s);
            serialize_service_flags (builder, s);
            serialize_service_environment (builder, s);
            serialize_service_variants (builder, s);

            builder.end_object ();
        }

        private static void add_string_member (Json.Builder builder, string name, string value) {
            builder.set_member_name (name);
            builder.add_string_value (value);
        }

        private static void add_boolean_member (Json.Builder builder, string name, bool value) {
            builder.set_member_name (name);
            builder.add_boolean_value (value);
        }

        private static void serialize_container_fields (Json.Builder builder, ServiceDefinition s) {
            if (s.compose_file != null && s.compose_file.strip () != "") {
                add_string_member (builder, "compose_file", s.compose_file.strip ());
            }
            if (s.compose_service != null && s.compose_service.strip () != "") {
                add_string_member (builder, "compose_service", s.compose_service.strip ());
            }
            if (s.container_name != null && s.container_name.strip () != "") {
                add_string_member (builder, "container_name", s.container_name.strip ());
            }
        }

        private static void serialize_service_flags (Json.Builder builder, ServiceDefinition s) {
            add_boolean_member (builder, "use_shell", s.use_shell);
            add_boolean_member (builder, "load_dotenv", s.load_dotenv);
            add_boolean_member (builder, "auto_restart", s.auto_restart);
            add_boolean_member (builder, "autostart", s.autostart);
        }

        private static void serialize_service_environment (Json.Builder builder, ServiceDefinition s) {
            builder.set_member_name ("environment");
            builder.begin_object ();
            foreach (var entry in s.environment.entries) {
                add_string_member (builder, entry.key, entry.value);
            }
            builder.end_object ();
        }

        private static void serialize_service_variants (Json.Builder builder, ServiceDefinition s) {
            builder.set_member_name ("variants");
            builder.begin_array ();
            foreach (var v in s.variants) {
                serialize_single_variant (builder, v);
            }
            builder.end_array ();
        }

        private static void serialize_single_variant (Json.Builder builder, ServiceVariant v) {
            builder.begin_object ();
            builder.set_member_name ("id");
            builder.add_string_value (v.id);
            builder.set_member_name ("name");
            builder.add_string_value (v.name);
            builder.set_member_name ("command");
            builder.add_string_value (v.command);
            builder.set_member_name ("url");
            builder.add_string_value (v.url);
            builder.set_member_name ("icon");
            builder.add_string_value (v.icon != null && v.icon.strip () != "" ? v.icon.strip () : "⚡");
            builder.set_member_name ("use_shell");
            builder.add_boolean_value (v.use_shell);

            builder.set_member_name ("environment");
            builder.begin_object ();
            foreach (var entry in v.environment.entries) {
                builder.set_member_name (entry.key);
                builder.add_string_value (entry.value);
            }
            builder.end_object ();

            builder.end_object ();
        }

        /* -------------------------------------------------------------
         * .env File Parsing
         * ------------------------------------------------------------- */

        public Gee.HashMap<string, string> parse_dotenv (string working_directory) {
            var env_map = new Gee.HashMap<string, string> ();
            if (working_directory.strip () == "") return env_map;

            string dotenv_path = GLib.Path.build_filename (working_directory, ".env");
            GLib.File file = GLib.File.new_for_path (dotenv_path);
            if (!file.query_exists ()) {
                return env_map;
            }

            try {
                var dis = new GLib.DataInputStream (file.read ());
                string? line = null;
                size_t length = 0;

                while ((line = dis.read_line (out length)) != null) {
                    parse_dotenv_line (line, env_map);
                }
            } catch (GLib.Error e) {
                GLib.warning ("Failed to read .env file at %s: %s", dotenv_path, e.message);
            }

            return env_map;
        }

        private void parse_dotenv_line (string line, Gee.HashMap<string, string> env_map) {
            string trimmed = line.strip ();
            if (trimmed == "" || trimmed.has_prefix ("#")) {
                return;
            }

            int equal_idx = trimmed.index_of_char ('=');
            if (equal_idx <= 0) {
                return;
            }

            string key = trimmed.substring (0, equal_idx).strip ();
            string raw_val = trimmed.substring (equal_idx + 1).strip ();
            string clean_val = strip_enclosing_quotes (raw_val);

            env_map.set (key, clean_val);
        }

        private string strip_enclosing_quotes (string raw_val) {
            bool is_double_quoted = raw_val.has_prefix ("\"") && raw_val.has_suffix ("\"");
            bool is_single_quoted = raw_val.has_prefix ("'") && raw_val.has_suffix ("'");

            if ((is_double_quoted || is_single_quoted) && raw_val.length >= 2) {
                return raw_val.substring (1, raw_val.length - 2);
            }

            return raw_val;
        }

        /* -------------------------------------------------------------
         * System Autostart Management (~/.config/autostart/)
         * ------------------------------------------------------------- */

        public bool is_autostart_configured () {
            GLib.File file = GLib.File.new_for_path (this.autostart_path);
            return file.query_exists ();
        }

        public bool set_autostart_configured (bool enable) {
            if (!enable) {
                return disable_autostart ();
            }
            return enable_autostart ();
        }

        private bool disable_autostart () {
            GLib.File file = GLib.File.new_for_path (this.autostart_path);
            settings.autostart_on_login = false;
            save_to_json ();

            if (!file.query_exists ()) {
                return true;
            }

            try {
                file.delete ();
                return true;
            } catch (GLib.Error e) {
                GLib.warning ("Could not remove autostart file: %s", e.message);
                return false;
            }
        }

        private bool enable_autostart () {
            string autostart_dir = GLib.Path.get_dirname (this.autostart_path);
            GLib.File dir = GLib.File.new_for_path (autostart_dir);
            if (!dir.query_exists ()) {
                try {
                    dir.make_directory_with_parents ();
                } catch (GLib.Error e) {
                    GLib.warning ("Could not create autostart directory %s: %s", autostart_dir, e.message);
                    return false;
                }
            }

            GLib.File file = GLib.File.new_for_path (this.autostart_path);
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
                var stream = file.replace (null, false, GLib.FileCreateFlags.NONE);
                var dos = new GLib.DataOutputStream (stream);
                dos.put_string (content);
                dos.close ();

                settings.autostart_on_login = true;
                save_to_json ();
                return true;
            } catch (GLib.Error e) {
                GLib.warning ("Could not write autostart file at %s: %s", this.autostart_path, e.message);
                return false;
            }
        }
    }
}
