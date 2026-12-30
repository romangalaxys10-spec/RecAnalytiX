#!/bin/bash
# Commit and push RecAnalytiX to GitHub and GitLab.
# Uses stored HTTPS credentials (osxkeychain). No token in this script.
set -euo pipefail
cd "$(dirname "$0")/.."

MSG="${1:-chore: sync RecAnalytiX}"
git add -A
if git diff --cached --quiet; then
  echo "Nothing to commit."
else
  git commit -m "$MSG"
fi

git push github main
git push gitlab main
echo "Synced GitHub + GitLab."
