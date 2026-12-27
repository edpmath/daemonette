/* src/gui/tray_indicator.vala
 * System tray indicator (Ayatana AppIndicator) with hierarchical context menus.
 */

namespace Daemonette {

    public class TrayIndicator : Object {
        private AppIndicator.Indicator indicator;
        private DaemonBridge bridge;
        private Gtk.Menu? current_menu;
        private Gtk.MenuItem? header_item = null;
        private Gee.HashMap<string, Gtk.MenuItem> service_items;
        private Gee.HashMap<string, Gtk.MenuItem> stack_items;
        private uint menu_update_id = 0;

        public signal void request_new_service ();
        public signal void request_edit_service (string service_id);
        public signal void request_open_logs (string? service_id);
        public signal void request_open_container_logs (string service_id, string container_name);
        public signal void request_quit ();

        public TrayIndicator (DaemonBridge bridge) {
            this.bridge = bridge;
            this.service_items = new Gee.HashMap<string, Gtk.MenuItem> ();
            this.stack_items = new Gee.HashMap<string, Gtk.MenuItem> ();

            this.indicator = new AppIndicator.Indicator (
                "daemonette",
                "daemonette",
                AppIndicator.IndicatorCategory.APPLICATION_STATUS
            );
            setup_icon_theme ();
            this.indicator.set_status (AppIndicator.IndicatorStatus.ACTIVE);
            this.indicator.set_title ("Daemonette");

            // Listen to events to refresh the menu
            bridge.service_added.connect ((s) => schedule_menu_update ());
            bridge.service_updated.connect ((s) => schedule_menu_update ());
            bridge.service_removed.connect ((id) => schedule_menu_update ());
            bridge.services_reloaded.connect (() => schedule_menu_update ());
            bridge.status_changed.connect ((id, st) => schedule_menu_update ());
            bridge.metrics_updated.connect (() => update_metrics_labels ());
            bridge.service_failed.connect ((id) => notify_service_failed (id));
            bridge.service_recovered.connect ((id) => notify_service_recovered (id));

            // React immediately to language switching
            I18n.get_instance ().language_changed.connect (() => schedule_menu_update ());

            update_menu ();
        }

        /**
         * Coalesces bursts of daemon events (metrics snapshots arrive on every
         * poll) into one menu rebuild.
         */
        private void schedule_menu_update () {
            if (menu_update_id != 0) {
                return;
            }
            menu_update_id = GLib.Timeout.add (200, () => {
                menu_update_id = 0;
                update_menu ();
                return GLib.Source.REMOVE;
            });
        }

        public void update_menu () {
            var menu = new Gtk.Menu ();

            int running_count = 0;
            int failed_count = 0;
            uint64 total_ram = 0;
            count_service_stats (out running_count, out failed_count, out total_ram);

            update_indicator_icon (failed_count);

            // 1. Top summary header
            menu.append (build_header_item (running_count, total_ram));
            menu.append (new Gtk.SeparatorMenuItem ());

            // 2. Individual submenus per service
            populate_services_section (menu);
            menu.append (new Gtk.SeparatorMenuItem ());

            // 3. Global actions
            append_global_actions (menu, running_count);
            menu.append (new Gtk.SeparatorMenuItem ());

            // 4. Autostart on boot
            menu.append (build_autostart_item ());

            // 5. Container runtime selector (Docker / Podman)
            menu.append (build_runtime_item ());

            // 6. Language selector
            menu.append (build_language_item ());

            // 7. Quit
            menu.append (build_quit_item ());

            menu.show_all ();
            this.indicator.set_menu (menu);
            this.current_menu = menu;
        }

        private void count_service_stats (out int running_count, out int failed_count, out uint64 total_ram) {
            running_count = 0;
            failed_count = 0;
            total_ram = 0;

            foreach (var s in bridge.services) {
                if (s.status == ServiceStatus.RUNNING || s.status == ServiceStatus.STARTING) {
                    running_count++;
                    total_ram += s.metrics.memory_rss_bytes;
                    continue;
                }
                if (s.status == ServiceStatus.FAILED) {
                    failed_count++;
                }
            }
        }

        private void setup_icon_theme () {
            // First check working directory / assets
            string local_assets = GLib.Path.build_filename (GLib.Environment.get_current_dir (), "assets");
            if (GLib.FileUtils.test (local_assets, GLib.FileTest.IS_DIR)) {
                indicator.set_icon_theme_path (local_assets);
                return;
            }

            // Fallback: check relative to binary location
            try {
                string exe_target = GLib.FileUtils.read_link ("/proc/self/exe");
                string exe_dir = GLib.Path.get_dirname (exe_target);
                string relative_assets = GLib.Path.build_filename (exe_dir, "..", "assets");
                if (GLib.FileUtils.test (relative_assets, GLib.FileTest.IS_DIR)) {
                    indicator.set_icon_theme_path (relative_assets);
                    return;
                }
            } catch (GLib.Error e) {
                // Ignore if link read fails
            }
        }

        private void update_indicator_icon (int failed_count) {
            if (failed_count > 0) {
                indicator.set_status (AppIndicator.IndicatorStatus.ATTENTION);
                indicator.set_attention_icon_full ("dialog-warning", tr ("Daemonette - Service error"));
                return;
            }
            indicator.set_status (AppIndicator.IndicatorStatus.ACTIVE);
            indicator.set_icon_full ("daemonette", "Daemonette");
        }

        private Gtk.MenuItem build_header_item (int running_count, uint64 total_ram) {
            string ram_str = format_bytes (total_ram);
            string header_text = (running_count > 0)
                ? tr ("[●] %d active | Total RAM: %s").printf (running_count, ram_str)
                : tr ("[○] 0 active (Idle)");

            var item = new Gtk.MenuItem.with_label (header_text);
            item.set_sensitive (false);
            this.header_item = item;
            return item;
        }

        private void populate_services_section (Gtk.Menu menu) {
            service_items.clear ();
            stack_items.clear ();
            if (bridge.services.size == 0) {
                var empty_item = new Gtk.MenuItem.with_label (tr ("(No registered services)"));
                empty_item.set_sensitive (false);
                menu.append (empty_item);
                return;
            }

            var stacks = bridge.get_stacks ();
            var ungrouped = bridge.get_ungrouped_services ();

            if (stacks.size == 0) {
                foreach (var s in bridge.services) {
                    var item = create_service_submenu_item (s);
                    service_items.set (s.id, item);
                    menu.append (item);
                }
                return;
            }

            // Populate Stacks
            foreach (var stack_name in stacks) {
                var stack_services = bridge.get_services_by_stack (stack_name);
                var stack_item = create_stack_submenu_item (stack_name, stack_services);
                stack_items.set (stack_name, stack_item);
                menu.append (stack_item);
            }

            // Populate ungrouped/standalone services
            if (ungrouped.size > 0) {
                menu.append (new Gtk.SeparatorMenuItem ());
                var standalone_header = new Gtk.MenuItem.with_label (tr ("Other Services"));
                standalone_header.set_sensitive (false);
                menu.append (standalone_header);

                foreach (var s in ungrouped) {
                    var item = create_service_submenu_item (s);
                    service_items.set (s.id, item);
                    menu.append (item);
                }
            }
        }

        private Gtk.MenuItem create_stack_submenu_item (string stack_name, Gee.ArrayList<ServiceDefinition> stack_services) {
            int running_in_stack = 0;
            int failed_in_stack = 0;
            foreach (var s in stack_services) {
                if (s.status == ServiceStatus.RUNNING || s.status == ServiceStatus.STARTING) {
                    running_in_stack++;
                } else if (s.status == ServiceStatus.FAILED) {
                    failed_in_stack++;
                }
            }

            string bullet;
            if (failed_in_stack > 0) {
                bullet = "▲";
            } else if (running_in_stack == stack_services.size && stack_services.size > 0) {
                bullet = "●";
            } else if (running_in_stack > 0) {
                bullet = "◐";
            } else {
                bullet = "○";
            }

            string label = "%s %s: %s  [%d/%d]".printf (
                bullet,
                tr ("Stack"),
                stack_name,
                running_in_stack,
                stack_services.size
            );

            var stack_item = new Gtk.MenuItem.with_label (label);
            var stack_menu = new Gtk.Menu ();

            // Stack batch actions
            var start_item = new Gtk.MenuItem.with_label (tr ("▶ Start Stack"));
            start_item.set_sensitive (running_in_stack < stack_services.size);
            start_item.activate.connect (() => {
                bridge.start_stack (stack_name);
            });
            stack_menu.append (start_item);

            var stop_item = new Gtk.MenuItem.with_label (tr ("🛑 Stop Stack"));
            stop_item.set_sensitive (running_in_stack > 0);
            stop_item.activate.connect (() => {
                bridge.stop_stack (stack_name);
            });
            stack_menu.append (stop_item);

            var restart_item = new Gtk.MenuItem.with_label (tr ("🔄 Restart Stack"));
            restart_item.activate.connect (() => {
                bridge.restart_stack (stack_name);
            });
            stack_menu.append (restart_item);

            stack_menu.append (new Gtk.SeparatorMenuItem ());

            // Individual services within this stack
            foreach (var s in stack_services) {
                var s_item = create_service_submenu_item (s);
                service_items.set (s.id, s_item);
                stack_menu.append (s_item);
            }

            stack_item.set_submenu (stack_menu);
            return stack_item;
        }

        private void append_global_actions (Gtk.Menu menu, int running_count) {
            var new_service_item = new Gtk.MenuItem.with_label (tr ("➕ Register new service..."));
            new_service_item.activate.connect (() => {
                request_new_service ();
            });
            menu.append (new_service_item);

            var stop_all_item = new Gtk.MenuItem.with_label (tr ("🛑 Stop all services"));
            stop_all_item.set_sensitive (running_count > 0);
            stop_all_item.activate.connect (() => {
                bridge.stop_all ();
            });
            menu.append (stop_all_item);

            var logs_item = new Gtk.MenuItem.with_label (tr ("📋 Global Log Viewer..."));
            logs_item.activate.connect (() => {
                request_open_logs (null);
            });
            menu.append (logs_item);

            var notifications_item = new Gtk.CheckMenuItem.with_label (tr ("🔔 Enable notifications"));
            notifications_item.set_active (bridge.settings.enable_notifications);
            notifications_item.toggled.connect (() => {
                bridge.set_notifications (notifications_item.get_active ());
            });
            menu.append (notifications_item);
        }

        private Gtk.MenuItem build_autostart_item () {
            var autostart_item = new Gtk.CheckMenuItem.with_label (tr ("Start Daemonette on boot"));
            autostart_item.set_active (bridge.is_autostart_configured ());
            autostart_item.toggled.connect (() => {
                bridge.set_autostart_configured (autostart_item.get_active ());
            });
            return autostart_item;
        }

        private Gtk.MenuItem build_runtime_item () {
            var runtime_item = new Gtk.MenuItem.with_label (tr ("🧰 Container Runtime"));
            var runtime_sub = new Gtk.Menu ();

            string current_mode = bridge.settings.container_runtime;

            var auto_item = new Gtk.RadioMenuItem.with_label (null, tr ("Auto-detect"));
            auto_item.set_active (current_mode == "auto");
            auto_item.toggled.connect (() => {
                if (auto_item.active) {
                    bridge.set_container_runtime ("auto");
                }
            });
            runtime_sub.append (auto_item);

            unowned GLib.SList<Gtk.RadioMenuItem> group = auto_item.get_group ();

            var docker_item = new Gtk.RadioMenuItem.with_label (group, "Docker");
            docker_item.set_active (current_mode == "docker");
            docker_item.toggled.connect (() => {
                if (docker_item.active) {
                    bridge.set_container_runtime ("docker");
                }
            });
            runtime_sub.append (docker_item);

            var podman_item = new Gtk.RadioMenuItem.with_label (group, "Podman");
            podman_item.set_active (current_mode == "podman");
            podman_item.toggled.connect (() => {
                if (podman_item.active) {
                    bridge.set_container_runtime ("podman");
                }
            });
            runtime_sub.append (podman_item);

            runtime_item.set_submenu (runtime_sub);
            return runtime_item;
        }

        private Gtk.MenuItem build_language_item () {
            var lang_item = new Gtk.MenuItem.with_label (tr ("🌐 Language"));
            var lang_sub = new Gtk.Menu ();

            string current_mode = bridge.settings.language;

            var sys_item = new Gtk.RadioMenuItem.with_label (null, tr ("System Default (Auto)"));
            sys_item.set_active (current_mode == "system");
            sys_item.toggled.connect (() => {
                if (sys_item.active) {
                    bridge.set_language ("system");
                }
            });
            lang_sub.append (sys_item);

            unowned GLib.SList<Gtk.RadioMenuItem> group = sys_item.get_group ();

            var en_item = new Gtk.RadioMenuItem.with_label (group, "English");
            en_item.set_active (current_mode == "en");
            en_item.toggled.connect (() => {
                if (en_item.active) {
                    bridge.set_language ("en");
                }
            });
            lang_sub.append (en_item);

            var es_item = new Gtk.RadioMenuItem.with_label (group, "Español");
            es_item.set_active (current_mode == "es");
            es_item.toggled.connect (() => {
                if (es_item.active) {
                    bridge.set_language ("es");
                }
            });
            lang_sub.append (es_item);

            lang_item.set_submenu (lang_sub);
            return lang_item;
        }

        private Gtk.MenuItem build_quit_item () {
            var quit_item = new Gtk.MenuItem.with_label (tr ("🚪 Quit Daemonette"));
            quit_item.activate.connect (() => {
                request_quit ();
            });
            return quit_item;
        }

        private Gtk.MenuItem create_service_submenu_item (ServiceDefinition service) {
            string status_bullet;
            string extra_info;
            resolve_status_indicator (service, out status_bullet, out extra_info);

            string type_icon = "";
            if (service.service_type == ServiceType.COMPOSE) {
                type_icon = "🐳 ";
            } else if (service.service_type == ServiceType.DOCKER) {
                type_icon = "📦 ";
            }

            string label = "%s %s%s %s".printf (status_bullet, type_icon, service.name, extra_info);
            var main_item = new Gtk.MenuItem.with_label (label);
            var submenu = new Gtk.Menu ();

            if (service.status == ServiceStatus.RUNNING || service.status == ServiceStatus.STARTING) {
                build_running_service_submenu (submenu, service);
                main_item.set_submenu (submenu);
                return main_item;
            }

            build_stopped_service_submenu (submenu, service);
            main_item.set_submenu (submenu);
            return main_item;
        }

        private void resolve_status_indicator (ServiceDefinition service, out string status_bullet, out string extra_info) {
            switch (service.status) {
                case ServiceStatus.RUNNING:
                    status_bullet = "🟢";
                    extra_info = "(%s)".printf (service.metrics.format_memory ());
                    return;
                case ServiceStatus.STARTING:
                    status_bullet = "🟡";
                    extra_info = "(%s)".printf (tr ("Starting..."));
                    return;
                case ServiceStatus.STOPPING:
                    status_bullet = "🟠";
                    extra_info = "(%s)".printf (tr ("Stopping..."));
                    return;
                case ServiceStatus.FAILED:
                    status_bullet = "🔴";
                    extra_info = "(%s)".printf (tr ("Error"));
                    return;
                case ServiceStatus.STOPPED:
                default:
                    status_bullet = "⚪";
                    extra_info = "(%s)".printf (tr ("Stopped"));
                    return;
            }
        }

        private void build_running_service_submenu (Gtk.Menu submenu, ServiceDefinition service) {
            var stop_item = new Gtk.MenuItem.with_label (tr ("⏹ Stop"));
            stop_item.activate.connect (() => {
                bridge.stop_service (service.id);
            });
            submenu.append (stop_item);

            var restart_item = new Gtk.MenuItem.with_label (tr ("🔄 Restart"));
            restart_item.activate.connect (() => {
                bridge.restart_service (service, service.active_variant_id);
            });
            submenu.append (restart_item);

            submenu.append (new Gtk.SeparatorMenuItem ());

            var containers_item = create_compose_containers_menu_item (service);
            if (containers_item != null) {
                submenu.append (containers_item);
                submenu.append (new Gtk.SeparatorMenuItem ());
            }

            string target_url = get_effective_url (service);
            if (target_url != "") {
                var browser_item = new Gtk.MenuItem.with_label (tr ("🌐 Open in Browser (%s)").printf (target_url));
                browser_item.activate.connect (() => {
                    try {
                        GLib.AppInfo.launch_default_for_uri (target_url, null);
                    } catch (GLib.Error e) {
                        GLib.warning ("Failed to open URL %s: %s", target_url, e.message);
                    }
                });
                submenu.append (browser_item);
            }

            append_common_service_actions (submenu, service, tr ("📋 View Logs & Resources..."));
        }

        private Gtk.MenuItem? create_compose_containers_menu_item (ServiceDefinition service) {
            if (service.service_type != ServiceType.COMPOSE || service.docker_containers.size == 0) {
                return null;
            }

            var containers_menu_item = new Gtk.MenuItem.with_label (tr ("🐳 Containers (%d)").printf (service.docker_containers.size));
            var containers_sub = new Gtk.Menu ();

            var all_logs_item = new Gtk.MenuItem.with_label (tr ("📋 All Logs (Unified)"));
            all_logs_item.activate.connect (() => {
                request_open_container_logs (service.id, "__all__");
            });
            containers_sub.append (all_logs_item);
            containers_sub.append (new Gtk.SeparatorMenuItem ());

            foreach (var c in service.docker_containers) {
                containers_sub.append (create_single_container_menu_item (service, c));
            }

            containers_menu_item.set_submenu (containers_sub);
            return containers_menu_item;
        }

        private Gtk.MenuItem create_single_container_menu_item (ServiceDefinition service, DockerContainerInfo c) {
            string bullet = c.get_status_bullet ();
            string mem_or_state = (c.state == "running") ? c.format_memory () : (c.is_failed () ? tr ("Failed") : tr ("Stopped"));
            string item_label = "%s %s (%s)".printf (bullet, c.name, mem_or_state);
            var c_item = new Gtk.MenuItem.with_label (item_label);
            var c_sub = new Gtk.Menu ();

            var c_log_item = new Gtk.MenuItem.with_label (tr ("📋 View Logs"));
            string c_name = c.name;
            c_log_item.activate.connect (() => {
                request_open_container_logs (service.id, c_name);
            });
            c_sub.append (c_log_item);

            string subsvc = c.service_name != "" ? c.service_name : c.name;

            if (c.state != "running") {
                var c_start_item = new Gtk.MenuItem.with_label (tr ("▶ Start"));
                c_start_item.activate.connect (() => {
                    DockerRunner.start_compose_subservice_async.begin (service, subsvc, (obj, res) => {
                        bridge.refresh_all ();
                    });
                });
                c_sub.append (c_start_item);
            } else {
                var c_stop_item = new Gtk.MenuItem.with_label (tr ("⏹ Stop"));
                c_stop_item.activate.connect (() => {
                    DockerRunner.stop_compose_subservice_async.begin (service, subsvc, (obj, res) => {
                        bridge.refresh_all ();
                    });
                });
                c_sub.append (c_stop_item);
            }

            var c_restart_item = new Gtk.MenuItem.with_label (tr ("🔄 Restart"));
            c_restart_item.activate.connect (() => {
                DockerRunner.restart_compose_subservice_async.begin (service, subsvc, (obj, res) => {
                    bridge.refresh_all ();
                });
            });
            c_sub.append (c_restart_item);

            c_item.set_submenu (c_sub);
            return c_item;
        }

        private void build_stopped_service_submenu (Gtk.Menu submenu, ServiceDefinition service) {
            string start_label;
            if (service.service_type == ServiceType.COMPOSE) {
                start_label = tr ("▶ Start Compose (up -d)");
            } else if (service.service_type == ServiceType.DOCKER) {
                start_label = tr ("▶ Start Container");
            } else {
                start_label = tr ("▶ Start Default (%s)").printf (service.command);
            }
            var start_item = new Gtk.MenuItem.with_label (start_label);
            start_item.activate.connect (() => {
                bridge.start_service (service, null);
            });
            submenu.append (start_item);

            foreach (var v in service.variants) {
                string v_icon = (v.icon != null && v.icon.strip () != "") ? v.icon.strip () : "⚡";
                string v_label = "%s %s: %s".printf (v_icon, tr ("Variant"), v.name);
                var var_item = new Gtk.MenuItem.with_label (v_label);
                string v_id = v.id;
                var_item.activate.connect (() => {
                    bridge.start_service (service, v_id);
                });
                submenu.append (var_item);
            }

            submenu.append (new Gtk.SeparatorMenuItem ());

            var containers_item = create_compose_containers_menu_item (service);
            if (containers_item != null) {
                submenu.append (containers_item);
                submenu.append (new Gtk.SeparatorMenuItem ());
            }

            append_common_service_actions (submenu, service, tr ("📋 View Previous Logs..."));
        }

        private void append_common_service_actions (Gtk.Menu submenu, ServiceDefinition service, string logs_label) {
            var term_item = new Gtk.MenuItem.with_label (tr ("💻 Open Terminal in Folder"));
            term_item.activate.connect (() => {
                TerminalLauncher.open_terminal (service.working_directory);
            });
            submenu.append (term_item);

            var log_item = new Gtk.MenuItem.with_label (logs_label);
            log_item.activate.connect (() => {
                request_open_logs (service.id);
            });
            submenu.append (log_item);

            var edit_item = new Gtk.MenuItem.with_label (tr ("⚙️ Configure Service..."));
            edit_item.activate.connect (() => {
                request_edit_service (service.id);
            });
            submenu.append (edit_item);
        }

        private string get_effective_url (ServiceDefinition service) {
            if (service.active_variant_id != null) {
                var v = service.find_variant (service.active_variant_id);
                if (v != null && v.url.strip () != "") {
                    return v.url.strip ();
                }
            }
            return service.url.strip ();
        }

        private void update_metrics_labels () {
            int running_count = 0;
            int failed_count = 0;
            uint64 total_ram = 0;
            count_service_stats (out running_count, out failed_count, out total_ram);

            if (header_item != null) {
                string ram_str = format_bytes (total_ram);
                header_item.label = (running_count > 0)
                    ? tr ("[●] %d active | Total RAM: %s").printf (running_count, ram_str)
                    : tr ("[○] 0 active (Idle)");
            }

            foreach (var entry in stack_items.entries) {
                string stack_name = entry.key;
                var stack_services = bridge.get_services_by_stack (stack_name);
                int running_in_stack = 0;
                int failed_in_stack = 0;
                foreach (var s in stack_services) {
                    if (s.status == ServiceStatus.RUNNING || s.status == ServiceStatus.STARTING) {
                        running_in_stack++;
                    } else if (s.status == ServiceStatus.FAILED) {
                        failed_in_stack++;
                    }
                }

                string bullet;
                if (failed_in_stack > 0) {
                    bullet = "▲";
                } else if (running_in_stack == stack_services.size && stack_services.size > 0) {
                    bullet = "●";
                } else if (running_in_stack > 0) {
                    bullet = "◐";
                } else {
                    bullet = "○";
                }

                entry.value.label = "%s %s: %s  [%d/%d]".printf (
                    bullet,
                    tr ("Stack"),
                    stack_name,
                    running_in_stack,
                    stack_services.size
                );
            }

            foreach (var entry in service_items.entries) {
                var s = bridge.get_service (entry.key);
                if (s != null) {
                    string status_bullet;
                    string extra_info;
                    resolve_status_indicator (s, out status_bullet, out extra_info);
                    string type_icon = "";
                    if (s.service_type == ServiceType.COMPOSE) {
                        type_icon = "🐳 ";
                    } else if (s.service_type == ServiceType.DOCKER) {
                        type_icon = "📦 ";
                    }
                    entry.value.label = "%s %s%s %s".printf (status_bullet, type_icon, s.name, extra_info);
                }
            }
        }

        private void notify_service_failed (string service_id) {
            if (!bridge.settings.enable_notifications) {
                return;
            }
            var service = bridge.get_service (service_id);
            string name = service != null ? service.name : service_id;
            show_desktop_notification (
                tr ("Service failed: %s").printf (name),
                tr ("Check the logs for details."));
        }

        private void notify_service_recovered (string service_id) {
            if (!bridge.settings.enable_notifications) {
                return;
            }
            var service = bridge.get_service (service_id);
            string name = service != null ? service.name : service_id;
            show_desktop_notification (
                tr ("Service recovered: %s").printf (name),
                tr ("The service is running again."));
        }

        private void show_desktop_notification (string title, string body) {
            var app = GLib.Application.get_default ();
            if (app == null) {
                return;
            }
            var notification = new GLib.Notification (title);
            notification.set_body (body);
            notification.set_icon (new GLib.ThemedIcon ("dialog-warning"));
            app.send_notification (null, notification);
        }

        private string format_bytes (uint64 bytes) {
            if (bytes < 1024 * 1024) {
                return "%llu KB".printf (bytes / 1024);
            }
            if (bytes < 1024ULL * 1024ULL * 1024ULL) {
                return "%.1f MB".printf ((double) bytes / (1024.0 * 1024.0));
            }
            return "%.2f GB".printf ((double) bytes / (1024.0 * 1024.0 * 1024.0));
        }
    }
}
