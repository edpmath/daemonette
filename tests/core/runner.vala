/* tests/core/runner.vala
 * Headless test runner for the core layer. It must not link GTK.
 */

namespace Daemonette.Tests {

    public static int main (string[] args) {
        GLib.Test.init (ref args);

        register_models_tests ();
        register_i18n_tests ();
        register_paths_tests ();
        register_log_buffer_tests ();
        register_service_manager_tests ();
        register_container_runtime_tests ();
        register_docker_runner_tests ();
        register_process_runner_tests ();
        register_log_filter_tests ();
        register_ansi_tokenizer_tests ();

        return GLib.Test.run ();
    }
}
