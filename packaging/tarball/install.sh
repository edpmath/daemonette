#!/usr/bin/env bash
# Portable tarball installer.
#
# Usage:
#   ./install.sh                 # full bundle: GUI, daemon, CLI, user unit
#   ./install.sh --cli-only      # daemon + CLI + user unit (no GTK)
#   ./install.sh --gui-only      # GTK GUI only (the daemon must be installed)
#
# PREFIX=/usr/local can be overridden, as can DESTDIR for staged installs.
set -euo pipefail

PREFIX="${PREFIX:-/usr/local}"
DESTDIR="${DESTDIR:-}"
MODE="full"

for argument in "$@"; do
    case "${argument}" in
        --cli-only) MODE="cli" ;;
        --gui-only) MODE="gui" ;;
        --full) MODE="full" ;;
        *)
            echo "Unknown option: ${argument}" >&2
            echo "Usage: $0 [--full|--cli-only|--gui-only]" >&2
            exit 2
            ;;
    esac
done

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${DESTDIR}${PREFIX}"

install_cli() {
    install -d "${TARGET}/bin"
    install -m 0755 "${DIR}/bin/daemonette-daemon" "${TARGET}/bin/daemonette-daemon"
    install -m 0755 "${DIR}/bin/daemonettectl" "${TARGET}/bin/daemonettectl"

    install -d "${TARGET}/lib/systemd/user"
    sed "s|@BINDIR@|${PREFIX}/bin|g" \
        "${DIR}/share/systemd/user/daemonette.service.in" \
        > "${TARGET}/lib/systemd/user/daemonette.service"
    chmod 0644 "${TARGET}/lib/systemd/user/daemonette.service"
}

install_gui() {
    install -d "${TARGET}/bin"
    install -m 0755 "${DIR}/bin/daemonette" "${TARGET}/bin/daemonette"

    install -d "${TARGET}/share/applications"
    install -m 0644 "${DIR}/share/applications/io.github.edpmath.Daemonette.desktop" \
        "${TARGET}/share/applications/"

    install -d "${TARGET}/share/metainfo"
    install -m 0644 "${DIR}/share/metainfo/io.github.edpmath.Daemonette.metainfo.xml" \
        "${TARGET}/share/metainfo/"

    local size
    for size in 16x16 24x24 32x32 64x64 128x128 256x256 512x512; do
        if [ -f "${DIR}/share/icons/hicolor/${size}/apps/daemonette.png" ]; then
            install -d "${TARGET}/share/icons/hicolor/${size}/apps"
            install -m 0644 "${DIR}/share/icons/hicolor/${size}/apps/daemonette.png" \
                "${TARGET}/share/icons/hicolor/${size}/apps/"
        fi
    done

    if which gtk-update-icon-cache >/dev/null 2>&1; then
        gtk-update-icon-cache -q -t -f "${TARGET}/share/icons/hicolor" 2>/dev/null || true
    fi
    if which update-desktop-database >/dev/null 2>&1; then
        update-desktop-database -q "${TARGET}/share/applications" 2>/dev/null || true
    fi
}

echo "==> Installing Daemonette (${MODE}) to ${TARGET}..."
case "${MODE}" in
    cli) install_cli ;;
    gui) install_gui ;;
    full)
        install_cli
        install_gui
        ;;
esac

echo "==> Daemonette installed successfully."
if [ "${MODE}" != "gui" ]; then
    echo "    Enable the per-user daemon with:"
    echo "      systemctl --user daemon-reload"
    echo "      systemctl --user enable --now daemonette.service"
    echo "    On headless servers, also run: loginctl enable-linger \"\$USER\""
fi
if [ "${MODE}" != "cli" ]; then
    echo "    Launch the GUI with: daemonette"
fi
