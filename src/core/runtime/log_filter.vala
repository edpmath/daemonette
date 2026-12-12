/* src/core/runtime/log_filter.vala
 * GTK-free filtering rules for container-prefixed log lines.
 */

namespace Daemonette {

    public class LogFilter : Object {

        /**
         * Returns true when a log line belongs to the requested container.
         * An empty filter or "__all__" matches every line.
         */
        public static bool line_matches_container_filter (string line, string filter) {
            if (filter == "" || filter == "__all__") {
                return true;
            }

            string clean_line = AnsiTokenizer.strip_ansi (line);
            if (matches_pipe_prefix (clean_line, filter)) {
                return true;
            }
            if (clean_line.contains (filter)) {
                return true;
            }
            if (clean_line.has_prefix ("--- [") && clean_line.contains (filter)) {
                return true;
            }
            return false;
        }

        private static bool matches_pipe_prefix (string clean_line, string filter) {
            int pipe_pos = clean_line.index_of ("|");
            if (pipe_pos <= 0) {
                return false;
            }

            string prefix = clean_line.substring (0, pipe_pos).strip ();
            return (prefix == filter || prefix.has_prefix (filter) || filter.has_prefix (prefix));
        }
    }
}
