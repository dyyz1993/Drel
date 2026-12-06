#!/usr/bin/env bash
# Publish the SDK Lab pages under /lab/.
#
# The app's "SDK 体验室" loads these pages over HTTPS instead of bundling
# them, so the lab can be updated without an App release. The directory name
# carries the page/host protocol version: the app requests /lab/v1/, and a
# change to the message shapes ships as /lab/v2/.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE="$ROOT/docs/site/lab"
STAGE="${1:-$ROOT/build/drel-site-staging}"

case "$STAGE" in
  "$ROOT"/build/*) ;;
  *) echo "Refusing to replace a staging directory outside $ROOT/build" >&2; exit 2 ;;
esac

[[ -f "$SOURCE/v1/index.html" ]] || { echo "SDK Lab page missing: $SOURCE/v1/index.html" >&2; exit 1; }
# One entry per page in `SDKLabExampleApps.all`; tools/test-drel-lab-examples.mjs
# and `SDKLabExampleAppsTests` check the two lists against each other.
for example in gyro-charge motion-compass haptic-metronome spot-the-bug \
  clipboard-relay image-compress where-am-i sound-meter immersive-reading; do
  [[ -f "$SOURCE/examples/$example/v1/index.html" ]] || { echo "SDK Lab example missing: $example" >&2; exit 1; }
done

mkdir -p "$STAGE/lab"
cp -R "$SOURCE/." "$STAGE/lab/"
echo "lab pages: $(find "$STAGE/lab" -name '*.html' | wc -l | tr -d ' ')"
