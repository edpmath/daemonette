/* tests/core/test_container_runtime.vala
 * Unit tests for Docker/Podman detection, compose command prefixes, and
 * socket environment handling.
 */

namespace Daemonette.Tests {

    public void register_container_runtime_tests () {
        GLib.Test.add_func ("/core/container_runtime/engine_ids", test_engine_ids);
        GLib.Test.add_func ("/core/container_runtime/run_command", test_run_command);
        GLib.Test.add_func ("/core/container_runtime/compose_prefix", test_compose_prefix);
        GLib.Test.add_func ("/core/container_runtime/compose_auto_provider", test_compose_auto_provider);
        GLib.Test.add_func ("/core/container_runtime/detection", test_detection);
        GLib.Test.add_func ("/core/container_runtime/podman_socket", test_podman_socket);
    }

    private static string make_fake_binary (string directory, string name) {
        string path = GLib.Path.build_filename (directory, name);
        try {
            GLib.FileUtils.set_contents (path, "#!/bin/sh\nexit 0\n");
            GLib.FileUtils.chmod (path, 0755);
        } catch (GLib.FileError e) {
            GLib.error ("Could not create fake binary %s: %s", path, e.message);
        }
        return path;
    }

    private static string? runtime_save_env (string name) {
        return GLib.Environment.get_variable (name);
    }

    private static void runtime_restore_env (string name, string? value) {
        if (value == null) {
            GLib.Environment.unset_variable (name);
            return;
        }
        GLib.Environment.set_variable (name, value, true);
    }

    private void test_engine_ids () {
        assert_true (ContainerEngine.DOCKER.to_string_id () == "docker");
        assert_true (ContainerEngine.PODMAN.to_string_id () == "podman");
        assert_true (ContainerEngine.from_string_id ("podman") == ContainerEngine.PODMAN);
        assert_true (ContainerEngine.from_string_id ("PODMAN") == ContainerEngine.PODMAN);
        assert_true (ContainerEngine.from_string_id ("docker") == ContainerEngine.DOCKER);
        assert_true (ContainerEngine.from_string_id (null) == ContainerEngine.DOCKER);
    }

    private void test_run_command () {
        assert_true (ContainerRuntime.is_run_command ("docker run -d nginx"));
        assert_true (ContainerRuntime.is_run_command ("  podman run --rm alpine"));
        assert_false (ContainerRuntime.is_run_command ("docker start web"));
        assert_false (ContainerRuntime.is_run_command (""));
        assert_false (ContainerRuntime.is_run_command (null));
    }

    private void test_compose_prefix () {
        string? original = runtime_save_env (ContainerRuntime.COMPOSE_ENV);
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

        runtime_restore_env (ContainerRuntime.COMPOSE_ENV, original);
        ContainerRuntime.reset ();
    }

    private void test_compose_auto_provider () {
        string directory = TestUtils.make_test_directory ("daemonette_test_compose_XXXXXX");
        make_fake_binary (directory, "podman-compose");
        make_fake_binary (directory, "docker-compose");

        string? original_path = runtime_save_env ("PATH");
        string? original_compose = runtime_save_env (ContainerRuntime.COMPOSE_ENV);
        GLib.Environment.set_variable ("PATH", directory, true);
        GLib.Environment.unset_variable (ContainerRuntime.COMPOSE_ENV);

        // Auto picks the standalone podman-compose for the Podman engine.
        var podman = new ContainerRuntime (ContainerEngine.PODMAN, "podman");
        assert_true (podman.compose_provider == ComposeProvider.PODMAN_COMPOSE);
        string[] prefix = podman.compose_prefix ();
        assert_true (prefix.length == 1);
        assert_true (prefix[0].has_suffix ("podman-compose"));

        // The environment can force a provider.
        GLib.Environment.set_variable (ContainerRuntime.COMPOSE_ENV, "engine", true);
        var plugin = new ContainerRuntime (ContainerEngine.PODMAN, "podman");
        assert_true (plugin.compose_provider == ComposeProvider.ENGINE_PLUGIN);

        GLib.Environment.set_variable (ContainerRuntime.COMPOSE_ENV, "docker-compose", true);
        var legacy = new ContainerRuntime (ContainerEngine.DOCKER, "docker");
        assert_true (legacy.compose_provider == ComposeProvider.DOCKER_COMPOSE);

        runtime_restore_env ("PATH", original_path);
        runtime_restore_env (ContainerRuntime.COMPOSE_ENV, original_compose);
        ContainerRuntime.reset ();
        TestUtils.remove_test_directory_and_contents (directory);
    }

    private void test_detection () {
        string directory = TestUtils.make_test_directory ("daemonette_test_runtime_XXXXXX");
        make_fake_binary (directory, "docker");
        make_fake_binary (directory, "podman");

        string? original_path = runtime_save_env ("PATH");
        string? original_engine = runtime_save_env (ContainerRuntime.ENGINE_ENV);
        string? original_compose = runtime_save_env (ContainerRuntime.COMPOSE_ENV);
        GLib.Environment.set_variable ("PATH", directory, true);
        GLib.Environment.unset_variable (ContainerRuntime.ENGINE_ENV);
        GLib.Environment.unset_variable (ContainerRuntime.COMPOSE_ENV);
        ContainerRuntime.reset ();

        ContainerRuntime.configure ("podman");
        var selected = ContainerRuntime.get_default ();
        assert_true (selected != null);
        if (selected != null) {
            assert_true (selected.engine == ContainerEngine.PODMAN);
            assert_true (selected.engine_binary.has_prefix (directory));
        }

        ContainerRuntime.configure ("docker");
        selected = ContainerRuntime.get_default ();
        assert_true (selected != null);
        if (selected != null) {
            assert_true (selected.engine == ContainerEngine.DOCKER);
            assert_true (selected.engine_binary.has_prefix (directory));
        }

        // Auto prefers Docker when both are available.
        ContainerRuntime.configure ("auto");
        selected = ContainerRuntime.get_default ();
        assert_true (selected != null);
        if (selected != null) {
            assert_true (selected.engine == ContainerEngine.DOCKER);
        }

        // The environment variable overrides the persisted setting.
        GLib.Environment.set_variable (ContainerRuntime.ENGINE_ENV, "podman", true);
        ContainerRuntime.configure ("docker");
        selected = ContainerRuntime.get_default ();
        assert_true (selected != null);
        if (selected != null) {
            assert_true (selected.engine == ContainerEngine.PODMAN);
        }

        runtime_restore_env ("PATH", original_path);
        runtime_restore_env (ContainerRuntime.ENGINE_ENV, original_engine);
        runtime_restore_env (ContainerRuntime.COMPOSE_ENV, original_compose);
        ContainerRuntime.reset ();
        TestUtils.remove_test_directory_and_contents (directory);
    }

    private void test_podman_socket () {
        string directory = TestUtils.make_test_directory ("daemonette_test_runtime_sock_XXXXXX");
        string? original_runtime_dir = runtime_save_env ("XDG_RUNTIME_DIR");
        string? original_docker_host = runtime_save_env ("DOCKER_HOST");
        GLib.Environment.set_variable ("XDG_RUNTIME_DIR", directory, true);
        GLib.Environment.unset_variable ("DOCKER_HOST");

        var podman = new ContainerRuntime (ContainerEngine.PODMAN, "podman");
        string expected = "unix://" + GLib.Path.build_filename (directory, "podman", "podman.sock");
        assert_true (podman.socket_uri () == expected);

        podman.export_socket_environment ();
        assert_true (GLib.Environment.get_variable ("DOCKER_HOST") == expected);

        // An explicit DOCKER_HOST is never overwritten.
        GLib.Environment.set_variable ("DOCKER_HOST", "unix:///custom.sock", true);
        podman.export_socket_environment ();
        assert_true (GLib.Environment.get_variable ("DOCKER_HOST") == "unix:///custom.sock");

        var docker = new ContainerRuntime (ContainerEngine.DOCKER, "docker");
        assert_true (docker.socket_uri () == null);

        runtime_restore_env ("XDG_RUNTIME_DIR", original_runtime_dir);
        runtime_restore_env ("DOCKER_HOST", original_docker_host);
        TestUtils.remove_test_directory_and_contents (directory);
    }
}
