#!/bin/bash
# Fails if docs/map names a repo file (Sources/, Icon/, scripts, docs) that does not exist.
set -uo pipefail
cd "$(dirname "$0")/../.."
missing=0
while IFS= read -r path; do
  [ -e "$path" ] || { echo "missing: $path"; missing=1; }
done < <(grep -ohE '`(Sources/[A-Za-z]+\.swift|Icon/[A-Za-z-]+\.swift|[a-z]+\.sh|windows/[A-Za-z/]+\.(cs|csproj|sh)|\.claude/[A-Za-z/.-]+|\.agy-handoff/[A-Za-z0-9./-]+)`' docs/map -r | tr -d '`' | sort -u)
for part in docs/map/parts/*.md; do
  grep -q "^# " "$part" || { echo "no title: $part"; missing=1; }
done
[ "$missing" -eq 0 ] && echo "map OK"
exit "$missing"
