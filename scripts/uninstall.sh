#!/usr/bin/env bash
# Removes ShrinkTank, its login item, settings and the tools it downloaded itself.
# Tools installed through Homebrew are left alone (other apps may use them).
set -uo pipefail
ID="dev.oknice.shrinkray"
pkill -x ShrinkTank 2>/dev/null || true
pkill -x ShrinkRay 2>/dev/null || true   # its name before the rename
launchctl bootout "gui/$UID/$ID" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$ID.plist"
rm -rf "/Applications/ShrinkTank.app" "$HOME/Applications/ShrinkTank.app" "/Applications/ShrinkRay.app" "$HOME/Applications/ShrinkRay.app"
rm -rf "$HOME/Library/Application Support/ShrinkTank" "$HOME/Library/Application Support/ShrinkRay"
defaults delete "$ID" 2>/dev/null || true
echo "ShrinkTank removed. Low drama."
