#!/usr/bin/env bash
# Installs or updates Verba Amicorum for the current user (no root needed).
#
#   curl -fsSL https://github.com/puzzle4286-svg/verba-amicorum/releases/latest/download/install.sh | bash
#
# Run it again to update; your letters, key and settings are never touched.
# Remove the app (data is kept):   bash ~/.local/share/verba-amicorum/install.sh --uninstall
# Remove the app AND all data:     ... --uninstall --purge
#
# VERBA_TARBALL=/path/to/verba-amicorum-linux-x64.tar.gz installs a local build instead of downloading.
set -euo pipefail

REPO="puzzle4286-svg/verba-amicorum"
DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
DEST="$DATA/verba-amicorum"
USERDATA="$DATA/dev.verba.amicorum" # letters, your key and settings
BIN="$HOME/.local/bin"
MENU="$DATA/applications/verba-amicorum.desktop"
DESKTOP="$HOME/Desktop/Verba Amicorum.desktop"

if [ "${1:-}" = "--uninstall" ]; then
  PURGE=0; YES=0
  for a in "${@:2}"; do
    case "$a" in
      --purge) PURGE=1 ;;
      --yes | -y) YES=1 ;;
      *) echo "Unknown option: $a" >&2; exit 2 ;;
    esac
  done
  if [ "$PURGE" = 1 ] && [ "$YES" = 0 ]; then
    echo "This permanently deletes your letters, key and settings in: $USERDATA"
    echo "Make sure you have your backup key (Settings > Backup and data) or an export."
    read -r -p "Type 'delete' to continue: " ans </dev/tty
    [ "$ans" = "delete" ] || { echo "Cancelled."; exit 1; }
  fi
  pkill -f "^$DEST/verba-amicorum" 2>/dev/null || true
  rm -rf "$DEST" "$DEST.new" "$DEST.old" "$DEST.update"
  rm -f "$MENU" "$DESKTOP"
  [ "$(readlink "$BIN/verba-amicorum" 2>/dev/null)" = "$DEST/verba-amicorum" ] && rm -f "$BIN/verba-amicorum"
  if [ "$PURGE" = 1 ]; then
    rm -rf "$USERDATA"
    echo "Verba Amicorum and all its data are removed."
  else
    echo "Verba Amicorum is removed. Your data is kept in $USERDATA (add --purge to delete it)."
  fi
  exit 0
fi

case "$(uname -m)" in
  x86_64 | amd64) ;;
  *) echo "Sorry, there is no download for $(uname -m) yet." >&2; exit 1 ;;
esac
NAME="verba-amicorum-linux-x64.tar.gz"

mkdir -p "$DATA" "$BIN" "$(dirname "$MENU")"
# Unpack next to the final place so the swap below is a quick rename.
WORK="$(mktemp -d "$DATA/.verba-amicorum-new.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

if [ -n "${VERBA_TARBALL:-}" ]; then
  cp "$VERBA_TARBALL" "$WORK/$NAME"
else
  URL="https://github.com/$REPO/releases/latest/download"
  echo "Downloading Verba Amicorum…"
  curl -fsSL -o "$WORK/$NAME" "$URL/$NAME"
  curl -fsSL -o "$WORK/$NAME.sha256" "$URL/$NAME.sha256"
  (cd "$WORK" && sha256sum --quiet -c "$NAME.sha256") || {
    echo "The download is damaged (checksum mismatch). Try again." >&2
    exit 1
  }
fi
tar -xzf "$WORK/$NAME" -C "$WORK"

# Swap the new version in. A running copy keeps working until it restarts.
rm -rf "$DEST.old"
[ -d "$DEST" ] && mv "$DEST" "$DEST.old"
mv "$WORK/verba-amicorum" "$DEST"
rm -rf "$DEST.old"
# The marker lets the app update itself in this folder.
echo installed > "$DEST/.verba-amicorum-install"

cat > "$MENU" <<DESK
[Desktop Entry]
Type=Application
Name=Verba Amicorum
Comment=Words from friends
Exec=$DEST/verba-amicorum
Path=$DEST
StartupWMClass=dev.verba.amicorum
Icon=mail-unread
Terminal=false
Categories=Network;
DESK
chmod +x "$MENU"
ln -sfn "$DEST/verba-amicorum" "$BIN/verba-amicorum"

if [ -d "$HOME/Desktop" ]; then
  cp "$MENU" "$DESKTOP"
  chmod +x "$DESKTOP"
  gio set "$DESKTOP" metadata::trusted true 2>/dev/null || true
fi

echo "Verba Amicorum is installed. Open it from your apps menu."
