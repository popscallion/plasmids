#!/usr/bin/env bash

# One cleanup for every exit: the temporary files this run made, then the self-identifying trailer.
ADAPTER_STDERR=""; AUTO_CWD=""; CWD=""
cleanup() {
    if [[ -n "$ADAPTER_STDERR" ]]; then rm -f "$ADAPTER_STDERR"; fi
    if [[ -n "$AUTO_CWD" ]]; then rm -rf "$CWD"; fi
    printf "# emitted by: %s\n" "$(basename "$0")"
}
trap cleanup EXIT
# invoke.sh — vendor-agnostic dispatcher for /delegate skill
#
# Reads vendor YAML config, builds the vendor-specific invocation, wraps in
# timeout, captures stdout + stderr separately. Delegates to the per-vendor
# adapter for parsing.
#
# Codex only so far; Gemini is planned.
#
# Usage:
#   invoke.sh --vendor codex --schema <path> --cwd <dir> --timeout 300 \
#             --model <model> -- <task description>
#
# Exit codes:
#   0 — success; the agent's output on stdout, diagnostics and token use on stderr
#   1 — caller error (bad args, schema malformed, etc.)
#   2 — adapter error (CLI not found, vendor YAML missing)
#   3 — timeout (foreign agent didn't return in time)
#   4 — foreign agent error (refusal, schema validation failure, etc.)

set -uo pipefail

# ─── arg parsing ──────────────────────────────────────────────────────

VENDOR="codex"
SCHEMA=""
# CWD empty: a fresh, empty temporary folder is made for the run and removed afterward
TIMEOUT="300"
MODEL=""
TASK=""

while (( $# > 0 )); do
    case "$1" in
        --vendor)  VENDOR="$2"; shift 2 ;;
        --schema)  SCHEMA="$2"; shift 2 ;;
        --cwd)     CWD="$2";    shift 2 ;;
        --timeout) TIMEOUT="$2"; shift 2 ;;
        --model)   MODEL="$2";  shift 2 ;;
        --)        shift; TASK="$*"; break ;;
        *)
            echo "✗ unknown arg: $1" >&2
            exit 1
            ;;
    esac
done

if [[ -z "$TASK" ]]; then
    echo "✗ no task description (use '-- <task>' to separate)" >&2
    exit 1
fi

# ─── secret-leak preflight ────────────────────────────────────────────
# Both Codex and Gemini persist conversation logs regardless of --ephemeral.
# Refuse to invoke if the prompt looks like it contains secrets.

# File paths are taken out first, so a long path such as /home/me/projects/site/src/components is
# not mistaken for a key.
TASK_NO_PATHS=$(printf '%s' "$TASK" | sed -E 's#(^|[[:space:]])(~|\.{0,2})/[^[:space:]]*#\1#g')
if printf '%s' "$TASK_NO_PATHS" | grep -qE '[A-Za-z0-9+/_-]{40,}'; then
    echo "✗ task description contains a long alphanumeric token (likely secret)" >&2
    echo "  Both Codex and Gemini persist prompts to disk regardless of --ephemeral." >&2
    echo "  Restate the task without the literal secret; reference it indirectly." >&2
    exit 1
fi

# A --schema must be a readable JSON file: without it the agent's output is not enforced.
if [[ -n "$SCHEMA" ]]; then
    if [[ ! -r "$SCHEMA" ]]; then echo "✗ --schema file not found or unreadable: $SCHEMA" >&2; exit 1; fi
    if ! jq -e . "$SCHEMA" >/dev/null 2>&1; then echo "✗ --schema is not valid JSON: $SCHEMA" >&2; exit 1; fi
fi

# No --cwd: give the foreign agent a fresh empty folder, never a shared one such as the system tmp
# folder, where it could read other programs' files.
if [[ -z "$CWD" ]]; then
    CWD=$(mktemp -d "${TMPDIR:-/tmp}/delegate-cwd.XXXXXX") || exit 1
    AUTO_CWD=1
fi

# heuristic: refuse cwd containing secrets
if [[ -n "$CWD" && -d "$CWD" ]]; then
    for secret_marker in .env secrets.env .aws .gnupg .ssh credentials.json; do
        if [[ -e "$CWD/$secret_marker" ]]; then
            echo "✗ --cwd contains likely secret marker: $CWD/$secret_marker" >&2
            echo "  Refusing to give foreign agent read access to a directory with secrets." >&2
            exit 1
        fi
    done
fi

# ─── load vendor config ───────────────────────────────────────────────

DELEGATE_DIR="${BASH_SOURCE%/*}/.."
VENDOR_YAML="${DELEGATE_DIR}/vendors/${VENDOR}.yml"

if [[ ! -f "$VENDOR_YAML" ]]; then
    echo "✗ vendor YAML not found: $VENDOR_YAML" >&2
    echo "  Available vendors:" >&2
    /bin/ls "${DELEGATE_DIR}/vendors/" 2>/dev/null | grep '\.yml$' | sed 's/^/    /' >&2
    exit 2
fi

# Default model from YAML if caller didn't override.
# Minimal YAML reader: grep for top-level `default_model: <value>`.
if [[ -z "$MODEL" ]]; then
    MODEL=$(grep -E '^default_model:' "$VENDOR_YAML" | awk -F: '{print $2}' | tr -d ' "'"'")
fi

# Empty MODEL is acceptable — vendor CLIs have their own defaults that track
# "current frontier" via release cycle (auto-bump). The adapter conditionally
# includes `-m` only when MODEL is non-empty.

# ─── dispatch to vendor adapter ───────────────────────────────────────

ADAPTER="${DELEGATE_DIR}/scripts/${VENDOR}-adapter.sh"
if [[ ! -x "$ADAPTER" ]]; then
    echo "✗ adapter not found or not executable: $ADAPTER" >&2
    exit 2
fi

# Audit-trail receipt writer. Receipts at
# ${DELEGATE_RECEIPTS_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/delegate/receipts}/<task-id>.json
# One file per invocation; written after dispatch completes.
# Env-var escape: DELEGATE_NO_RECEIPT=1 to skip (tests, so they leave no receipts).
write_receipt() {
    local exit_code="$1" start_ts="$2" stderr_file="$3"
    local vendor="$4" model="$5" schema="$6"

    [[ "${DELEGATE_NO_RECEIPT:-0}" == "1" ]] && return 0

    local receipts_dir
    receipts_dir="${DELEGATE_RECEIPTS_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/delegate/receipts}"
    mkdir -p "$receipts_dir" 2>/dev/null || return 0

    local end_ts=$(date +%s)
    local duration_ms=$(( (end_ts - start_ts) * 1000 ))

    local outcome="PASS"
    if   (( exit_code == 124 )); then outcome="TIMEOUT"
    elif (( exit_code != 0   )); then outcome="ERROR"
    fi

    local schema_used="false"; [[ -n "$schema" ]] && schema_used="true"
    local task_class="${DELEGATE_TASK_CLASS:-}"

    local usage_json="null"
    if [[ -f "$stderr_file" ]]; then
        local raw_usage
        raw_usage=$(grep '^usage: ' "$stderr_file" 2>/dev/null | sed 's/^usage: //' | tail -1)
        if [[ -n "$raw_usage" && "$raw_usage" != "null" ]] && echo "$raw_usage" | jq -e . >/dev/null 2>&1; then
            usage_json="$raw_usage"
        fi
    fi

    local task_id="$(date +%Y%m%d-%H%M%S)-$$"
    local receipt
    receipt=$(jq -nc \
        --arg ts "$end_ts" --arg vendor "$vendor" --arg model "$model" \
        --arg schema_used "$schema_used" --arg outcome "$outcome" \
        --arg duration_ms "$duration_ms" --arg task_class "$task_class" \
        --argjson usage "$usage_json" \
        '{
            ts: ($ts|tonumber),
            vendor: $vendor,
            model: (if $model == "" then null else $model end),
            task_class: (if $task_class == "" then null else $task_class end),
            schema_used: ($schema_used == "true"),
            foreign_tokens: $usage,
            claude_verification_tokens_estimated: null,
            success_outcome: $outcome,
            duration_ms: ($duration_ms|tonumber)
        }' 2>/dev/null) || receipt='{"ts":'"$end_ts"',"vendor":"'"$vendor"'","success_outcome":"'"$outcome"'","receipt_construction_failed":true}'

    echo "$receipt" > "$receipts_dir/${task_id}.json"
    echo "ℹ receipt written: $receipts_dir/${task_id}.json" >&2
}

# Adapters take: --schema --cwd --model -- <task>
# They return: stdout = parsed agent output (last agent_message text)
#              stderr = adapter diagnostics + token telemetry
# Wrapped in timeout to handle deadlocks (Codex schema-prompt conflict, etc.)

ADAPTER_STDERR=$(mktemp "${TMPDIR:-/tmp}/delegate-adapter-stderr.XXXXXX")

START_TS=$(date +%s)

# Capture the exit code with ||: after `if ! cmd`, $? is always 0, which once hid every failure.
EXIT_CODE=0
timeout "$TIMEOUT" "$ADAPTER" \
        --schema "$SCHEMA" \
        --cwd "$CWD" \
        --model "$MODEL" \
        -- "$TASK" 2>"$ADAPTER_STDERR" || EXIT_CODE=$?
if (( EXIT_CODE != 0 )); then
    cat "$ADAPTER_STDERR" >&2
    write_receipt "$EXIT_CODE" "$START_TS" "$ADAPTER_STDERR" "$VENDOR" "$MODEL" "$SCHEMA"
    if (( EXIT_CODE == 124 )); then
        echo "✗ TIMEOUT — foreign agent ${VENDOR} did not return in ${TIMEOUT}s" >&2
        exit 3
    fi
    echo "✗ adapter exit ${EXIT_CODE} for vendor ${VENDOR}" >&2
    exit 4
fi

cat "$ADAPTER_STDERR" >&2
write_receipt 0 "$START_TS" "$ADAPTER_STDERR" "$VENDOR" "$MODEL" "$SCHEMA"
