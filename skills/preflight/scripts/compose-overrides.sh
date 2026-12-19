#!/usr/bin/env bash
# compose-overrides.sh — reads .claude/preflight.local.yml, validates it, prints the resolved config.
# Output: the resolved config as JSON on stdout, and nothing else; warnings and errors go to stderr.
# No other script reads this output by itself: the agent running /preflight reads it and applies
# `skip` and `thresholds` when it composes the report, and preflight-lighthouse.ts takes it with
# --thresholds=<file>. The keys `extend` and `precommit` are not implemented; if present they are
# reported on stderr and dropped.
# Exit codes: 0=ok, 1=malformed yml, 2=invalid schema (a skip rule without a reason),
#             3=ok but at least one skip rule has expired (the JSON is still printed in full)

set -u
LOCAL_YML="${1:-.claude/preflight.local.yml}"

# Defaults (always applied; overridden by yml if present), in a file of this run's own, so two runs never share one.
DEFAULTS="$(mktemp "${TMPDIR:-/tmp}/preflight-defaults.XXXXXX")" || exit 1
trap 'rm -f "$DEFAULTS"' EXIT
cat <<'EOF' > "$DEFAULTS"
{
  "profile": "production",
  "thresholds": {
    "lighthouse": {
      "performance": 0.90,
      "accessibility": 0.95,
      "seo": 0.95,
      "best-practices": 0.95
    },
    "bundle": {
      "main-js-kb": 200
    }
  },
  "skip": []
}
EOF

if [ ! -f "$LOCAL_YML" ]; then
  cat "$DEFAULTS"
  exit 0
fi

# Convert YAML to JSON with Bun's built-in parser (Bun.YAML). An earlier js-yaml import broke when bun
# auto-installed js-yaml 5, which has no default export. Only stdout is captured, so a warning printed
# to stderr can never end up inside the JSON.
RESOLVED_JSON=$(PREFLIGHT_DEFAULTS="$DEFAULTS" PREFLIGHT_LOCAL_YML="$LOCAL_YML" bun -e "
  import { readFileSync } from 'fs';
  const defaults = JSON.parse(readFileSync(process.env.PREFLIGHT_DEFAULTS, 'utf-8'));
  const local = Bun.YAML.parse(readFileSync(process.env.PREFLIGHT_LOCAL_YML, 'utf-8')) || {};

  // Deep merge: local overrides defaults
  function merge(d, l) {
    if (typeof d !== 'object' || d === null) return l ?? d;
    if (typeof l !== 'object' || l === null) return l ?? d;
    if (Array.isArray(d) || Array.isArray(l)) return l ?? d;
    const out = { ...d };
    for (const k of Object.keys(l)) out[k] = merge(d[k], l[k]);
    return out;
  }
  const resolved = merge(defaults, local);

  // Keys that were once documented but are not implemented: say so, and drop them.
  for (const k of ['extend', 'precommit']) {
    if (k in resolved) {
      console.error('WARN: ' + k + ' is not implemented by /preflight; ignored');
      delete resolved[k];
    }
  }

  // Validate skip rules
  let expired = 0;
  for (const s of (resolved.skip || [])) {
    if (!s.reason) {
      console.error('PROTOCOL VIOLATION: skip rule missing reason:', JSON.stringify(s));
      process.exit(2);
    }
    if (s.expires) {
      const today = new Date().toISOString().slice(0, 10);
      if (String(s.expires) < today) {
        console.error('WARN: skip rule expired:', s.rule, 'expires=' + s.expires);
        expired++;
      }
    }
  }

  console.log(JSON.stringify(resolved, null, 2));
  process.exit(expired > 0 ? 3 : 0);
")

EXIT=$?
if [ $EXIT -ne 0 ] && [ $EXIT -ne 3 ]; then
  echo "✗ COMPOSE-OVERRIDES FAILED — $LOCAL_YML malformed or invalid" >&2
  exit $EXIT
fi

printf '%s\n' "$RESOLVED_JSON"
exit $EXIT
