#!/usr/bin/env bash
#
# Regenerates Reel/Assets.xcassets/AppIcon.appiconset from scripts/make-icon.swift.
#
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SET="$ROOT/Reel/Assets.xcassets/AppIcon.appiconset"
mkdir -p "$SET"

swift "$ROOT/scripts/make-icon.swift" "$SET/icon_1024.png"

json='{"images":['
sep=''
for s in 16 32 128 256 512; do
  for scale in 1 2; do
    px=$((s * scale))
    name="icon_${s}x${s}@${scale}x.png"
    sips -z "$px" "$px" "$SET/icon_1024.png" --out "$SET/$name" >/dev/null
    json+="$sep{\"idiom\":\"mac\",\"size\":\"${s}x${s}\",\"scale\":\"${scale}x\",\"filename\":\"$name\"}"
    sep=','
  done
done
rm "$SET/icon_1024.png"
json+='],"info":{"version":1,"author":"xcode"}}'
echo "$json" | python3 -m json.tool > "$SET/Contents.json"
echo '{"info":{"version":1,"author":"xcode"}}' | python3 -m json.tool > "$ROOT/Reel/Assets.xcassets/Contents.json"
echo "Wrote $SET"
