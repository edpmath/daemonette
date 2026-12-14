/* src/cli/cli_version.vala
 * Version constant shared by the CLI entry point and the schema command.
 */

namespace Daemonette.Cli {

    [CCode (cname = "APP_VERSION")]
    public extern const string APP_VERSION;
}
