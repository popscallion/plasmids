#!/usr/bin/env bash
# Tests: the skill's own files are present and agree with each other. No agents are run, nothing is written.
# Usage: bash tests/run.sh   (prints "N passed, M failed"; exits non-zero on any failure)
set -u
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
pass=0; fail=0
ok() { pass=$((pass+1)); echo "  ok   $1"; }
no() { fail=$((fail+1)); echo "  FAIL $1"; }
S="$root/SKILL.md"; P="$root/references/reviewer-priors.md"; F="$root/references/failure-classes.md"; A="$root/agents/referent-auditor.md"
for f in "$S" "$P" "$F" "$A" "$root/design.md"; do
    if [ -f "$f" ]; then ok "present: ${f#"$root"/}"; else no "missing: ${f#"$root"/}"; fi
done
if head -5 "$S" | grep -qx 'name: document-council'; then ok "SKILL.md names the skill"; else no "SKILL.md frontmatter name"; fi
if head -4 "$A" | grep -qx 'name: referent-auditor'; then ok "the bundled agent names itself referent-auditor"; else no "agent frontmatter name"; fi
# Every references/ or agents/ path SKILL.md names exists.
missing=""
while IFS= read -r p; do
    [ -f "$root/$p" ] || missing="$missing $p"
done < <(grep -oE '(references|agents)/[A-Za-z0-9._-]+\.md' "$S" | sort -u)
if [ -z "$missing" ]; then ok "every file SKILL.md names exists"; else no "named but missing:$missing"; fi
# Every prior the catalog defines carries a role line, and the core priors are there.
for prior in coverage-auditor stakeholder-skeptic micro-consistency macro-architecture cold-first-reader referent-auditor cohesion-architect prose-craft voice-fidelity; do
    if grep -qE "^### $prior( |\$)" "$P"; then ok "prior defined: $prior"; else no "prior missing: $prior"; fi
done
# Every failure class (after the template) has detect_keywords and a validation line.
bad=$(awk '/^### /{ if (n && !(k && v)) print n; n=$2; k=0; v=0; next } /^- detect_keywords:/{k=1} /^- validation:/{v=1} END{ if (n && !(k && v)) print n }' "$F" | grep -v '^<class-id>$')
classes=$(grep -c '^### ' "$F")
if [ -z "$bad" ] && [ "$classes" -ge 6 ]; then ok "all $((classes-1)) failure classes carry detect_keywords and validation"; else no "failure classes incomplete: ${bad:-fewer than 6 classes}"; fi
# The closing blocks the skill promises are described.
for h in '## 8. Actionable findings' '## Summary' '## Follow-ups'; do
    if grep -qF "$h" "$S"; then ok "SKILL.md describes: $h"; else no "SKILL.md lacks: $h"; fi
done
echo "$pass passed, $fail failed"; [ "$fail" = 0 ]
