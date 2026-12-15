/* tests/core/test_container_runtime.vala
 * Unit tests for Docker/Podman detection and compose command prefixes.
 */

namespace Daemonette.Tests {

    public void register_container_runtime_tests () {
        GLib.Test.add_func ("/core/container_runtime/engine_ids", test_engine_ids);
        GLib.Test.add_func ("/core/container_runtime/compose_prefix", test_compose_prefix);
        GLib.Test.add_func ("/core/container_runtime/podman_socket", test_podman_socket);
        GLib.Test.add_func ("/core/container_runtime/run_command", test_run_command);
    }

    private void test_run_command () {
        assert_true (ContainerRuntime.is_run_command ("docker run -d nginx"));
        assert_true (ContainerRuntime.is_run_command ("  podman run --rm alpine"));
        assert_false (ContainerRuntime.is_run_command ("docker start web"));
        assert_false (ContainerRuntime.is_run_command (""));
        assert_false (ContainerRuntime.is_run_command (null));
    }

    private void test_engine_ids () {
        assert_true (ContainerEngine.DOCKER.to_string_id () == "docker");
        assert_true (ContainerEngine.PODMAN.to_string_id () == "podman");
        assert_true (ContainerEngine.from_string_id ("podman") == ContainerEngine.PODMAN);
        assert_true (ContainerEngine.from_string_id ("PODMAN") == ContainerEngine.PODMAN);
        assert_true (ContainerEngine.from_string_id ("docker") == ContainerEngine.DOCKER);
        assert_true (ContainerEngine.from_string_id (null) == ContainerEngine.DOCKER);
    }

    private void test_compose_prefix () {
        // Force the engine plugin so the test does not depend on which
        // standalone compose binaries are installed.
        GLib.Environment.set_variable (ContainerRuntime.COMPOSE_ENV, "engine", true);

        var podman = new ContainerRuntime (ContainerEngine.PODMAN, "podman");
        assert_true (podman.compose_provider == ComposeProvider.ENGINE_PLUGIN);
        string[] prefix = podman.compose_prefix ();
        assert_true (prefix.length == 2);
        assert_true (prefix[0] == "podman");
        assert_true (prefix[1] == "compose");

        var docker = new ContainerRuntime (ContainerEngine.DOCKER, "/usr/bin/docker");
        string[] docker_prefix = docker.compose_prefix ();
        assert_true (docker_prefix.length == 2);
        assert_true (docker_prefix[0] == "/usr/bin/docker");
        assert_true (docker_prefix[1] == "compose");

        GLib.Environment.set_variable (ContainerRuntime.COMPOSE_ENV, "", true);
        ContainerRuntime.reset ();
    }

    private void test_podman_socket () {
        var podman = new ContainerRuntime (ContainerEngine.PODMAN, "podman");
        string? uri = podman.socket_uri ();
        assert_true (uri != null);
        if (uri != null) {
            assert_true (uri.has_prefix ("unix://"));
            assert_true (uri.contains ("podman.sock"));
        }

        var docker = new ContainerRuntime (ContainerEngine.DOCKER, "docker");
        assert_true (docker.socket_uri () == null);
    }
}
