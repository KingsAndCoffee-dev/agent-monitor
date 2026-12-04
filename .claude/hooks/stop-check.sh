#!/bin/bash
# Stop hook: build and run the self-test; exit 2 blocks finishing and feeds the errors back to Claude.
input=$(cat)
if echo "$input" | grep -Eq '"stop_hook_active"[[:space:]]*:[[:space:]]*true'; then exit 0; fi
cd "${CLAUDE_PROJECT_DIR:-$(pwd)}" || exit 0
if ! out=$(bash build.sh 2>&1 && build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest 2>&1); then
  { echo "Build or self-test failed (bash build.sh && build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest). Fix it before finishing:"; echo "$out" | tail -40; } >&2
  exit 2
fi
