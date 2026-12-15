/* src/core/models/app_settings.vala
 * Global configuration settings for the Daemonette application.
 */

namespace Daemonette {

    public class AppSettings : Object {
        public int poll_interval_seconds { get; set; default = 2; }
        public int max_log_lines { get; set; default = 2000; }
        public bool enable_notifications { get; set; default = true; }
        public bool autostart_on_login { get; set; default = false; }
        public string language { get; set; default = "system"; } // "system", "en", "es"
        public string container_runtime { get; set; default = "auto"; } // "auto", "docker", "podman"

        public AppSettings () {
        }

        /**
         * Copies every setting from source. Keeps callers from listing the
         * fields by hand when they need a candidate or a rollback copy.
         */
        public void copy_from (AppSettings source) {
            poll_interval_seconds = source.poll_interval_seconds;
            max_log_lines = source.max_log_lines;
            enable_notifications = source.enable_notifications;
            autostart_on_login = source.autostart_on_login;
            language = source.language;
            container_runtime = source.container_runtime;
        }
    }
}
