/* src/ipc/json_line_connection.vala
 * Framed, asynchronous JSON line transport shared by the IPC server
 * connections and the IPC client.
 */

namespace Daemonette.Ipc {

    public class JsonLineConnection : Object {
        public signal void frame_received (string line);
        public signal void framing_failed (string reason);
        public signal void io_error (string message);
        public signal void closed ();

        public bool is_closed { get; private set; default = false; }

        private GLib.SocketConnection socket;
        private GLib.InputStream input;
        private GLib.OutputStream output;
        private GLib.Cancellable cancellable = new GLib.Cancellable ();
        private NdjsonFramer framer = new NdjsonFramer ();
        private Gee.LinkedList<string> outgoing = new Gee.LinkedList<string> ();
        private bool write_active = false;
        private bool started = false;

        public JsonLineConnection (GLib.SocketConnection socket) {
            this.socket = socket;
            this.input = socket.get_input_stream ();
            this.output = socket.get_output_stream ();

            framer.frame_received.connect ((line) => {
                frame_received (line);
            });
            framer.framing_failed.connect ((reason) => {
                framing_failed (reason);
                close ();
            });
        }

        public void start () {
            if (started || is_closed) {
                return;
            }
            started = true;
            read_loop.begin ();
        }

        public void send_json (Json.Node node) {
            if (is_closed) {
                return;
            }

            string data = JsonRpc.serialize (node);
            outgoing.offer (data + "\n");
            pump_writes.begin ();
        }

        public void close () {
            if (is_closed) {
                return;
            }

            is_closed = true;
            cancellable.cancel ();

            try {
                socket.close (null);
            } catch (GLib.Error e) {
                // Closing an already broken socket is expected during teardown.
            }

            closed ();
        }

        private async void read_loop () {
            var buffer = new uint8[4096];

            while (!is_closed) {
                ssize_t read_count = 0;
                try {
                    read_count = yield input.read_async (buffer, GLib.Priority.DEFAULT, cancellable);
                } catch (GLib.IOError.CANCELLED e) {
                    break;
                } catch (GLib.Error e) {
                    if (!is_closed) {
                        io_error (e.message);
                    }
                    break;
                }

                if (read_count <= 0) {
                    break;
                }

                if (!framer.feed (buffer[0:(int) read_count])) {
                    break;
                }
            }

            close ();
        }

        private async void pump_writes () {
            if (write_active || is_closed) {
                return;
            }

            write_active = true;
            while (!is_closed && !outgoing.is_empty) {
                string? line = outgoing.poll ();
                if (line == null) {
                    break;
                }

                uint8[] data = line.data[0:line.length];
                size_t written = 0;
                try {
                    yield output.write_all_async (data, GLib.Priority.DEFAULT, cancellable, out written);
                } catch (GLib.IOError.CANCELLED e) {
                    write_active = false;
                    return;
                } catch (GLib.Error e) {
                    if (!is_closed) {
                        io_error (e.message);
                    }
                    write_active = false;
                    close ();
                    return;
                }
            }

            write_active = false;
            if (!is_closed && !outgoing.is_empty) {
                pump_writes.begin ();
            }
        }
    }
}
