/* src/core/runtime/container_runtime.vala
 * Detects the available container engine (Docker or Podman) and resolves the
 * command prefixes used to talk to it. DockerRunner builds the actual
 * workloads on top of this class.
 */

namespace Daemonette {

    public enum ContainerEngine {
        DOCKER,
        PODMAN;

        public string to_string_id () {
            return this == PODMAN ? "podman" : "docker";
        }

        public static ContainerEngine from_string_id (string? value) {
            if (value != null && value.strip ().down () == "podman") {
                return PODMAN;
            }
            return DOCKER;
        }
    }

    public enum ComposeProvider {
        /** `<engine> compose` (Docker Compose plugin or Podman's wrapper). */
        ENGINE_PLUGIN,
        /** Standalone `podman-compose`. */
        PODMAN_COMPOSE,
        /** Standalone legacy `docker-compose`. */
        DOCKER_COMPOSE
    }

    public class ContainerRuntime : Object {
        public const string ENGINE_ENV = "DAEMONETTE_CONTAINER_ENGINE";
        public const string COMPOSE_ENV = "DAEMONETTE_COMPOSE_PROVIDER";

        public ContainerEngine engine { get; private set; }
        public string engine_binary { get; private set; }
        public ComposeProvider compose_provider { get; private set; default = ComposeProvider.ENGINE_PLUGIN; }
        public string? compose_binary { get; private set; default = null; }

        private static ContainerRuntime? cached = null;
        private static string preferred_setting = "auto";

        public ContainerRuntime (ContainerEngine engine, string engine_binary) {
            this.engine = engine;
            this.engine_binary = engine_binary;
            resolve_compose_provider ();
        }

        /* -----------------------------------------------------------------
         * Detection
         * ----------------------------------------------------------------- */

        /**
         * Applies the persisted setting ("auto", "docker", or "podman").
         * The environment variable DAEMONETTE_CONTAINER_ENGINE overrides it,
         * which is handy for tests and one-off debugging.
         */
        public static void configure (string? setting) {
            string normalized = (setting == null) ? "auto" : setting.strip ().down ();
            if (normalized != "docker" && normalized != "podman") {
                normalized = "auto";
            }
            preferred_setting = normalized;
            cached = null;
        }

        /** Drops the cached detection (used by tests). */
        public static void reset () {
            cached = null;
            preferred_setting = "auto";
        }

        public static ContainerRuntime? get_default () {
            if (cached != null) {
                return cached;
            }
            cached = detect ();
            return cached;
        }

        public static string? resolve_engine_binary () {
            var runtime = get_default ();
            return runtime != null ? runtime.engine_binary : null;
        }

        public static bool is_available () {
            return resolve_engine_binary () != null;
        }

        /**
         * Returns true when command is a "docker run" or "podman run"
         * invocation, which defines its own container instead of starting an
         * existing named one. Both engines are accepted regardless of which
         * one is currently detected.
         */
        public static bool is_run_command (string? command) {
            if (command == null) {
                return false;
            }
            string trimmed = command.strip ();
            return trimmed.has_prefix ("docker run") || trimmed.has_prefix ("podman run");
        }

        public static string[] get_compose_prefix () {
            var runtime = get_default ();
            if (runtime == null) {
                return { "docker", "compose" };
            }
            return runtime.compose_prefix ();
        }

        private static ContainerRuntime? detect () {
            string mode = preferred_setting ?? "auto";
            string? env_mode = GLib.Environment.get_variable (ENGINE_ENV);
            if (env_mode != null && env_mode.strip () != "") {
                mode = env_mode.strip ().down ();
            }

            var requested = detect_requested_mode (mode);
            if (requested != null) {
                return requested;
            }

            string? docker = find_binary ("docker");
            if (docker != null) {
                return new ContainerRuntime (ContainerEngine.DOCKER, docker);
            }
            string? podman = find_binary ("podman");
            if (podman != null) {
                return new ContainerRuntime (ContainerEngine.PODMAN, podman);
            }
            return null;
        }

        private static ContainerRuntime? detect_requested_mode (string? mode) {
            if (mode != "podman" && mode != "docker") {
                return null;
            }

            var engine = (mode == "podman") ? ContainerEngine.PODMAN : ContainerEngine.DOCKER;
            string? binary = find_binary (mode);
            if (binary != null) {
                return new ContainerRuntime (engine, binary);
            }

            string label = (mode == "podman") ? "Podman" : "Docker";
            GLib.message ("%s was requested but is not installed; auto-detecting instead", label);
            return null;
        }

        private static string? find_binary (string name) {
            string? in_path = GLib.Environment.find_program_in_path (name);
            if (in_path != null && in_path != "" &&
                GLib.FileUtils.test (in_path, GLib.FileTest.IS_EXECUTABLE)) {
                return in_path;
            }

            string[] candidates = {
                "/usr/bin/" + name,
                "/usr/local/bin/" + name,
                "/bin/" + name
            };
            foreach (var candidate in candidates) {
                if (GLib.FileUtils.test (candidate, GLib.FileTest.IS_EXECUTABLE)) {
                    return candidate;
                }
            }
            return null;
        }

        /* -----------------------------------------------------------------
         * Compose
         * ----------------------------------------------------------------- */

        private void resolve_compose_provider () {
            string? env_provider = GLib.Environment.get_variable (COMPOSE_ENV);
            string mode = (env_provider != null) ? env_provider.strip ().down () : "auto";

            if (mode == "podman-compose" && use_standalone ("podman-compose", ComposeProvider.PODMAN_COMPOSE)) {
                return;
            }
            if (mode == "docker-compose" && use_standalone ("docker-compose", ComposeProvider.DOCKER_COMPOSE)) {
                return;
            }
            if (mode == "engine" || mode == "plugin") {
                compose_provider = ComposeProvider.ENGINE_PLUGIN;
                return;
            }

            // Auto: an explicitly installed standalone podman-compose wins,
            // otherwise use the engine's compose plugin/wrapper.
            if (engine == ContainerEngine.PODMAN &&
                use_standalone ("podman-compose", ComposeProvider.PODMAN_COMPOSE)) {
                return;
            }
            compose_provider = ComposeProvider.ENGINE_PLUGIN;
        }

        private bool use_standalone (string binary_name, ComposeProvider provider) {
            string? binary = find_binary (binary_name);
            if (binary == null) {
                return false;
            }
            compose_provider = provider;
            compose_binary = binary;
            return true;
        }

        /**
         * Full command prefix for compose invocations, for example
         * { "/usr/bin/docker", "compose" } or { "/usr/bin/podman-compose" }.
         */
        public string[] compose_prefix () {
            switch (compose_provider) {
                case ComposeProvider.PODMAN_COMPOSE:
                    return { compose_binary ?? "podman-compose" };
                case ComposeProvider.DOCKER_COMPOSE:
                    return { compose_binary ?? "docker-compose" };
                case ComposeProvider.ENGINE_PLUGIN:
                default:
                    return { engine_binary, "compose" };
            }
        }

        /* -----------------------------------------------------------------
         * Rootless Podman socket
         * ----------------------------------------------------------------- */

        /**
         * Returns the rootless Podman API URI for this user, or null when the
         * active engine is Docker. The socket may not be running yet; the
         * canonical path is returned either way.
         */
        public string? socket_uri () {
            if (engine != ContainerEngine.PODMAN) {
                return null;
            }

            string? runtime_dir = GLib.Environment.get_variable ("XDG_RUNTIME_DIR");
            string primary;
            if (runtime_dir != null && runtime_dir.strip () != "") {
                primary = GLib.Path.build_filename (runtime_dir.strip (), "podman", "podman.sock");
            } else {
                primary = "/run/user/%d/podman/podman.sock".printf ((int) Posix.getuid ());
            }

            if (GLib.FileUtils.test (primary, GLib.FileTest.EXISTS)) {
                return "unix://" + primary;
            }

            string fallback = "/run/user/%d/podman/podman.sock".printf ((int) Posix.getuid ());
            if (GLib.FileUtils.test (fallback, GLib.FileTest.EXISTS)) {
                return "unix://" + fallback;
            }
            return "unix://" + primary;
        }

        /**
         * Exports DOCKER_HOST for API-based compose providers when Podman is
         * selected. It never overwrites an explicit user value.
         */
        public void export_socket_environment () {
            string? uri = socket_uri ();
            if (uri == null) {
                return;
            }
            if (GLib.Environment.get_variable ("DOCKER_HOST") != null) {
                return;
            }
            GLib.Environment.set_variable ("DOCKER_HOST", uri, true);
        }

        public static void export_default_socket_environment () {
            var runtime = get_default ();
            if (runtime == null) {
                return;
            }
            runtime.export_socket_environment ();
        }
    }
}
