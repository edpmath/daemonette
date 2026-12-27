/* tests/gui/test_daemon_bridge.vala
 * Tests for the GUI daemon bridge model: snapshot ingestion, event handling,
 * and the disconnect behavior of actions.
 */

namespace Daemonette.Tests {

    public void register_daemon_bridge_tests () {
        GLib.Test.add_func ("/gui/daemon_bridge/ingest_snapshot", test_ingest_snapshot);
        GLib.Test.add_func ("/gui/daemon_bridge/config_change_detection", test_config_change_detection);
        GLib.Test.add_func ("/gui/daemon_bridge/metrics_only_refresh", test_metrics_only_refresh);
        GLib.Test.add_func ("/gui/daemon_bridge/service_event_remove", test_service_event_remove);
        GLib.Test.add_func ("/gui/daemon_bridge/log_events", test_log_events);
        GLib.Test.add_func ("/gui/daemon_bridge/runtime_and_docker", test_runtime_and_docker);
        GLib.Test.add_func ("/gui/daemon_bridge/service_failed_recovered", test_service_failed_recovered);
        GLib.Test.add_func ("/gui/daemon_bridge/actions_without_daemon", test_actions_without_daemon);
    }

    private static DaemonBridge make_bridge () {
        return new DaemonBridge (GLib.Path.build_filename ("/tmp", "daemonette-bridge-test.sock"));
    }

    private static Json.Object snapshot_for (ServiceDefinition service) {
        return Daemonette.Ipc.DaemonJson.service_snapshot (
            service, new Daemonette.Ipc.ServiceRuntime (), true);
    }

    private void test_ingest_snapshot () {
        var bridge = make_bridge ();
        bool added = false;
        bridge.service_added.connect (() => {
            added = true;
        });

        var service = new ServiceDefinition ("srv_a", "A", "/tmp", "sleep 1");
        bridge.ingest_snapshot (snapshot_for (service), false);
        assert_true (bridge.services.size == 1);
        assert_false (added);

        // Announcing a genuinely new service emits service_added.
        var fresh = new ServiceDefinition ("srv_fresh", "Fresh", "/tmp", "sleep 1");
        bridge.ingest_snapshot (snapshot_for (fresh), true);
        assert_true (added);
        assert_true (bridge.get_service ("srv_fresh") != null);

        // Re-ingesting the same snapshot announces nothing.
        bool updated = false;
        bridge.service_updated.connect (() => {
            updated = true;
        });
        bridge.ingest_snapshot (snapshot_for (service), true);
        assert_false (updated);

        // Stacks and ungrouped lists are derived from the ingested services.
        var stacked = new ServiceDefinition ("srv_b", "B", "/tmp", "sleep 1", "", "demo");
        bridge.ingest_snapshot (snapshot_for (stacked), false);
        assert_true (bridge.get_stacks ().size == 1);
        assert_true (bridge.get_services_by_stack ("demo").size == 1);
        assert_true (bridge.get_ungrouped_services ().size == 2);
    }

    private void test_config_change_detection () {
        var bridge = make_bridge ();
        var service = new ServiceDefinition ("srv_cfg", "Cfg", "/tmp", "sleep 1");
        bridge.ingest_snapshot (snapshot_for (service), false);

        bool updated = false;
        bridge.service_updated.connect (() => {
            updated = true;
        });

        service.command = "sleep 2";
        bridge.ingest_snapshot (snapshot_for (service), true);
        assert_true (updated);
        assert_true (bridge.get_service ("srv_cfg").command == "sleep 2");
    }

    private void test_metrics_only_refresh () {
        var bridge = make_bridge ();
        var service = new ServiceDefinition ("srv_metrics", "Metrics", "/tmp", "sleep 1");
        service.status = ServiceStatus.RUNNING;
        service.metrics.pid = 100;
        bridge.ingest_snapshot (snapshot_for (service), false);

        bool updated = false;
        bool metrics_seen = false;
        bridge.service_updated.connect (() => {
            updated = true;
        });
        bridge.metrics_updated.connect (() => {
            metrics_seen = true;
        });

        service.metrics.pid = 101;
        bridge.ingest_snapshot (snapshot_for (service), true);
        assert_true (metrics_seen);
        assert_false (updated);
        assert_true (bridge.get_service ("srv_metrics").metrics.pid == 101);
    }

    private void test_service_event_remove () {
        var bridge = make_bridge ();
        var service = new ServiceDefinition ("srv_gone", "Gone", "/tmp", "sleep 1");
        bridge.ingest_snapshot (snapshot_for (service), false);

        string? removed_id = null;
        bridge.service_removed.connect ((service_id) => {
            removed_id = service_id;
        });

        var params = new Json.Object ();
        params.set_string_member ("service_id", "srv_gone");
        params.set_boolean_member ("removed", true);
        bridge.ingest_event (Ipc.Events.SERVICE, params);

        assert_true (removed_id == "srv_gone");
        assert_null (bridge.get_service ("srv_gone"));
        assert_true (bridge.services.size == 0);
    }

    private void test_log_events () {
        var bridge = make_bridge ();
        bridge.ingest_log ("srv_logs", "ready in 320 ms", false,
            "2026-12-14T10:00:00-0400");

        var buffer = bridge.get_log_buffer ("srv_logs");
        assert_true (buffer.size () == 1);
        var entries = buffer.get_entries ();
        assert_true (entries[0].text == "ready in 320 ms");
        assert_true (entries[0].timestamp.get_year () == 2026);

        // Malformed timestamps fall back to "now" instead of a null DateTime.
        bridge.ingest_log ("srv_logs", "bad timestamp", true, "not-a-date");
        assert_true (buffer.size () == 2);
        assert_true (buffer.get_entries ()[1].text == "bad timestamp");
    }

    private void test_runtime_and_docker () {
        var bridge = make_bridge ();
        var service = new ServiceDefinition ("srv_rt", "Runtime", "/tmp", "sleep 1");
        service.status = ServiceStatus.RUNNING;
        service.metrics.pid = 4321;
        service.metrics.pgid = 4321;
        service.metrics.cpu_percent = 2.5;
        service.metrics.memory_rss_bytes = 1048576;
        service.metrics.started_at = new GLib.DateTime.now_local ().add_seconds (-5);
        service.docker_containers.add (new DockerContainerInfo (
            "cnt_1", "web", "web", "nginx", "running", "Up 1m", "healthy", "80/tcp"));

        bridge.ingest_snapshot (snapshot_for (service), false);
        var ingested = bridge.get_service ("srv_rt");
        assert_nonnull (ingested);
        if (ingested == null) {
            return;
        }
        assert_true (ingested.status == ServiceStatus.RUNNING);
        assert_true (ingested.metrics.pid == 4321);
        assert_true (ingested.metrics.pgid == 4321);
        assert_true (ingested.metrics.cpu_percent == 2.5);
        assert_true (ingested.metrics.memory_rss_bytes == 1048576);
        assert_true (ingested.metrics.started_at != null);
        assert_true (ingested.docker_containers.size == 1);
        assert_true (ingested.docker_containers[0].name == "web");
        assert_true (ingested.docker_containers[0].health == "healthy");
    }

    private void test_service_failed_recovered () {
        var bridge = make_bridge ();
        var service = new ServiceDefinition ("srv_fail", "Fail", "/tmp", "sleep 1");
        service.status = ServiceStatus.RUNNING;
        bridge.ingest_snapshot (snapshot_for (service), false);

        bool failed_seen = false;
        bool recovered_seen = false;
        bridge.service_failed.connect ((id) => {
            if (id == "srv_fail") {
                failed_seen = true;
            }
        });
        bridge.service_recovered.connect ((id) => {
            if (id == "srv_fail") {
                recovered_seen = true;
            }
        });

        service.status = ServiceStatus.FAILED;
        bridge.ingest_snapshot (snapshot_for (service), true);
        assert_true (failed_seen);
        assert_false (recovered_seen);

        service.status = ServiceStatus.RUNNING;
        bridge.ingest_snapshot (snapshot_for (service), true);
        assert_true (recovered_seen);
    }

    private void test_actions_without_daemon () {
        var bridge = make_bridge ();
        bool failed = false;
        bridge.action_failed.connect (() => {
            failed = true;
        });

        var service = new ServiceDefinition ("srv_offline", "Offline", "/tmp", "true");
        bridge.start_service (service);

        assert_true (failed);
        assert_nonnull (bridge.last_action_error);
    }
}
