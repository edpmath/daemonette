/* tests/support/test_utils.vala
 * Shared testing utilities for unit test suites.
 */

namespace Daemonette.Tests {

    public class TestUtils : Object {

        public static string make_test_directory (string prefix) {
            try {
                return GLib.DirUtils.make_tmp (prefix);
            } catch (GLib.Error e) {
                GLib.error ("Could not create temporary test directory '%s': %s", prefix, e.message);
            }
        }

        public static void remove_test_directory_and_contents (string dir_path) {
            remove_file_recursively (GLib.File.new_for_path (dir_path));
        }

        private static void remove_file_recursively (GLib.File file) {
            try {
                var info = file.query_info (
                    "standard::type",
                    GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                    null
                );

                if (info.get_file_type () == GLib.FileType.DIRECTORY) {
                    var enumerator = file.enumerate_children (
                        "standard::name,standard::type",
                        GLib.FileQueryInfoFlags.NOFOLLOW_SYMLINKS,
                        null
                    );
                    GLib.FileInfo? child_info = null;
                    while ((child_info = enumerator.next_file (null)) != null) {
                        remove_file_recursively (file.get_child (child_info.get_name ()));
                    }
                }

                file.delete (null);
            } catch (GLib.Error e) {
                // Cleanup is best effort: a test failure may already have
                // removed part of the tree.
            }
        }
    }
}
