<p align="center">
  <img src="assets/logo-64.png" alt="Daemonette Logo" width="64" height="64">
</p>

<h1 align="center">Daemonette</h1>

<p align="center">
  <strong>Lightweight Linux system tray process & service manager for developers, watchers, and local servers with near-zero memory footprint.</strong>
</p>

<p align="center">
  <a href="#-features">Features</a> •
  <a href="#-screenshots">Screenshots</a> •
  <a href="#-requirements--dependencies">Requirements</a> •
  <a href="#️-build--installation">Installation</a> •
  <a href="#-quick-start">Quick Start</a> •
  <a href="#-architecture">Architecture</a> •
  <a href="README.es.md">Versión en Español</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/language-Vala_%2F_C-blue.svg" alt="Vala">
  <img src="https://img.shields.io/badge/GUI-GTK%2B_3.0-orange.svg" alt="GTK 3">
  <img src="https://img.shields.io/badge/tray-Ayatana_AppIndicator-purple.svg" alt="AppIndicator">
  <img src="https://img.shields.io/badge/build-Meson_%7C_Make-green.svg" alt="Build">
  <img src="https://img.shields.io/badge/tests-57%2F57_passing-brightgreen.svg" alt="Tests">
  <img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="License">
</p>

---

## 📸 Screenshots

<p align="center">
  <img src="assets/screenshots/log-viewer.png" alt="Log Viewer & Resource Monitor" width="90%">
  <br>
  <em>Centralized log viewer featuring real-time ANSI terminal styling, auto-scroll, and live CPU & RAM metrics.</em>
</p>

<p align="center">
  <img src="assets/screenshots/tray-menu.png" alt="System Tray Menu" width="46%">
  &nbsp;&nbsp;&nbsp;&nbsp;
  <img src="assets/screenshots/service-dialog.png" alt="Service Configuration & Variants" width="46%">
  <br>
  <em>Left: Quick management from the desktop system tray. Right: Modal service editor with command variants and environment variables.</em>
</p>

---

## 🌟 Features

- **Ultra-Low Memory Footprint:** Written in **Vala** with **GTK+ 3.0** and **GLib/GObject**, compiling directly to native C binaries. Consumes only **~6 MB of private memory** (`RssAnon`) and **~20–28 MB total RSS** (the bulk of which are shared GTK/system libraries already cached in RAM), compared to 150–350+ MB for Electron-based tools.
- **Zero Orphan Processes (POSIX PGID Isolation):** Every spawned process runs in its own dedicated process group (`setpgid`). Stopping a service (e.g. `npm run dev`, `vite`, `fastapi`, `cargo watch`) issues a termination signal to the entire process group tree (`killpg`), ensuring no ports are left bound.
- **Native Docker, Podman & Compose Integration:** First-class support for Compose projects (`up -d`, `stop`, `restart`, `logs -f`, `ps`) and standalone containers (`start/stop`). Works with **Docker Desktop**, native **Docker Engine**, and rootless **Podman** (with `podman compose` or `podman-compose`); the engine is auto-detected and can be pinned in the tray menu or with `DAEMONETTE_CONTAINER_ENGINE=docker|podman`.
- **Service Stacks / Grouping:** Group related microservices, databases, backend APIs, and web frontends into named Stacks. Start, stop, or restart entire application environments with a single click from the tray menu, while preserving granular individual control over each service. Mix Docker containers, Compose projects, and native host processes under the same Stack!
- **Minimalist & Dynamic System Tray Menu:** Clean status indicators directly in the desktop top/bottom bar (GNOME, MATE, XFCE, Cinnamon) via Ayatana AppIndicator, with dynamic submenus for each registered service.
- **Command Variants:** Configure multiple execution profiles for the same service (e.g., Development mode, E2E testing, Build watcher) sharing the same working directory and base configuration.
- **Cascading Environment Variables:** Automatically loads and resolves `.env` files from project directories, cascading on top of system environment variables and per-service custom key-value pairs.
- **Real-Time ANSI Log Viewer:** Lightweight centralized log window with live ANSI color rendering, service switching, smart auto-scroll, and real-time CPU/RAM telemetry reading directly from Linux `/proc`.
- **Desktop Environment Integration:** One-click shortcuts to launch the service's HTTP URL in the default web browser and spawn modern terminal emulators (`ptyxis`, `gnome-terminal`, `kitty`, `alacritty`, etc.) in the project's root folder.
- **Desktop Autostart:** One-click system autostart toggle managed via FreeDesktop `.desktop` entries in `~/.config/autostart/`.
- **Native Bilingual Support (English & Spanish):** Automatic operating system locale detection (defaults to English, automatically switches to Spanish when the system locale is Spanish) and instant, persistent language selection directly from the system tray menu or `services.json`.

---

## 📋 Requirements & Dependencies

To build Daemonette on **Debian / Ubuntu** based distributions:

```bash
sudo apt update
sudo apt install -y \
    meson \
    ninja-build \
    valac \
    gcc \
    make \
    libgtk-3-dev \
    libayatana-appindicator3-dev \
    libjson-glib-dev \
    libgee-0.8-dev
```

On **Fedora**:

```bash
sudo dnf install -y \
    meson \
    ninja-build \
    vala \
    gcc \
    make \
    gtk3-devel \
    libayatana-appindicator-gtk3-devel \
    json-glib-devel \
    gee08-devel
```

On **Arch Linux**:

```bash
sudo pacman -S --needed \
    meson \
    ninja \
    vala \
    gcc \
    make \
    gtk3 \
    libayatana-appindicator \
    json-glib \
    libgee
```

The headless core/CLI build does not need GTK, AppIndicator, or a display. Only
GLib/GIO, Json-GLib, and Gee development packages are required.

---

## 🛠️ Build & Installation

Daemonette includes a convenient `Makefile` wrapping Meson and Ninja to simplify everyday development:

### Option A: Fast Workflow with `make` (Recommended)

```bash
# Build the project (automatically sets up build/ if needed)
make build
# or simply:
make

# Build and launch Daemonette immediately
make run

# Run the complete automated test suite
make test

# Build standalone Debian/Ubuntu .deb package
make deb

# Build standalone universal Linux .tar.gz archive
make tarball

# Clean compiled objects and binaries
make clean

# Remove the build directory completely
make distclean

# Install system-wide (optional)
sudo make install

# Uninstall from system
sudo make uninstall
```

### Option B: Direct Meson & Ninja Workflow

```bash
# 1. Setup the build directory
meson setup build

# 2. Compile binary and test suite
ninja -C build

# 3. Run unit tests
meson test -C build --verbose

# 4. Install / Uninstall system-wide
sudo ninja -C build install
sudo ninja -C build uninstall
```

To build and test only the headless core and CLI layers (no GTK dependency):

```bash
meson setup build-cli -Dgui=disabled
ninja -C build-cli
meson test -C build-cli --verbose

# Or through make:
make headless
```

The GUI, daemon, and CLI can also be selected independently at configure time
with `-Dgui=enabled|disabled` and `-Dcli=enabled|disabled`.

---

## 🚀 Quick Start

Launch the application directly with:

```bash
make run
```

*(Or by running `./build/daemonette`, or simply typing `daemonette` in your terminal if installed system-wide).*

The Daemonette flame icon will appear in your desktop system tray (AppIndicator):
1. Click the tray icon to view the service menu.
2. Select **➕ Register new service...** to configure a service name, working directory, and command.
3. Manage service lifecycles with quick actions (**Start**, **Stop**, **Restart**, **Open in Browser**, **Open Terminal**).
4. Open the **📋 Global Log Viewer...** to inspect real-time outputs, search logs, and monitor live system resource usage.

---

## 🧩 Headless Daemon (systemd --user)

`daemonette-daemon` is a per-user supervisor that owns service processes,
configuration, metrics, and logs. It has no GTK or display dependency, so it
works the same on a desktop session and a headless Ubuntu Server. Clients talk
to it over a Unix socket, which means they share one source of truth instead of
each supervising its own copy of a service.

```bash
# Run it in the foreground for development
./build/daemonette-daemon --allow-shutdown

# Install the binary and the user unit (prefix defaults to /usr/local)
ninja -C build install
systemctl --user daemon-reload
systemctl --user enable --now daemonette.service

# Keep the user manager running after logout / on a headless server
loginctl enable-linger "$USER"
```

The daemon keeps state under XDG paths:

- `~/.config/daemonette/services.json` — configuration (only the daemon writes it)
- `~/.local/state/daemonette/logs/<stack>/<service>.log` — durable JSON Lines logs
- `$XDG_RUNTIME_DIR/daemonette/control.sock` — control socket (`0700` directory, `0600` socket)

Use `--socket`, `--config-dir`, `--logs-dir`, `--no-autostart`, and
`--allow-shutdown` to override the defaults. `--allow-shutdown` is disabled by
default. The socket verifies peer credentials with `SO_PEERCRED`; the daemon
never runs as root. See [docs/daemon.md](docs/daemon.md) and
[docs/ipc-protocol.md](docs/ipc-protocol.md) for details.

Distribution packages:

| Package | Contents |
| --- | --- |
| `daemonette-cli` | daemon, `daemonettectl`, systemd user unit (no GTK) |
| `daemonette` | GTK GUI; depends on `daemonette-cli` |
| `daemonette-full` | everything in one package; provides and conflicts with the split packages |
| `daemonette-<version>-linux-<arch>.tar.gz` | portable bundle; `install.sh [--cli-only\|--gui-only]` |

### Agent skill

`skills/daemonettectl/SKILL.md` is a portable agent skill for driving the CLI
safely (register, start, stop, restart, logs, stacks, and error handling). Copy
or symlink the folder into your agent's skills directory, for example
`~/.config/opencode/skills/daemonettectl` or `.opencode/skills/daemonettectl`
inside a project. The skill treats `daemonettectl schema --json` as the
authoritative contract.

> The GUI and `daemonettectl` are both clients of the daemon, so they share one
> state: closing the GUI window leaves services running. See
> [docs/cli.md](docs/cli.md) for the command-line client.

---

## 🧪 Automated Testing

Daemonette features a comprehensive unit test suite built on top of `GLib.Test`, validating:
- Data models (`ServiceDefinition`, `ServiceVariant`, `ProcessMetrics`, `AppSettings`).
- In-memory circular log ring buffer (`LogRingBuffer`) and FIFO eviction rules.
- `.env` variable file parser (handling quotes, whitespace, comments, escapes).
- JSON configuration persistence and schema serialization (`services.json`).
- Subprocess lifecycle management, POSIX signal handling, and process group isolation (`PGID`).
- Internationalization manager (`I18n`), system locale detection, dictionary lookups, and dynamic switching signals.
- XDG path resolution for configuration, state, logs, and the control socket.
- JSON-RPC message validation, NDJSON framing limits, Unix-socket permissions, request dispatch, event subscriptions, and client reconnection/resubscription.
- Daemon request handling, atomic configuration writes, log persistence/rotation and reload, autostart, graceful shutdown, and end-to-end client reconnection.
- GTK-free ANSI tokenization plus the GTK text renderer and 16-color palette.
- Container-prefixed log filtering.

Tests are split by layer: `core`, `ipc`, and `daemon` run headless with no
GTK, while `gui` covers the GTK renderer and dialogs.

Run all tests:
```bash
make test
# or with meson:
meson test -C build --verbose

# Headless core/IPC/daemon/CLI suite only:
make headless
```

---

## 🏗️ Architecture

```
daemonette/
├── assets/
│   ├── logo.png                      # Primary project logo (512x512)
│   ├── logo-64.png                   # Scaled logo (64x64)
│   ├── logo-32.png                   # Scaled logo (32x32)
│   └── screenshots/                  # High-resolution UI screenshots
│       ├── log-viewer.png            # Real-time log viewer & resource monitor
│       ├── tray-menu.png             # System tray AppIndicator menu
│       └── service-dialog.png        # Service & variant configuration modal
├── src/
│   ├── core/                         # GTK-free shared layer (daemon/CLI/GUI)
│   │   ├── models/
│   │   │   ├── service_definition.vala # Service, variant, and process metric models
│   │   │   └── app_settings.vala       # Application-level configuration settings
│   │   ├── config/
│   │   │   └── service_manager.vala    # JSON persistence and .env resolution
│   │   ├── runtime/
│   │   │   ├── process_runner.vala     # POSIX process group runner (PGID), pipes & signals
│   │   │   ├── resource_monitor.vala   # Linux /proc CPU & RSS memory telemetry sampler
│   │   │   ├── container_runtime.vala  # Docker / Podman detection, compose prefix, socket
│   │   │   ├── docker_runner.vala      # Docker / Podman / Compose queries and stats
│   │   │   ├── log_buffer.vala         # Fixed-capacity circular log buffer
│   │   │   └── log_filter.vala         # Container-prefixed log filtering
│   │   ├── ansi/
│   │   │   └── ansi_tokenizer.vala     # Pure ANSI SGR tokenizer (no GTK)
│   │   └── util/
│   │       ├── i18n.vala               # Internationalization manager (English/Spanish)
│   │       └── paths.vala              # XDG config/state/runtime/log paths
│   ├── ipc/                          # JSON-RPC protocol, framing and client/server (DAE-10)
│   ├── daemon/main.vala              # Per-user daemon entry point (DAE-11)
│   ├── cli/                          # daemonettectl: commands, JSON output, schema (DAE-3)
│   └── gui/                          # GTK layer
│       ├── main.vala                 # Gtk.Application lifecycle
│       ├── ansi_renderer.vala        # ANSI tokenizer → Gtk.TextBuffer text tags
│       ├── terminal_launcher.vala    # Terminal emulator discovery and execution
│       ├── tray_indicator.vala       # Ayatana AppIndicator dynamic menu manager
│       ├── log_viewer_window.vala    # Dark-themed log viewer & telemetry dashboard
│       └── service_editor_dialog.vala# Service and command variant editor dialog
├── tests/
│   ├── core/                         # Headless GLib tests (no GTK, no Xvfb)
│   ├── gui/                          # GTK renderer and dialog tests
│   └── support/test_utils.vala       # Shared test helpers and sandbox directories
├── data/
│   ├── gui/
│   │   ├── io.github.edpmath.Daemonette.desktop     # FreeDesktop desktop launcher
│   │   ├── io.github.edpmath.Daemonette.metainfo.xml# AppStream catalog metadata
│   │   └── icons/hicolor/                           # Icon hierarchy (16px to 512px)
│   └── systemd/user/daemonette.service.in           # Per-user systemd unit template
├── .github/
│   └── workflows/ci.yml              # Build, headless, and packaging CI jobs
├── packaging/
│   ├── debian/                       # Debian/Ubuntu control, postinst & postrm scripts
│   │   ├── control
│   │   ├── postinst
│   │   └── postrm
│   ├── rpm/                          # Fedora/RPM package spec
│   │   └── daemonette.spec
│   └── tarball/                      # Universal Linux portable archive scripts
│       ├── install.sh
│       └── uninstall.sh
├── scripts/
│   ├── build_deb.sh                  # Automated Debian package builder
│   ├── build_tarball.sh              # Automated universal tarball builder
│   └── mock_service.py               # Simulated multi-service workload generator
├── Makefile                          # Development task runner (build, test, headless)
├── meson.build                       # Meson targets, layered dependencies and tests
├── meson_options.txt                 # gui / cli feature options
├── LICENSE                           # MIT License
├── README.md                         # English documentation (primary)
└── README.es.md                      # Spanish documentation
```

---

## 📄 License

This project is licensed under the [MIT License](LICENSE).
