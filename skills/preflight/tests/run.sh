#!/usr/bin/env bash
# Tests: the Tier 1 scripts (no network, no browser) against a small SvelteKit-shaped fixture site built in a
# temporary folder. Needs bash, git, python3 and bun. Writes only to its temporary folder.
# Usage: bash tests/run.sh   (prints "N passed, M failed"; exits non-zero on any failure)
set -u
# pwd -P: the resolved path, as Bun reports it (macOS /var is a link to /private/var).
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"; P="$root/scripts"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
ok() { pass=$((pass+1)); echo "  ok   $1"; }
no() { fail=$((fail+1)); echo "  FAIL $1"; }
for t in git python3 bun; do command -v "$t" >/dev/null || { echo "  FAIL $t is not installed"; echo "0 passed, 1 failed"; exit 1; }; done

# The fixture: a static SvelteKit site missing most of the head tags, with one orphaned CSS plugin.
S="$W/site"; mkdir -p "$S/src/routes" "$S/static"
printf '%s\n' '{"name":"fixture-site","private":true,"type":"module","devDependencies":{"@sveltejs/kit":"^2.0.0","@sveltejs/adapter-static":"^3.0.0","svelte":"^5.0.0"}}' > "$S/package.json"
printf '%s\n' "import adapter from '@sveltejs/adapter-static';" "export default { kit: { adapter: adapter() } };" > "$S/svelte.config.js"
printf '%s\n' '<!doctype html>' '<html>' '<head><meta charset="utf-8" />%sveltekit.head%</head>' '<body>%sveltekit.body%</body>' '</html>' > "$S/src/app.html"
printf '<h1>Hello</h1>\n' > "$S/src/routes/+page.svelte"
printf '@plugin "@tailwindcss/typography";\n' > "$S/src/app.css"
printf 'User-agent: *\nAllow: /\n' > "$S/static/robots.txt"
(cd "$S" && git init -q && git add -A && git -c user.email=t@example.com -c user.name=t commit -qm fixture) || { no "fixture repo"; }
status() { python3 -I -c 'import json,sys
want=sys.argv[1]
for l in open(sys.argv[2]):
    l=l.strip()
    if not l: continue
    d=json.loads(l)
    if d.get("id")==want: print(d.get("status")); break' "$1" "$2"; }

# detect-stack: the descriptor names the framework and adapter.
out="$(cd "$S" && bash "$P/detect-stack.sh" . 2>/dev/null)"; rc=$?
if [ "$rc" = 0 ] && [[ "$out" == *'"framework":"svelte"'* ]] && [[ "$out" == *'"adapter":"static"'* ]]; then ok "detect-stack: svelte with the static adapter"; else no "detect-stack (rc=$rc): ${out:0:160}"; fi

# compose-overrides: defaults with no local file, and no shared file written outside the run.
shared=/tmp/preflight-defaults.json; before="$(stat -f %m "$shared" 2>/dev/null || stat -c %Y "$shared" 2>/dev/null || echo none)"
sleep 1
out="$(cd "$S" && bash "$P/compose-overrides.sh" 2>&1)"; rc=$?
after="$(stat -f %m "$shared" 2>/dev/null || stat -c %Y "$shared" 2>/dev/null || echo none)"
if [ "$rc" = 0 ] && printf '%s' "$out" | python3 -I -c 'import json,sys; d=json.load(sys.stdin); assert d["profile"]=="production" and d["thresholds"]["bundle"]["main-js-kb"]==200'; then ok "compose-overrides: the defaults, as JSON"; else no "compose-overrides (rc=$rc): ${out:0:160}"; fi
if [ "$before" = "$after" ]; then ok "compose-overrides: writes no shared file in /tmp"; else no "compose-overrides wrote $shared"; fi

# compose-overrides with a local file: it merges over the defaults, and a skip rule needs a reason.
mkdir -p "$S/.claude"
printf 'profile: preview\nthresholds:\n  bundle:\n    main-js-kb: 300\nskip:\n  - rule: A.P0.9\n    reason: fixture\n' > "$S/.claude/preflight.local.yml"
out="$(cd "$S" && bash "$P/compose-overrides.sh" 2>&1)"; rc=$?
if [ "$rc" = 0 ] && printf '%s' "$out" | python3 -I -c 'import json,sys; d=json.load(sys.stdin); assert d["profile"]=="preview" and d["thresholds"]["bundle"]["main-js-kb"]==300 and d["thresholds"]["lighthouse"]["seo"]==0.95 and d["skip"][0]["rule"]=="A.P0.9"'; then ok "compose-overrides: a local file merges over the defaults"; else no "compose-overrides merge (rc=$rc): ${out:0:160}"; fi
printf 'skip:\n  - rule: A.P0.9\n' > "$S/.claude/preflight.local.yml"
out="$(cd "$S" && bash "$P/compose-overrides.sh" 2>&1)"; rc=$?
if [ "$rc" = 2 ] && [[ "$out" == *"missing reason"* ]]; then ok "compose-overrides: a skip rule without a reason exits 2"; else no "compose-overrides skip reason (rc=$rc): ${out:0:160}"; fi
rm -rf "$S/.claude"

# preflight-local: the findings this fixture must produce.
(cd "$S" && bash "$P/preflight-local.sh" . > "$W/local.jsonl" 2>/dev/null); rc=$?
n=$(grep -c . "$W/local.jsonl")
if [ "$rc" = 0 ] && [ "$n" = 13 ]; then ok "preflight-local: 13 findings"; else no "preflight-local: rc=$rc, $n findings"; fi
for pair in A.P0.1:fail A.P0.2:fail A.P0.9:fail A.P0.10a:pass A.P0.10b:fail A.P1.6:fail; do
    id="${pair%%:*}"; want="${pair##*:}"; got="$(status "$id" "$W/local.jsonl")"
    if [ "$got" = "$want" ]; then ok "preflight-local: $id $want"; else no "preflight-local: $id is '${got}', want $want"; fi
done

# preflight-orphan-deps: the CSS plugin missing from package.json is caught.
(cd "$S" && bash "$P/preflight-orphan-deps.sh" . > "$W/orphan.jsonl" 2>/dev/null)
if grep -q "'@tailwindcss/typography'" "$W/orphan.jsonl" && [ "$(status B.orphan-deps "$W/orphan.jsonl")" = fail ]; then ok "orphan-deps: the missing plugin is caught"; else no "orphan-deps: $(head -c 160 "$W/orphan.jsonl")"; fi

# report.sh: the verdict and counts from the local findings.
out="$(cd "$S" && bash "$P/report.sh" --mode local < "$W/local.jsonl" 2>&1)"
if [[ "$out" == *'**Verdict:** CRITICAL'* ]] && [[ "$out" == *'P0 2 pass / 8 fail'* ]]; then ok "report: CRITICAL, P0 2 pass / 8 fail"; else no "report: $(printf '%s' "$out" | grep -m2 -E 'Verdict|Counts')"; fi

# preflight-fix-trivial: adds the lang attribute, and a second run changes nothing.
cp -R "$S" "$W/fix"
(cd "$W/fix" && printf 'A.P0.1\n' | bash "$P/preflight-fix-trivial.sh" >/dev/null 2>&1)
if grep -q '<html lang="en">' "$W/fix/src/app.html"; then ok "fix-trivial: lang added"; else no "fix-trivial: $(sed -n 2p "$W/fix/src/app.html")"; fi
cp "$W/fix/src/app.html" "$W/app.once"
(cd "$W/fix" && printf 'A.P0.1\n' | bash "$P/preflight-fix-trivial.sh" >/dev/null 2>&1)
if cmp -s "$W/app.once" "$W/fix/src/app.html"; then ok "fix-trivial: a second run changes nothing"; else no "fix-trivial is not idempotent"; fi

# preflight-check-refs: reads the references bundled in this folder, wherever the folder is.
(cd "$S" && bun "$P/preflight-check-refs.ts" > "$W/refs.jsonl" 2>"$W/refs.err"); rc=$?
nrefs=0; for r in "$root/references"/*.md; do [ -f "$r" ] && nrefs=$((nrefs+1)); done
nseen=$(python3 -I -c 'import json,sys
r=sys.argv[2]; n=0
for l in open(sys.argv[1]):
    l=l.strip()
    if not l: continue
    d=json.loads(l)
    if d.get("check","").startswith("ref-") and str(d.get("file","")).startswith(r+"/references/"): n+=1
print(n)' "$W/refs.jsonl" "$root")
if [ "$rc" = 0 ] && [ "$nseen" -ge 5 ] && [ "$nseen" -le "$nrefs" ]; then ok "check-refs: reads $nseen references from its own folder"; else no "check-refs: rc=$rc, $nseen of $nrefs from $root/references ($(head -c 120 "$W/refs.err"))"; fi

echo "$pass passed, $fail failed"; [ "$fail" = 0 ]
