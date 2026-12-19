#!/usr/bin/env bash
# preflight-intent-sweep.sh — scan for hardcoded assumptions (de-hardcoding).
#
# Read-only. Surfaces machine/account/platform/domain values baked into tracked source
# as `modularize-candidate` findings (X.intent.*). NEVER auto-fixes — surface, classify
# (central vs local), let the user decide (per SKILL.md self-maintenance protocol).
#
# Scopes to git-tracked text files (so gitignored secrets + build artifacts + node_modules
# are excluded). Conservative + capped to avoid noise.
#
# Usage: bash preflight-intent-sweep.sh [repo-root]

set -u
REPO="${1:-$(pwd)}"
cd "$REPO" || { echo "✗ cannot cd $REPO" >&2; exit 1; }

emit() {
  local domain="$1" priority="$2" id="$3" check="$4" status="$5" detail="$6" file="${7:-}" fix="${8:-}"
  printf '{"domain":"%s","priority":"%s","id":"%s","check":"%s","status":"%s","detail":%s,"file":"%s","fix":%s}\n' \
    "$domain" "$priority" "$id" "$check" "$status" \
    "$(printf '%s' "$detail" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || echo "\"$detail\"")" \
    "$file" \
    "$(printf '%s' "$fix" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || echo "\"$fix\"")"
}

# Scope to SHIPPED source + build config — where hardcoding actually matters. Docs/specs
# (.md), AGENTS.md, .claude/ meta legitimately mention domains/paths/accounts, so scanning
# them is noise. Tracked only (gitignored secrets excluded); binaries + accounts file dropped.
# A while-read loop rather than mapfile, so it runs on macOS's bash 3.2.
FILES=()
while IFS= read -r f || [ -n "$f" ]; do
  [ -n "$f" ] && FILES+=("$f")
done < <(git ls-files \
  'src/*' '*.config.js' '*.config.ts' '*.config.mjs' '*.config.cjs' \
  'svelte.config.*' 'vite.config.*' 'package.json' 'app.html' 'static/*' 2>/dev/null \
  | grep -vE '\.(png|jpg|jpeg|avif|webp|gif|svg|ico|woff2?|ttf|otf|pdf|map|md)$' \
  | grep -vE 'preflight\.accounts\.local\.yml$' || true)

if [ ${#FILES[@]} -eq 0 ]; then
  emit X P2 X.intent.no-files intent-sweep skip "No git-tracked text files to scan (not a git repo, or empty)" "$REPO"
  exit 0
fi

# Canonical domain (from package.json homepage) — used to distinguish the intended
# domain from stray platform/other hardcoded domains.
CANON=""
if [ -f package.json ]; then
  CANON=$(bun -e "try{const p=JSON.parse(require('fs').readFileSync('package.json','utf-8'));const m=(p.homepage||'').match(/^https?:\/\/([^/]+)/);console.log(m?m[1]:'')}catch{console.log('')}" 2>/dev/null)
fi

cap() { head -5; }  # cap example lines per category

# 1) Absolute machine paths — non-portable across machines/CI.
ABS=$(grep -InE '/(Users|home)/[a-zA-Z0-9_.-]+/' "${FILES[@]}" 2>/dev/null | grep -vE 'node_modules' | cap || true)
if [ -n "$ABS" ]; then
  N=$(printf '%s\n' "$ABS" | grep -c .)
  SAMPLE=$(printf '%s' "$ABS" | sed -E 's/^([^:]+:[0-9]+):.*/\1/' | tr '\n' ' ')
  emit X P2 X.intent.abs-path modularize-candidate skip "Hardcoded absolute machine path(s) in tracked source ($N): ${SAMPLE}" "" "Derive from process.cwd()/import.meta or an env var; absolute home-folder paths break on other machines + CI"
fi

# 2) Email / account strings — should live in config, not source.
EMAILS=$(grep -InE '[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}' "${FILES[@]}" 2>/dev/null \
  | grep -vE '@(sveltejs|types|testing-library|playwright)/' | cap || true)
if [ -n "$EMAILS" ]; then
  N=$(printf '%s\n' "$EMAILS" | grep -c .)
  SAMPLE=$(printf '%s' "$EMAILS" | sed -E 's/^([^:]+:[0-9]+):.*/\1/' | tr '\n' ' ')
  emit X P2 X.intent.email modularize-candidate skip "Email/account string(s) in tracked source ($N): ${SAMPLE}" "" "If these are operational accounts, move to config (.claude/preflight.accounts.local.yml / .local.yml). Contact emails in JSON-LD/footer are usually fine — classify per case"
fi

# 3) Platform deploy hostnames (not the canonical domain).
PLAT=$(grep -InE 'https?://[a-z0-9.-]+\.(vercel\.app|netlify\.app|onrender\.com|workers\.dev|fly\.dev|railway\.app|pages\.dev)' "${FILES[@]}" 2>/dev/null | cap || true)
if [ -n "$PLAT" ]; then
  if [ -n "$CANON" ]; then PLAT=$(printf '%s\n' "$PLAT" | grep -v "$CANON" || true); fi
  if [ -n "$PLAT" ]; then
    N=$(printf '%s\n' "$PLAT" | grep -c .)
    SAMPLE=$(printf '%s' "$PLAT" | sed -E 's/^([^:]+:[0-9]+):.*/\1/' | tr '\n' ' ')
    emit X P2 X.intent.platform-host modularize-candidate skip "Hardcoded platform deploy host(s) in tracked source ($N): ${SAMPLE}" "" "Derive deploy origin from \$page.url.origin / env, not a baked platform hostname (canonical=${CANON:-unknown})"
  fi
fi

# 4) Canonical domain hardcoded across many files — centralize.
if [ -n "$CANON" ]; then
  DOMHITS=$(grep -IlE "(^|[^a-z0-9.])$(printf '%s' "$CANON" | sed 's/\./\\./g')([^a-z0-9]|$)" "${FILES[@]}" 2>/dev/null || true)
  DN=$(printf '%s\n' "$DOMHITS" | grep -c . || echo 0)
  if [ "$DN" -gt 3 ]; then
    SAMPLE=$(printf '%s' "$DOMHITS" | tr '\n' ' ')
    emit X P2 X.intent.hardcoded-domain modularize-candidate skip "Canonical domain '$CANON' hardcoded in $DN tracked files: ${SAMPLE}" "" "Consider a single source (env / one constant / \$page.url) so a domain change is one edit; classify which usages are intentional (canonical link, JSON-LD) vs incidental"
  fi
fi
