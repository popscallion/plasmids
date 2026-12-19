#!/usr/bin/env bash
# Tests for context-fill.py against fixture transcripts. Writes only to a temporary folder; no network.
# Usage: bash tests/run.sh   (prints "N passed, 0 failed"; exits non-zero on any failure)
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
G="$here/../scripts/context-fill.py"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
check() { # name expected_rc expected_output_substring cmd...
  local name="$1" rc_want="$2" want="$3"; shift 3
  local out rc; out="$("$@" 2>&1)"; rc=$?
  if [ "$rc" = "$rc_want" ] && [[ "$out" == *"$want"* ]]; then pass=$((pass+1)); echo "  ok   $name"
  else fail=$((fail+1)); echo "  FAIL $name (rc=$rc, wanted $rc_want and '$want'): ${out:0:160}"; fi
}
usage() { # tokens -> one assistant record
  printf '{"type":"assistant","timestamp":"t","message":{"model":"m","usage":{"input_tokens":%s,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}\n' "$1"
}
T1="$W/t1.jsonl"; usage 1000 > "$T1"; usage 50000 >> "$T1"
check "reads the latest usage block" 0 "50,000 / 200,000 tok (25.0%)" env -u CLAUDE_CODE_SESSION_ID CONTEXT_GAUGE_TRANSCRIPT="$T1" python3 -I "$G"
check "--pct" 0 "25.0" env CONTEXT_GAUGE_TRANSCRIPT="$T1" python3 -I "$G" --pct
check "--over below threshold exits 1" 1 "" env CONTEXT_GAUGE_TRANSCRIPT="$T1" python3 -I "$G" --over 30 --quiet
check "--over at threshold exits 0" 0 "" env CONTEXT_GAUGE_TRANSCRIPT="$T1" python3 -I "$G" --over 25 --quiet
check "--window overrides" 0 "(50.0%)" env CONTEXT_GAUGE_TRANSCRIPT="$T1" python3 -I "$G" --window 100000
check "env window overrides" 0 "(10.0%)" env CONTEXT_GAUGE_TRANSCRIPT="$T1" CONTEXT_GAUGE_WINDOW=500000 python3 -I "$G"
T2="$W/t2.jsonl"; usage 300000 > "$T2"
check "over 200k means the 1M window" 0 "300,000 / 1,000,000" env CONTEXT_GAUGE_TRANSCRIPT="$T2" python3 -I "$G"
T3="$W/t3.jsonl"; usage 180000 > "$T3"; printf '{"type":"user","isCompactSummary":true,"message":{"content":"x"}}\n' >> "$T3"
check "just after a compaction: fresh, never over" 1 "" env CONTEXT_GAUGE_TRANSCRIPT="$T3" python3 -I "$G" --over 10 --quiet
check "just after a compaction: says so" 0 "just compacted" env CONTEXT_GAUGE_TRANSCRIPT="$T3" python3 -I "$G"
T4="$W/t4.jsonl"; printf '{"type":"user","message":{"content":"isCompactSummary is a field name"}}\n' > "$T4"; usage 2000 >> "$T4"
check "the string in content is not a compaction" 0 "2,000 / 200,000" env CONTEXT_GAUGE_TRANSCRIPT="$T4" python3 -I "$G"
T5="$W/t5.jsonl"; printf '{"type":"user","message":{"content":"hi"}}\n' > "$T5"
check "no usage block yet exits 4" 4 "no usage block" env CONTEXT_GAUGE_TRANSCRIPT="$T5" python3 -I "$G"
# Discovery by session id under CLAUDE_CONFIG_DIR (a second account keeps its sessions there).
mkdir -p "$W/cfg/projects/-some-project"; usage 7000 > "$W/cfg/projects/-some-project/abc123.jsonl"
check "finds the session under CLAUDE_CONFIG_DIR" 0 "7,000 / 200,000" env -u CONTEXT_GAUGE_TRANSCRIPT CLAUDE_CONFIG_DIR="$W/cfg" CLAUDE_CODE_SESSION_ID=abc123 python3 -I "$G"
check "no transcript anywhere exits 3" 3 "no session transcript" env -u CONTEXT_GAUGE_TRANSCRIPT CLAUDE_CONFIG_DIR="$W/empty" HOME="$W/nohome" CLAUDE_CODE_SESSION_ID=zzz python3 -I "$G"
echo "$pass passed, $fail failed"; [ "$fail" = 0 ]
