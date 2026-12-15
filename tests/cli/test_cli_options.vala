/* tests/cli/test_cli_options.vala
 * Unit tests for global option parsing in daemonettectl.
 */

namespace Daemonette.Tests {

    public void register_cli_options_tests () {
        GLib.Test.add_func ("/cli/options/defaults", test_options_defaults);
        GLib.Test.add_func ("/cli/options/global_flags", test_options_global_flags);
        GLib.Test.add_func ("/cli/options/socket_and_timeout", test_options_socket_and_timeout);
        GLib.Test.add_func ("/cli/options/invalid_values", test_options_invalid_values);
        GLib.Test.add_func ("/cli/options/remaining_order", test_options_remaining_order);
    }

    private void test_options_defaults () {
        var options = new Cli.GlobalOptions ();
        assert_null (options.parse ({ "daemonettectl" }));
        assert_false (options.json_output);
        assert_false (options.no_color);
        assert_false (options.quiet);
        assert_false (options.non_interactive);
        assert_false (options.assume_yes);
        assert_false (options.dry_run);
        assert_true (options.timeout_seconds == 30);
        assert_null (options.socket_path);
        assert_true (options.remaining.size == 0);
    }

    private void test_options_global_flags () {
        var options = new Cli.GlobalOptions ();
        assert_null (options.parse ({ "daemonettectl", "--json", "-q", "--no-color",
            "--non-interactive", "-y", "--dry-run" }));
        assert_true (options.json_output);
        assert_true (options.quiet);
        assert_true (options.no_color);
        assert_true (options.non_interactive);
        assert_true (options.assume_yes);
        assert_true (options.dry_run);
    }

    private void test_options_socket_and_timeout () {
        var options = new Cli.GlobalOptions ();
        assert_null (options.parse ({ "daemonettectl", "--socket=/tmp/a.sock",
            "--timeout", "5", "status" }));
        assert_true (options.socket_path == "/tmp/a.sock");
        assert_true (options.timeout_seconds == 5);
        assert_true (options.remaining.size == 1);
        assert_true (options.remaining[0] == "status");

        var second = new Cli.GlobalOptions ();
        assert_null (second.parse ({ "daemonettectl", "--socket", "/tmp/b.sock",
            "--timeout=7" }));
        assert_true (second.socket_path == "/tmp/b.sock");
        assert_true (second.timeout_seconds == 7);
    }

    private void test_options_invalid_values () {
        assert_invalid ({ "daemonettectl", "--timeout=0" }, "between 1 and 3600");
        assert_invalid ({ "daemonettectl", "--timeout=abc" }, "whole number");
        assert_invalid ({ "daemonettectl", "--timeout" }, "requires");
        assert_invalid ({ "daemonettectl", "--socket" }, "requires a path");
    }

    private static void assert_invalid (string[] args, string needle) {
        var options = new Cli.GlobalOptions ();
        string? error = options.parse (args);
        assert_nonnull (error);
        if (error != null) {
            assert_true (error.contains (needle));
        }
    }

    private void test_options_remaining_order () {
        var options = new Cli.GlobalOptions ();
        assert_null (options.parse ({ "daemonettectl", "start", "srv_a", "--json", "--", "srv_b" }));
        assert_true (options.remaining.size == 4);
        assert_true (options.remaining[0] == "start");
        assert_true (options.remaining[1] == "srv_a");
        assert_true (options.remaining[2] == "--");
        assert_true (options.remaining[3] == "srv_b");
    }
}
