/* src/daemon/log_store.vala
 * Durable per-service JSON-lines log files under the XDG state directory.
 */

namespace Daemonette.Daemon {

    public class LogStore : Object {
        public const int64 DEFAULT_MAX_FILE_BYTES = 10 * 1024 * 1024;

        public string base_dir { get; private set; }
        public int64 max_file_bytes { get; set; default = DEFAULT_MAX_FILE_BYTES; }

        private Gee.HashMap<string, LogFileWriter> writers;
        private uint flush_timeout_id = 0;

        public LogStore (string? custom_base_dir = null) {
            this.base_dir = (custom_base_dir != null && custom_base_dir.strip () != "")
                ? custom_base_dir.strip ()
                : Paths.logs_dir ();
            this.writers = new Gee.HashMap<string, LogFileWriter> ();
            Paths.ensure_private_directory (this.base_dir);
        }

        public void append (string service_id, string? stack, string text,
                            bool is_stderr, GLib.DateTime timestamp) {
            string path = path_for (service_id, stack);
            var writer = writers.get (service_id);
            if (writer != null && writer.path != path) {
                writer.close ();
                writers.unset (service_id);
                writer = null;
            }
            if (writer == null) {
                writer = new LogFileWriter (path, max_file_bytes);
                writers.set (service_id, writer);
            }

            writer.enqueue (serialize_line (text, is_stderr, timestamp));
            schedule_flush ();
        }

        public string path_for (string service_id, string? stack) {
            string group = sanitize_component (stack ?? "", "default");
            string file_name = sanitize_component (service_id, "service") + ".log";
            return GLib.Path.build_filename (base_dir, group, file_name);
        }

        /**
         * Appends persisted entries to the in-memory ring buffer, keeping the
         * newest max_lines entries and their original timestamps.
         */
        public int load_into (ServiceDefinition service, LogRingBuffer buffer, int max_lines) {
            var writer = writers.get (service.id);
            if (writer != null) {
                writer.flush ();
            }

            string path = path_for (service.id, service.stack);
            string? contents = null;
            try {
                GLib.FileUtils.get_contents (path, out contents);
            } catch (GLib.FileError e) {
                return 0;
            }
            if (contents == null || contents.strip () == "") {
                return 0;
            }

            var parsed = new Gee.ArrayList<LogEntry> ();
            foreach (var line in contents.split ("\n")) {
                if (line.strip () == "") {
                    continue;
                }
                var entry = parse_line (line);
                if (entry != null) {
                    parsed.add (entry);
                }
            }

            int limit = max_lines > 0 ? max_lines : buffer.max_lines;
            int start = parsed.size > limit ? parsed.size - limit : 0;
            int loaded = 0;
            for (int index = start; index < parsed.size; index++) {
                buffer.append_entry (parsed[index]);
                loaded++;
            }
            return loaded;
        }

        public void clear (ServiceDefinition service) {
            var writer = writers.get (service.id);
            if (writer != null) {
                writer.discard ();
                writers.unset (service.id);
            }

            string path = path_for (service.id, service.stack);
            try {
                GLib.FileUtils.set_contents (path, "");
                GLib.FileUtils.chmod (path, 0600);
            } catch (GLib.FileError e) {
                GLib.warning ("Could not truncate log file %s: %s", path, e.message);
            }
        }

        public void close_service (string service_id) {
            var writer = writers.get (service_id);
            if (writer == null) {
                return;
            }
            // Persist buffered lines before closing: removing a service must
            // not silently drop the last <200 ms of its output.
            writer.flush ();
            writer.close ();
            writers.unset (service_id);
        }

        public void flush () {
            if (flush_timeout_id != 0) {
                GLib.Source.remove (flush_timeout_id);
                flush_timeout_id = 0;
            }
            foreach (var writer in writers.values) {
                writer.flush ();
            }
        }

        public void close () {
            flush ();
            foreach (var writer in writers.values) {
                writer.close ();
            }
            writers.clear ();
        }

        private void schedule_flush () {
            if (flush_timeout_id != 0) {
                return;
            }
            flush_timeout_id = GLib.Timeout.add (200, () => {
                flush_timeout_id = 0;
                flush ();
                return GLib.Source.REMOVE;
            });
        }

        public static string sanitize_component (string raw, string fallback) {
            var builder = new GLib.StringBuilder ();
            for (int index = 0; index < raw.length; index++) {
                char value = raw[index];
                bool safe = (value >= 'a' && value <= 'z') ||
                            (value >= 'A' && value <= 'Z') ||
                            (value >= '0' && value <= '9') ||
                            value == '-' || value == '_';
                builder.append_c (safe ? value : '_');
            }

            string result = builder.str.strip ();
            if (result == "") {
                return fallback;
            }
            return result;
        }

        private static string serialize_line (string text, bool is_stderr, GLib.DateTime timestamp) {
            var object = new Json.Object ();
            object.set_string_member ("timestamp", timestamp.to_string ());
            object.set_string_member ("text", text);
            object.set_boolean_member ("is_stderr", is_stderr);
            return Ipc.JsonRpc.serialize (Ipc.JsonRpc.object_to_node (object));
        }

        private static LogEntry? parse_line (string line) {
            var parser = new Json.Parser ();
            try {
                parser.load_from_data (line, -1);
            } catch (GLib.Error e) {
                return null;
            }

            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
                return null;
            }

            var object = root.get_object ();
            string? text = Ipc.JsonRpc.optional_string (object, "text");
            if (text == null) {
                return null;
            }

            bool is_stderr = Ipc.JsonRpc.optional_bool (object, "is_stderr");
            GLib.DateTime? timestamp = null;
            string? raw_timestamp = Ipc.JsonRpc.optional_string (object, "timestamp");
            if (raw_timestamp != null && raw_timestamp != "") {
                timestamp = new GLib.DateTime.from_iso8601 (raw_timestamp, new GLib.TimeZone.local ());
            }
            return new LogEntry (text, is_stderr, timestamp);
        }

        private class LogFileWriter : Object {
            public string path { get; private set; }
            private int64 max_bytes;
            private GLib.FileStream? stream = null;
            private Gee.ArrayList<string> pending;

            public LogFileWriter (string path, int64 max_bytes) {
                this.path = path;
                this.max_bytes = max_bytes > 0 ? max_bytes : DEFAULT_MAX_FILE_BYTES;
                this.pending = new Gee.ArrayList<string> ();
            }

            public void enqueue (string line) {
                pending.add (line);
            }

            public void flush () {
                if (pending.size == 0) {
                    return;
                }

                open_if_needed ();
                if (stream == null) {
                    pending.clear ();
                    return;
                }

                foreach (var line in pending) {
                    stream.puts (line);
                    stream.puts ("\n");
                }
                pending.clear ();
                stream.flush ();

                if (stream.tell () >= max_bytes) {
                    rotate ();
                }
            }

            public void discard () {
                pending.clear ();
                close ();
            }

            public void close () {
                if (stream == null) {
                    return;
                }
                stream.flush ();
                stream = null;
            }

            private void open_if_needed () {
                if (stream != null) {
                    return;
                }

                string directory = GLib.Path.get_dirname (path);
                if (!Paths.ensure_private_directory (directory)) {
                    GLib.warning ("Could not create log directory %s", directory);
                    return;
                }

                if (exceeds_rotation_limit (path)) {
                    rotate_file ();
                }

                stream = GLib.FileStream.open (path, "a");
                if (stream == null) {
                    GLib.warning ("Could not open log file %s", path);
                    return;
                }
                GLib.FileUtils.chmod (path, 0600);
            }

            private bool exceeds_rotation_limit (string path) {
                if (!GLib.FileUtils.test (path, GLib.FileTest.EXISTS)) {
                    return false;
                }
                Posix.Stat stat_buffer;
                return Posix.stat (path, out stat_buffer) == 0 && stat_buffer.st_size >= max_bytes;
            }

            private void rotate () {
                close ();
                rotate_file ();
            }

            private void rotate_file () {
                string archive = path + ".1";
                GLib.FileUtils.unlink (archive);
                GLib.FileUtils.rename (path, archive);
            }
        }
    }
}
