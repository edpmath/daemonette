/* src/ipc/framing.vala
 * Incremental NDJSON (newline-delimited JSON) framing for the IPC layer.
 */

namespace Daemonette.Ipc {

    /**
     * Splits a byte stream into complete UTF-8 JSON lines.
     * Blank lines and a trailing carriage return are ignored. A frame larger
     * than max_frame_bytes aborts the reader to protect the daemon.
     */
    public class NdjsonFramer : Object {
        public signal void frame_received (string line);
        public signal void framing_failed (string reason);

        public uint max_frame_bytes { get; set; default = MAX_FRAME_BYTES; }

        private GLib.ByteArray pending = new GLib.ByteArray ();
        private bool failed = false;

        public bool feed (uint8[] chunk) {
            if (failed) {
                return false;
            }

            pending.append (chunk);

            while (true) {
                bool has_nul = false;
                int newline_index = find_newline (out has_nul);
                if (has_nul) {
                    fail ("NDJSON frame contains a NUL byte");
                    return false;
                }

                if (newline_index < 0) {
                    break;
                }

                if ((uint) newline_index > max_frame_bytes) {
                    fail ("NDJSON frame exceeds %u bytes".printf (max_frame_bytes));
                    return false;
                }

                string raw_line = ((string) pending.data).substring (0, newline_index);
                pending.remove_range (0, (uint) newline_index + 1);

                dispatch_line (raw_line);
                if (failed) {
                    return false;
                }
            }

            if (pending.len > max_frame_bytes) {
                fail ("NDJSON frame exceeds %u bytes".printf (max_frame_bytes));
                return false;
            }

            return true;
        }

        public void reset () {
            pending.set_size (0);
            failed = false;
        }

        private int find_newline (out bool has_nul) {
            has_nul = false;
            for (uint index = 0; index < pending.len; index++) {
                if (pending.data[index] == 0) {
                    has_nul = true;
                    return -1;
                }
                if (pending.data[index] == '\n') {
                    return (int) index;
                }
            }
            return -1;
        }

        private void dispatch_line (string raw_line) {
            string line = raw_line;
            if (line.has_suffix ("\r")) {
                line = line.substring (0, line.length - 1);
            }

            if (line.strip () == "") {
                return;
            }

            if (!line.validate ()) {
                fail ("NDJSON frame is not valid UTF-8");
                return;
            }

            frame_received (line);
        }

        private void fail (string reason) {
            if (failed) {
                return;
            }

            failed = true;
            pending.set_size (0);
            framing_failed (reason);
        }
    }
}
