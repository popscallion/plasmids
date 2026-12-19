#!/usr/bin/env bash
# preflight-live.sh — Tier 1 dynamic curl checks against deployed URL.
# No browser. <15s. Emits JSON-lines findings to stdout.
#
# Usage: bash preflight-live.sh <url>
# Example: bash preflight-live.sh https://example.com
#
# Env vars:
#   PREFLIGHT_BASIC_AUTH=user:pass    HTTP basic auth credentials (Cloudflare
#                                     Pages preview deploys, staging gates).
#                                     When set, applied to every curl call.
#                                     Without it, a preview deploy gated by
#                                     basic auth returns 401 to every curl.
#   PREFLIGHT_SITEMAP_SAMPLE=N        Max sitemap <loc> URLs to crawl for the
#                                     indexability check (default 25).

set -u
URL="${1:-}"
if [ -z "$URL" ]; then
  echo "✗ preflight-live.sh requires <url> arg" >&2
  exit 1
fi
URL="${URL%/}"  # strip trailing slash

# Basic-auth args (empty unless PREFLIGHT_BASIC_AUTH is set). Array form so
# password chars (spaces, $, etc.) are safe regardless of content.
CURL_AUTH=()
if [ -n "${PREFLIGHT_BASIC_AUTH:-}" ]; then
  CURL_AUTH=(-u "$PREFLIGHT_BASIC_AUTH")
fi

emit() {
  local domain="$1" priority="$2" id="$3" check="$4" status="$5" detail="$6" file="${7:-$URL}" fix="${8:-}"
  printf '{"domain":"%s","priority":"%s","id":"%s","check":"%s","status":"%s","detail":%s,"file":"%s","fix":%s}\n' \
    "$domain" "$priority" "$id" "$check" "$status" \
    "$(printf '%s' "$detail" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || echo "\"$detail\"")" \
    "$file" \
    "$(printf '%s' "$fix" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || echo "\"$fix\"")"
}

# Fetch root once
ROOT_RESP=$(curl "${CURL_AUTH[@]}" -sL -w "\n%{http_code}" --max-time 15 "$URL/")
ROOT_STATUS=$(echo "$ROOT_RESP" | tail -1)
ROOT_HTML=$(echo "$ROOT_RESP" | sed '$d')

# B.live.1 — Root returns 200
if [ "$ROOT_STATUS" = "200" ]; then
  emit Z P0 live.1 root-200 pass "GET $URL/ returned 200"
else
  emit Z P0 live.1 root-200 fail "GET $URL/ returned $ROOT_STATUS (expected 200)" "$URL" "Site may be down or misconfigured at the edge"
  # No point continuing if root is broken
  exit 0
fi

# Extract meta tags from response body
extract_meta_property() {
  local prop="$1"
  echo "$ROOT_HTML" | grep -oE "<meta[^>]*property=[\"\x27]${prop}[\"\x27][^>]*>" | head -1 | grep -oE 'content=[\"\x27][^\"\x27]+[\"\x27]' | sed -E 's/content=["\x27]//;s/["\x27]$//'
}

extract_meta_name() {
  local name="$1"
  echo "$ROOT_HTML" | grep -oE "<meta[^>]*name=[\"\x27]${name}[\"\x27][^>]*>" | head -1 | grep -oE 'content=[\"\x27][^\"\x27]+[\"\x27]' | sed -E 's/content=["\x27]//;s/["\x27]$//'
}

# A.live OG meta non-empty
for prop in og:title og:type og:url og:image; do
  val=$(extract_meta_property "$prop")
  if [ -n "$val" ]; then
    emit A P0 live.og.$prop og-meta-live pass "$prop = $val"
  else
    emit A P0 live.og.$prop og-meta-live fail "$prop missing or empty on deployed root" "$URL" "Add <meta property=\"$prop\" content=\"...\"> in app.html"
  fi
done

# A.live Twitter card
TWITTER_CARD=$(extract_meta_name "twitter:card")
if [ -n "$TWITTER_CARD" ]; then
  emit A P0 live.twitter twitter-card-live pass "twitter:card = $TWITTER_CARD"
else
  emit A P0 live.twitter twitter-card-live fail "twitter:card missing on deployed root" "$URL" "Add <meta name=twitter:card content=summary_large_image>"
fi

# A.live og:image fetch + size
OG_IMAGE=$(extract_meta_property "og:image")
if [ -n "$OG_IMAGE" ]; then
  # Resolve relative URL
  case "$OG_IMAGE" in
    http*) OG_URL="$OG_IMAGE" ;;
    /*) OG_URL="$URL$OG_IMAGE" ;;
    *) OG_URL="$URL/$OG_IMAGE" ;;
  esac

  IMG_INFO=$(curl "${CURL_AUTH[@]}" -sI --max-time 10 "$OG_URL" | head -20)
  IMG_STATUS=$(echo "$IMG_INFO" | head -1 | awk '{print $2}')
  IMG_TYPE=$(echo "$IMG_INFO" | grep -i '^content-type:' | awk '{print $2}' | tr -d '\r')
  IMG_LEN=$(echo "$IMG_INFO" | grep -i '^content-length:' | awk '{print $2}' | tr -d '\r')

  if [ "$IMG_STATUS" = "200" ]; then
    emit A P0 live.og.image.fetch og-image-fetch pass "og:image fetches 200 ($OG_URL)"

    case "$IMG_TYPE" in
      image/*) emit A P0 live.og.image.type og-image-type pass "og:image content-type = $IMG_TYPE" ;;
      *) emit A P0 live.og.image.type og-image-type fail "og:image content-type = $IMG_TYPE (not image/*)" "$OG_URL" "Verify file is a real image" ;;
    esac

    if [ -n "$IMG_LEN" ]; then
      if [ "$IMG_LEN" -lt 307200 ]; then
        emit A P0 live.og.image.size og-image-size pass "og:image size = ${IMG_LEN} bytes (<300KB WhatsApp ceiling)"
      else
        KB=$((IMG_LEN / 1024))
        emit A P0 live.og.image.size og-image-size fail "og:image size = ${KB}KB (exceeds 300KB WhatsApp ceiling)" "$OG_URL" "Re-encode at lower quality (JPEG q80 at 1200x630 typically lands 80-150KB)"
      fi
    fi
  else
    emit A P0 live.og.image.fetch og-image-fetch fail "og:image fetch returned $IMG_STATUS for $OG_URL" "$OG_URL" "Verify URL resolves; check absolute vs relative path"
  fi
fi

# A.live robots.txt served
ROBOTS_RESP=$(curl "${CURL_AUTH[@]}" -sL -w "\n%{http_code}" --max-time 10 "$URL/robots.txt")
ROBOTS_STATUS=$(echo "$ROBOTS_RESP" | tail -1)
ROBOTS_BODY=$(echo "$ROBOTS_RESP" | sed '$d')

if [ "$ROBOTS_STATUS" = "200" ]; then
  emit A P0 live.robots robots-live pass "robots.txt served (200)"
  if echo "$ROBOTS_BODY" | grep -qi 'sitemap:'; then
    emit A P0 live.robots.sitemap robots-sitemap-live pass "robots.txt has Sitemap: directive"
  else
    emit A P1 live.robots.sitemap robots-sitemap-live fail "robots.txt lacks Sitemap: directive" "$URL/robots.txt" "Add 'Sitemap: $URL/sitemap.xml' line"
  fi
else
  emit A P0 live.robots robots-live fail "robots.txt returned $ROBOTS_STATUS" "$URL/robots.txt" "Serve /robots.txt at status 200"
fi

# A.live sitemap.xml served
SITEMAP_RESP=$(curl "${CURL_AUTH[@]}" -sL -w "\n%{http_code}" --max-time 10 "$URL/sitemap.xml")
SITEMAP_STATUS=$(echo "$SITEMAP_RESP" | tail -1)
SITEMAP_BODY=$(echo "$SITEMAP_RESP" | sed '$d')

if [ "$SITEMAP_STATUS" = "200" ]; then
  emit A P0 live.sitemap sitemap-live pass "sitemap.xml served (200)"
  if echo "$SITEMAP_BODY" | grep -q '<loc>'; then
    LOC_COUNT=$(echo "$SITEMAP_BODY" | grep -c '<loc>')
    emit A P1 live.sitemap.entries sitemap-entries pass "sitemap.xml has $LOC_COUNT <loc> entries"

    # A.live sitemap <loc> indexability crawl — GSC "Page with redirect" +
    # "Alternate page with proper canonical tag" + "noindex" early warning.
    # A sitemap must advertise ONLY indexable URLs: each <loc> must return 200
    # (not a 3xx redirect), be self-canonical (its <link rel=canonical> points
    # to itself), and not carry a robots noindex. Listing redirecting /
    # canonical-elsewhere / noindexed URLs is the #1 cause of GSC Page-indexing
    # exclusions — Google reports them weeks later by email, never at deploy
    # time. This is the deploy-time gate that closes that latency.
    # Counting <loc> entries without fetching them lets a sitemap full of
    # redirects pass silently, so each sampled <loc> is fetched. Sample-capped (default 25) to
    # stay under the Tier-1 time budget; override via PREFLIGHT_SITEMAP_SAMPLE.
    SITEMAP_SAMPLE="${PREFLIGHT_SITEMAP_SAMPLE:-25}"
    LOCS=$(printf '%s' "$SITEMAP_BODY" | grep -oE '<loc>[^<]+</loc>' | sed -E 's#</?loc>##g')
    redirect_offenders=""; canonical_offenders=""; noindex_offenders=""; sm_checked=0
    while IFS= read -r loc; do
      [ -z "$loc" ] && continue
      [ "$sm_checked" -ge "$SITEMAP_SAMPLE" ] && break
      sm_checked=$((sm_checked + 1))
      # GET without -L so we observe the redirect status itself, capturing body
      # for 200s in the same request (one round-trip per URL).
      LRESP=$(curl "${CURL_AUTH[@]}" -s -w "\n%{http_code}" --max-time 8 "$loc")
      LCODE=$(printf '%s' "$LRESP" | tail -1)
      LBODY=$(printf '%s' "$LRESP" | sed '$d')
      case "$LCODE" in
        200)
          LCANON=$(printf '%s' "$LBODY" | grep -ioE '<link[^>]*rel=["'\'']?canonical["'\'']?[^>]*>' | grep -oiE 'href=["'\''][^"'\'']*["'\'']' | head -1 | sed -E 's/href=["'\'']//I; s/["'\'']$//')
          n_loc="${loc%/}"; n_canon="${LCANON%/}"
          if [ -n "$LCANON" ] && [ "$n_canon" != "$n_loc" ]; then
            canonical_offenders="${canonical_offenders}${loc} → ${LCANON}; "
          fi
          # SIGPIPE-safety: extract metas first (no -q in this pipeline →
          # SIGPIPE-safe), then test with here-string (no pipe at all). Prior
          # `printf | grep | grep -qi` form let the inner -q exit early and
          # SIGPIPE the upstream under pipefail → noindex check silently skipped.
          _LMETAS=$(grep -ioE '<meta[^>]*name=["'\'']?robots["'\'']?[^>]*>' <<< "$LBODY")
          if grep -qi 'noindex' <<< "$_LMETAS"; then
            noindex_offenders="${noindex_offenders}${loc}; "
          fi
          ;;
        3*)
          LLOC=$(curl "${CURL_AUTH[@]}" -sI --max-time 8 "$loc" | grep -i '^location:' | head -1 | sed -E 's/^location:[[:space:]]*//I' | tr -d '\r')
          redirect_offenders="${redirect_offenders}${loc} (${LCODE} → ${LLOC}); "
          ;;
        *)
          redirect_offenders="${redirect_offenders}${loc} (${LCODE}); "
          ;;
      esac
    done <<SITEMAP_LOCS_EOF
$LOCS
SITEMAP_LOCS_EOF
    if [ -n "$redirect_offenders" ]; then
      emit A P1 live.sitemap.redirect sitemap-loc-redirect fail "sitemap lists non-200 URL(s) — GSC 'Page with redirect' (sampled $sm_checked/$LOC_COUNT): ${redirect_offenders%; }" "$URL/sitemap.xml" "Emit only URLs that return 200 in the sitemap; stop redirecting these paths or remove them from sitemap generation"
    else
      emit A P1 live.sitemap.redirect sitemap-loc-redirect pass "all sampled sitemap URLs return 200 (no redirects, $sm_checked/$LOC_COUNT)"
    fi
    if [ -n "$canonical_offenders" ]; then
      emit A P1 live.sitemap.canonical sitemap-loc-canonical fail "sitemap lists non-self-canonical URL(s) — GSC 'Alternate page with proper canonical tag' (sampled $sm_checked/$LOC_COUNT): ${canonical_offenders%; }" "$URL/sitemap.xml" "Each sitemap URL's <link rel=canonical> must point to itself; remove alternate/duplicate URLs from the sitemap"
    else
      emit A P1 live.sitemap.canonical sitemap-loc-canonical pass "all sampled sitemap URLs are self-canonical ($sm_checked/$LOC_COUNT)"
    fi
    if [ -n "$noindex_offenders" ]; then
      emit A P1 live.sitemap.noindex sitemap-loc-noindex fail "sitemap lists noindexed URL(s) — GSC 'Excluded by noindex tag' (sampled $sm_checked/$LOC_COUNT): ${noindex_offenders%; }" "$URL/sitemap.xml" "Remove <meta name=robots content=noindex> from these pages or drop them from the sitemap"
    fi
  else
    emit A P1 live.sitemap.entries sitemap-entries fail "sitemap.xml has no <loc> entries" "$URL/sitemap.xml" "Generate sitemap with at least one URL"
  fi
else
  emit A P0 live.sitemap sitemap-live fail "sitemap.xml returned $SITEMAP_STATUS" "$URL/sitemap.xml" "Serve /sitemap.xml at status 200 (dynamic via +server.ts recommended)"
fi

# A.live 404 page returns 404
RANDOM_PATH="/nonexistent-$(date +%s)"
NOTFOUND_STATUS=$(curl "${CURL_AUTH[@]}" -sLo /dev/null -w "%{http_code}" --max-time 10 "$URL$RANDOM_PATH")
if [ "$NOTFOUND_STATUS" = "404" ]; then
  emit A P0 live.404 hard-404 pass "Unknown path returns hard HTTP 404"
else
  emit A P0 live.404 hard-404 fail "Unknown path $URL$RANDOM_PATH returned $NOTFOUND_STATUS (expected 404; soft-200 = SEO penalty)" "$URL" "Configure 404 page to return status 404 not 200"
fi

# D.live security headers (basic curl -I)
HEADERS=$(curl "${CURL_AUTH[@]}" -sI --max-time 10 "$URL/")

check_header() {
  local hdr="$1" required="$2" pri="$3"
  local val=$(echo "$HEADERS" | grep -i "^${hdr}:" | sed -E "s/^[^:]+:\s*//" | tr -d '\r')
  if [ -n "$val" ]; then
    emit D "$pri" live.sec.$hdr sec-header-$hdr pass "$hdr present: $val"
  else
    if [ "$required" = "true" ]; then
      emit D "$pri" live.sec.$hdr sec-header-$hdr fail "$hdr missing" "$URL" "Configure host (Render/Vercel/etc.) to emit $hdr"
    else
      emit D "$pri" live.sec.$hdr sec-header-$hdr fail "$hdr missing (recommended)" "$URL" "Configure host to emit $hdr"
    fi
  fi
}

check_header "strict-transport-security" true P0
check_header "x-content-type-options" true P0
check_header "referrer-policy" true P0
check_header "permissions-policy" false P1

# CSP special-case: valid CSP can be delivered as a HEADER or as a
# <meta http-equiv="content-security-policy">. SvelteKit's kit.csp on
# adapter-static (prerendered) emits the meta-tag form (frame-ancestors and a
# few other directives are stripped — see preflight references/csp-recipes.md
# Recipe S). A plain check_header would report "csp missing" for a correct
# meta-tag CSP, a false positive. Check both.
CSP_HDR_LINE=$(echo "$HEADERS" | grep -i '^content-security-policy:' | head -1)
CSP_META_TAG=$(printf '%s' "$ROOT_HTML" | grep -oiE '<meta[^>]*http-equiv=["'\'']?content-security-policy["'\'']?[^>]*>' | head -1)
if [ -n "$CSP_HDR_LINE" ]; then
  CSP_HDR_VAL=$(echo "$CSP_HDR_LINE" | sed -E "s/^[^:]+:[[:space:]]*//" | tr -d '\r')
  emit D P1 live.sec.content-security-policy sec-header-content-security-policy pass "content-security-policy header present: ${CSP_HDR_VAL:0:100}…"
elif [ -n "$CSP_META_TAG" ]; then
  emit D P1 live.sec.content-security-policy sec-header-content-security-policy pass "content-security-policy delivered via <meta http-equiv> (SvelteKit adapter-static convention; kit.csp mode:hash). Note: frame-ancestors is ignored from <meta> per W3C — set via _headers / worker if clickjacking matters."
else
  emit D P1 live.sec.content-security-policy sec-header-content-security-policy fail "content-security-policy missing (no header, no <meta http-equiv>) (recommended)" "$URL" "Configure host to emit CSP, or for SvelteKit use kit.csp in svelte.config.js — see preflight references/csp-recipes.md Recipe S"
fi

# A.live CSP-vs-inline-script heuristic (curl-only early warning for the
# hydration-block class). If script-src is restrictive (has 'self' but NO
# 'unsafe-inline' / sha256- / nonce-) yet the served HTML contains an inline
# <script> without a src attribute, that inline script is almost certainly
# blocked → likely breaks framework hydration. This is the Tier 1 (no-browser)
# canary; preflight-hydration.ts (Tier 2) is the authoritative confirmation.
# See references/csp-recipes.md Recipe S.
CSP_VAL=$(echo "$HEADERS" | grep -i '^content-security-policy:' | sed -E 's/^[^:]+:\s*//' | tr -d '\r')
if [ -n "$CSP_VAL" ]; then
  SCRIPT_SRC=$(echo "$CSP_VAL" | tr ';' '\n' | grep -iE '^\s*script-src' || echo "")
  # Restrictive = has 'self', lacks unsafe-inline, lacks any hash/nonce.
  if echo "$SCRIPT_SRC" | grep -qi "'self'" \
    && ! echo "$SCRIPT_SRC" | grep -qi "unsafe-inline" \
    && ! echo "$SCRIPT_SRC" | grep -qiE "sha(256|384|512)-|nonce-"; then
    # Does the served HTML contain an inline <script> (no src=)?
    INLINE_SCRIPT=$(printf '%s' "$ROOT_HTML" | grep -oiE '<script(\s[^>]*)?>' | grep -viE 'src=' | head -1 || echo "")
    if [ -n "$INLINE_SCRIPT" ]; then
      emit A P0 live.csp.hydration csp-inline-script-block fail "CSP script-src is restrictive (no unsafe-inline / hash / nonce) but the HTML has an inline <script> — it is blocked, which typically breaks hydration (page renders SSR but is non-interactive)" "$URL" "For SvelteKit use kit.csp (mode:hash) so the bootstrap is hashed — see references/csp-recipes.md Recipe S. Confirm with: /preflight --full (hydration check)"
    fi
  fi
fi
