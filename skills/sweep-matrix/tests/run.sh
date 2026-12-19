#!/usr/bin/env bash
# Tests: the viewer builds from the example manifest, its script parses, and the example files are well formed.
# Bun only; no browser, no network; writes only to a temporary folder.
# Usage: bash tests/run.sh   (prints "N passed, 0 failed"; exits non-zero on any failure)
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"; root="$here/.."
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
ok() { pass=$((pass+1)); echo "  ok   $1"; }
no() { fail=$((fail+1)); echo "  FAIL $1"; }
command -v bun >/dev/null || { echo "  FAIL bun is not installed"; echo "0 passed, 1 failed"; exit 1; }
cp "$root/references/manifest-example.json" "$W/sweep.json"
echo '{"__size":{"w":200,"h":120},"__floor":0}' > "$W/stats.json"
out="$(bun "$root/scripts/build.ts" "$W" 2>&1)"; rc=$?
if [ "$rc" = 0 ] && [[ "$out" == *"script parses"* ]]; then ok "the viewer builds and its script parses"; else no "build (rc=$rc): ${out:0:200}"; fi
if [ -f "$W/blur-sweep.html" ] && grep -q '<title>Blur Sweep' "$W/blur-sweep.html" && ! grep -q '__MANIFEST__\|__STATS__\|__COST__' "$W/blur-sweep.html"; then ok "every placeholder is filled"; else no "placeholders or title"; fi
echo '{"sharp":"<b>1.0 ms</b>","__note":"median of 5"}' > "$W/cost.json"
out="$(bun "$root/scripts/build.ts" "$W" 2>&1)"
if [[ "$out" == *"cost present"* ]]; then ok "a cost column is picked up"; else no "cost column: ${out:0:160}"; fi
# Data holding $& and </script> must reach the page literally and must not close its script early.
python3 -I -c 'import json,sys; m=json.load(open(sys.argv[1])); m["title"]="Blur $& Sweep"; m["rows"][0]["label"]="a </script> b"; json.dump(m,open(sys.argv[2],"w"))' "$root/references/manifest-example.json" "$W/sweep.json"
out="$(bun "$root/scripts/build.ts" "$W" 2>&1)"; page="$(ls "$W"/*.html | head -1)"
n=$(grep -o '</script>' "$page" | grep -c .)
if [[ "$out" == *"script parses"* ]] && [ "$n" = 1 ] && grep -qF 'Blur $&amp; Sweep' "$page"; then ok "data with \$& and </script> stays inside the page's script"; else no "escaping: $n script closers; ${out:0:120}"; fi
if bun -e "JSON.parse(await Bun.file('$root/references/manifest-example.json').text())" >/dev/null 2>&1; then ok "the example manifest is valid JSON"; else no "example manifest JSON"; fi
if grep -q 'window.setT = draw' "$root/references/example.html" && grep -q "url: 'http://localhost:8765/example.html'" "$root/references/config-example.ts"; then ok "the example config points at the bundled page"; else no "example config and page disagree"; fi
out="$(bun "$root/scripts/build.ts" 2>&1)"; rc=$?
if [ "$rc" = 2 ] && [[ "$out" == *usage* ]]; then ok "no output folder prints usage"; else no "usage (rc=$rc)"; fi
echo "$pass passed, $fail failed"; [ "$fail" = 0 ]
