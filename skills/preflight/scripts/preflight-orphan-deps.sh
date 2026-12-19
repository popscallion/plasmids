#!/usr/bin/env bash
# preflight-orphan-deps.sh — Tier 1 detection of orphan dependency references.
#
# Catches the class of bug where source files reference a package that was
# removed from package.json but the reference was missed. Local builds may
# succeed (cached node_modules) but fresh CI installs fail, sometimes long
# after the cleanup.
#
# Scans:
#   src/**/*.{css,scss}  — @plugin '<pkg>' and @import '<pkg>' / '<pkg>/...'
#   src/**/*.{glsl,frag,vert} — #include "...node_modules/<pkg>/..."
# TS/JS imports are not scanned (most TS/JS toolchains catch a missing package at type-check).
#
# For each referenced bare-package, asserts it's in package.json deps/devDeps.
#
# Usage: bash preflight-orphan-deps.sh [repo-root]

set -u
REPO="${1:-$(pwd)}"
cd "$REPO" || exit 1

emit() {
  local domain="$1" priority="$2" id="$3" check="$4" status="$5" detail="$6" file="${7:-}" fix="${8:-}"
  printf '{"domain":"%s","priority":"%s","id":"%s","check":"%s","status":"%s","detail":%s,"file":"%s","fix":%s}\n' \
    "$domain" "$priority" "$id" "$check" "$status" \
    "$(printf '%s' "$detail" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || echo "\"$detail\"")" \
    "$file" \
    "$(printf '%s' "$fix" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || echo "\"$fix\"")"
}

if [ ! -f package.json ]; then
  emit B P2 B.orphan-deps.no-pkg orphan-deps skip "No package.json — skipping orphan-dep check"
  exit 0
fi

# Gather declared deps (deps + devDeps + peerDeps, all sources)
DECLARED=$(bun -e "
  const pkg = JSON.parse(require('fs').readFileSync('package.json', 'utf-8'));
  const all = Object.keys({...pkg.dependencies, ...pkg.devDependencies, ...pkg.peerDependencies, ...pkg.optionalDependencies});
  console.log(all.join('\n'));
" 2>/dev/null)

is_declared() {
  local pkg="$1"
  # exact match
  echo "$DECLARED" | grep -qE "^${pkg}$" && return 0
  # scoped sub-package match (@scope/pkg/subpath → @scope/pkg)
  if [[ "$pkg" == @*/* ]]; then
    local scoped="${pkg%/*/*}"
    [[ "$scoped" == @*/* ]] && echo "$DECLARED" | grep -qE "^${scoped}$" && return 0
  fi
  return 1
}

# Extract package name from various reference forms
# "@scope/pkg/subpath" → "@scope/pkg"
# "pkg/subpath"        → "pkg"
# "pkg"                → "pkg"
extract_pkg() {
  local ref="$1"
  # Strip leading ./ ../ or absolute path indicators
  ref="${ref#./}"; ref="${ref#../}"
  if [[ "$ref" == @* ]]; then
    # scoped: @scope/pkg(/subpath)
    echo "$ref" | awk -F/ '{print $1 "/" $2}'
  else
    # bare: pkg(/subpath)
    echo "$ref" | awk -F/ '{print $1}'
  fi
}

# Track found references to dedupe findings: a newline-delimited set of
# "pkg|file" keys (not an associative array, so it runs on macOS's bash 3.2).
REPORTED='
'

check_ref() {
  local pkg="$1" file="$2" line_no="$3" form="$4"
  local key="${pkg}|${file}"
  case "$REPORTED" in *"
${key}
"*) return ;; esac
  REPORTED="${REPORTED}${key}
"

  # Skip known-builtin sources
  case "$pkg" in
    node:*|bun:*|http|https|fs|path|os|crypto|child_process|stream|util|buffer|url|events|process|tty|net|tls|zlib|querystring|readline) return ;;
    \$lib|\$app|\$env|\$service-worker) return ;;  # SvelteKit aliases
  esac

  # Skip relative-only references (e.g., './foo' resolved to './foo' — no pkg)
  case "$pkg" in
    .*|/*) return ;;
  esac

  if is_declared "$pkg"; then
    : # ok
  else
    emit B P0 B.orphan-deps orphan-dep fail "Orphan reference: '$pkg' referenced via $form in $file:$line_no but NOT in package.json deps/devDeps" "$file" "Either: (a) reinstall '$pkg' via 'bun add -d $pkg' if used, or (b) remove the reference from $file"
  fi
}

# 1. Scan CSS for @plugin '<pkg>' and @import '<pkg>/...' (skipping relative)
while IFS= read -r f; do
  [ -z "$f" ] && continue
  grep -nE "^\s*@(plugin|import)\s+['\"][^./'\"][^'\"]*['\"]" "$f" 2>/dev/null | while IFS=: read -r lineno content; do
    # Extract the quoted reference
    ref=$(echo "$content" | grep -oE "['\"][^'\"]+['\"]" | head -1 | tr -d "'\"")
    [ -z "$ref" ] && continue
    # Skip if it's a CSS file path (ends with .css), not a package
    case "$ref" in
      *.css|*.scss|tailwindcss|tailwindcss/*) continue ;;
    esac
    pkg=$(extract_pkg "$ref")
    [ -z "$pkg" ] && continue
    check_ref "$pkg" "$f" "$lineno" "@plugin/@import"
  done
done < <(find src -type f \( -name '*.css' -o -name '*.scss' \) 2>/dev/null | head -50)

# 2. Scan GLSL for #include "...node_modules/<pkg>/..."
while IFS= read -r f; do
  [ -z "$f" ] && continue
  grep -nE '#include\s+"[^"]*node_modules/' "$f" 2>/dev/null | while IFS=: read -r lineno content; do
    # Extract path between quotes after node_modules/
    ref=$(echo "$content" | grep -oE 'node_modules/[^"]+' | head -1 | sed 's|node_modules/||')
    [ -z "$ref" ] && continue
    pkg=$(extract_pkg "$ref")
    [ -z "$pkg" ] && continue
    check_ref "$pkg" "$f" "$lineno" "GLSL #include"
  done
done < <(find src -type f \( -name '*.glsl' -o -name '*.frag' -o -name '*.vert' -o -name '*.frag.glsl' -o -name '*.vert.glsl' \) 2>/dev/null | head -50)

# 3. (Future enhancement) Scan TS/JS for bare imports — not covered yet
# Most TS/JS toolchains catch these via type-check; CSS/GLSL slip through.

# If no orphans found, emit a pass
# Note: check_ref runs inside a `grep | while` pipeline (a subshell), so
# REPORTED only dedupes within one file. We can't reliably detect "no orphans"
# here; if no findings were emitted, that's the implicit pass. Add a marker
# finding so report.sh knows the check ran.
emit B P2 B.orphan-deps.complete orphan-deps-complete pass "Orphan-dep scan completed (orphans emit as separate findings above)"
