/* src/cli/main.vala
 * daemonettectl entry point. The daemon client is implemented in DAE-3.
 */

namespace Daemonette.Cli {

    [CCode (cname = "APP_VERSION")]
    private extern const string APP_VERSION;

    public static int main (string[] args) {
        if ("--version" in args) {
            stdout.printf ("daemonettectl %s\n", APP_VERSION);
            return 0;
        }

        if ("--help" in args) {
            print_help ();
            return 0;
        }

        stderr.printf ("daemonettectl: the daemon client is not implemented yet (DAE-3).\n");
        return 4;
    }

    private static void print_help () {
        stdout.printf ("Usage: daemonettectl [OPTION]\n");
        stdout.printf ("\n");
        stdout.printf ("  --version   Print version and exit\n");
        stdout.printf ("  --help      Print this help and exit\n");
    }
}
