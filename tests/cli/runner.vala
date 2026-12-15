/* tests/cli/runner.vala
 * Headless subprocess tests for daemonettectl. It must not link GTK.
 */

namespace Daemonette.Tests {

    public static int main (string[] args) {
        GLib.Test.init (ref args);

        register_cli_tests ();
        register_cli_options_tests ();
        register_cli_output_tests ();
        register_cli_schema_tests ();

        return GLib.Test.run ();
    }
}
