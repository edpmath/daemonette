/* tests/daemon/runner.vala
 * Headless test runner for the daemon layer. It must not link GTK.
 */

namespace Daemonette.Tests {

    public static int main (string[] args) {
        GLib.Test.init (ref args);

        register_daemon_json_tests ();
        register_daemon_options_tests ();
        register_log_store_tests ();
        register_daemon_controller_tests ();

        return GLib.Test.run ();
    }
}
