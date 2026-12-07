#!/bin/bash
# Builds and tests every download into dist/. Publishes nothing.
set -euo pipefail
cd "$(dirname "$0")"
V=1.1

bash build.sh
build-output/AgentMonitor.app/Contents/MacOS/AgentMonitor --selftest > build-output/selftest.txt || { grep FAIL build-output/selftest.txt; exit 1; }
bash windows/build.sh        # runs the shared self-test first

rm -rf dist build-output/web build-output/dmg
mkdir -p dist build-output/dmg
ditto "build-output/AgentMonitor.app" "build-output/dmg/Agent Monitor.app"
ln -s /Applications build-output/dmg/Applications
hdiutil create -volname "Agent Monitor" -srcfolder build-output/dmg -ov -format UDZO "dist/AgentMonitor-$V-mac-arm64.dmg" >/dev/null 2>&1
cp build-output/windows/AgentMonitor.exe "dist/AgentMonitor-$V-windows-x64.exe"

for pair in osx-arm64:mac-arm64 win-x64:windows-x64; do
  rid=${pair%:*} name=${pair#*:}
  dotnet publish web/Server -c Release -r "$rid" --self-contained true -p:PublishSingleFile=true \
    -p:EnableCompressionInSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=none \
    -o "build-output/web/$name" -v quiet
  cp LICENSE "build-output/web/$name/"
  (cd "build-output/web/$name" && zip -qr "../../../dist/AgentMonitor-Web-$V-$name.zip" .)
done
ls -lh dist
