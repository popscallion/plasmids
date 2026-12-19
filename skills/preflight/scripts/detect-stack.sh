#!/usr/bin/env bash
# detect-stack.sh — emit a validated stack descriptor for the repo, or fail loud.
#
# Single chokepoint that makes SKILL.md's stack-detection table executable.
# Resolves framework/adapter/host identity + the framework profile from
# references/stack-profiles.yml into a 6-field descriptor.
#
# Usage: bash detect-stack.sh [repo-root]
#
# Contract:
#   exit 0  → stdout = descriptor JSON (one line):
#             {"framework","adapter","host","staticDir","routeConvention","hydrationProbe"}
#             stderr may carry soft X.stack.* findings (JSON-lines) for ambiguous
#             but non-fatal detection (host unknown, conditional adapter).
#   exit ≠0 → stdout = a loud X.stack.* finding (emit()-shape JSON-line); NO descriptor.
#             3 = no framework config   4 = profile YAML unparseable
#             5 = profile missing field 7 = framework detected but unprofiled
#
# This is where "X.stack.unprofiled" lives: detection that cannot fully
# resolve emits a finding, never a silent/partial descriptor.
#
# DECISION: descriptor exposes only the 6 fields a consumer reads today; host
# CSP-delivery / serve-command fields are left out until a script reads them.
set -u
REPO="${1:-$(pwd)}"
cd "$REPO" || { echo '{"domain":"A","priority":"P0","id":"A.P0.stack-detect","check":"stack-detect","status":"fail","detail":"cannot cd to repo root","file":"","fix":"check path"}'; exit 2; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Override only for tests; defaults to the canonical profiles file.
PROFILES="${PREFLIGHT_STACK_PROFILES:-$SCRIPT_DIR/../references/stack-profiles.yml}"

# finding ID|priority|check|status|detail|fix  → emit()-shape JSON-line on the
# caller-selected stream (stdout for hard fail, redirect to stderr for soft).
finding() {
  local id="$1" priority="$2" check="$3" status="$4" detail="$5" fix="$6"
  printf '{"domain":"A","priority":"%s","id":"%s","check":"%s","status":"%s","detail":%s,"file":"","fix":%s}\n' \
    "$priority" "$id" "$check" "$status" \
    "$(printf '%s' "$detail" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || printf '"%s"' "$detail")" \
    "$(printf '%s' "$fix" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || printf '"%s"' "$fix")"
}

# --- 1. framework + its config file ---
FRAMEWORK=""; CONFIG=""
for c in svelte.config.js svelte.config.ts; do [ -f "$c" ] && FRAMEWORK="svelte" && CONFIG="$c" && break; done
if [ -z "$FRAMEWORK" ]; then
  for c in next.config.js next.config.ts next.config.mjs; do [ -f "$c" ] && FRAMEWORK="next" && CONFIG="$c" && break; done
fi
if [ -z "$FRAMEWORK" ]; then
  for c in astro.config.js astro.config.ts astro.config.mjs; do [ -f "$c" ] && FRAMEWORK="astro" && CONFIG="$c" && break; done
fi
if [ -z "$FRAMEWORK" ]; then
  finding A.P0.stack-unprofiled P0 stack-detect fail "No framework config detected (svelte.config.*/next.config.*/astro.config.*). /preflight cannot run framework-specific checks (per-route head, hydration probe)." "Add a framework config, or record a deliberate skip in .claude/preflight.local.yml"
  exit 3
fi

# --- 2. resolve framework profile (Bun.YAML), with schema validation ---
PROFILE_JSON=$(bun -e "
  let y;
  try { y = Bun.YAML.parse(await Bun.file('$PROFILES').text()); }
  catch (e) { process.stderr.write(String(e && e.message || e)); process.exit(4); }
  const p = (y && y.frameworks || {})['$FRAMEWORK'];
  if (!p) process.exit(7);
  for (const k of ['staticDir','routeConvention','hydrationProbe']) {
    if (!p[k]) { process.stderr.write(k); process.exit(5); }
  }
  process.stdout.write(JSON.stringify({ staticDir:p.staticDir, routeConvention:p.routeConvention, hydrationProbe:p.hydrationProbe }));
")
rc=$?
case $rc in
  0) : ;;
  4) finding A.P0.stack-profile-malformed P0 stack-profile fail "references/stack-profiles.yml failed to parse (YAML error) — stack detection cannot proceed." "Fix the YAML syntax in references/stack-profiles.yml"; exit 4 ;;
  5) finding A.P0.stack-profile-incomplete P0 stack-profile fail "Profile for '$FRAMEWORK' is missing a required field (staticDir/routeConvention/hydrationProbe)." "Complete the '$FRAMEWORK' row in references/stack-profiles.yml"; exit 5 ;;
  7) finding A.P1.stack-unprofiled P1 stack-profile fail "Framework '$FRAMEWORK' detected but unprofiled in references/stack-profiles.yml — framework-specific checks skipped." "Add a '$FRAMEWORK' row to references/stack-profiles.yml"; exit 7 ;;
  *) finding A.P0.stack-detect-error P0 stack-detect fail "detect-stack.sh internal error resolving profile (rc=$rc)." "Investigate detect-stack.sh / bun availability"; exit "$rc" ;;
esac

# --- 3. adapter (svelte: imports may be conditional → report honestly) ---
ADAPTER="unknown"; ADAPTER_NOTE=""
if [ "$FRAMEWORK" = "svelte" ]; then
  shorts=""
  while IFS= read -r a; do
    case "$a" in
      svelte-adapter-bun) s="bun" ;;
      @sveltejs/adapter-static) s="static" ;;
      @sveltejs/adapter-node) s="node" ;;
      @sveltejs/adapter-cloudflare*) s="cloudflare" ;;
      @sveltejs/adapter-vercel) s="vercel" ;;
      @sveltejs/adapter-netlify) s="netlify" ;;
      @sveltejs/adapter-auto) s="auto" ;;
      *) s="" ;;
    esac
    [ -n "$s" ] && case " $shorts " in *" $s "*) : ;; *) shorts="$shorts $s" ;; esac
  done < <(grep -oE "(@sveltejs/adapter-[a-z]+|svelte-adapter-bun)" "$CONFIG" 2>/dev/null | sort -u)
  shorts="${shorts# }"
  count=$(printf '%s' "$shorts" | wc -w | tr -d ' ')
  if [ "$count" = "1" ]; then ADAPTER="$shorts"
  elif [ "$count" -gt 1 ] 2>/dev/null; then ADAPTER="conditional"; ADAPTER_NOTE="($shorts)"; fi
fi

# --- 4. host (file-based; bare identity, no host-profile resolution here) ---
HOST="unknown"
if   [ -f render.yaml ]; then HOST="render"
elif [ -f wrangler.jsonc ] || [ -f wrangler.toml ] || [ -f wrangler.json ]; then HOST="cloudflare"
elif [ -f vercel.json ]; then HOST="vercel"
elif [ -f netlify.toml ]; then HOST="netlify"
elif [ -f fly.toml ]; then HOST="fly"
elif [ -f .do/app.yaml ]; then HOST="digitalocean"
fi

# --- 5. soft (non-fatal) findings → stderr; descriptor still emitted ---
[ "$HOST" = "unknown" ] && finding A.P1.stack-host-unknown P1 stack-host skip "No host config file (render.yaml/wrangler.*/vercel.json/netlify.toml/fly.toml/.do/app.yaml). Host-specific checks (CSP delivery, serve command, DNS verification) will be skipped; adapter '$ADAPTER' is the only deploy hint." "Add a host config file, or set host in .claude/preflight.local.yml" >&2
[ "$ADAPTER" = "conditional" ] && finding A.P1.stack-adapter-conditional P1 stack-adapter skip "svelte.config selects its adapter conditionally $ADAPTER_NOTE — static analysis can't pick the deploy target; host file (if any) disambiguates." "Confirm the production adapter; record it in .claude/preflight.local.yml if host detection is ambiguous" >&2

# --- 6. emit validated descriptor (all 6 fields must be non-empty) ---
FRAMEWORK="$FRAMEWORK" ADAPTER="$ADAPTER" HOST="$HOST" PROFILE_JSON="$PROFILE_JSON" bun -e '
  const p = JSON.parse(process.env.PROFILE_JSON);
  const d = {
    framework: process.env.FRAMEWORK,
    adapter: process.env.ADAPTER,
    host: process.env.HOST,
    staticDir: p.staticDir,
    routeConvention: p.routeConvention,
    hydrationProbe: p.hydrationProbe,
  };
  for (const [k, v] of Object.entries(d)) {
    if (!v) { console.error("descriptor field empty: " + k); process.exit(6); }
  }
  console.log(JSON.stringify(d));
'
exit $?
