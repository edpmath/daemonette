/* tests/ipc/runner.vala
 * Headless test runner for the IPC layer. It must not link GTK.
 */

namespace Daemonette.Tests {

    public static int main (string[] args) {
        GLib.Test.init (ref args);

        register_ipc_protocol_tests ();
        register_ipc_framing_tests ();
        register_ipc_server_client_tests ();

        return GLib.Test.run ();
    }
}
