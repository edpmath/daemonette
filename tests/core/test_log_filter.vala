/* tests/core/test_log_filter.vala
 * Unit tests for container-prefixed log filtering.
 */

namespace Daemonette.Tests {

    public void register_log_filter_tests () {
        GLib.Test.add_func ("/core/log_filter/container_filter", test_line_matches_container_filter);
    }

    private void test_line_matches_container_filter () {
        // Universal match
        assert_true (LogFilter.line_matches_container_filter ("postgres-db | ready", ""));
        assert_true (LogFilter.line_matches_container_filter ("postgres-db | ready", "__all__"));

        // Matching container prefix
        assert_true (LogFilter.line_matches_container_filter ("postgres-db | ready", "postgres-db"));
        assert_true (LogFilter.line_matches_container_filter ("postgres-db-1 | ready", "postgres-db"));

        // Non-matching container prefix
        assert_true (!LogFilter.line_matches_container_filter ("postgres-db | ready", "valkey-cache"));
        assert_true (!LogFilter.line_matches_container_filter ("valkey-cache-1 | 1:M ready", "traefik"));

        // System headers mentioning target
        assert_true (LogFilter.line_matches_container_filter ("--- [Restarting container: valkey-cache] ---", "valkey-cache"));

        // ANSI colored prefix from docker compose
        assert_true (LogFilter.line_matches_container_filter ("\x1b[36mpostgres-db-1\x1b[0m | ready to accept connections", "postgres-db"));
        assert_true (!LogFilter.line_matches_container_filter ("\x1b[36mpostgres-db-1\x1b[0m | ready to accept connections", "valkey-cache"));
    }
}
