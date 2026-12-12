/* src/daemon/main.vala
 * daemonette-daemon entry point. The per-user daemon is implemented in DAE-11.
 */

namespace Daemonette.Daemon {

    [CCode (cname = "APP_VERSION")]
    private extern const string APP_VERSION;

    public static int main (string[] args) {
        if ("--version" in args) {
            stdout.printf ("daemonette-daemon %s\n", APP_VERSION);
            return 0;
        }

        if ("--help" in args) {
            print_help ();
            return 0;
        }

        stderr.printf ("daemonette-daemon: the daemon is not implemented yet (DAE-11).\n");
        return 1;
    }

    private static void print_help () {
        stdout.printf ("Usage: daemonette-daemon [OPTION]\n");
        stdout.printf ("\n");
        stdout.printf ("  --version   Print version and exit\n");
        stdout.printf ("  --help      Print this help and exit\n");
    }
}
