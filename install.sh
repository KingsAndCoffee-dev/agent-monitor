#!/bin/bash
# Usage: ./install.sh [--login | --uninstall]
set -euo pipefail
cd "$(dirname "$0")"

APP="$HOME/Applications/AgentMonitor.app"
AGENT="$HOME/Library/LaunchAgents/local.agentmonitor.plist"

is_running() { pgrep -x AgentMonitor >/dev/null 2>&1; }

if [ "$#" -gt 1 ]; then echo "Usage: $0 [--login | --uninstall]" >&2; exit 2; fi
case "${1:-}" in
  ""|--login) ;;
  --uninstall)
    rm -rf "$APP"
    rm -f "$AGENT"
    echo "Removed $APP and $AGENT"
    if is_running; then echo "It is still running: right-click its menu-bar icon and choose Quit."; fi
    exit 0 ;;
  *) echo "Usage: $0 [--login | --uninstall]" >&2; exit 2 ;;
esac

bash ./build.sh
mkdir -p "$HOME/Applications"
rm -rf "$APP"
ditto --norsrc --noextattr "${TMPDIR:-/tmp}/agent-monitor-build/AgentMonitor.app" "$APP"
echo "Installed $APP"

if [ "${1:-}" = "--login" ]; then
  mkdir -p "$(dirname "$AGENT")"
  cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>local.agentmonitor</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/AgentMonitor</string></array>
  <key>RunAtLoad</key><true/>
</dict>
</plist>
PLIST
  echo "Will start at login ($AGENT)"
fi

if is_running; then
  echo "An older copy is running. Right-click its menu-bar icon, choose Quit, then run: open \"$APP\""
else
  open "$APP"
fi
