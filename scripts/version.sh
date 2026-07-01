#!/usr/bin/env bash
# ClipIR versioning.
#   - Base semver lives in the repo-root VERSION file (single source of truth).
#   - Dev/build metadata (build number + short SHA + dirty flag) comes from git.
#
# Usage:
#   scripts/version.sh            # print full version, e.g. "0.2.0 (build 34, a1b2c3d)"
#   scripts/version.sh short      # print just the semver, e.g. "0.2.0"
#   scripts/version.sh stamp      # write Info.plist + Resources/version.txt
#   scripts/version.sh bump patch|minor|major
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
VERSION_FILE="$REPO/VERSION"
INFO_PLIST="$REPO/app/ClipIRApp/Sources/ClipIRApp/Info.plist"
VERSION_TXT="$REPO/app/ClipIRApp/Sources/ClipIRApp/Resources/version.txt"

base()  { cat "$VERSION_FILE" 2>/dev/null || echo "0.0.0"; }
build() { git -C "$REPO" rev-list --count HEAD 2>/dev/null || echo 0; }
sha()   { git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo nogit; }
dirty() { git -C "$REPO" diff --quiet 2>/dev/null || echo "-dirty"; }
full()  { echo "$(base) (build $(build), $(sha)$(dirty))"; }

case "${1:-current}" in
  current) full ;;
  short)   base ;;
  stamp)
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(base)" "$INFO_PLIST" 2>/dev/null || true
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(build)" "$INFO_PLIST" 2>/dev/null || true
    full > "$VERSION_TXT"
    echo "Stamped: $(full)"
    ;;
  bump)
    IFS=. read -r MA MI PA <<< "$(base)"
    case "${2:-patch}" in
      major) MA=$((MA+1)); MI=0; PA=0 ;;
      minor) MI=$((MI+1)); PA=0 ;;
      patch) PA=$((PA+1)) ;;
      *) echo "usage: version.sh bump [major|minor|patch]"; exit 1 ;;
    esac
    echo "$MA.$MI.$PA" > "$VERSION_FILE"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $MA.$MI.$PA" "$INFO_PLIST" 2>/dev/null || true
    echo "Bumped to $MA.$MI.$PA  (run 'scripts/version.sh stamp' to refresh build metadata)"
    ;;
  *) echo "usage: version.sh [current|short|stamp|bump <part>]"; exit 1 ;;
esac
