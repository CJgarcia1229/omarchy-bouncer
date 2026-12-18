#!/bin/bash
# Render the bar widget for one fixture with `omarchy agent look plugin`.
#   dev/look.sh busy [out.png] [extra --set args...]
# The preview runs in the compositor's session environment, so the fake CLI is
# given through the widget's settings and the fixture through dev/.fixture.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
fixture=${1:?usage: dev/look.sh <fixture> [out.png] [--set ...]}
out=${2:-$here/../docs/img/bar-$fixture.png}
shift $(( $# > 1 ? 2 : 1 ))
echo "$fixture" > "$here/.fixture"
omarchy agent look plugin "$here/../plugin/dev.bouncer.status" --out "$out" \
  --set settings="{\"command\":\"$here/bouncer\",\"pollSeconds\":3}" "$@"
