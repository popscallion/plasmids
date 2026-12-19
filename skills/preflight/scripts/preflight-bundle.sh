#!/usr/bin/env bash
# preflight-bundle.sh — Tier 2 bundle-size budget check.
#
# Assumes site has been built (dist/ or build/ exists). Sums gzipped JS chunks.
# Default budget: 200KB main bundle gzipped.
#
# Usage: bash preflight-bundle.sh [--budget-kb=200] [--dist=build]

set -u
BUDGET_KB=200
DIST_DIR=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --budget-kb=*) BUDGET_KB="${1#*=}"; shift ;;
    --dist=*) DIST_DIR="${1#*=}"; shift ;;
    *) shift ;;
  esac
done

emit() {
  local domain="$1" priority="$2" id="$3" check="$4" status="$5" detail="$6" file="${7:-}" fix="${8:-}"
  printf '{"domain":"%s","priority":"%s","id":"%s","check":"%s","status":"%s","detail":%s,"file":"%s","fix":%s}\n' \
    "$domain" "$priority" "$id" "$check" "$status" \
    "$(printf '%s' "$detail" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || echo "\"$detail\"")" \
    "$file" \
    "$(printf '%s' "$fix" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || echo "\"$fix\"")"
}

# Auto-detect dist
if [ -z "$DIST_DIR" ]; then
  for candidate in build dist .svelte-kit/output/client out public; do
    if [ -d "$candidate" ]; then
      DIST_DIR="$candidate"
      break
    fi
  done
fi

if [ -z "$DIST_DIR" ] || [ ! -d "$DIST_DIR" ]; then
  emit B P1 B.bundle.dist bundle-dist skip "No build artifacts found (tried build/, dist/, .svelte-kit/output/client/, out/, public/). Run 'bun run build' first."
  exit 0
fi

# Find all .js files in dist and sum their gzipped sizes
TOTAL_GZ=0
JS_FILES=$(find "$DIST_DIR" -type f -name '*.js' 2>/dev/null | head -200)
JS_COUNT=$(echo "$JS_FILES" | wc -l | tr -d ' ')

if [ "$JS_COUNT" -eq 0 ] || [ -z "$JS_FILES" ]; then
  emit B P1 B.bundle.no-js bundle-no-js skip "No JS files found in $DIST_DIR"
  exit 0
fi

while IFS= read -r f; do
  [ -z "$f" ] && continue
  GZ=$(gzip -c "$f" 2>/dev/null | wc -c | tr -d ' ')
  TOTAL_GZ=$((TOTAL_GZ + GZ))
done <<< "$JS_FILES"

TOTAL_KB=$((TOTAL_GZ / 1024))
BUDGET_BYTES=$((BUDGET_KB * 1024))

if [ "$TOTAL_GZ" -le "$BUDGET_BYTES" ]; then
  emit B P1 B.bundle.size bundle-budget pass "Total JS gzipped = ${TOTAL_KB}KB (budget ${BUDGET_KB}KB) across $JS_COUNT file(s) in $DIST_DIR"
else
  OVER=$((TOTAL_KB - BUDGET_KB))
  emit B P1 B.bundle.size bundle-budget fail "Total JS gzipped = ${TOTAL_KB}KB exceeds budget ${BUDGET_KB}KB by ${OVER}KB ($JS_COUNT files in $DIST_DIR)" "$DIST_DIR" "Reduce bundle: code-split routes, dynamic imports for non-LCP JS, audit large deps with 'bun pm ls'"
fi
