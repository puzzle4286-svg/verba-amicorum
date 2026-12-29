#!/usr/bin/env bash
# Removes Postbox. By default your letters, key and settings are KEPT, so a later
# reinstall picks up where you left off. Add --purge to delete them too.
#   ~/.local/share/postbox/uninstall.sh [--purge] [--yes]
set -euo pipefail

PURGE=0; YES=0
for a in "$@"; do
  case "$a" in
    --purge) PURGE=1 ;;
    --yes|-y) YES=1 ;;
    *) echo "Unknown option: $a" >&2; exit 2 ;;
  esac
done

DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
USERDATA="$DATA/dev.postbox.postbox"   # letters, your key and settings

if [ "$PURGE" = 1 ] && [ "$YES" = 0 ]; then
  echo "This permanently deletes your Postbox letters, key and settings in:"
  echo "  $USERDATA"
  echo "Make sure you have your backup key (Settings > Backup and data) or an export."
  read -r -p "Type 'delete' to continue: " ans
  [ "$ans" = "delete" ] || { echo "Cancelled."; exit 1; }
fi

pkill -f "^$DATA/postbox/postbox" 2>/dev/null || true
rm -rf "$DATA/postbox" "$DATA/postbox.new" "$DATA/postbox.old" "$DATA/postbox.update"
rm -f "$DATA/applications/postbox.desktop" "$HOME/Desktop/Postbox.desktop"
[ "$(readlink "$HOME/.local/bin/postbox" 2>/dev/null)" = "$DATA/postbox/postbox" ] && rm -f "$HOME/.local/bin/postbox"

if [ "$PURGE" = 1 ]; then
  rm -rf "$USERDATA"
  echo "Postbox and all its data are removed."
else
  echo "Postbox is removed. Your data is kept in $USERDATA"
  echo "Delete it too with: uninstall.sh --purge (or reinstall to carry on)."
fi
