#!/usr/bin/env bash
# Installs Verba Amicorum for the current user. No root needed. Run it from the unpacked folder:
#   tar -xzf verba-amicorum-linux-x64.tar.gz && cd verba-amicorum && ./install.sh
# Safe to run again: it replaces the program and leaves your data alone.
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
DEST="$DATA/verba-amicorum"
APPS="$DATA/applications"

[ -x "$SRC/verba-amicorum" ] || { echo "Run this from the unpacked verba-amicorum folder (verba-amicorum not found)." >&2; exit 1; }

if [ "$SRC" != "$DEST" ]; then
  rm -rf "$DEST.new"
  mkdir -p "$DEST.new"
  cp -a "$SRC/." "$DEST.new/"
  rm -rf "$DEST"
  mv "$DEST.new" "$DEST"
fi
# The marker lets the app update itself in this folder.
[ -f "$DEST/.verba-amicorum-install" ] || echo "installed" > "$DEST/.verba-amicorum-install"

mkdir -p "$APPS" "$HOME/.local/bin"
cat > "$APPS/verba-amicorum.desktop" <<DESK
[Desktop Entry]
Type=Application
Name=Verba Amicorum
Comment=Your private mailbox
Exec=$DEST/verba-amicorum
Path=$DEST
Icon=mail-unread
Terminal=false
Categories=Network;
DESK
chmod +x "$APPS/verba-amicorum.desktop"
ln -sf "$DEST/verba-amicorum" "$HOME/.local/bin/verba-amicorum"

if [ -d "$HOME/Desktop" ]; then
  cp "$APPS/verba-amicorum.desktop" "$HOME/Desktop/Verba Amicorum.desktop"
  chmod +x "$HOME/Desktop/Verba Amicorum.desktop"
  gio set "$HOME/Desktop/Verba Amicorum.desktop" metadata::trusted true 2>/dev/null || true
fi

echo "Verba Amicorum is installed. Start it from your app menu, the Desktop icon, or by running: verba-amicorum"
echo "Uninstall any time with: $DEST/uninstall.sh"
