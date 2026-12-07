#!/bin/bash
# Builds and starts the web version. Options: --port N, --grok-bot-cache, --no-open
set -euo pipefail
cd "$(dirname "$0")/Server"
dotnet build -c Release -v quiet
exec dotnet bin/Release/net8.0/agent-monitor-web.dll "$@"
