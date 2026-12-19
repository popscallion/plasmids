#!/usr/bin/env bash
# report.sh — composes findings from preflight-*.sh into structured markdown.
#
# Usage: cat findings.jsonl | bash report.sh [--mode local|live|full|launch] [--site <name>]
# Output: markdown report to stdout.

set -u
MODE="local"
SITE=""
PROFILE=""   # production | staging | preview. Empty = auto-detect.
while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) MODE="$2"; shift 2 ;;
    --site) SITE="$2"; shift 2 ;;
    --profile) PROFILE="$2"; shift 2 ;;
    *) shift ;;
  esac
done

[ -z "$SITE" ] && SITE="$(basename "$(pwd)")"
COMMIT_SHA="$(git rev-parse --short HEAD 2>/dev/null || echo 'no-git')"

# Auto-detect profile if not explicitly set.
# Heuristic: a BASIC_AUTH / preview-gate reference in the framework's middleware
# file(s) signals a preview-gated deployment. The candidate files come from the
# framework profile (`previewGateFiles`; SvelteKit default: src/hooks.server.{ts,js}),
# resolved via detect-stack.sh. If found, default to preview unless --profile overrides.
if [ -z "$PROFILE" ]; then
  PF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  GATE_FILES="src/hooks.server.ts src/hooks.server.js"
  _FW="$(bash "$PF_DIR/detect-stack.sh" "$(pwd)" 2>/dev/null | bun -e 'try{process.stdout.write(JSON.parse(await Bun.stdin.text()).framework||"")}catch{}' 2>/dev/null || true)"
  if [ -n "$_FW" ] && [ -f "$PF_DIR/../references/stack-profiles.yml" ]; then
    _GF="$(FW="$_FW" PROF="$PF_DIR/../references/stack-profiles.yml" bun -e '
      const y = Bun.YAML.parse(await Bun.file(process.env.PROF).text());
      const p = (y.frameworks || {})[process.env.FW] || {};
      if (Array.isArray(p.previewGateFiles)) process.stdout.write(p.previewGateFiles.join(" "));
    ' 2>/dev/null || true)"
    [ -n "$_GF" ] && GATE_FILES="$_GF"
  fi
  for f in $GATE_FILES; do
    if [ -f "$f" ] && grep -qE 'BASIC_AUTH_USER|BASIC_AUTH_PASS|env\.PREVIEW' "$f" 2>/dev/null; then
      PROFILE="preview"
      break
    fi
  done
  # Fallback: production
  [ -z "$PROFILE" ] && PROFILE="production"
fi

# Read all findings from stdin
FINDINGS=$(cat)

if [ -z "$FINDINGS" ]; then
  echo "# Preflight Report — $SITE @ $COMMIT_SHA"
  echo
  echo "**Mode:** $MODE"
  echo "**Verdict:** NO-FINDINGS — no checks ran"
  exit 0
fi

# Count by priority + status
count() {
  echo "$FINDINGS" | bun -e "
    const lines = (await Bun.stdin.text()).split('\n').filter(l => l.trim());
    let count = 0;
    for (const l of lines) {
      try {
        const j = JSON.parse(l);
        if (j.priority === '$1' && j.status === '$2') count++;
      } catch {}
    }
    console.log(count);
  "
}

# Side-channel file for the next-tier list below: a private temp file per run,
# removed on exit, so two runs never collide.
NEXT_TIER_FILE="$(mktemp "${TMPDIR:-/tmp}/preflight-next-tier.XXXXXX")" || exit 1
trap 'rm -f "$NEXT_TIER_FILE"' EXIT

# Reclassify derived-from-fix sub-findings as next-tier improvements.
# Rule: a finding with id matching `<parent>.<suffix>` (e.g., A.P1.6.mask under
# A.P1.6) where the parent id has status=pass somewhere in the findings, AND
# the sub has status=fail, gets moved out of the fail bucket into a separate
# "next-tier improvements" surface. Avoids spurious fails when an auto-fix
# created the parent file but the file wasn't given full coverage.
RECLASSIFIED=$(echo "$FINDINGS" | NEXT_TIER_FILE="$NEXT_TIER_FILE" bun -e "
  const lines = (await Bun.stdin.text()).split('\n').filter(l => l.trim());
  const all = [];
  for (const l of lines) { try { all.push(JSON.parse(l)); } catch {} }
  // Build parent-id → status map. Parent is everything before the LAST dot
  // if the suffix-after-last-dot is non-numeric (so A.P1.6 != A.P0.10).
  const parentStatus = new Map();
  for (const f of all) {
    if (!f.id) continue;
    const parts = f.id.split('.');
    if (parts.length >= 3) {
      // Treat A.P1.6 (3 parts ending in digit) as a parent; A.P1.6.mask (4 parts) as sub.
      const last = parts[parts.length - 1];
      if (/^[0-9]+\$/.test(last)) parentStatus.set(f.id, f.status);
    }
  }
  const next_tier = [];
  const filtered = [];
  for (const f of all) {
    if (!f.id || f.status !== 'fail') { filtered.push(f); continue; }
    const parts = f.id.split('.');
    if (parts.length >= 4) {
      const parent = parts.slice(0, 3).join('.');
      const last = parts[parts.length - 1];
      // Sub-check IS such if the parent's id-form-3-parts exists AND its status is pass.
      if (!/^[0-9]+\$/.test(last) && parentStatus.get(parent) === 'pass') {
        next_tier.push(f);
        continue;
      }
    }
    filtered.push(f);
  }
  // Re-emit as JSON lines for downstream consumers.
  for (const f of filtered) console.log(JSON.stringify(f));
  // Side-channel: serialize next_tier list to a temp file for the report block.
  await Bun.write(process.env.NEXT_TIER_FILE, JSON.stringify(next_tier));
")
# Replace FINDINGS with the reclassified set for all subsequent counts/renders.
FINDINGS="$RECLASSIFIED"

P0_FAIL=$(count P0 fail)
P0_PASS=$(count P0 pass)
P1_FAIL=$(count P1 fail)
P1_PASS=$(count P1 pass)
P2_FAIL=$(count P2 fail)
P2_PASS=$(count P2 pass)

# Verdict
if [ "$P0_FAIL" -gt 0 ]; then
  VERDICT="CRITICAL"
elif [ "$P1_FAIL" -gt 0 ]; then
  VERDICT="NEEDS-WORK"
else
  VERDICT="READY"
fi

# Profile-aware verdict softening.
# Preview/staging deployments are NOT in front of crawlers, so SEO P0s
# don't have user impact yet. Soften CRITICAL → NEEDS-WORK with annotation.
RAW_VERDICT="$VERDICT"
if [ "$PROFILE" != "production" ] && [ "$VERDICT" = "CRITICAL" ]; then
  VERDICT="NEEDS-WORK"
  VERDICT_NOTE=" (preview/staging — production-blocking findings present but not user-impacting; raw: $RAW_VERDICT)"
elif [ "$PROFILE" != "production" ]; then
  VERDICT_NOTE=" ($PROFILE)"
else
  VERDICT_NOTE=""
fi

cat <<EOF
# Preflight Report — $SITE @ $COMMIT_SHA

**Mode:** $MODE
**Profile:** $PROFILE
**Verdict:** $VERDICT$VERDICT_NOTE
**Counts:** P0 $P0_PASS pass / $P0_FAIL fail · P1 $P1_PASS pass / $P1_FAIL fail · P2 $P2_PASS pass / $P2_FAIL fail
**Generated:** $(date -u +%Y-%m-%dT%H:%M:%SZ)

EOF

# Render findings by priority
render_priority() {
  local PRI="$1"
  local fail_count=$(count "$PRI" fail)
  if [ "$fail_count" -eq 0 ]; then
    return
  fi

  echo "## $PRI Findings ($fail_count fail)"
  echo
  echo "| Domain | ID | Check | Detail | File | Fix hint |"
  echo "|---|---|---|---|---|---|"

  echo "$FINDINGS" | bun -e "
    const lines = (await Bun.stdin.text()).split('\n').filter(l => l.trim());
    for (const l of lines) {
      try {
        const j = JSON.parse(l);
        if (j.priority === '$PRI' && j.status === 'fail') {
          const esc = s => String(s ?? '').replace(/\|/g, '\\\\|').replace(/\n/g, ' ');
          console.log(\`| \${esc(j.domain)} | \${esc(j.id)} | \${esc(j.check)} | \${esc(j.detail)} | \${esc(j.file)} | \${esc(j.fix)} |\`);
        }
      } catch {}
    }
  "
  echo
}

render_priority P0
render_priority P1
render_priority P2

# Categorize "fix candidates" into trivial-text (mechanically applicable
# with neutral defaults) vs trivial-asset (needs content/design input).
# Both are surfaced, but the labels prevent agents from blindly applying
# placeholder OG images or favicon stubs.
CATEGORIZED=$(echo "$FINDINGS" | bun -e "
  const lines = (await Bun.stdin.text()).split('\n').filter(l => l.trim());
  const text_fixes = [];
  const asset_fixes = [];
  // Pattern hints for ASSET-class fixes (need design/content decisions).
  const assetCues = /\b(JPEG|PNG|jpg|png|image|1200x630|design|favicon\.ico|favicon\.svg|og\.|hero|illustration|photograph|brand-voice|copy)\b/i;
  // Pattern hints for TEXT-class fixes (mechanically applicable).
  const textCues = /^(Append|Add 'Sitemap|Add lang|Add <meta name='theme-color|Populate name|Add 'id' field|Add icon with .purpose|Add ['<])/;
  for (const l of lines) {
    try {
      const j = JSON.parse(l);
      if (j.status !== 'fail' || !j.fix) continue;
      if (assetCues.test(j.fix)) {
        asset_fixes.push(j);
      } else if (textCues.test(j.fix) || j.fix.length < 80) {
        text_fixes.push(j);
      }
    } catch {}
  }
  console.log(JSON.stringify({ text: text_fixes, asset: asset_fixes }));
")

TEXT_COUNT=$(echo "$CATEGORIZED" | bun -e "console.log((JSON.parse(await Bun.stdin.text()).text || []).length)")
ASSET_COUNT=$(echo "$CATEGORIZED" | bun -e "console.log((JSON.parse(await Bun.stdin.text()).asset || []).length)")

if [ "$TEXT_COUNT" -gt 0 ]; then
  cat <<EOF
## Fix candidates — mechanical text edits ($TEXT_COUNT)

Fixes whose hint reads as a mechanical text edit (judged from the hint's
wording, so check each one). Only the IDs that
\`preflight-fix-trivial.sh\` supports are applied by \`--fix-trivial\`, and
only after the user approves them; it skips any other ID. Its defaults
(the folder name as the manifest name, \`lang="en"\`) are neutral; review
the result against the site's own name and language.

EOF
  echo "$CATEGORIZED" | bun -e "
    const { text } = JSON.parse(await Bun.stdin.text());
    for (const j of text) {
      console.log(\`- **\${j.id}** \${j.fix}\`);
    }
  "
  echo
fi

if [ "$ASSET_COUNT" -gt 0 ]; then
  cat <<EOF
## Fix candidates — needs design or content input ($ASSET_COUNT)

These require a human or design pass; do NOT auto-apply. Examples:
OG image (1200×630 JPEG), favicon design, brand-voice copy. Listed
here so they are on the list before launch but are not in
the \`--fix-trivial\` set.

EOF
  echo "$CATEGORIZED" | bun -e "
    const { asset } = JSON.parse(await Bun.stdin.text());
    for (const j of asset) {
      console.log(\`- **\${j.id}** \${j.fix}\`);
    }
  "
  echo
fi

# Surface reclassified next-tier improvements (parent passed, sub failed).
if [ -s "$NEXT_TIER_FILE" ]; then
  NEXT_TIER_COUNT=$(NEXT_TIER_FILE="$NEXT_TIER_FILE" bun -e "console.log((JSON.parse(require('fs').readFileSync(process.env.NEXT_TIER_FILE,'utf8')) || []).length)" 2>/dev/null || echo 0)
  if [ "${NEXT_TIER_COUNT:-0}" -gt 0 ] 2>/dev/null; then
    cat <<EOF
## Next-tier improvements available ($NEXT_TIER_COUNT)

These are sub-checks of a parent that PASSED in this run — typically
surfacing after an auto-fix created the parent file. Not failures; the
file works as-is, but further refinement is available.

EOF
    NEXT_TIER_FILE="$NEXT_TIER_FILE" bun -e "
      const arr = JSON.parse(require('fs').readFileSync(process.env.NEXT_TIER_FILE,'utf8'));
      for (const j of arr) {
        console.log(\`- **\${j.id}** \${j.detail} — \${j.fix || ''}\`);
      }
    "
    echo
  fi
fi

# Manual launch checklist (always emitted)
cat <<'EOF'
## Manual launch checklist

These cannot be audited from the repo or via curl. Execute after deploy:

- [ ] **Google Search Console** — verify ownership; submit sitemap.xml; monitor Coverage report
- [ ] **Bing Webmaster Tools** — verify ownership; submit sitemap (drives DuckDuckGo, ChatGPT Search citations, Copilot)
- [ ] **HSTS preload list submission** — only after `max-age=63072000` (2yr) burn-in stable; hstspreload.org
- [ ] **Facebook Sharing Debugger** — visit `developers.facebook.com/tools/debug/?q=<url>` and "Scrape Again" after OG change
- [ ] **LinkedIn Post Inspector** — visit `linkedin.com/post-inspector/?url=<url>` after OG change
- [ ] **X / Twitter card** — X retired its Card Validator preview; paste the URL into a new post on x.com to see the card, then discard the draft
- [ ] **IndexNow ping** (optional; Bing/Yandex coverage) — POST to api.indexnow.org with key
- [ ] **DNS health** — verify SPF/DKIM/DMARC if site sends email; verify CAA records
- [ ] **404 page user-acceptance check** — render in browser; helpful nav back to home
- [ ] **Mobile real-device check** — actual iOS Safari + Android Chrome (not just DevTools emulation)

Run `/preflight --launch` (with a Chrome started with remote debugging) to automate the validator cache-refresh group via `mcp__chrome__*`.

EOF
