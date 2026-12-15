/* tests/daemon/test_daemon_options.vala
 * Unit tests for the daemon command-line options.
 */

namespace Daemonette.Tests {

    public void register_daemon_options_tests () {
        GLib.Test.add_func ("/daemon/options/defaults", test_daemon_options_defaults);
        GLib.Test.add_func ("/daemon/options/paths", test_daemon_options_paths);
        GLib.Test.add_func ("/daemon/options/flags", test_daemon_options_flags);
        GLib.Test.add_func ("/daemon/options/unknown_option", test_daemon_options_unknown);
        GLib.Test.add_func ("/daemon/options/missing_value", test_daemon_options_missing_value);
    }

    private void test_daemon_options_defaults () {
        var options = new Daemonette.Daemon.DaemonOptions ();
        assert_true (options.parse ({ "daemonette-daemon" }));
        assert_null (options.socket_path);
        assert_null (options.config_dir);
        assert_null (options.logs_dir);
        assert_true (options.autostart);
        assert_false (options.allow_shutdown);
        assert_false (options.show_version);
        assert_false (options.show_help);
    }

    private void test_daemon_options_paths () {
        var options = new Daemonette.Daemon.DaemonOptions ();
        assert_true (options.parse ({ "daemonette-daemon",
            "--socket=/tmp/control.sock",
            "--config-dir", "/tmp/config",
            "--logs-dir=/tmp/logs" }));
        assert_true (options.socket_path == "/tmp/control.sock");
        assert_true (options.config_dir == "/tmp/config");
        assert_true (options.logs_dir == "/tmp/logs");

        var separated = new Daemonette.Daemon.DaemonOptions ();
        assert_true (separated.parse ({ "daemonette-daemon", "--socket", "/tmp/s.sock" }));
        assert_true (separated.socket_path == "/tmp/s.sock");
    }

    private void test_daemon_options_flags () {
        var options = new Daemonette.Daemon.DaemonOptions ();
        assert_true (options.parse ({ "daemonette-daemon", "--no-autostart",
            "--allow-shutdown", "--foreground" }));
        assert_false (options.autostart);
        assert_true (options.allow_shutdown);

        var help = new Daemonette.Daemon.DaemonOptions ();
        assert_true (help.parse ({ "daemonette-daemon", "--help" }));
        assert_true (help.show_help);

        var short_help = new Daemonette.Daemon.DaemonOptions ();
        assert_true (short_help.parse ({ "daemonette-daemon", "-h" }));
        assert_true (short_help.show_help);

        var version = new Daemonette.Daemon.DaemonOptions ();
        assert_true (version.parse ({ "daemonette-daemon", "--version" }));
        assert_true (version.show_version);
    }

    private void test_daemon_options_unknown () {
        var options = new Daemonette.Daemon.DaemonOptions ();
        assert_false (options.parse ({ "daemonette-daemon", "--nope" }));
    }

    private void test_daemon_options_missing_value () {
        var socket = new Daemonette.Daemon.DaemonOptions ();
        assert_false (socket.parse ({ "daemonette-daemon", "--socket" }));

        var config = new Daemonette.Daemon.DaemonOptions ();
        assert_false (config.parse ({ "daemonette-daemon", "--config-dir" }));

        var logs = new Daemonette.Daemon.DaemonOptions ();
        assert_false (logs.parse ({ "daemonette-daemon", "--logs-dir" }));
    }
}
