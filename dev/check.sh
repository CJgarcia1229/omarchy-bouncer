#!/bin/bash
# Everything that can run without a display: manifest validation, catalog
# consistency, and the model tests.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
plugin=$here/plugin/dev.bouncer.status

omarchy plugin validate "$plugin"
node "$here/dev/tests/model.test.mjs"

python3 -I - "$plugin/i18n" <<'PY'
import json, re, sys, pathlib
d = pathlib.Path(sys.argv[1])
en = json.loads((d / "en.json").read_text())
ph = lambda s: sorted(re.findall(r"%\d", s))
bad = 0
for f in sorted(d.glob("*.json")):
    cat = json.loads(f.read_text())
    if list(cat) != list(en):
        print(f.name, "keys differ:", set(en) ^ set(cat)); bad += 1; continue
    for k, v in cat.items():
        if not isinstance(v, str) or ph(v) != ph(en[k]):
            print(f.name, k, "placeholders differ:", v); bad += 1
print(f"{len(list(d.glob('*.json')))} catalogs checked", "ok" if not bad else f"{bad} problems")
sys.exit(1 if bad else 0)
PY
echo "all checks passed"
