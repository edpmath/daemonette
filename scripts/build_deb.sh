#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# Dedicated build directory for packaging: it is always configured with
# prefix=/usr, so the .deb layout is correct regardless of the prefix used
# by the user's regular development build/ directory.
PACKAGE_BUILD_DIR="${ROOT_DIR}/build-deb"
STAGING_DIR="${PACKAGE_BUILD_DIR}/deb_staging"
PACKAGE_WORK_DIR="${PACKAGE_BUILD_DIR}/deb_packages"
VERSION="$("${ROOT_DIR}/scripts/version.sh")"
ARCH="$(dpkg --print-architecture 2>/dev/null || echo "amd64")"
OUTPUT_DIR="${ROOT_DIR}/build"

CLI_FILES=(
    "usr/bin/daemonette-daemon"
    "usr/bin/daemonettectl"
    "usr/lib/systemd/user/daemonette.service"
)
GUI_FILES=(
    "usr/bin/daemonette"
    "usr/share/applications"
    "usr/share/metainfo"
    "usr/share/icons"
)

echo "==> Packaging version: ${VERSION}"
echo "==> Ensuring packaging build directory is configured (prefix=/usr)..."
if [ ! -f "${PACKAGE_BUILD_DIR}/build.ninja" ]; then
    meson setup "${PACKAGE_BUILD_DIR}" --buildtype=release --prefix=/usr
fi

echo "==> Building binaries with Ninja..."
ninja -C "${PACKAGE_BUILD_DIR}"

echo "==> Preparing staging area at ${STAGING_DIR}..."
rm -rf "${STAGING_DIR}" "${PACKAGE_WORK_DIR}"
mkdir -p "${STAGING_DIR}" "${PACKAGE_WORK_DIR}" "${OUTPUT_DIR}"

echo "==> Installing files into staging directory..."
DESTDIR="${STAGING_DIR}" ninja -C "${PACKAGE_BUILD_DIR}" install

install_path() {
    local relative="$1"
    local destination="$2"
    mkdir -p "${destination}/$(dirname "${relative}")"
    cp -a "${STAGING_DIR}/${relative}" "${destination}/${relative}"
}

write_control() {
    local package_dir="$1"
    local control_template="$2"
    # Strip comment lines: dpkg-deb does not accept them in the staged
    # control file. Inject the project version everywhere it is referenced.
    sed \
        -e '/^[[:space:]]*#/d' \
        -e "s/^Version:.*/Version: ${VERSION}/" \
        -e "s/@VERSION@/${VERSION}/g" \
        "${control_template}" > "${package_dir}/DEBIAN/control"
    chmod 0644 "${package_dir}/DEBIAN/control"
}

build_package() {
    local name="$1"
    local control_template="$2"
    local include_cli="$3"
    local include_gui="$4"

    local package_dir="${PACKAGE_WORK_DIR}/${name}"
    mkdir -p "${package_dir}/DEBIAN"

    if [ "${include_cli}" = "1" ]; then
        local relative
        for relative in "${CLI_FILES[@]}"; do
            install_path "${relative}" "${package_dir}"
        done
    fi
    if [ "${include_gui}" = "1" ]; then
        local relative
        for relative in "${GUI_FILES[@]}"; do
            install_path "${relative}" "${package_dir}"
        done
    fi

    write_control "${package_dir}" "${control_template}"
    install -m 0755 "${ROOT_DIR}/packaging/debian/postinst" "${package_dir}/DEBIAN/postinst"
    install -m 0755 "${ROOT_DIR}/packaging/debian/postrm" "${package_dir}/DEBIAN/postrm"

    local output="${OUTPUT_DIR}/${name}_${VERSION}_${ARCH}.deb"
    dpkg-deb --build --root-owner-group "${package_dir}" "${output}"
    echo "==> Built ${output}"
}

echo "==> Building split and bundle packages..."
build_package "daemonette-cli" "${ROOT_DIR}/packaging/debian/control-cli" 1 0
build_package "daemonette" "${ROOT_DIR}/packaging/debian/control" 0 1
build_package "daemonette-full" "${ROOT_DIR}/packaging/debian/control-full" 1 1

echo ""
echo "=========================================================="
echo " [OK] Packages generated successfully:"
for package in "${OUTPUT_DIR}"/daemonette*.deb; do
    echo "      ${package}"
done
echo "=========================================================="
echo ""
for package in "${OUTPUT_DIR}"/daemonette*.deb; do
    dpkg-deb --info "${package}" | grep -E '^( Package| Version| Depends| Provides| Conflicts| Replaces):' || true
    dpkg-deb --contents "${package}" | awk '{print "   ", $6}' | grep -E 'usr/' || true
    echo ""
done
