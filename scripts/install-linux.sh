#!/usr/bin/env bash
# Builds the Linux app and adds a launcher (app menu + Desktop) you can start with a click.
#   scripts/install-linux.sh dev                 # "Postbox Dev": offline demo mailbox, sample letters,
#                                                # its own data file. Never touches real data.
#   scripts/install-linux.sh release [server]    # "Postbox": the real app, defaults to the live server
set -euo pipefail
MODE="${1:-release}"
SERVER="${2:-https://postbox.quietletterbox.workers.dev}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [ "$MODE" = dev ]; then
  NAME="Postbox Dev"; SLUG=postbox-dev; ICON=applications-development
  DEFINES=(--dart-define=POSTBOX_PROFILE=dev)
else
  NAME="Postbox"; SLUG=postbox; ICON=mail-unread
  DEFINES=(--dart-define=POSTBOX_SERVER="$SERVER")
fi
DEST="$HOME/.local/share/$SLUG"

cd "$ROOT/app"
flutter build linux --release "${DEFINES[@]}"

rm -rf "$DEST" && mkdir -p "$DEST"
cp -r build/linux/x64/release/bundle/. "$DEST/"
if [ "$MODE" != dev ]; then echo installed > "$DEST/.postbox-install"; cp "$ROOT/packaging/linux/uninstall.sh" "$DEST/"; fi

mkdir -p "$HOME/.local/share/applications"
DESKTOP="$HOME/.local/share/applications/$SLUG.desktop"
cat > "$DESKTOP" <<DEOF
[Desktop Entry]
Type=Application
Name=$NAME
Comment=Your private mailbox
Exec=$DEST/postbox
Path=$DEST
Icon=$ICON
Terminal=false
Categories=Network;
DEOF
chmod +x "$DESKTOP"

if [ -d "$HOME/Desktop" ]; then
  cp "$DESKTOP" "$HOME/Desktop/$NAME.desktop"
  chmod +x "$HOME/Desktop/$NAME.desktop"
  gio set "$HOME/Desktop/$NAME.desktop" metadata::trusted true 2>/dev/null || true
fi
echo "Installed $NAME."
