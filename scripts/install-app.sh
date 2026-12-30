#!/bin/bash
# Copy RecAnalytiX.app into /Applications so Launchpad / Apps drawer shows it.
set -euo pipefail
cd "$(dirname "$0")/.."
APP="dist/RecAnalytiX.app"
[ -d "$APP" ] || { echo "Build first: scripts/build-app.sh"; exit 1; }
ditto "$APP" "/Applications/RecAnalytiX.app"
echo "Installed /Applications/RecAnalytiX.app"
# nudge Launchpad
killall Dock 2>/dev/null || true
