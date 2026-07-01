#!/usr/bin/env bash
set -euo pipefail

echo "=== ClipIR Uninstaller ==="
echo ""

# Stop services
echo "Stopping services..."
launchctl unload ~/Library/LaunchAgents/com.clipir.daemon.plist 2>/dev/null || true
launchctl unload ~/Library/LaunchAgents/com.clipir.worker.plist 2>/dev/null || true

# Remove launchd plists
echo "Removing launchd plists..."
rm -f ~/Library/LaunchAgents/com.clipir.daemon.plist
rm -f ~/Library/LaunchAgents/com.clipir.worker.plist

# Remove binaries
echo "Removing binaries..."
sudo rm -f /usr/local/bin/clipir
# Note: clipir-daemon lives inside /Applications/ClipIR.app
# (removed below with the app bundle)

# Remove native messaging host
echo "Removing native messaging host..."
rm -f ~/Library/Application\ Support/Google/Chrome/NativeMessagingHosts/com.clipir.host.json

# Remove lib directory (venv, extension, etc.)
echo "Removing library files..."
sudo rm -rf /usr/local/lib/clipir

# Remove app bundle
echo "Removing app..."
rm -rf /Applications/ClipIR.app

# Remove PID and status files
echo "Removing runtime files..."
rm -f ~/Library/Application\ Support/clipir/daemon.pid
rm -f ~/Library/Application\ Support/clipir/worker.pid
rm -f ~/Library/Application\ Support/clipir/daemon-status.json
rm -f ~/Library/Application\ Support/clipir/worker-status.json

echo ""
echo "Uninstall complete."
echo ""
echo "User data preserved at: ~/Library/Application Support/clipir/"
echo "  (database, config, logs)"
echo ""
echo "To also remove user data, run:"
echo "  rm -rf ~/Library/Application\\ Support/clipir/"
