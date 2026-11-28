#!/usr/bin/env bash
#
# Builds a Release "Video player.app" and installs it to /Applications (ad-hoc signed),
# then registers it with Launch Services so "Open With" and double-click pick it up.
#
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

NAME="Video player"

"$ROOT/scripts/build-ffmpeg.sh"

xcodebuild -project Reel.xcodeproj -scheme Reel -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData build \
  | grep -E "error:|warning: .*Reel/|BUILD (SUCCEEDED|FAILED)" || true

APP="build/DerivedData/Build/Products/Release/$NAME.app"
[[ -d "$APP" ]] || { echo "error: build failed, $APP not found" >&2; exit 1; }

for old in "$NAME" Reel; do
  if pgrep -x "$old" >/dev/null; then osascript -e "quit app \"$old\"" || true; sleep 1; fi
done
rm -rf "/Applications/$NAME.app" /Applications/Reel.app
cp -R "$APP" /Applications/
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/$NAME.app"
echo "Installed /Applications/$NAME.app"
