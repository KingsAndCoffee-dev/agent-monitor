#!/bin/bash
# Runs the self-test, then builds the Windows app as one self-contained AgentMonitor.exe in
# ../build-output/windows. Works on a Mac (it cross-compiles) or on Windows in Git Bash.
# Needs the .NET SDK (8 or newer).
set -euo pipefail
cd "$(dirname "$0")"

dotnet run --project SelfTest -c Release
dotnet publish App -c Release -r win-x64 --self-contained true \
  -p:PublishSingleFile=true -p:EnableCompressionInSingleFile=true \
  -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=none \
  -o ../build-output/windows
echo "Built ../build-output/windows/AgentMonitor.exe"
