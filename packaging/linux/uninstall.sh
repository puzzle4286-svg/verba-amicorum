#!/usr/bin/env bash
# Removes Verba Amicorum. By default your letters, key and settings are KEPT, so a later
# reinstall picks up where you left off. Add --purge to delete them too.
#   ~/.local/share/verba-amicorum/uninstall.sh [--purge] [--yes]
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
USERDATA="$DATA/dev.verba.amicorum"   # letters, your key and settings

if [ "$PURGE" = 1 ] && [ "$YES" = 0 ]; then
  echo "This permanently deletes your Verba Amicorum letters, key and settings in:"
  echo "  $USERDATA"
  echo "Make sure you have your backup key (Settings > Backup and data) or an export."
  read -r -p "Type 'delete' to continue: " ans
  [ "$ans" = "delete" ] || { echo "Cancelled."; exit 1; }
fi

pkill -f "^$DATA/verba-amicorum/verba-amicorum" 2>/dev/null || true
rm -rf "$DATA/verba-amicorum" "$DATA/verba-amicorum.new" "$DATA/verba-amicorum.old" "$DATA/verba-amicorum.update"
rm -f "$DATA/applications/verba-amicorum.desktop" "$HOME/Desktop/Verba Amicorum.desktop"
[ "$(readlink "$HOME/.local/bin/verba-amicorum" 2>/dev/null)" = "$DATA/verba-amicorum/verba-amicorum" ] && rm -f "$HOME/.local/bin/verba-amicorum"

if [ "$PURGE" = 1 ]; then
  rm -rf "$USERDATA"
  echo "Verba Amicorum and all its data are removed."
else
  echo "Verba Amicorum is removed. Your data is kept in $USERDATA"
  echo "Delete it too with: uninstall.sh --purge (or reinstall to carry on)."
fi
