#!/usr/bin/env bash
# Tests for the dispatcher and the post-check, against a stand-in `codex` (no network; writes only to a temp folder).
# Usage: bash tests/run.sh   (prints "N passed, 0 failed"; exits non-zero on any failure)
set -u
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
S="$here/../scripts"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
pass=0; fail=0
check() { # name expected_rc expected_substring cmd...
  local name="$1" rc_want="$2" want="$3"; shift 3
  local out rc; out="$("$@" 2>&1)"; rc=$?
  if [ "$rc" = "$rc_want" ] && [[ "$out" == *"$want"* ]]; then pass=$((pass+1)); echo "  ok   $name"
  else fail=$((fail+1)); echo "  FAIL $name (rc=$rc, wanted $rc_want and '$want'): ${out:0:200}"; fi
}
for t in jq timeout; do command -v "$t" >/dev/null || { echo "  SKIP: $t not installed"; echo "0 passed, 1 failed"; exit 1; }; done
mkdir -p "$W/bin" "$W/safe"
cat > "$W/bin/codex" <<'STUB'
#!/usr/bin/env bash
cat >/dev/null
# Record the working folder the adapter passes with -C, when asked to.
prev=""; for a in "$@"; do [ "$prev" = "-C" ] && [ -n "${STUB_CWD_LOG:-}" ] && printf '%s\n' "$a" > "$STUB_CWD_LOG"; prev="$a"; done
printf '%s\n' '{"type":"error","message":"deprecated config"}' \
  '{"type":"item.completed","item":{"type":"agent_message","text":"{\"colors\":[\"red\",\"blue\"]}"}}' \
  '{"type":"turn.completed","usage":{"input_tokens":120,"cached_input_tokens":0,"output_tokens":9}}'
STUB
chmod +x "$W/bin/codex"
P="$W/bin:$PATH"
check "no task is refused" 1 "no task description" env PATH="$P" bash "$S/invoke.sh" --cwd "$W/safe"
check "a secret-like task is refused" 1 "likely secret" env PATH="$P" bash "$S/invoke.sh" --cwd "$W/safe" -- "use key AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
mkdir -p "$W/leaky"; touch "$W/leaky/.env"
check "a long file path is not taken for a key" 0 "red" env PATH="$P" DELEGATE_NO_RECEIPT=1 bash "$S/invoke.sh" --cwd "$W/safe" --timeout 30 -- "list two colors used in /home/someone/projects/website/src/components/header"
check "a folder holding secrets is refused" 1 "secret marker" env PATH="$P" bash "$S/invoke.sh" --cwd "$W/leaky" -- "list colors"
check "a run returns the agent's message" 0 '{"colors":["red","blue"]}' env PATH="$P" XDG_STATE_HOME="$W/state" bash "$S/invoke.sh" --cwd "$W/safe" --timeout 30 -- "list two colors"
n=$(ls "$W/state/delegate/receipts/"*.json 2>/dev/null | wc -l | tr -d ' ')
if [ "$n" = 1 ] && grep -q '"vendor":"codex"' "$W/state/delegate/receipts/"*.json; then pass=$((pass+1)); echo "  ok   the receipt lands in the state folder"; else fail=$((fail+1)); echo "  FAIL receipt in state folder (found $n)"; fi
check "DELEGATE_RECEIPTS_DIR wins" 0 "receipt written: $W/rcpt" env PATH="$P" DELEGATE_RECEIPTS_DIR="$W/rcpt" bash "$S/invoke.sh" --cwd "$W/safe" --timeout 30 -- "list two colors"
check "DELEGATE_NO_RECEIPT writes none" 0 "red" env PATH="$P" DELEGATE_NO_RECEIPT=1 XDG_STATE_HOME="$W/state2" bash "$S/invoke.sh" --cwd "$W/safe" --timeout 30 -- "list two colors"
mkdir -p "$W/tmp"
# Old versions wrote captures straight into /tmp whatever TMPDIR said; count what appears there too.
n_tmp() { find /tmp/ -maxdepth 1 \( -name 'codex-*' -o -name 'delegate-*' \) 2>/dev/null | wc -l | tr -d ' '; }
before="$(n_tmp)"
out="$(env PATH="$P" TMPDIR="$W/tmp" STUB_CWD_LOG="$W/cwd.log" DELEGATE_NO_RECEIPT=1 bash "$S/invoke.sh" --timeout 30 -- "list two colors" 2>&1)"; rc=$?
seen="$(cat "$W/cwd.log" 2>/dev/null)"
if [ "$rc" = 0 ] && [[ "$seen" == "$W/tmp/delegate-cwd."* ]]; then pass=$((pass+1)); echo "  ok   no --cwd: the agent gets a fresh empty folder"; else fail=$((fail+1)); echo "  FAIL default folder (rc=$rc): '$seen'"; fi
left="$(find "$W/tmp" -mindepth 1 | head -3)"; after="$(n_tmp)"
if [ -z "$left" ] && [ "$after" -le "$before" ]; then pass=$((pass+1)); echo "  ok   nothing is left in the temporary folder after a run"; else fail=$((fail+1)); echo "  FAIL left behind: ${left:-nothing in TMPDIR}; /tmp went from $before to $after"; fi
if [ ! -e "$W/state2/delegate" ]; then pass=$((pass+1)); echo "  ok   no receipt folder when receipts are off"; else fail=$((fail+1)); echo "  FAIL receipts written despite DELEGATE_NO_RECEIPT"; fi
printf '%s' "I cannot help with that." > "$W/refusal.txt"
check "the post-check catches a refusal" 1 "refusal" bash "$S/post-check.sh" "$W/refusal.txt"
printf '%s' '{"colors":["red"]}' > "$W/ok.json"
printf '%s' '{"type":"object","required":["colors"],"properties":{"colors":{"type":"array"}}}' > "$W/schema.json"
check "the post-check passes valid output" 0 "" bash "$S/post-check.sh" "$W/ok.json" "$W/schema.json"
printf '%s' 'red, blue' > "$W/prose.txt"
check "the post-check fails prose where a schema wants JSON" 1 "" bash "$S/post-check.sh" "$W/prose.txt" "$W/schema.json"
# A stand-in jsonschema module, so the post-check's Python branch runs whether or not the real one is installed.
mkdir -p "$W/py/jsonschema"
cat > "$W/py/jsonschema/__init__.py" <<'PY'
class ValidationError(Exception):
    def __init__(self, message): super().__init__(message); self.message = message
def validate(data, schema):
    for k in schema.get("required", []):
        if k not in data: raise ValidationError("'%s' is a required property" % k)
PY
check "with jsonschema: valid output passes" 0 "POST-CHECK PASS" env PYTHONPATH="$W/py" bash "$S/post-check.sh" "$W/ok.json" "$W/schema.json"
printf '%s' '{"shades":["red"]}' > "$W/missing.json"
check "with jsonschema: a missing required field fails" 1 "required property" env PYTHONPATH="$W/py" bash "$S/post-check.sh" "$W/missing.json" "$W/schema.json"
# A failing and a hanging stand-in codex: the exit code and the receipt must say so.
mkdir -p "$W/binfail" "$W/binslow"
printf '#!/usr/bin/env bash\ncat >/dev/null\necho "boom" >&2\nexit 7\n' > "$W/binfail/codex"
printf '#!/usr/bin/env bash\ncat >/dev/null\nsleep 5\n' > "$W/binslow/codex"
chmod +x "$W/binfail/codex" "$W/binslow/codex"
check "a failing agent exits 4 and names a nonzero code" 4 "adapter exit 4" env PATH="$W/binfail:$PATH" DELEGATE_RECEIPTS_DIR="$W/rfail" bash "$S/invoke.sh" --cwd "$W/safe" --timeout 30 -- "list two colors"
if grep -q '"success_outcome": *"ERROR"' "$W/rfail"/*.json 2>/dev/null; then pass=$((pass+1)); echo "  ok   a failed run's receipt says ERROR"; else fail=$((fail+1)); echo "  FAIL receipt: $(cat "$W/rfail"/*.json 2>/dev/null | head -c 200)"; fi
check "a hung agent times out with exit 3" 3 "TIMEOUT" env PATH="$W/binslow:$PATH" DELEGATE_NO_RECEIPT=1 bash "$S/invoke.sh" --cwd "$W/safe" --timeout 1 -- "list two colors"
check "a --schema that does not exist is refused" 1 "schema" env PATH="$P" DELEGATE_NO_RECEIPT=1 bash "$S/invoke.sh" --cwd "$W/safe" --schema "$W/nope.json" --timeout 30 -- "list two colors"
echo "$pass passed, $fail failed"; [ "$fail" = 0 ]
