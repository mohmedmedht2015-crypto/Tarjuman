#!/bin/zsh
# Builds a notarized Tarjuman.zip for GitHub releases.
#   NOTARY_KEY, NOTARY_KEY_ID, NOTARY_ISSUER  App Store Connect API key for notarytool
set -e
cd "$(dirname "$0")"
OUT="${OUT:-/tmp/trj}"
rm -rf "$OUT"; mkdir -p "$OUT"
APP="$OUT/Tarjuman.app" SIGN_ID="${SIGN_ID:-Developer ID Application: Mohamed Medhat (47JN74XX2A)}" ./build.sh
ditto -c -k --keepParent "$OUT/Tarjuman.app" "$OUT/notarize.zip"
xcrun notarytool submit "$OUT/notarize.zip" --key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER" --wait
xcrun stapler staple "$OUT/Tarjuman.app"
rm "$OUT/notarize.zip"
ditto -c -k --keepParent "$OUT/Tarjuman.app" "$OUT/Tarjuman.zip"
spctl -a -vv -t exec "$OUT/Tarjuman.app"
shasum -a 256 "$OUT/Tarjuman.zip"
