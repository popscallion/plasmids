#!/usr/bin/env bash
# preflight-fix-trivial.sh — Apply idempotent, reversible auto-fixes.
#
# Reads finding IDs from stdin (one per line) and applies the corresponding fix.
# Idempotent: rerunning with the same input is safe (checks before applying).
#
# Supported fix IDs:
#   A.P0.1                 — Add <html lang="en"> to app.html
#   A.P0.9                 — Install sitemap.xml +server route from template (SvelteKit; needs domain)
#   A.P0.10a               — Install robots.txt +server route from template (SvelteKit; needs domain)
#   A.P0.10 / A.P0.10b     — Append `Sitemap:` to static robots.txt (domain derived; deferred if unresolvable)
#   A.P1.6                 — Install webmanifest from template if absent, else populate name/short_name
#   A.P1.6.id              — Add `id` field to webmanifest
#   A.P1.6.mask            — Add maskable hint to icons in webmanifest
#   hygiene                — Append __MACOSX/, desktop.ini to .gitignore OS section
#
# Template-install: absent artifacts are installed from ../templates/ with
# stack-aware substitution. SvelteKit only for now; other frameworks DEFER.
#
# Canonical domain (sitemap/robots fixes): package.json "homepage", else a
# <link rel="canonical"> in src/, else the BROWSER_BASE_URL environment variable.
#
# NOT supported (require substantive design decisions):
#   A.P0.4 canonical       — requires +layout.svelte edit per repo conventions
#   A.P0.5 og-core         — requires content decisions

set -u
# Values that come from the project (folder name, file paths) reach the inline JavaScript below
# through environment variables (PF_*), never spliced into the source, so a name holding a quote
# or a backslash cannot break or change the code.
APPLIED=()
SKIPPED=()
DEFERRED=()

# Extension point: canonical-domain sources — a host descriptor from
# detect-stack.sh would slot in as source #2 (between package.json homepage and
# src/ canonical).
# Derive the site's canonical origin (scheme://host), or empty string if none is
# safely resolvable. NEVER returns a placeholder like example.com.
derive_canonical_domain() {
  local domain="" canon
  # 1. package.json "homepage"
  if [ -f package.json ]; then
    domain=$(bun -e 'try{const p=JSON.parse(require("fs").readFileSync("package.json","utf-8"));if(p.homepage)process.stdout.write(String(p.homepage))}catch{}' 2>/dev/null)
  fi
  # 2. (future) host descriptor from detect-stack.sh — not yet available
  # 3. static <link rel="canonical" href="https://..."> in src/ (either attr order)
  if [ -z "$domain" ]; then
    canon=$(grep -rhoE 'rel="canonical"[^>]*href="https?://[^"]+"' src 2>/dev/null | grep -oE 'href="https?://[^"]+"' | head -1 | sed -E 's/href="([^"]+)"/\1/')
    [ -z "$canon" ] && canon=$(grep -rhoE 'href="https?://[^"]+"[^>]*rel="canonical"' src 2>/dev/null | grep -oE 'href="https?://[^"]+"' | head -1 | sed -E 's/href="([^"]+)"/\1/')
    domain="$canon"
  fi
  # 4. deployed origin via BROWSER_BASE_URL
  [ -z "$domain" ] && domain="${BROWSER_BASE_URL:-}"
  # normalize: reduce to scheme://host, strip trailing slash, reject example.com
  domain="${domain%/}"
  if grep -qE '^https?://' <<< "$domain"; then
    domain=$(printf '%s' "$domain" | sed -E 's#^(https?://[^/]+).*#\1#')
  fi
  case "$domain" in *example.com*) domain="" ;; esac
  printf '%s' "$domain"
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TEMPLATES_DIR="$SCRIPT_DIR/../templates"

# Extension point: framework gate — replace this with a stack-profiles.yml
# lookup so template-install works for React/Astro/etc. SvelteKit-only for now.
is_sveltekit() { [ -f svelte.config.js ] || [ -f svelte.config.ts ]; }

while IFS= read -r FIX_ID; do
  [ -z "$FIX_ID" ] && continue

  case "$FIX_ID" in
    A.P0.1)
      APP_HTML=""
      for c in src/app.html static/index.html index.html; do
        [ -f "$c" ] && APP_HTML="$c" && break
      done
      if [ -n "$APP_HTML" ] && ! grep -qE '<html[^>]*\blang=' "$APP_HTML"; then
        # Replace <html> with <html lang="en">
        sed -i.bak -E 's/<html([^>]*)>/<html lang="en"\1>/' "$APP_HTML" && rm "$APP_HTML.bak"
        APPLIED+=("$FIX_ID: added lang=\"en\" to $APP_HTML")
      else
        SKIPPED+=("$FIX_ID: already present or app.html not found")
      fi
      ;;

    A.P0.10|A.P0.10b)
      ROBOTS=""
      for c in static/robots.txt public/robots.txt; do
        [ -f "$c" ] && ROBOTS="$c" && break
      done
      if [ -z "$ROBOTS" ]; then
        SKIPPED+=("$FIX_ID: static robots.txt missing (use A.P0.10a to scaffold a dynamic route)")
      elif grep -qi '^sitemap:' "$ROBOTS"; then
        SKIPPED+=("$FIX_ID: Sitemap directive already present")
      else
        DOMAIN=$(derive_canonical_domain)
        if [ -z "$DOMAIN" ]; then
          DEFERRED+=("$FIX_ID: no canonical domain resolvable (checked package.json \"homepage\", src/ canonical <link>, BROWSER_BASE_URL) — skipped robots Sitemap: to avoid a placeholder. Set package.json \"homepage\" or export BROWSER_BASE_URL, then re-run.")
        else
          echo "" >> "$ROBOTS"
          echo "Sitemap: $DOMAIN/sitemap.xml" >> "$ROBOTS"
          APPLIED+=("$FIX_ID: appended 'Sitemap: $DOMAIN/sitemap.xml' to $ROBOTS")
        fi
      fi
      ;;

    A.P0.9)
      # Install dynamic sitemap route from template when absent
      if [ -f static/sitemap.xml ] || [ -f public/sitemap.xml ] || [ -f src/routes/sitemap.xml/+server.ts ] || [ -f src/routes/sitemap.xml/+server.js ]; then
        SKIPPED+=("$FIX_ID: sitemap already present")
      elif ! is_sveltekit; then
        DEFERRED+=("$FIX_ID: sitemap absent and no svelte.config detected — template-install is SvelteKit-only for now.")
      else
        DOMAIN=$(derive_canonical_domain)
        if [ -z "$DOMAIN" ]; then
          DEFERRED+=("$FIX_ID: sitemap absent; cannot install template without a canonical domain (would embed example.com). Set package.json \"homepage\" or BROWSER_BASE_URL, then re-run.")
        else
          mkdir -p src/routes/sitemap.xml
          sed "s#https://example.com#$DOMAIN#g" "$TEMPLATES_DIR/sitemap-server.ts.template" > src/routes/sitemap.xml/+server.ts
          APPLIED+=("$FIX_ID: installed src/routes/sitemap.xml/+server.ts from template (domain $DOMAIN)")
        fi
      fi
      ;;

    A.P0.10a)
      # Install dynamic robots route from template when absent
      if [ -f static/robots.txt ] || [ -f public/robots.txt ] || [ -f src/routes/robots.txt/+server.ts ] || [ -f src/routes/robots.txt/+server.js ]; then
        SKIPPED+=("$FIX_ID: robots already present")
      elif ! is_sveltekit; then
        DEFERRED+=("$FIX_ID: robots absent and no svelte.config detected — template-install is SvelteKit-only for now.")
      else
        DOMAIN=$(derive_canonical_domain)
        if [ -z "$DOMAIN" ]; then
          DEFERRED+=("$FIX_ID: robots absent; cannot install template without a canonical domain (would embed example.com). Set package.json \"homepage\" or BROWSER_BASE_URL, then re-run.")
        else
          mkdir -p src/routes/robots.txt
          sed "s#https://example.com#$DOMAIN#g" "$TEMPLATES_DIR/robots-server.ts.template" > src/routes/robots.txt/+server.ts
          APPLIED+=("$FIX_ID: installed src/routes/robots.txt/+server.ts from template (domain $DOMAIN)")
        fi
      fi
      ;;

    A.P1.6)
      MANIFEST=""
      for c in static/site.webmanifest static/manifest.json; do
        [ -f "$c" ] && MANIFEST="$c" && break
      done
      if [ -n "$MANIFEST" ]; then
        # Use bun to safely edit JSON
        SITE_NAME=$(basename "$(pwd)")
        PF_PATH="$MANIFEST" PF_SITE_NAME="$SITE_NAME" bun -e "
          import { readFileSync, writeFileSync } from 'fs';
          const path = process.env.PF_PATH;
          const siteName = process.env.PF_SITE_NAME;
          const m = JSON.parse(readFileSync(path, 'utf-8'));
          let changed = false;
          if (!m.name || m.name === '') { m.name = siteName; changed = true; }
          if (!m.short_name || m.short_name === '') { m.short_name = siteName.slice(0, 12); changed = true; }
          if (changed) writeFileSync(path, JSON.stringify(m, null, '\t') + '\n');
          process.exit(changed ? 0 : 2);
        " && APPLIED+=("$FIX_ID: populated name + short_name in $MANIFEST") || SKIPPED+=("$FIX_ID: already populated")
      else
        # Absent — install from template (domain-independent); drop placeholder description
        mkdir -p static
        SITE_NAME=$(basename "$(pwd)")
        PF_TEMPLATE="$TEMPLATES_DIR/webmanifest-2026.json.template" PF_SITE_NAME="$SITE_NAME" bun -e "
          import { readFileSync, writeFileSync } from 'fs';
          const tpl = JSON.parse(readFileSync(process.env.PF_TEMPLATE, 'utf-8'));
          tpl.name = process.env.PF_SITE_NAME;
          tpl.short_name = process.env.PF_SITE_NAME.slice(0, 12);
          delete tpl.description;  // never ship REPLACE_ placeholder; preflight-describe.ts drafts one for a human
          writeFileSync('static/site.webmanifest', JSON.stringify(tpl, null, '\t') + '\n');
        " && APPLIED+=("$FIX_ID: installed static/site.webmanifest from template (name $SITE_NAME; description left for a human — see preflight-describe.ts)") || SKIPPED+=("$FIX_ID: template install failed")
      fi
      ;;

    A.P1.6.id)
      MANIFEST=""
      for c in static/site.webmanifest static/manifest.json; do
        [ -f "$c" ] && MANIFEST="$c" && break
      done
      if [ -n "$MANIFEST" ]; then
        PF_PATH="$MANIFEST" bun -e "
          import { readFileSync, writeFileSync } from 'fs';
          const path = process.env.PF_PATH;
          const m = JSON.parse(readFileSync(path, 'utf-8'));
          if (!m.id) { m.id = '/'; writeFileSync(path, JSON.stringify(m, null, '\t') + '\n'); process.exit(0); }
          process.exit(2);
        " && APPLIED+=("$FIX_ID: added id field to $MANIFEST") || SKIPPED+=("$FIX_ID: id already present")
      else
        SKIPPED+=("$FIX_ID: webmanifest not found")
      fi
      ;;

    A.P1.6.mask)
      MANIFEST=""
      for c in static/site.webmanifest static/manifest.json; do
        [ -f "$c" ] && MANIFEST="$c" && break
      done
      if [ -n "$MANIFEST" ]; then
        PF_PATH="$MANIFEST" bun -e "
          import { readFileSync, writeFileSync } from 'fs';
          const path = process.env.PF_PATH;
          const m = JSON.parse(readFileSync(path, 'utf-8'));
          if (Array.isArray(m.icons) && !m.icons.some(i => i.purpose && i.purpose.includes('maskable'))) {
            // Find largest icon, clone with maskable purpose
            const largest = m.icons.sort((a, b) => parseInt(b.sizes) - parseInt(a.sizes))[0];
            if (largest) {
              m.icons.push({ ...largest, purpose: 'any maskable' });
              writeFileSync(path, JSON.stringify(m, null, '\t') + '\n');
              process.exit(0);
            }
          }
          process.exit(2);
        " && APPLIED+=("$FIX_ID: added maskable icon variant in $MANIFEST (note: icon file itself may need design rework with central 80% safe zone)") || SKIPPED+=("$FIX_ID: maskable already present or no icons to derive from")
      else
        SKIPPED+=("$FIX_ID: webmanifest not found")
      fi
      ;;

    hygiene)
      if [ -f .gitignore ]; then
        ADDED=()
        for entry in '__MACOSX/' 'desktop.ini'; do
          if ! grep -qE "^${entry//\//\\/}$" .gitignore; then
            # Try to insert under # OS section
            if grep -q '^# OS$' .gitignore; then
              sed -i.bak "/^# OS$/,/^$/{ /Thumbs.db/a\\
$entry
}" .gitignore && rm .gitignore.bak
            else
              echo "" >> .gitignore
              echo "# OS hygiene" >> .gitignore
              echo "$entry" >> .gitignore
            fi
            ADDED+=("$entry")
          fi
        done
        if [ ${#ADDED[@]} -gt 0 ]; then
          APPLIED+=("hygiene: added ${ADDED[*]} to .gitignore")
        else
          SKIPPED+=("hygiene: all entries already present")
        fi
      else
        SKIPPED+=("hygiene: no .gitignore")
      fi
      ;;

    *)
      SKIPPED+=("$FIX_ID: not a trivial fix (requires user decision)")
      ;;
  esac
done

# Report
echo ""
echo "## Auto-fix results"
echo ""
if [ ${#APPLIED[@]} -gt 0 ]; then
  echo "### Applied (${#APPLIED[@]})"
  for f in "${APPLIED[@]}"; do echo "- $f"; done
  echo ""
fi
if [ ${#SKIPPED[@]} -gt 0 ]; then
  echo "### Skipped (${#SKIPPED[@]})"
  for f in "${SKIPPED[@]}"; do echo "- $f"; done
  echo ""
fi
if [ ${#DEFERRED[@]} -gt 0 ]; then
  echo "### Deferred (${#DEFERRED[@]}) — needs input; not safely auto-fixable"
  for f in "${DEFERRED[@]}"; do echo "- $f"; done
fi
