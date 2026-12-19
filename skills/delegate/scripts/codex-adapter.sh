#!/usr/bin/env bash

# Self-identifying trailer — every script tells the agent which script it is.
trap 'printf "# emitted by: %s\n" "$(basename "$0")"' EXIT
# codex-adapter.sh — Codex CLI adapter for /delegate skill
#
# Invokes `codex exec` with the mandatory flags, parses the JSONL event
# stream, extracts the last agent_message text + token telemetry, and writes
# the result to stdout (parsed agent output) + stderr (telemetry / diagnostics).
#
# Usage:
#   codex-adapter.sh --schema <path> --cwd <dir> --model <model> -- <task>
#
# Exit codes:
#   0 — success; agent_message extracted and emitted
#   1 — caller error
#   2 — codex CLI not found or binary issue
#   3 — codex returned no agent_message (refusal or schema deadlock)
#   4 — JSONL parse error

set -uo pipefail

SCHEMA=""
CWD=""   # required: invoke.sh always passes one
MODEL=""
TASK=""

while (( $# > 0 )); do
    case "$1" in
        --schema) SCHEMA="$2"; shift 2 ;;
        --cwd)    CWD="$2";    shift 2 ;;
        --model)  MODEL="$2";  shift 2 ;;
        --)       shift; TASK="$*"; break ;;
        *) echo "✗ codex-adapter: unknown arg: $1" >&2; exit 1 ;;
    esac
done

if [[ -z "$CWD" || ! -d "$CWD" ]]; then
    echo "✗ codex-adapter: --cwd <existing folder> is required" >&2
    exit 1
fi

if [[ -z "$TASK" ]]; then
    echo "✗ codex-adapter: no task" >&2
    exit 1
fi

if ! command -v codex >/dev/null 2>&1; then
    echo "✗ codex CLI not found in PATH" >&2
    exit 2
fi

if ! command -v jq >/dev/null 2>&1; then
    echo "✗ jq not found in PATH (required for JSONL parsing)" >&2
    exit 2
fi

# ─── build codex exec invocation ──────────────────────────────────────
# Mandatory flags:
#   --json                  JSONL event stream
#   --ephemeral             skip per-session rollout files
#   --sandbox read-only     no filesystem writes by foreign agent
#   --skip-git-repo-check   allow running outside a git repo
#   -C <cwd>                scoped working directory
#   --output-schema <file>  server-side schema enforcement (when schema provided)
#   -m <model>              explicit model

CODEX_ARGS=(
    exec
    --json
    --ephemeral
    --sandbox read-only
    --skip-git-repo-check
    -C "$CWD"
)

# Only pass -m when caller explicitly specified a model. Empty MODEL means
# fall through to Codex CLI's own default (auto-bumps with CLI updates).
if [[ -n "$MODEL" ]]; then
    CODEX_ARGS+=(-m "$MODEL")
fi

if [[ -n "$SCHEMA" && -f "$SCHEMA" ]]; then
    CODEX_ARGS+=(--output-schema "$SCHEMA")
fi

# Capture stdout (JSONL stream) and stderr (warnings) separately, in a private folder removed on every
# exit: they hold the prompt's answer, so nothing is left behind for another program to read.
CAPTURE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/codex-capture.XXXXXX") || exit 4
trap 'rm -rf "$CAPTURE_DIR"; printf "# emitted by: %s\n" "$(basename "$0")"' EXIT
STDOUT_FILE="$CAPTURE_DIR/stdout.jsonl"
STDERR_FILE="$CAPTURE_DIR/stderr.txt"

# Pipe task as stdin to codex exec.
echo "$TASK" | codex "${CODEX_ARGS[@]}" >"$STDOUT_FILE" 2>"$STDERR_FILE"
CODEX_EXIT=$?

if (( CODEX_EXIT != 0 )); then
    echo "✗ codex exec exited ${CODEX_EXIT}" >&2
    if [[ -s "$STDERR_FILE" ]]; then
        echo "  stderr:" >&2
        sed 's/^/    /' "$STDERR_FILE" >&2
    fi
    exit 4
fi

# ─── parse JSONL stream ───────────────────────────────────────────────
# Event types:
#   thread.started      — first event
#   turn.started        — per turn
#   item.started        — tool use kickoff
#   item.completed      — agent_message | command_execution | error
#   turn.completed      — usage telemetry
#
# Gotcha: codex prepends a non-fatal `error` item complaining about deprecated
# config keys. Skip the first `item.completed` if its `item.type == "error"`
# AND it precedes turn.started.
#
# Strategy: extract the LAST `item.completed` with `item.type == "agent_message"`.

# Use jq-internal `| last` (not shell `tail -1`) so multi-line agent_message
# bodies are preserved intact. Prior shape `jq -rn '...' | tail -1` silently
# truncated multi-line responses to the last line — latent until any task
# returned multi-line prose (the receipts' audit trail is what surfaced it).
AGENT_MESSAGE=$(jq -rn '[inputs | select(.type == "item.completed" and .item.type == "agent_message") | .item.text] | last // empty' \
    "$STDOUT_FILE" 2>/dev/null)

if [[ -z "$AGENT_MESSAGE" ]]; then
    echo "✗ no agent_message in JSONL stream — refusal, deadlock, or parse error" >&2
    echo "  Stream events:" >&2
    jq -r 'inputs | .type' "$STDOUT_FILE" 2>/dev/null | sed 's/^/    /' >&2
    rm -f "$STDOUT_FILE" "$STDERR_FILE"
    exit 3
fi

# Token telemetry from turn.completed.
# Use jq -cn (compact, single-line output) — pretty-printed multi-line JSON
# trips `tail -1` (would only see closing brace). Discovered on the first
# invocations: receipts had foreign_tokens=null until this patch.
USAGE_JSON=$(jq -cn 'inputs | select(.type == "turn.completed") | .usage' \
    "$STDOUT_FILE" 2>/dev/null | tail -1)

# ─── emit results ─────────────────────────────────────────────────────
# stdout: parsed agent_message text (the structured output the caller wants)
# stderr: telemetry summary

echo "$AGENT_MESSAGE"

{
    echo "── codex-adapter telemetry ──"
    echo "model: $MODEL"
    echo "schema_used: $([ -n "$SCHEMA" ] && echo yes || echo no)"
    echo "usage: $USAGE_JSON"
} >&2
