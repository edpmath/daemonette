/* tests/daemon/test_log_store.vala
 * Unit tests for durable per-service log persistence and rotation.
 */

namespace Daemonette.Tests {

    public void register_log_store_tests () {
        GLib.Test.add_func ("/daemon/log_store/path_sanitization", test_path_sanitization);
        GLib.Test.add_func ("/daemon/log_store/persist_and_reload", test_persist_and_reload);
        GLib.Test.add_func ("/daemon/log_store/clear", test_clear);
        GLib.Test.add_func ("/daemon/log_store/rotation", test_rotation);
        GLib.Test.add_func ("/daemon/log_store/close_service_flushes_pending", test_close_service_flushes_pending);
    }

    private void test_close_service_flushes_pending () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_log_close_XXXXXX");
        var store = new Daemonette.Daemon.LogStore (tmp_dir);
        var service = new ServiceDefinition ("srv_close", "Close", "/tmp", "true", "", "stack");

        // append() buffers for up to 200 ms; close_service() must persist it.
        store.append (service.id, service.stack, "pending line", false,
            new GLib.DateTime.now_local ());
        store.close_service (service.id);

        assert_true (read_file (store.path_for (service.id, service.stack)).contains ("pending line"));

        store.close ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private static string read_file (string path) {
        string contents = "";
        try {
            GLib.FileUtils.get_contents (path, out contents);
        } catch (GLib.FileError e) {
            GLib.error ("Could not read %s: %s", path, e.message);
        }
        return contents;
    }

    private void test_path_sanitization () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_log_paths_XXXXXX");
        var store = new Daemonette.Daemon.LogStore (tmp_dir);

        string path = store.path_for ("../../evil id", "my/stack");
        assert_true (path.has_prefix (tmp_dir + "/"));
        assert_true (path.has_suffix (".log"));

        string relative = path.substring (tmp_dir.length + 1);
        assert_false (relative.contains (".."));
        assert_false (relative.contains (" "));
        assert_true (relative.contains ("/"));
        assert_true (relative.index_of ("/") == relative.last_index_of ("/"));

        assert_true (Daemonette.Daemon.LogStore.sanitize_component ("", "fallback") == "fallback");
        string dotted = Daemonette.Daemon.LogStore.sanitize_component ("...", "fallback");
        assert_true (dotted != "");
        assert_false (dotted.contains ("."));

        store.close ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_persist_and_reload () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_log_persist_XXXXXX");
        var store = new Daemonette.Daemon.LogStore (tmp_dir);
        var service = new ServiceDefinition ("srv_logs", "Logs", "/tmp", "true", "", "my stack");

        var first = new GLib.DateTime.utc (2026, 12, 13, 10, 0, 0.0);
        var second = new GLib.DateTime.utc (2026, 12, 13, 10, 1, 0.0);
        var third = new GLib.DateTime.utc (2026, 12, 13, 10, 2, 0.0);

        store.append (service.id, service.stack, "first line", false, first);
        store.append (service.id, service.stack, "second line", false, second);
        store.append (service.id, service.stack, "error line", true, third);
        store.flush ();

        string path = store.path_for (service.id, service.stack);
        assert_true (GLib.FileUtils.test (path, GLib.FileTest.EXISTS));

        Posix.Stat file_stat;
        assert_true (Posix.stat (path, out file_stat) == 0);
        assert_true ((file_stat.st_mode & 0777) == 0600);

        string directory = GLib.Path.get_dirname (path);
        Posix.Stat dir_stat;
        assert_true (Posix.stat (directory, out dir_stat) == 0);
        assert_true ((dir_stat.st_mode & 0777) == 0700);

        string contents = read_file (path);
        string[] lines = contents.strip ().split ("\n");
        assert_true (lines.length == 3);
        assert_true (lines[0].contains ("\"first line\""));
        assert_true (lines[2].contains ("\"error line\""));
        assert_true (lines[2].contains ("\"is_stderr\":true"));

        var buffer = new LogRingBuffer (100);
        assert_true (store.load_into (service, buffer, 100) == 3);
        assert_true (buffer.size () == 3);
        assert_true (buffer.get_entries ().get (2).text == "error line");
        assert_true (buffer.get_entries ().get (2).is_stderr);
        assert_true (buffer.get_entries ().get (0).timestamp.to_unix () == first.to_unix ());

        var limited = new LogRingBuffer (100);
        assert_true (store.load_into (service, limited, 2) == 2);
        assert_true (limited.size () == 2);
        assert_true (limited.get_entries ().get (0).text == "second line");
        assert_true (limited.get_entries ().get (1).text == "error line");

        store.close ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_clear () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_log_clear_XXXXXX");
        var store = new Daemonette.Daemon.LogStore (tmp_dir);
        var service = new ServiceDefinition ("srv_clear", "Clear", "/tmp", "true", "", "stack");

        store.append (service.id, service.stack, "line to remove", false,
            new GLib.DateTime.now_local ());
        store.flush ();
        string path = store.path_for (service.id, service.stack);
        assert_true (read_file (path).contains ("line to remove"));

        store.clear (service);
        assert_true (read_file (path) == "");

        var buffer = new LogRingBuffer (10);
        assert_true (store.load_into (service, buffer, 10) == 0);

        // Appending after clear reopens the truncated file.
        store.append (service.id, service.stack, "after clear", false,
            new GLib.DateTime.now_local ());
        store.flush ();
        assert_true (read_file (path).contains ("after clear"));

        store.close ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_rotation () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_log_rotate_XXXXXX");
        var store = new Daemonette.Daemon.LogStore (tmp_dir);
        store.max_file_bytes = 200;

        var service = new ServiceDefinition ("srv_rotate", "Rotate", "/tmp", "true", "", "stack");
        string path = store.path_for (service.id, service.stack);

        string padding = string.nfill (80, 'x');
        for (int index = 0; index < 10; index++) {
            store.append (service.id, service.stack, "line %d %s".printf (index, padding), false,
                new GLib.DateTime.now_local ());
        }
        store.flush ();

        assert_true (GLib.FileUtils.test (path + ".1", GLib.FileTest.EXISTS));
        assert_false (GLib.FileUtils.test (path, GLib.FileTest.EXISTS));

        store.append (service.id, service.stack, "fresh line", false, new GLib.DateTime.now_local ());
        store.flush ();
        assert_true (GLib.FileUtils.test (path, GLib.FileTest.EXISTS));
        assert_true (read_file (path).contains ("fresh line"));

        Posix.Stat stat_buffer;
        assert_true (Posix.stat (path, out stat_buffer) == 0);
        assert_true (stat_buffer.st_size < store.max_file_bytes);

        store.close ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }
}
