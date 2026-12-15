/* tests/gui/runner.vala
 * GTK test runner for the GUI layer.
 */

namespace Daemonette.Tests {

    public static int main (string[] args) {
        GLib.Test.init (ref args);

        // Initialize GTK without failing in headless CI environments with no display
        Gtk.init_check (ref args);

        register_ansi_renderer_tests ();
        register_service_editor_dialog_tests ();
        register_daemon_bridge_tests ();

        return GLib.Test.run ();
    }
}
