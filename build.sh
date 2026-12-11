#!/bin/zsh
# Builds Tarjuman.app.
#   APP      where to put the app (default ~/Applications/Tarjuman.app)
#   SIGN_ID  code-signing identity (default "-" = ad-hoc)
set -e
cd "$(dirname "$0")"
swift build -c release
APP="${APP:-$HOME/Applications/Tarjuman.app}"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Tarjuman "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
cp Tarjuman.icns "$APP/Contents/Resources/"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
if [[ "${SIGN_ID:--}" == "-" ]]; then
  codesign --force --sign - "$APP"
else
  codesign --force --options runtime --timestamp --entitlements Tarjuman.entitlements --sign "$SIGN_ID" "$APP"
fi
echo "built $APP"
