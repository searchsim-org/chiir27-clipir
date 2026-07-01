#!/usr/bin/env bash
#
# Build a distributable ClipIR .dmg for GitHub Releases.
#
# ClipIR is a multi-component app (menu-bar app + Rust capture daemon + Python
# worker + launchd services), so the actual installer is the .pkg — its
# postinstall builds the worker venv and registers services. A plain
# drag-to-Applications .dmg would ship the app without its backend and wouldn't
# run. This script therefore wraps the .pkg inside a .dmg: a tidy, single-file
# download that opens to "double-click to install".
#
# Output (in target/):
#   ClipIR-<version>.pkg     the installer
#   ClipIR-<version>.dmg     the .pkg + INSTALL.txt, ready for GitHub Releases
#   SHA256SUMS.txt            checksums for both
#
# Usage:
#   scripts/build-dmg.sh            # builds the .pkg first if missing
#   REBUILD_PKG=1 scripts/build-dmg.sh   # always rebuild the .pkg
set -euo pipefail

SCRIPTS_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPTS_DIR/.." && pwd)"
VERSION="${VERSION:-$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" \
    "${REPO_ROOT}/app/ClipIRApp/Sources/ClipIRApp/Info.plist" 2>/dev/null || echo "0.1.0")}"

TARGET_DIR="${REPO_ROOT}/target"
PKG="${TARGET_DIR}/ClipIR-${VERSION}.pkg"
DMG="${TARGET_DIR}/ClipIR-${VERSION}.dmg"
VOL_NAME="ClipIR ${VERSION}"

echo "=== Building ClipIR ${VERSION} disk image ==="

# 1) Ensure the .pkg exists (build it if missing or if REBUILD_PKG is set).
if [ ! -f "$PKG" ] || [ "${REBUILD_PKG:-0}" = "1" ]; then
    echo "Building the installer package first..."
    bash "${SCRIPTS_DIR}/build-pkg.sh"
fi
[ -f "$PKG" ] || { echo "ERROR: package not found at $PKG"; exit 1; }

# 2) Stage the .pkg + an INSTALL guide into a clean folder.
STAGE="$(mktemp -d)"
cp "$PKG" "${STAGE}/"
if [ -f "${REPO_ROOT}/resources/pkg/INSTALL.txt" ]; then
    cp "${REPO_ROOT}/resources/pkg/INSTALL.txt" "${STAGE}/INSTALL.txt"
fi

# 3) Build a compressed read-only .dmg from the staged folder.
echo "Creating ${DMG##*/}..."
rm -f "$DMG"
hdiutil create \
    -volname "${VOL_NAME}" \
    -srcfolder "${STAGE}" \
    -fs HFS+ \
    -format UDZO \
    -ov \
    "$DMG" >/dev/null

rm -rf "$STAGE"

# 4) Checksums for the release.
echo "Writing SHA256SUMS.txt..."
( cd "$TARGET_DIR" && shasum -a 256 "ClipIR-${VERSION}.pkg" "ClipIR-${VERSION}.dmg" > SHA256SUMS.txt )

echo ""
echo "=== Done ==="
echo "  ${PKG}    ($(du -h "$PKG" | cut -f1))"
echo "  ${DMG}    ($(du -h "$DMG" | cut -f1))"
echo "  ${TARGET_DIR}/SHA256SUMS.txt"
echo ""
echo "Upload the .dmg (or .pkg) to a GitHub Release. Because the build isn't"
echo "notarized, first-time users open it via right-click → Open (see INSTALL.txt)."
