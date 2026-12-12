#!/bin/bash
# Commits, pushes and releases v1.2. Safe to run again: it never amends or force-pushes.
# Run package.sh first. The site redeploys by itself when site/ changes.
set -euo pipefail
cd "$(dirname "$0")"
V=1.2 REPO=KingsAndCoffee-dev/agent-monitor
files=(dist/AgentMonitor-$V-mac-arm64.dmg dist/AgentMonitor-$V-windows-x64.exe
       dist/AgentMonitor-Web-$V-mac-arm64.zip dist/AgentMonitor-Web-$V-windows-x64.zip)
for f in "${files[@]}"; do [ -f "$f" ] || { echo "Missing $f. Run: bash package.sh"; exit 1; }; done
[ "$(git branch --show-current)" = main ] || { echo "Switch to the main branch first."; exit 1; }

git add -A
git diff --cached --quiet || git commit -m "v$V: ask permission before reading, privacy and terms page"
git push origin main

notes="Asks permission before reading any AI tool, and adds a privacy and terms page. After updating, tick the tools you want."
if gh release view "v$V" --repo "$REPO" >/dev/null 2>&1; then
  gh release upload "v$V" "${files[@]}" --repo "$REPO" --clobber
else
  gh release create "v$V" "${files[@]}" --repo "$REPO" --target main --title "Agent Monitor $V" --notes "$notes"
fi
echo "Done: https://github.com/$REPO/releases/tag/v$V"
