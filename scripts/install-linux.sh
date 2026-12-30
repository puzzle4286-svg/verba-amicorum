#!/usr/bin/env bash
# Builds the Linux app and adds a launcher to the app menu you can start with a click.
#   scripts/install-linux.sh dev                 # "Verba Amicorum Dev": offline demo mailbox, sample letters,
#                                                # its own data file. Never touches real data.
#   scripts/install-linux.sh release [server]    # "Verba Amicorum": the real app, defaults to the live server
set -euo pipefail
MODE="${1:-release}"
SERVER="${2:-https://verba-amicorum.quietletterbox.workers.dev}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [ "$MODE" = dev ]; then
  NAME="Verba Amicorum Dev"; SLUG=verba-amicorum-dev
  DEFINES=(--dart-define=VERBA_PROFILE=dev)
  APPID=dev.verba.amicorum.dev; EXEC="env VERBA_APP_ID=dev.verba.amicorum.dev"
else
  NAME="Verba Amicorum"; SLUG=verba-amicorum
  DEFINES=(--dart-define=VERBA_SERVER="$SERVER")
  APPID=dev.verba.amicorum; EXEC=""
fi
DEST="$HOME/.local/share/$SLUG"

cd "$ROOT/app"
flutter build linux --release "${DEFINES[@]}"

rm -rf "$DEST" && mkdir -p "$DEST"
cp -r build/linux/x64/release/bundle/. "$DEST/"
if [ "$MODE" != dev ]; then echo installed > "$DEST/.verba-amicorum-install"; cp "$ROOT/packaging/linux/install.sh" "$DEST/"; fi

# The app swaps its own menu icon with the Style setting; it finds the pictures and the menu entry's
# name in share/.
mkdir -p "$DEST/share"
cp "$ROOT"/app/linux/packaging/verba-amicorum*.png "$DEST/share/"
echo "$SLUG" > "$DEST/share/app_id"
ICON="$DEST/share/verba-amicorum.png"

mkdir -p "$HOME/.local/share/applications"
DESKTOP="$HOME/.local/share/applications/$SLUG.desktop"
cat > "$DESKTOP" <<DEOF
[Desktop Entry]
Type=Application
Name=$NAME
Comment=Your private mailbox
Exec=${EXEC:+$EXEC }$DEST/verba-amicorum
Path=$DEST
StartupWMClass=$APPID
Icon=$ICON
Terminal=false
Categories=Network;
DEOF
chmod +x "$DESKTOP"

echo "Installed $NAME."
