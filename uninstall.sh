#!/bin/bash
# Remove the Bouncer bar widget: take it off the bar, then delete the plugin.
set -euo pipefail

id=dev.bouncer.status
dest=${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/plugins/$id

if command -v omarchy >/dev/null; then
  omarchy plugin disable "$id" 2>/dev/null || true
fi
if [[ -L $dest || -e $dest ]]; then
  rm -rf "$dest"
  echo "removed: $dest"
else
  echo "not installed: $dest"
fi
