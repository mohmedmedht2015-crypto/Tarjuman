#!/bin/zsh
# Builds a signed Mac App Store package (Tarjuman.pkg) for upload.
#   PROFILE  Mac App Store provisioning profile (default ~/.tarjuman-signing/Tarjuman_MAS.provisionprofile)
set -e
cd "$(dirname "$0")"
OUT="${OUT:-/tmp/trj-mas}"
rm -rf "$OUT"; mkdir -p "$OUT"
APP="$OUT/Tarjuman.app" SIGN_ID="-" ./build.sh >/dev/null
cp "${PROFILE:-$HOME/.tarjuman-signing/Tarjuman_MAS.provisionprofile}" "$OUT/Tarjuman.app/Contents/embedded.provisionprofile"
codesign --force --options runtime --timestamp --entitlements Tarjuman-AppStore.entitlements \
  --sign "Apple Distribution: Mohamed Medhat (47JN74XX2A)" "$OUT/Tarjuman.app"
productbuild --component "$OUT/Tarjuman.app" /Applications --sign "3rd Party Mac Developer Installer: Mohamed Medhat (47JN74XX2A)" "$OUT/Tarjuman.pkg"
echo "$OUT/Tarjuman.pkg"
