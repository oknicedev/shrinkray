#!/usr/bin/env bash
# Removes ShrinkRay, its login item, settings and the tools it downloaded itself.
# Tools installed through Homebrew are left alone (other apps may use them).
set -uo pipefail
ID="dev.oknice.shrinkray"
pkill -x ShrinkRay 2>/dev/null || true
launchctl bootout "gui/$UID/$ID" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$ID.plist"
rm -rf "/Applications/ShrinkRay.app" "$HOME/Applications/ShrinkRay.app"
rm -rf "$HOME/Library/Application Support/ShrinkRay"
defaults delete "$ID" 2>/dev/null || true
echo "ShrinkRay removed. Low drama."
