#!/usr/bin/env bash
# preflight-security.sh — Tier 2 security header verification.
# Beyond preflight-live.sh's basic check, asserts CSP directive minimums.
#
# Usage: bash preflight-security.sh <url>

set -u
URL="${1:-}"
if [ -z "$URL" ]; then
  echo "✗ preflight-security.sh requires <url>" >&2
  exit 1
fi
URL="${URL%/}"

emit() {
  local domain="$1" priority="$2" id="$3" check="$4" status="$5" detail="$6" file="${7:-$URL}" fix="${8:-}"
  printf '{"domain":"%s","priority":"%s","id":"%s","check":"%s","status":"%s","detail":%s,"file":"%s","fix":%s}\n' \
    "$domain" "$priority" "$id" "$check" "$status" \
    "$(printf '%s' "$detail" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || echo "\"$detail\"")" \
    "$file" \
    "$(printf '%s' "$fix" | bun -e 'console.log(JSON.stringify(await Bun.stdin.text()))' 2>/dev/null || echo "\"$fix\"")"
}

HEADERS=$(curl -sI --max-time 10 "$URL/")

# D.sec.hsts — Strict-Transport-Security with max-age >= 1yr
HSTS=$(echo "$HEADERS" | grep -i '^strict-transport-security:' | sed -E 's/^[^:]+:\s*//' | tr -d '\r')
if [ -z "$HSTS" ]; then
  emit D P0 D.sec.hsts hsts-present fail "No Strict-Transport-Security header" "$URL" "Configure HSTS: max-age=63072000; includeSubDomains; preload"
else
  # Extract max-age value
  MAX_AGE=$(echo "$HSTS" | grep -oE 'max-age=[0-9]+' | head -1 | cut -d= -f2)
  if [ -z "$MAX_AGE" ] || [ "$MAX_AGE" -lt 31536000 ]; then
    emit D P0 D.sec.hsts.maxage hsts-maxage fail "HSTS present but max-age=$MAX_AGE (need >= 31536000 = 1yr; OWASP recommends 63072000 = 2yr)" "$URL" "Bump max-age to 63072000"
  else
    emit D P0 D.sec.hsts.maxage hsts-maxage pass "HSTS max-age=$MAX_AGE ($(($MAX_AGE / 31536000))yr)"
  fi
  if echo "$HSTS" | grep -q 'includeSubDomains'; then
    emit D P1 D.sec.hsts.subdomains hsts-subdomains pass "HSTS includeSubDomains present"
  else
    emit D P1 D.sec.hsts.subdomains hsts-subdomains fail "HSTS missing includeSubDomains" "$URL" "Add includeSubDomains to HSTS"
  fi
  if echo "$HSTS" | grep -q 'preload'; then
    emit D P2 D.sec.hsts.preload hsts-preload pass "HSTS preload directive present (verify also submitted at hstspreload.org)"
  fi
fi

# D.sec.csp — Content-Security-Policy with minimum directives
CSP=$(echo "$HEADERS" | grep -i '^content-security-policy:' | sed -E 's/^[^:]+:\s*//' | tr -d '\r')
if [ -z "$CSP" ]; then
  emit D P1 D.sec.csp csp-present fail "No Content-Security-Policy header" "$URL" "Add CSP. See references/csp-recipes.md for templates per site type"
else
  for directive in 'frame-ancestors' 'form-action' 'base-uri' 'object-src'; do
    if echo "$CSP" | grep -q "$directive"; then
      emit D P0 D.sec.csp.$directive "csp-$directive" pass "CSP has $directive directive"
    else
      emit D P0 D.sec.csp.$directive "csp-$directive" fail "CSP lacks $directive directive" "$URL" "Add '$directive ...' to CSP (see references/csp-recipes.md)"
    fi
  done

  # Warn on 'unsafe-eval'
  if echo "$CSP" | grep -q "'unsafe-eval'"; then
    emit D P1 D.sec.csp.unsafe-eval csp-unsafe-eval fail "CSP allows 'unsafe-eval' — security risk" "$URL" "Remove 'unsafe-eval'; use 'wasm-unsafe-eval' if WebGL needs it"
  fi
fi

# D.sec.xcontent — X-Content-Type-Options
if echo "$HEADERS" | grep -qi '^x-content-type-options:.*nosniff'; then
  emit D P0 D.sec.xcontent xcontent-nosniff pass "X-Content-Type-Options: nosniff"
else
  emit D P0 D.sec.xcontent xcontent-nosniff fail "X-Content-Type-Options missing or not nosniff" "$URL" "Add X-Content-Type-Options: nosniff"
fi

# D.sec.referrer — Referrer-Policy
REFERRER=$(echo "$HEADERS" | grep -i '^referrer-policy:' | sed -E 's/^[^:]+:\s*//' | tr -d '\r')
if [ -z "$REFERRER" ]; then
  emit D P0 D.sec.referrer referrer-policy fail "Referrer-Policy missing" "$URL" "Add Referrer-Policy: strict-origin-when-cross-origin"
else
  emit D P0 D.sec.referrer referrer-policy pass "Referrer-Policy: $REFERRER"
fi

# D.sec.permissions — Permissions-Policy
PERMS=$(echo "$HEADERS" | grep -i '^permissions-policy:' | sed -E 's/^[^:]+:\s*//' | tr -d '\r')
if [ -z "$PERMS" ]; then
  emit D P1 D.sec.permissions permissions-policy fail "Permissions-Policy missing" "$URL" "Add Permissions-Policy denying unused features (camera, microphone, geolocation, interest-cohort)"
else
  emit D P1 D.sec.permissions permissions-policy pass "Permissions-Policy: ${PERMS:0:120}"
fi
