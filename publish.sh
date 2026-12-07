#!/bin/bash
# Commits, pushes and releases v1.1. Safe to run again: it never amends or force-pushes.
# Run package.sh first. The site redeploys by itself when site/ changes.
set -euo pipefail
cd "$(dirname "$0")"
V=1.1 REPO=KingsAndCoffee-dev/agent-monitor
files=(dist/AgentMonitor-$V-mac-arm64.dmg dist/AgentMonitor-$V-windows-x64.exe
       dist/AgentMonitor-Web-$V-mac-arm64.zip dist/AgentMonitor-Web-$V-windows-x64.zip)
for f in "${files[@]}"; do [ -f "$f" ] || { echo "Missing $f. Run: bash package.sh"; exit 1; }; done
[ "$(git branch --show-current)" = main ] || { echo "Switch to the main branch first."; exit 1; }

git add -A
git diff --cached --quiet || git commit -m "v$V: web version, safer sign-in, Grok cache opt-in, never keep agent replies"
git push origin main

notes="Adds a web version that runs on your own computer. Claude sign-in now copies Claude's own command. The Grok Bot cache is opt-in. Fixes the apps showing the start of Antigravity replies: please update from 1.0."
if gh release view "v$V" --repo "$REPO" >/dev/null 2>&1; then
  gh release upload "v$V" "${files[@]}" --repo "$REPO" --clobber
else
  gh release create "v$V" "${files[@]}" --repo "$REPO" --target main --title "Agent Monitor $V" --notes "$notes"
fi
echo "Done: https://github.com/$REPO/releases/tag/v$V"
