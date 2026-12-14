#!/usr/bin/env bash
# Removes every component installed by install.sh (any mode).
set -euo pipefail

PREFIX="${PREFIX:-/usr/local}"
DESTDIR="${DESTDIR:-}"
TARGET="${DESTDIR}${PREFIX}"

echo "==> Uninstalling Daemonette from ${TARGET}..."
rm -f "${TARGET}/bin/daemonette"
rm -f "${TARGET}/bin/daemonette-daemon"
rm -f "${TARGET}/bin/daemonettectl"
rm -f "${TARGET}/lib/systemd/user/daemonette.service"
rm -f "${TARGET}/share/applications/io.github.edpmath.Daemonette.desktop"
rm -f "${TARGET}/share/metainfo/io.github.edpmath.Daemonette.metainfo.xml"

for size in 16x16 24x24 32x32 64x64 128x128 256x256 512x512; do
    rm -f "${TARGET}/share/icons/hicolor/${size}/apps/daemonette.png"
done

if which gtk-update-icon-cache >/dev/null 2>&1; then
    gtk-update-icon-cache -q -t -f "${TARGET}/share/icons/hicolor" 2>/dev/null || true
fi
if which update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q "${TARGET}/share/applications" 2>/dev/null || true
fi

echo "==> Daemonette uninstalled successfully."
