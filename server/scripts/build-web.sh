#!/usr/bin/env bash
# Builds the sending website (the Flutter app in app/lib/web_main.dart) into server/public,
# which the Worker serves. Needs Flutter. Run by `npm run deploy` and `npm run dev`.
set -euo pipefail
cd "$(dirname "$0")/../../app"
flutter build web --release -t lib/web_main.dart --no-web-resources-cdn --no-wasm-dry-run
OUT=../server/public
find "$OUT" -mindepth 1 -not -name .gitkeep -delete
cp -r build/web/. "$OUT/"
echo "Built the website into server/public"
