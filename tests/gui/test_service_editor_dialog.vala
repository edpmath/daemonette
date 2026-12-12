/* tests/gui/test_service_editor_dialog.vala
 * GTK tests for the service editor dialog.
 */

namespace Daemonette.Tests {

    public void register_service_editor_dialog_tests () {
        GLib.Test.add_func ("/gui/service_editor_dialog/instantiation", test_service_editor_dialog_instantiation);
    }

    private void test_service_editor_dialog_instantiation () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_diag_XXXXXX");
        var mgr = new ServiceManager (tmp_dir);

        // Test creating new service dialog
        var new_diag = new ServiceEditorDialog (null, mgr, null);
        assert_true (new_diag != null);
        new_diag.destroy ();

        // Test editing a Compose service
        var s_compose = new ServiceDefinition ("s_c", "Compose Svc", tmp_dir, "", "", "Stack", ServiceType.COMPOSE, "docker-compose.yml", "api");
        mgr.add_service (s_compose);

        var edit_diag = new ServiceEditorDialog (null, mgr, "s_c");
        assert_true (edit_diag != null);
        edit_diag.destroy ();

        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }
}
