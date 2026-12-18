#!/bin/bash
# Render the open popup for one fixture to a PNG (the bar widget's popup is a
# separate window, which `omarchy agent look plugin` does not capture).
#   dev/look-popup.sh busy [out.png] [extra widget properties as key=json ...]
# LOOK_CALL='root.widget.hold("workstation", "demo")' runs a call first (the fake
# CLI logs it to dev/.calls.log).
# Like `look plugin`, it opens a small floating window in the running session
# for a few seconds, using the current theme, and leaves the shell untouched.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
fixture=${1:?usage: dev/look-popup.sh <fixture> [out.png] [key=json ...]}
out=${2:-$here/../docs/img/popup-$fixture.png}
shift $(( $# > 1 ? 2 : 1 ))
plugin=$here/../plugin/dev.bouncer.status
echo "$fixture" > "$here/.fixture"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/config"
for item in "$OMARCHY_PATH"/shell/*; do
  [[ $(basename "$item") == "shell.qml" ]] || ln -s "$item" "$work/config/$(basename "$item")"
done
sets=$(jq -cn --arg cmd "$here/bouncer" '{settings: {command: $cmd, pollSeconds: 3}}')
for kv in "$@"; do sets=$(jq -c --arg k "${kv%%=*}" --arg v "${kv#*=}" '. + {($k): ($v | try fromjson catch $v)}' <<<"$sets"); done
url=$(jq -Rn --arg p "$(realpath "$plugin")/BarWidget.qml" '"file://" + $p')
call=${LOOK_CALL:-}   # optional JS run once in the harness, e.g. 'root.widget.release("gpu-box")'
shot=$(jq -Rn --arg p "$work/shot.png" '$p')

cat > "$work/config/shell.qml" <<QML
import QtQuick
import Quickshell
import qs.Commons

ShellRoot {
  id: root
  property var widget
  property int step: 0
  FloatingWindow {
    implicitWidth: 520
    implicitHeight: Style.bar.sizeHorizontal + 16
    color: Color.background
    Item { id: host; anchors.fill: parent }
  }
  Timer {
    interval: 900
    repeat: true
    running: true
    onTriggered: {
      if (root.step === 0) {
        var c = Qt.createComponent($url)
        if (c.status !== Component.Ready) { console.log("PREVIEW_ERROR " + c.errorString()); Qt.quit(); return }
        root.widget = c.createObject(host, { moduleName: "preview", height: Style.bar.sizeHorizontal })
        root.widget.anchors.right = host.right
        var sets = $sets
        for (var k in sets) root.widget[k] = sets[k]
        root.widget.popupOpen = true
      } else if (root.step === 2) {
        $call
      } else if (root.step === 3) {
        root.widget.popupSurface.grabToImage(function(r) {
          r.saveToFile($shot)
          console.log("PREVIEW_SAVED " + Math.round(root.widget.popupSurface.width) + "x" + Math.round(root.widget.popupSurface.height))
          Qt.quit()
        })
      }
      root.step++
    }
  }
}
QML
command="export HOME=${HOME@Q} OMARCHY_PATH=${OMARCHY_PATH@Q} QT_QPA_PLATFORMTHEME= QT_STYLE_OVERRIDE=; exec timeout 20 quickshell -p ${work@Q}/config --no-color >${work@Q}/log 2>&1"
hyprctl dispatch "hl.dsp.exec_cmd($(jq -Rn --arg c "bash -c ${command@Q}" '$c'), { float = true, no_initial_focus = true })" >/dev/null
for _ in {1..40}; do grep -qE "PREVIEW_SAVED|PREVIEW_ERROR" "$work/log" 2>/dev/null && break; sleep 0.5; done
sleep 0.5
pgrep -f -- "quickshell -p $work/config" | xargs -r kill 2>/dev/null || true
grep -E "WARN|ERROR|PREVIEW" "$work/log" | grep -v "^$" | head -20 || true
[[ -s $work/shot.png ]] || { echo "no popup captured" >&2; exit 1; }
magick "$work/shot.png" -resize 200% "$out"
echo "popup: $out"
