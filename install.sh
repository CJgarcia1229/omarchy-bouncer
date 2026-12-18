#!/bin/bash
# Install the Bouncer bar widget into the Omarchy shell.
#
#   ./install.sh            copy the plugin into the Omarchy plugins folder
#   ./install.sh --link     symlink it instead (edits in this repo apply live)
#   ./install.sh --enable   also put the widget on the bar (right section)
#
# Without --enable the plugin is installed but not on the bar; the script then
# prints the command to add it.
set -euo pipefail

id=dev.bouncer.status
here=$(cd "$(dirname "$0")" && pwd)
src=$here/plugin/$id
dest=${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins/$id
mode=copy
enable=false

for arg in "$@"; do
  case $arg in
    --link) mode=link ;;
    --enable) enable=true ;;
    -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

command -v omarchy >/dev/null || { echo "Omarchy was not found: this plugin needs the Omarchy shell." >&2; exit 1; }
command -v bouncer >/dev/null || echo "note: 'bouncer' is not on PATH; the widget will show Bouncer as not running until it is (or set the widget's \"command\" option)." >&2

mkdir -p "$(dirname "$dest")"
if [[ -L $dest || -e $dest ]]; then
  if [[ -L $dest && $(readlink -f "$dest") == "$(readlink -f "$src")" && $mode == link ]]; then
    :
  else
    rm -rf "$dest"
  fi
fi
if [[ ! -e $dest ]]; then
  if [[ $mode == link ]]; then ln -s "$src" "$dest"; else cp -r "$src" "$dest"; fi
fi
omarchy plugin validate "$src"
echo "installed: $dest ($mode)"

if $enable; then
  omarchy plugin enable "$id"
  echo "added to the bar."
else
  echo
  echo "Add it to the bar with:"
  echo "  omarchy plugin enable $id"
  echo "or place it yourself, for example:"
  echo "  omarchy bar put $id --section right"
fi
