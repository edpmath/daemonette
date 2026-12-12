/* tests/core/test_paths.vala
 * Unit tests for XDG path resolution.
 */

namespace Daemonette.Tests {

    public void register_paths_tests () {
        GLib.Test.add_func ("/core/paths/config_dir", test_config_dir);
        GLib.Test.add_func ("/core/paths/state_and_logs", test_state_and_logs);
        GLib.Test.add_func ("/core/paths/runtime_dir", test_runtime_dir);
        GLib.Test.add_func ("/core/paths/ensure_directory", test_ensure_directory);
        GLib.Test.add_func ("/core/paths/ensure_private_directory", test_ensure_private_directory);
    }

    private void test_config_dir () {
        string? previous = GLib.Environment.get_variable ("XDG_CONFIG_HOME");
        GLib.Environment.set_variable ("XDG_CONFIG_HOME", "/tmp/daemonette-test-xdg-config", true);

        string expected = GLib.Path.build_filename ("/tmp/daemonette-test-xdg-config", "daemonette");
        assert_true (Paths.config_dir () == expected);

        restore_env ("XDG_CONFIG_HOME", previous);
    }

    private void test_state_and_logs () {
        string? previous = GLib.Environment.get_variable ("XDG_STATE_HOME");
        GLib.Environment.set_variable ("XDG_STATE_HOME", "/tmp/daemonette-test-xdg-state", true);

        string expected_state = GLib.Path.build_filename ("/tmp/daemonette-test-xdg-state", "daemonette");
        string expected_logs = GLib.Path.build_filename (expected_state, "logs");
        assert_true (Paths.state_dir () == expected_state);
        assert_true (Paths.logs_dir () == expected_logs);

        restore_env ("XDG_STATE_HOME", previous);
    }

    private void test_runtime_dir () {
        string? previous_runtime = GLib.Environment.get_variable ("XDG_RUNTIME_DIR");
        string? previous_state = GLib.Environment.get_variable ("XDG_STATE_HOME");

        GLib.Environment.set_variable ("XDG_RUNTIME_DIR", "/tmp/daemonette-test-runtime", true);
        string expected_runtime = GLib.Path.build_filename ("/tmp/daemonette-test-runtime", "daemonette");
        assert_true (Paths.runtime_dir () == expected_runtime);
        assert_true (Paths.control_socket_path ().has_suffix ("/control.sock"));

        GLib.Environment.set_variable ("XDG_STATE_HOME", "/tmp/daemonette-test-fallback-state", true);
        GLib.Environment.set_variable ("XDG_RUNTIME_DIR", "", true);
        string expected_fallback = GLib.Path.build_filename (
            "/tmp/daemonette-test-fallback-state", "daemonette", "run"
        );
        assert_true (Paths.runtime_dir () == expected_fallback);

        restore_env ("XDG_RUNTIME_DIR", previous_runtime);
        restore_env ("XDG_STATE_HOME", previous_state);
    }

    private void test_ensure_directory () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_paths_XXXXXX");
        string target = GLib.Path.build_filename (tmp_dir, "daemonette");

        assert_true (Paths.ensure_directory (target));
        assert_true (GLib.FileUtils.test (target, GLib.FileTest.IS_DIR));
        assert_true (Paths.ensure_directory (target));

        GLib.DirUtils.remove (target);
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_ensure_private_directory () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_paths_private_XXXXXX");
        string target = GLib.Path.build_filename (tmp_dir, "daemonette", "run");

        assert_true (Paths.ensure_private_directory (target));
        assert_true (GLib.FileUtils.test (target, GLib.FileTest.IS_DIR));

        Posix.Stat stat_buffer;
        assert_true (Posix.stat (target, out stat_buffer) == 0);
        assert_true ((stat_buffer.st_mode & 0777) == 0700);

        GLib.DirUtils.remove (target);
        GLib.DirUtils.remove (GLib.Path.get_dirname (target));
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void restore_env (string name, string? previous) {
        if (previous == null) {
            GLib.Environment.unset_variable (name);
            return;
        }
        GLib.Environment.set_variable (name, previous, true);
    }
}
