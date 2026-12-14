/* src/cli/main.vala
 * daemonettectl entry point: a GTK-free client of the per-user daemon.
 */

namespace Daemonette.Cli {

    public static int main (string[] args) {
        var options = new GlobalOptions ();
        string? parse_error = options.parse (args);
        var output = new CliOutput (options.json_output, options.no_color, options.quiet);

        if (parse_error != null) {
            output.print_error ((int) Ipc.ErrorCode.INVALID_PARAMS, parse_error, ExitCode.USAGE);
            return (int) ExitCode.USAGE;
        }

        if (options.show_version) {
            stdout.printf ("daemonettectl %s\n", APP_VERSION);
            return (int) ExitCode.OK;
        }

        if (options.show_help) {
            output.print_global_help ();
            return (int) ExitCode.OK;
        }

        if (options.remaining.size == 0) {
            output.print_global_help ();
            return (int) ExitCode.USAGE;
        }

        var runner = new CommandRunner (options, output);
        return runner.run (options.remaining);
    }
}
