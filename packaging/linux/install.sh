#!/usr/bin/env bash
# Installs Postbox for the current user. No root needed. Run it from the unpacked folder:
#   tar -xzf postbox-linux-x64.tar.gz && cd postbox && ./install.sh
# Safe to run again: it replaces the program and leaves your data alone.
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
DEST="$DATA/postbox"
APPS="$DATA/applications"

[ -x "$SRC/postbox" ] || { echo "Run this from the unpacked postbox folder (postbox not found)." >&2; exit 1; }

if [ "$SRC" != "$DEST" ]; then
  rm -rf "$DEST.new"
  mkdir -p "$DEST.new"
  cp -a "$SRC/." "$DEST.new/"
  rm -rf "$DEST"
  mv "$DEST.new" "$DEST"
fi
# The marker lets the app update itself in this folder.
[ -f "$DEST/.postbox-install" ] || echo "installed" > "$DEST/.postbox-install"

mkdir -p "$APPS" "$HOME/.local/bin"
cat > "$APPS/postbox.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=Postbox
Comment=Your private mailbox
Exec=$DEST/postbox
Path=$DEST
Icon=mail-unread
Terminal=false
Categories=Network;
DESK
chmod +x "$APPS/postbox.desktop"
ln -sf "$DEST/postbox" "$HOME/.local/bin/postbox"

if [ -d "$HOME/Desktop" ]; then
  cp "$APPS/postbox.desktop" "$HOME/Desktop/Postbox.desktop"
  chmod +x "$HOME/Desktop/Postbox.desktop"
  gio set "$HOME/Desktop/Postbox.desktop" metadata::trusted true 2>/dev/null || true
fi

echo "Postbox is installed. Start it from your app menu, the Desktop icon, or by running: postbox"
echo "Uninstall any time with: $DEST/uninstall.sh"
