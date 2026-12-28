#!/bin/bash
# Builds "build/Yomiko-<version>.zip" for a public release.
# It is always signed ad hoc: a personal certificate would publish the email address in its name.
set -euo pipefail
cd "$(dirname "$0")/.."

SIGN_IDENTITY=- ./scripts/build_app.sh
APP="build/Yomiko.app"
ZIP="build/Yomiko-$(cat VERSION).zip"
codesign --verify --strict "$APP"
# Not piped into "grep -q", which can stop codesign early and then fails under pipefail.
SIGNATURE="$(codesign -dv "$APP" 2>&1)"
[[ "$SIGNATURE" == *"Signature=adhoc"* ]] || { echo "The app is not signed ad hoc." >&2; exit 1; }
rm -f "$ZIP"
ditto -c -k --norsrc --keepParent "$APP" "$ZIP"
echo "Packed $ZIP"
