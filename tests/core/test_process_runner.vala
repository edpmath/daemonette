/* tests/core/test_process_runner.vala
 * Unit tests for ProcessRunner, stream capturing, and process lifecycle.
 */

namespace Daemonette.Tests {

    public void register_process_runner_tests () {
        GLib.Test.add_func ("/core/process_runner/start_and_capture_output", test_start_and_capture_output);
        GLib.Test.add_func ("/core/process_runner/stop_terminates_pgid", test_stop_terminates_pgid);
        GLib.Test.add_func ("/core/process_runner/shell_and_path_resolution", test_shell_and_path_resolution);
        GLib.Test.add_func ("/core/process_runner/project_local_bins", test_project_local_bins);
        GLib.Test.add_func ("/core/process_runner/stack_execution_and_status", test_stack_execution_and_status);
        GLib.Test.add_func ("/core/process_runner/mixed_docker_and_process_stack", test_mixed_docker_and_process_stack);
        GLib.Test.add_func ("/core/process_runner/exit_event_manual_stop", test_exit_event_manual_stop);
        GLib.Test.add_func ("/core/process_runner/exit_event_failure", test_exit_event_failure);
        GLib.Test.add_func ("/core/process_runner/stop_all_cancels_auto_restart", test_stop_all_cancels_auto_restart);
    }

    private static void pump_loop (uint milliseconds) {
        var loop = new GLib.MainLoop ();
        GLib.Timeout.add (milliseconds, () => {
            loop.quit ();
            return GLib.Source.REMOVE;
        });
        loop.run ();
    }

    private void test_stop_all_cancels_auto_restart () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_restart_XXXXXX");
        var mgr = new ServiceManager (tmp_dir);
        var runner = new ProcessRunner (mgr);

        var service = new ServiceDefinition ("srv_crash", "Crash", tmp_dir, "exit 3");
        service.use_shell = true;
        service.auto_restart = true;
        mgr.add_service (service);

        int starts = 0;
        runner.status_changed.connect ((s_id, status) => {
            if (s_id == service.id && status == ServiceStatus.STARTING) {
                starts++;
            }
        });

        assert_true (runner.start_service (service));
        pump_loop (1000); // let it crash and schedule the 2 s auto-restart
        assert_true (service.status == ServiceStatus.FAILED);

        runner.stop_all ();
        pump_loop (3000); // longer than the auto-restart delay
        assert_true (starts == 1);
        assert_false (runner.is_running (service.id));

        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_start_and_capture_output () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_runner_XXXXXX");
        var mgr = new ServiceManager (tmp_dir);
        var runner = new ProcessRunner (mgr);

        var service = new ServiceDefinition ("srv_echo", "Echo Service", tmp_dir, "echo HelloDaemonette");
        service.use_shell = true;
        mgr.add_service (service);

        var loop = new GLib.MainLoop ();
        bool output_found = false;

        runner.output_received.connect ((s_id, line, is_stderr) => {
            if (line.contains ("HelloDaemonette")) {
                output_found = true;
            }
        });

        runner.status_changed.connect ((s_id, status) => {
            if (s_id == service.id && status == ServiceStatus.STOPPED) {
                loop.quit ();
            }
        });

        // Safety timeout to prevent hangs
        GLib.Timeout.add_seconds (5, () => {
            loop.quit ();
            return GLib.Source.REMOVE;
        });

        bool started = runner.start_service (service);
        assert_true (started);

        loop.run ();

        assert_true (output_found);
        assert_true (service.status == ServiceStatus.STOPPED);

        var buffer = runner.get_log_buffer (service.id);
        assert_true (buffer.size () > 0);

        // Cleanup
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_stop_terminates_pgid () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_kill_XXXXXX");
        var mgr = new ServiceManager (tmp_dir);
        var runner = new ProcessRunner (mgr);

        var service = new ServiceDefinition ("srv_sleeper", "Sleeper Service", tmp_dir, "sleep 30");
        service.use_shell = true;
        mgr.add_service (service);

        var loop = new GLib.MainLoop ();

        bool started = runner.start_service (service);
        assert_true (started);
        assert_true (runner.is_running (service.id));

        int pid = runner.get_pid (service.id);
        int pgid = runner.get_pgid (service.id);
        assert_true (pid > 0);
        assert_true (pgid > 0);

        runner.status_changed.connect ((s_id, status) => {
            if (s_id == service.id && status == ServiceStatus.STOPPED) {
                loop.quit ();
            }
        });

        // Stop service after 200 ms
        GLib.Timeout.add (200, () => {
            runner.stop_service (service.id);
            return GLib.Source.REMOVE;
        });

        // Safety timeout
        GLib.Timeout.add_seconds (5, () => {
            loop.quit ();
            return GLib.Source.REMOVE;
        });

        loop.run ();

        assert_true (!runner.is_running (service.id));
        assert_true (service.status == ServiceStatus.STOPPED);

        // Cleanup
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_shell_and_path_resolution () {
        string shell = ProcessRunner.resolve_user_shell ();
        assert_true (shell != "");
        assert_true (GLib.FileUtils.test (shell, GLib.FileTest.IS_EXECUTABLE));

        string merged = ProcessRunner.merge_paths ({ "/bin:/usr/bin", "/usr/bin:/usr/local/bin", "/bin" });
        assert_true (merged == "/bin:/usr/bin:/usr/local/bin");

        string cached_path = ProcessRunner.get_cached_user_shell_path ();
        assert_true (cached_path != "");
    }

    private void test_project_local_bins () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_local_bins_XXXXXX");
        var mgr = new ServiceManager (tmp_dir);
        var runner = new ProcessRunner (mgr);

        // Create mock node_modules/.bin and .venv/bin
        string node_bin_dir = GLib.Path.build_filename (tmp_dir, "node_modules", ".bin");
        string venv_bin_dir = GLib.Path.build_filename (tmp_dir, ".venv", "bin");
        GLib.DirUtils.create_with_parents (node_bin_dir, 0755);
        GLib.DirUtils.create_with_parents (venv_bin_dir, 0755);

        var service = new ServiceDefinition ("srv_test_bins", "Test Bins", tmp_dir, "quasar dev");
        service.use_shell = true;
        mgr.add_service (service);

        string[] envp = runner.build_effective_environment (service);
        string? path = GLib.Environ.get_variable (envp, "PATH");
        assert_true (path != null);
        assert_true (path.contains (node_bin_dir));
        assert_true (path.contains (venv_bin_dir));

        // Ensure node_bin_dir precedes standard directories
        int node_idx = path.index_of (node_bin_dir);
        int venv_idx = path.index_of (venv_bin_dir);
        int usr_bin_idx = path.index_of ("/usr/bin");
        assert_true (node_idx < usr_bin_idx);
        assert_true (venv_idx < usr_bin_idx);

        // Verify argv uses resolved user shell instead of hardcoded /bin/sh
        string[]? argv = runner.resolve_command_argv (service.command, service.use_shell, service.name);
        assert_true (argv != null);
        assert_true (argv.length == 3);
        assert_true (argv[0] == ProcessRunner.resolve_user_shell ());
        assert_true (argv[1] == "-c");
        assert_true (argv[2] == "quasar dev");

        // Cleanup
        TestUtils.remove_test_directory_and_contents (node_bin_dir);
        TestUtils.remove_test_directory_and_contents (venv_bin_dir);
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_stack_execution_and_status () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_stack_exec_XXXXXX");
        var mgr = new ServiceManager (tmp_dir);
        var runner = new ProcessRunner (mgr);

        var s1 = new ServiceDefinition ("srv_s1", "S1", tmp_dir, "sleep 10", "", "BatchStack");
        var s2 = new ServiceDefinition ("srv_s2", "S2", tmp_dir, "sleep 10", "", "BatchStack");
        mgr.add_service (s1);
        mgr.add_service (s2);

        // Initially stopped
        assert_true (runner.get_stack_status ("BatchStack") == StackStatus.STOPPED);

        // Start stack
        runner.start_stack ("BatchStack");
        assert_true (runner.is_running ("srv_s1"));
        assert_true (runner.is_running ("srv_s2"));
        assert_true (runner.get_stack_status ("BatchStack") == StackStatus.RUNNING);

        // Stop one service manually -> PARTIALLY_RUNNING
        var loop = new GLib.MainLoop ();
        runner.status_changed.connect ((s_id, status) => {
            if (s_id == "srv_s1" && status == ServiceStatus.STOPPED) {
                loop.quit ();
            }
        });
        GLib.Timeout.add (1500, () => {
            loop.quit ();
            return GLib.Source.REMOVE;
        });

        runner.stop_service ("srv_s1");
        loop.run ();

        assert_true (runner.get_stack_status ("BatchStack") == StackStatus.PARTIALLY_RUNNING);

        // Stop stack
        var loop2 = new GLib.MainLoop ();
        runner.status_changed.connect ((s_id, status) => {
            if (s_id == "srv_s2" && status == ServiceStatus.STOPPED) {
                loop2.quit ();
            }
        });
        GLib.Timeout.add (1500, () => {
            loop2.quit ();
            return GLib.Source.REMOVE;
        });

        runner.stop_stack ("BatchStack");
        loop2.run ();

        assert_true (runner.get_stack_status ("BatchStack") == StackStatus.STOPPED);

        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_mixed_docker_and_process_stack () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_mixed_stack_XXXXXX");
        var mgr = new ServiceManager (tmp_dir);
        var runner = new ProcessRunner (mgr);

        // 1. Native process in stack
        var s_proc = new ServiceDefinition ("srv_native", "Native Frontend", tmp_dir, "sleep 15", "", "MixedStack", ServiceType.PROCESS);

        // 2. Compose service in same stack
        var s_comp = new ServiceDefinition ("srv_compose", "Compose Backend", tmp_dir, "", "", "MixedStack", ServiceType.COMPOSE, "docker-compose.yml");

        mgr.add_service (s_proc);
        mgr.add_service (s_comp);

        assert_true (mgr.get_services_by_stack ("MixedStack").size == 2);
        assert_true (runner.get_stack_status ("MixedStack") == StackStatus.STOPPED);

        // Verify composite status calculation for mixed stacks
        s_proc.status = ServiceStatus.RUNNING;
        s_comp.status = ServiceStatus.STOPPED;
        assert_true (runner.get_stack_status ("MixedStack") == StackStatus.PARTIALLY_RUNNING);

        s_comp.status = ServiceStatus.RUNNING;
        assert_true (runner.get_stack_status ("MixedStack") == StackStatus.RUNNING);

        s_proc.status = ServiceStatus.STOPPED;
        s_comp.status = ServiceStatus.STOPPED;
        assert_true (runner.get_stack_status ("MixedStack") == StackStatus.STOPPED);

        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_exit_event_manual_stop () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_exit_manual_XXXXXX");
        var mgr = new ServiceManager (tmp_dir);
        var runner = new ProcessRunner (mgr);

        var service = new ServiceDefinition ("srv_exit_manual", "Manual", tmp_dir, "sleep 30");
        service.use_shell = true;
        mgr.add_service (service);

        var loop = new GLib.MainLoop ();
        int reported_code = -999;
        int reported_signal = -999;
        bool reported_crash = true;
        bool exit_seen = false;

        runner.service_exited.connect ((s_id, exit_code, term_signal, crashed) => {
            if (s_id != service.id) {
                return;
            }
            reported_code = exit_code;
            reported_signal = term_signal;
            reported_crash = crashed;
            exit_seen = true;
            loop.quit ();
        });

        GLib.Timeout.add (5000, () => {
            loop.quit ();
            return GLib.Source.REMOVE;
        });

        assert_true (runner.start_service (service));
        GLib.Timeout.add (150, () => {
            runner.stop_service (service.id);
            return GLib.Source.REMOVE;
        });

        loop.run ();

        assert_true (exit_seen);
        assert_true (!reported_crash);
        assert_true (reported_code == 128 + (int) Posix.Signal.TERM);
        assert_true (reported_signal == (int) Posix.Signal.TERM);
        assert_true (!runner.is_running (service.id));

        runner.stop_all ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }

    private void test_exit_event_failure () {
        string tmp_dir = TestUtils.make_test_directory ("daemonette_test_exit_failure_XXXXXX");
        var mgr = new ServiceManager (tmp_dir);
        var runner = new ProcessRunner (mgr);

        var service = new ServiceDefinition ("srv_exit_failure", "Failure", tmp_dir, "exit 7");
        service.use_shell = true;
        mgr.add_service (service);

        var loop = new GLib.MainLoop ();
        int reported_code = -999;
        bool reported_crash = false;
        bool exit_seen = false;

        runner.service_exited.connect ((s_id, exit_code, term_signal, crashed) => {
            if (s_id != service.id) {
                return;
            }
            reported_code = exit_code;
            reported_crash = crashed;
            exit_seen = true;
            loop.quit ();
        });

        GLib.Timeout.add (5000, () => {
            loop.quit ();
            return GLib.Source.REMOVE;
        });

        assert_true (runner.start_service (service));
        loop.run ();

        assert_true (exit_seen);
        assert_true (reported_code == 7);
        assert_true (reported_crash);
        assert_true (!runner.is_running (service.id));

        runner.stop_all ();
        TestUtils.remove_test_directory_and_contents (tmp_dir);
    }
}
