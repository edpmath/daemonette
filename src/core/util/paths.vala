/* src/core/util/paths.vala
 * XDG-based filesystem locations shared by the daemon, CLI, and GUI.
 */

namespace Daemonette {

    public class Paths : Object {
        public const string APP_DIR_NAME = "daemonette";
        public const string CONTROL_SOCKET_NAME = "control.sock";
        public const string SERVICES_FILE_NAME = "services.json";

        public static string config_dir () {
            string base_path = resolve_xdg_dir ("XDG_CONFIG_HOME", ".config");
            return GLib.Path.build_filename (base_path, Paths.APP_DIR_NAME);
        }

        public static string state_dir () {
            string fallback = GLib.Path.build_filename (".local", "state");
            string base_path = resolve_xdg_dir ("XDG_STATE_HOME", fallback);
            return GLib.Path.build_filename (base_path, Paths.APP_DIR_NAME);
        }

        /**
         * Runtime directory for sockets and PID files.
         * Falls back to the per-user state directory when XDG_RUNTIME_DIR is
         * unavailable (for example in some headless SSH sessions).
         */
        public static string runtime_dir () {
            string? runtime_home = GLib.Environment.get_variable ("XDG_RUNTIME_DIR");
            if (runtime_home != null && runtime_home.strip () != "") {
                return GLib.Path.build_filename (runtime_home.strip (), Paths.APP_DIR_NAME);
            }
            return GLib.Path.build_filename (state_dir (), "run");
        }

        public static string logs_dir () {
            return GLib.Path.build_filename (state_dir (), "logs");
        }

        public static string control_socket_path () {
            return GLib.Path.build_filename (runtime_dir (), Paths.CONTROL_SOCKET_NAME);
        }

        public static string services_config_path () {
            return GLib.Path.build_filename (config_dir (), Paths.SERVICES_FILE_NAME);
        }

        /**
         * Creates a directory and its parents if needed.
         * The final directory is forced to mode 0700 so it can host the
         * per-user control socket and other private runtime data.
         */
        public static bool ensure_private_directory (string path) {
            int created = GLib.DirUtils.create_with_parents (path, 0700);
            if (created != 0 && !GLib.FileUtils.test (path, GLib.FileTest.IS_DIR)) {
                GLib.warning ("Could not create private directory %s", path);
                return false;
            }

            if (GLib.FileUtils.chmod (path, 0700) != 0) {
                GLib.warning ("Could not restrict permissions on private directory %s", path);
                return false;
            }

            return true;
        }

        /**
         * Creates a directory and its parents if needed.
         * Returns true when the directory already exists after the call.
         */
        public static bool ensure_directory (string path) {
            var dir = GLib.File.new_for_path (path);
            if (dir.query_exists ()) {
                return true;
            }

            try {
                dir.make_directory_with_parents ();
                return true;
            } catch (GLib.Error e) {
                // A concurrent creator may have won the race; treat it as success.
                if (dir.query_exists ()) {
                    return true;
                }
                GLib.warning ("Could not create directory %s: %s", path, e.message);
                return false;
            }
        }

        private static string resolve_xdg_dir (string env_var, string fallback_relative) {
            string? value = GLib.Environment.get_variable (env_var);
            if (value != null && value.strip () != "") {
                return value.strip ();
            }
            return GLib.Path.build_filename (GLib.Environment.get_home_dir (), fallback_relative);
        }
    }
}
