#!/usr/bin/env bash
# preflight-local.sh — Tier 1 static checks against repo on disk.
# No network. <5s. Emits structured findings to stdout as JSON-lines.
#
# Usage: bash preflight-local.sh [repo-root]
# Output: one JSON object per finding to stdout.
#
# Finding shape:
#   {"domain":"A","priority":"P0","id":"A.P0.1","check":"html-lang","status":"pass|fail|skip","detail":"...","file":"<path>","fix":"<hint>"}

set -u
REPO="${1:-$(pwd)}"
cd "$REPO" || { echo "✗ cannot cd $REPO" >&2; exit 1; }

emit() {
  local domain="$1" priority="$2" id="$3" check="$4" status="$5" detail="$6" file="${7:-}" fix="${8:-}"
  # ID/priority consistency. The id encodes priority as `<domain>.P<N>.<slot>`
  # (e.g., A.P0.10a). If the caller passes a `priority` arg that disagrees with
  # the id-encoded priority, emit a skill-internal warning to stderr and use the
  # id-encoded value. id is the single source of truth.
  if [[ "$id" =~ ^[A-Z]\.P([0-9])\. ]]; then
    local id_priority="P${BASH_REMATCH[1]}"
    if [ "$priority" != "$id_priority" ]; then
      printf '⚠ skill-internal: emit() priority "%s" disagrees with id-encoded "%s" for id=%s — using id-encoded\n' \
        "$priority" "$id_priority" "$id" >&2
      priority="$id_priority"
    fi
  fi
  printf '{"domain":"%s","priority":"%s","id":"%s","check":"%s","status":"%s","detail":%s,"file":"%s","fix":%s}\n' \
    "$domain" "$priority" "$id" "$check" "$status" \
    "$(printf '%s' "$detail" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || echo "\"$detail\"")" \
    "$file" \
    "$(printf '%s' "$fix" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || echo "\"$fix\"")"
}

# Framework-specific paths (static dir, route dir, per-route head element)
# are read from references/stack-profiles.yml (framework identity via detect-stack.sh).
# SvelteKit defaults preserve prior behavior when detection/profile is absent.
PF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
STATIC_DIR="static"
ROUTE_DIR="src/routes"
HEAD_ELEMENT="svelte:head"
ROUTE_COMPONENT_GLOBS="+page.svelte +layout.svelte"
_FW="$(bash "$PF_DIR/detect-stack.sh" "$REPO" 2>/dev/null | bun -e 'try{process.stdout.write(JSON.parse(await Bun.stdin.text()).framework||"")}catch{}' 2>/dev/null || true)"
if [ -n "$_FW" ] && [ -f "$PF_DIR/../references/stack-profiles.yml" ]; then
  while IFS='=' read -r k v; do
    case "$k" in
      staticDir) [ -n "$v" ] && STATIC_DIR="$v" ;;
      routeDir) [ -n "$v" ] && ROUTE_DIR="$v" ;;
      headBlockElement) [ -n "$v" ] && HEAD_ELEMENT="$v" ;;
      routeComponentGlobs) [ -n "$v" ] && ROUTE_COMPONENT_GLOBS="$v" ;;
    esac
  done < <(FW="$_FW" PROF="$PF_DIR/../references/stack-profiles.yml" bun -e '
    const y = Bun.YAML.parse(await Bun.file(process.env.PROF).text());
    const p = (y.frameworks || {})[process.env.FW] || {};
    if (p.staticDir) console.log("staticDir=" + p.staticDir);
    if (p.routeDir) console.log("routeDir=" + p.routeDir);
    if (p.headBlockElement) console.log("headBlockElement=" + p.headBlockElement);
    if (Array.isArray(p.routeComponentGlobs)) console.log("routeComponentGlobs=" + p.routeComponentGlobs.join(" "));
  ' 2>/dev/null)
fi

# has_per_route_head — scans the framework's route components for a per-route head
# block ($HEAD_ELEMENT) containing $pattern. Returns the first matching file path.
# Eliminates A.P0.2/A.P0.3/A.P0.5/A.P0.7 false-positives in framework apps
# that put title/description/OG/twitter meta in per-route head blocks.
has_per_route_head() {
  local pattern="$1"
  [ -d "$ROUTE_DIR" ] || return 0
  local open="<$HEAD_ELEMENT>" close="</$HEAD_ELEMENT>"
  local find_expr=() g first=1
  for g in $ROUTE_COMPONENT_GLOBS; do
    if [ "$first" -eq 1 ]; then find_expr+=(-name "$g"); first=0; else find_expr+=(-o -name "$g"); fi
  done
  while IFS= read -r f; do
    # inclusive open..close range, substring-matched (replicates the prior awk regex range)
    if awk -v o="$open" -v c="$close" 'index($0,o){p=1} p{print} index($0,c){p=0}' "$f" 2>/dev/null | grep -qE "$pattern"; then
      echo "$f"
      return 0
    fi
  done < <(find "$ROUTE_DIR" -type f \( "${find_expr[@]}" \) 2>/dev/null)
}

# Find app.html — SvelteKit convention
APP_HTML=""
for candidate in src/app.html static/index.html public/index.html index.html; do
  [ -f "$candidate" ] && APP_HTML="$candidate" && break
done

if [ -z "$APP_HTML" ]; then
  emit A P0 A.P0.0 app-html fail "No app.html / index.html found at standard paths" "" "Create src/app.html (SvelteKit) or index.html (other)"
else
  # A.P0.1 — html lang
  if grep -qE '<html[^>]*\blang=' "$APP_HTML"; then
    emit A P0 A.P0.1 html-lang pass "<html lang> set in $APP_HTML" "$APP_HTML"
  else
    emit A P0 A.P0.1 html-lang fail "<html lang> attribute missing" "$APP_HTML" "Add lang='en' (or appropriate BCP-47) to <html> tag"
  fi

  # A.P0.2 — title (static OR per-route via <svelte:head>)
  # Check per-route fallback before flagging fail.
  if grep -qE '<title>[^<]+</title>' "$APP_HTML"; then
    emit A P0 A.P0.2 title-static pass "<title> present in app.html (may be overridden per-route)" "$APP_HTML"
  else
    PER_ROUTE=$(has_per_route_head '<title>')
    if [ -n "$PER_ROUTE" ]; then
      emit A P0 A.P0.2 title-static pass "<title> present via per-route <svelte:head> (first match: $PER_ROUTE)" "$PER_ROUTE"
    else
      emit A P0 A.P0.2 title-static fail "No <title> in app.html or per-route <svelte:head>" "$APP_HTML" "Add <title> to app.html, or <svelte:head><title>...</title></svelte:head> in +layout.svelte"
    fi
  fi

  # A.P0.3 — meta description (static OR per-route)
  if grep -qE 'name=["\x27]description["\x27]' "$APP_HTML"; then
    emit A P0 A.P0.3 meta-description pass "meta description present in app.html" "$APP_HTML"
  else
    PER_ROUTE=$(has_per_route_head 'name=["\x27]description["\x27]')
    if [ -n "$PER_ROUTE" ]; then
      emit A P0 A.P0.3 meta-description pass "meta description present via per-route <svelte:head> (first match: $PER_ROUTE)" "$PER_ROUTE"
    else
      emit A P0 A.P0.3 meta-description fail "No <meta name=description> in app.html or per-route <svelte:head>" "$APP_HTML" "Add meta description in app.html or <svelte:head> in +layout.svelte"
    fi
  fi

  # A.P0.5 — OG core 4 (static OR per-route)
  # Walk each property; if missing from app.html, check per-route.
  OG_MISSING=()
  for prop in 'og:type' 'og:url' 'og:title' 'og:image'; do
    if ! grep -qE "property=[\"\x27]${prop}[\"\x27]" "$APP_HTML"; then
      if ! has_per_route_head "property=[\"\x27]${prop}[\"\x27]" >/dev/null; then
        OG_MISSING+=("$prop")
      fi
    fi
  done
  if [ ${#OG_MISSING[@]} -eq 0 ]; then
    emit A P0 A.P0.5 og-core pass "OG core 4 present (static or per-route)" "$APP_HTML"
  else
    emit A P0 A.P0.5 og-core fail "OG missing across static + per-route: ${OG_MISSING[*]}" "$APP_HTML" "Add OG meta tags per ogp.me spec (in app.html or <svelte:head>)"
  fi

  # A.P0.7 — Twitter Card (static OR per-route)
  if grep -qE 'name=["\x27]twitter:card["\x27]' "$APP_HTML"; then
    emit A P0 A.P0.7 twitter-card pass "twitter:card present in app.html" "$APP_HTML"
  else
    PER_ROUTE=$(has_per_route_head 'name=["\x27]twitter:card["\x27]')
    if [ -n "$PER_ROUTE" ]; then
      emit A P0 A.P0.7 twitter-card pass "twitter:card present via per-route <svelte:head> (first match: $PER_ROUTE)" "$PER_ROUTE"
    else
      emit A P0 A.P0.7 twitter-card fail "twitter:card missing from app.html and per-route <svelte:head>" "$APP_HTML" "Add <meta name='twitter:card' content='summary_large_image'>"
    fi
  fi

  # A.P1.3 — theme-color light + dark
  THEME_COUNT=$(grep -cE 'name=["\x27]theme-color["\x27]' "$APP_HTML" || true)
  if [ "$THEME_COUNT" -ge 2 ]; then
    emit A P1 A.P1.3 theme-color pass "theme-color has multiple variants (likely light+dark)" "$APP_HTML"
  elif [ "$THEME_COUNT" -eq 1 ]; then
    emit A P1 A.P1.3 theme-color fail "theme-color present but only one variant (need light+dark via media query)" "$APP_HTML" "Add <meta name='theme-color' content='#xxx' media='(prefers-color-scheme: dark)'>"
  else
    emit A P1 A.P1.3 theme-color fail "no theme-color meta" "$APP_HTML" "Add theme-color with light+dark variants"
  fi

  # A.P0.4 — canonical URL. Static (app.html) OR dynamic (+layout.svelte with $page.url).
  CANONICAL_SRC=""
  if grep -qE 'rel=["\x27]canonical["\x27]' "$APP_HTML"; then
    CANONICAL_SRC="$APP_HTML (static)"
  else
    DYN=$(find "$ROUTE_DIR" -maxdepth 3 -name '+layout.svelte' 2>/dev/null | head -3 | xargs grep -lE 'rel=["\x27]canonical["\x27]' 2>/dev/null | head -1)
    [ -n "$DYN" ] && CANONICAL_SRC="$DYN (dynamic via \$page.url)"
  fi

  if [ -n "$CANONICAL_SRC" ]; then
    emit A P0 A.P0.4 canonical pass "canonical link found in $CANONICAL_SRC" "$CANONICAL_SRC"
  else
    emit A P0 A.P0.4 canonical fail "No <link rel=canonical> in app.html or +layout.svelte" "$APP_HTML" "Add dynamic canonical in +layout.svelte from \$page.url, or static in app.html"
  fi
fi

# A.P0.9 — sitemap
# Detect static-vs-route precedence collision (both present → SvelteKit serves static).
SITEMAP_STATIC=""
SITEMAP_ROUTE=""
[ -f "$STATIC_DIR/sitemap.xml" ] && SITEMAP_STATIC="$STATIC_DIR/sitemap.xml"
[ -f public/sitemap.xml ] && [ -z "$SITEMAP_STATIC" ] && SITEMAP_STATIC="public/sitemap.xml"
[ -f "$ROUTE_DIR/sitemap.xml/+server.ts" ] && SITEMAP_ROUTE="$ROUTE_DIR/sitemap.xml/+server.ts"
[ -f "$ROUTE_DIR/sitemap.xml/+server.js" ] && [ -z "$SITEMAP_ROUTE" ] && SITEMAP_ROUTE="$ROUTE_DIR/sitemap.xml/+server.js"

if [ -n "$SITEMAP_STATIC" ] && [ -n "$SITEMAP_ROUTE" ]; then
  emit A P1 A.P1.precedence-sitemap precedence-collision fail "Both static ($SITEMAP_STATIC) and route ($SITEMAP_ROUTE) exist for /sitemap.xml. SvelteKit serves static; route is dead code." "$SITEMAP_STATIC" "Delete static file (route becomes live) OR delete route (static stays)"
fi

if [ -n "$SITEMAP_ROUTE" ]; then
  emit A P0 A.P0.9 sitemap pass "dynamic sitemap.xml +server route present" "$SITEMAP_ROUTE"
elif [ -n "$SITEMAP_STATIC" ]; then
  emit A P0 A.P0.9 sitemap pass "static sitemap.xml present" "$SITEMAP_STATIC"
else
  emit A P0 A.P0.9 sitemap fail "No sitemap.xml" "" "Create src/routes/sitemap.xml/+server.ts (dynamic) — see preflight templates/sitemap-server.ts.template"
fi

# A.P0.10 — robots.txt
# Precedence collision; blanket-disallow detection; split IDs disambiguated.
ROBOTS_STATIC=""
ROBOTS_ROUTE=""
[ -f "$STATIC_DIR/robots.txt" ] && ROBOTS_STATIC="$STATIC_DIR/robots.txt"
[ -f public/robots.txt ] && [ -z "$ROBOTS_STATIC" ] && ROBOTS_STATIC="public/robots.txt"
[ -f "$ROUTE_DIR/robots.txt/+server.ts" ] && ROBOTS_ROUTE="$ROUTE_DIR/robots.txt/+server.ts"
[ -f "$ROUTE_DIR/robots.txt/+server.js" ] && [ -z "$ROBOTS_ROUTE" ] && ROBOTS_ROUTE="$ROUTE_DIR/robots.txt/+server.js"

if [ -n "$ROBOTS_STATIC" ] && [ -n "$ROBOTS_ROUTE" ]; then
  emit A P1 A.P1.precedence-robots precedence-collision fail "Both static ($ROBOTS_STATIC) and route ($ROBOTS_ROUTE) exist for /robots.txt. SvelteKit serves static; route is dead code." "$ROBOTS_STATIC" "Delete static file (route becomes live) OR delete route (static stays)"
fi

# Effective served file is static if both exist; pick that for content checks
ROBOTS="${ROBOTS_STATIC:-$ROBOTS_ROUTE}"

if [ -z "$ROBOTS" ]; then
  emit A P0 A.P0.10a robots-present fail "No robots.txt" "" "Create static/robots.txt or src/routes/robots.txt/+server.ts"
else
  emit A P0 A.P0.10a robots-present pass "robots.txt present" "$ROBOTS"

  # Blanket-disallow detection.
  # Pattern: `Disallow: /` with no offsetting `Allow: /...` and no env-conditional logic.
  # For static files: a literal Disallow: / is a P0 SEO emergency.
  # For +server.ts: same, UNLESS the file contains env-conditional branching
  # (process.env, env.X, BASIC_AUTH_USER, etc.) — then it's a defensible
  # preview-gating pattern.
  if grep -qE '^[[:space:]]*Disallow:[[:space:]]*/[[:space:]]*$' "$ROBOTS" 2>/dev/null; then
    # Use grep -q for boolean check (avoids -c | echo multi-line capture bug).
    HAS_ALLOW=0
    if grep -qE '^[[:space:]]*Allow:[[:space:]]*/[^[:space:]]+' "$ROBOTS" 2>/dev/null; then
      HAS_ALLOW=1
    fi
    HAS_ENV_GATE=0
    if echo "$ROBOTS" | grep -q '+server'; then
      if grep -qE 'process\.env|import\.meta\.env|BASIC_AUTH|env\.[A-Z_]+|PUBLIC_[A-Z_]+|MODE[[:space:]]*===' "$ROBOTS" 2>/dev/null; then
        HAS_ENV_GATE=1
      fi
    fi
    if [ "$HAS_ALLOW" -eq 0 ] && [ "$HAS_ENV_GATE" -eq 0 ]; then
      emit A P0 A.P0.10c robots-blanket-disallow fail "robots.txt blanket-disallows ALL crawlers (Disallow: /) with no offsetting Allow: rules and no env-conditional logic. Live site is invisible to search engines." "$ROBOTS" "Add env-conditional in +server.ts (allow when production, disallow when preview/staging), OR remove Disallow: / and restrict to specific paths"
    elif [ "$HAS_ENV_GATE" -eq 1 ]; then
      emit A P2 A.P0.10c robots-blanket-disallow skip "robots.txt has Disallow: / but appears env-gated (defensible preview-block pattern)" "$ROBOTS"
    fi
  fi

  # A.P0.10b — Sitemap: directive presence
  # Distinct ID for content-check (was colliding with A.P0.10 above).
  if grep -qi 'sitemap:' "$ROBOTS" 2>/dev/null; then
    emit A P0 A.P0.10b robots-sitemap-ref pass "robots.txt references sitemap" "$ROBOTS"
  else
    if echo "$ROBOTS" | grep -q '+server'; then
      emit A P1 A.P0.10b robots-sitemap-ref skip "robots is dynamic (+server.ts); manual review needed for Sitemap: directive" "$ROBOTS"
    else
      emit A P1 A.P0.10b robots-sitemap-ref fail "robots.txt lacks Sitemap: directive" "$ROBOTS" "Add a 'Sitemap: https://example.com/sitemap.xml' line, with your own domain"
    fi
  fi
fi

# A.P1.6 — webmanifest
# Webmanifest can also be served by both static + +server.ts route.
MANIFEST_STATIC=""
MANIFEST_ROUTE=""
for candidate in "$STATIC_DIR/site.webmanifest" "$STATIC_DIR/manifest.json" public/site.webmanifest public/manifest.json; do
  [ -f "$candidate" ] && MANIFEST_STATIC="$candidate" && break
done
for candidate in "$ROUTE_DIR/site.webmanifest/+server.ts" "$ROUTE_DIR/manifest.json/+server.ts"; do
  [ -f "$candidate" ] && MANIFEST_ROUTE="$candidate" && break
done

if [ -n "$MANIFEST_STATIC" ] && [ -n "$MANIFEST_ROUTE" ]; then
  emit A P1 A.P1.precedence-manifest precedence-collision fail "Both static ($MANIFEST_STATIC) and route ($MANIFEST_ROUTE) exist for webmanifest. SvelteKit serves static; route is dead code." "$MANIFEST_STATIC" "Delete static file (route becomes live) OR delete route (static stays)"
fi

MANIFEST="${MANIFEST_STATIC:-$MANIFEST_ROUTE}"

if [ -z "$MANIFEST" ]; then
  emit A P1 A.P1.6 webmanifest fail "No site.webmanifest" "" "Create static/site.webmanifest — see preflight templates/webmanifest-2026.json.template"
else
  # Check populated
  if grep -qE '"name"\s*:\s*"[^"]+"' "$MANIFEST"; then
    emit A P1 A.P1.6 webmanifest pass "manifest has populated name" "$MANIFEST"
  else
    emit A P1 A.P1.6 webmanifest fail "manifest 'name' field empty or missing" "$MANIFEST" "Populate name field in webmanifest"
  fi

  # Check id field (2026 addition)
  if grep -qE '"id"\s*:' "$MANIFEST"; then
    emit A P2 A.P1.6.id webmanifest-id pass "manifest has id field (2026 stable identifier)" "$MANIFEST"
  else
    emit A P2 A.P1.6.id webmanifest-id fail "manifest lacks 'id' field (2026 addition for install stability)" "$MANIFEST" "Add 'id' field per webmanifest spec"
  fi

  # Check maskable icon
  if grep -q 'maskable' "$MANIFEST"; then
    emit A P1 A.P1.6.mask webmanifest-maskable pass "manifest has maskable icon" "$MANIFEST"
  else
    emit A P1 A.P1.6.mask webmanifest-maskable fail "manifest lacks maskable icon for Android adaptive icons" "$MANIFEST" "Add icon with \"purpose\": \"any maskable\""
  fi
fi

# .gitignore universal hygiene
if [ -f .gitignore ]; then
  HYGIENE_MISSING=()
  for entry in '\.DS_Store' 'Thumbs\.db' '__MACOSX' 'desktop\.ini'; do
    if ! grep -qE "^${entry}/?$" .gitignore; then
      # Strip backslash for display
      HYGIENE_MISSING+=("$(echo "$entry" | sed 's/\\//g')")
    fi
  done
  if [ ${#HYGIENE_MISSING[@]} -eq 0 ]; then
    emit A P2 hygiene gitignore-hygiene pass "universal hygiene entries present" .gitignore
  else
    emit A P2 hygiene gitignore-hygiene fail "missing universal hygiene: ${HYGIENE_MISSING[*]}" .gitignore "Append: ${HYGIENE_MISSING[*]}"
  fi
fi

# Favicon presence — split modern (SVG) from legacy (.ico/.png) categorization.
# A modern SVG-only stack is fine for evergreen browsers; .ico is IE11-era fallback.
# A legacy .ico/.png-only stack is also fine; SVG missing is a quality note, not a fail.
# Only flag P1 when NO favicon exists at all.
HAS_SVG=0
HAS_ICO=0
HAS_PNG=0
[ -f "$STATIC_DIR/favicon.svg" ] && HAS_SVG=1
[ -f "$STATIC_DIR/favicon.ico" ] && HAS_ICO=1
[ -f "$STATIC_DIR/favicon-32x32.png" ] || [ -f "$STATIC_DIR/favicon-192x192.png" ] || [ -f "$STATIC_DIR/favicon.png" ] && HAS_PNG=1

if [ "$HAS_SVG" -eq 0 ] && [ "$HAS_ICO" -eq 0 ] && [ "$HAS_PNG" -eq 0 ]; then
  emit A P1 A.P1.5 favicon-stack fail "No favicon files in static/" "$STATIC_DIR/" "Add at minimum static/favicon.svg (modern) or static/favicon.ico (legacy fallback)"
else
  # At least one favicon exists; A.P1.5 passes.
  STACK_DESC=""
  [ "$HAS_SVG" -eq 1 ] && STACK_DESC="${STACK_DESC}svg "
  [ "$HAS_ICO" -eq 1 ] && STACK_DESC="${STACK_DESC}ico "
  [ "$HAS_PNG" -eq 1 ] && STACK_DESC="${STACK_DESC}png "
  emit A P1 A.P1.5 favicon-stack pass "favicon present (${STACK_DESC% })" "$STATIC_DIR/"

  # Sub-checks at P2 (informational) — not failures.
  if [ "$HAS_SVG" -eq 1 ] && [ "$HAS_ICO" -eq 0 ]; then
    emit A P2 A.P1.5b favicon-legacy-fallback skip "modern SVG favicon present; .ico is IE11-era fallback (optional for legacy support)" "$STATIC_DIR/" "Add static/favicon.ico to support IE11 and very old browsers"
  fi
  if [ "$HAS_SVG" -eq 0 ] && { [ "$HAS_ICO" -eq 1 ] || [ "$HAS_PNG" -eq 1 ]; }; then
    emit A P2 A.P1.5c favicon-modern-missing skip "legacy favicon present; no SVG (vector-quality icon for HiDPI displays)" "$STATIC_DIR/" "Add static/favicon.svg for sharper rendering on HiDPI / dark-mode adaptive"
  fi
fi

# OG image presence
if [ -f "$STATIC_DIR/og.jpg" ] || [ -f "$STATIC_DIR/og.png" ] || [ -f "$STATIC_DIR/og-image.jpg" ]; then
  emit A P0 A.P0.6 og-image-file pass "OG image file present in static/" "$STATIC_DIR/"
else
  emit A P0 A.P0.6 og-image-file fail "No og.jpg / og.png in static/" "" "Add 1200x630 JPEG q80 at static/og.jpg (<300KB for WhatsApp ceiling)"
fi

# Stale platform-host references in src/routes/**/+server.ts
# A site that moves from a platform host (e.g. a *.vercel.app address) to its own domain can keep
# serving sitemap/robots routes that still name the old host.
# Heuristic:
#   1) extract canonical domain from package.json "homepage" if set
#   2) scan +server.ts files for hardcoded https://*.{vercel,netlify,onrender,workers,fly,railway}* URLs
#   3) flag any match whose host doesn't equal the canonical domain
# Skipped silently if no homepage and no obvious canonical signal — we don't want noise.
CANONICAL_DOMAIN=""
if [ -f package.json ]; then
  CANONICAL_DOMAIN=$(bun -e "
    try {
      const pkg = JSON.parse(require('fs').readFileSync('package.json', 'utf-8'));
      const h = pkg.homepage || '';
      const m = h.match(/^https?:\/\/([^/]+)/);
      console.log(m ? m[1] : '');
    } catch { console.log(''); }
  " 2>/dev/null)
fi

if [ -d "$ROUTE_DIR" ]; then
  STALE_MATCHES=$(grep -rEn 'https?://[a-z0-9.-]+\.(vercel\.app|netlify\.app|onrender\.com|workers\.dev|fly\.dev|railway\.app|pages\.dev)' "$ROUTE_DIR" 2>/dev/null \
    --include='*.ts' --include='*.js' --include='*.svelte' || true)
  if [ -n "$STALE_MATCHES" ]; then
    STALE_HOSTS=()
    while IFS= read -r line; do
      [ -z "$line" ] && continue
      file=$(echo "$line" | cut -d: -f1)
      url=$(echo "$line" | grep -oE 'https?://[a-z0-9.-]+\.(vercel\.app|netlify\.app|onrender\.com|workers\.dev|fly\.dev|railway\.app|pages\.dev)' | head -1)
      host=$(echo "$url" | sed -E 's|https?://||')
      # If we know canonical, only flag mismatches; else flag all (warning level)
      if [ -n "$CANONICAL_DOMAIN" ]; then
        if [ "$host" != "$CANONICAL_DOMAIN" ]; then
          STALE_HOSTS+=("$file → $host")
        fi
      else
        STALE_HOSTS+=("$file → $host")
      fi
    done <<< "$STALE_MATCHES"

    if [ ${#STALE_HOSTS[@]} -gt 0 ]; then
      if [ -n "$CANONICAL_DOMAIN" ]; then
        emit A P1 A.P1.stale-domain stale-platform-host fail "Possible stale platform-host references (canonical=$CANONICAL_DOMAIN): ${STALE_HOSTS[*]}" "" "Update +server.ts files to use canonical domain or read from \$page.url.origin / env"
      else
        emit A P2 A.P1.stale-domain stale-platform-host skip "Hardcoded platform-host URLs found (no package.json homepage to compare): ${STALE_HOSTS[*]}" "" "Confirm these match the deployed origin; consider deriving from \$page.url.origin"
      fi
    fi
  fi
fi
