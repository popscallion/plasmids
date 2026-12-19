#!/usr/bin/env bash

# Self-identifying trailer — every script tells the agent which script it is.
trap 'printf "# emitted by: %s\n" "$(basename "$0")"' EXIT
# post-check.sh — vendor-agnostic output verifier for /delegate skill
#
# Validates a foreign-agent's output against a JSON Schema (when provided)
# and runs token-sanity + refusal-detection checks.
#
# Usage:
#   post-check.sh <output_file_or_string> [<schema_file>]
#
# If first arg is a path to an existing file, reads the file. Otherwise
# treats the arg as a literal string (the output content).
#
# Exit codes:
#   0 — PASS; output is valid + non-refusal
#   1 — HARD_FAIL; surface reason on stderr
#   2 — caller error (missing arg, schema malformed, etc.)

set -uo pipefail

if (( $# < 1 )); then
    echo "✗ post-check: usage: post-check.sh <output> [<schema>]" >&2
    exit 2
fi

OUTPUT_ARG="$1"
SCHEMA="${2:-}"

# Read output: file or literal string
if [[ -f "$OUTPUT_ARG" ]]; then
    OUTPUT=$(cat "$OUTPUT_ARG")
else
    OUTPUT="$OUTPUT_ARG"
fi

if [[ -z "$OUTPUT" ]]; then
    echo "✗ post-check: empty output — foreign agent returned nothing" >&2
    exit 1
fi

# ─── refusal detection ────────────────────────────────────────────────
# Both Codex and Gemini's process-level "success" fires even on refusal.
# Content inspection is the only reliable discriminator for prose tasks.
# Schema-validation-failure is the discriminator for schema-fittable tasks.

REFUSAL_RE='^(I (cannot|can'"'"'t|won'"'"'t|am unable|am not able)|Sorry,? (I|but)|I'"'"'m (sorry|unable|not able|afraid)|I do not have (the |access|permission)|I refuse|I will not)'

if echo "$OUTPUT" | head -3 | grep -qE "$REFUSAL_RE"; then
    echo "✗ post-check: refusal detected in output" >&2
    echo "  First line: $(echo "$OUTPUT" | head -1)" >&2
    exit 1
fi

# ─── schema validation ────────────────────────────────────────────────

if [[ -n "$SCHEMA" ]]; then
    if [[ ! -f "$SCHEMA" ]]; then
        echo "✗ post-check: schema file not found: $SCHEMA" >&2
        exit 2
    fi
    if ! jq -r empty < "$SCHEMA" >/dev/null 2>&1; then
        echo "✗ post-check: schema is not valid JSON: $SCHEMA" >&2
        exit 2
    fi

    # Try to parse output as JSON
    if ! echo "$OUTPUT" | jq -r empty >/dev/null 2>&1; then
        # Output isn't JSON. If a schema was specified, that's a hard fail
        # for schema-fittable tasks. (Codex w/ --output-schema should never
        # produce non-JSON if it succeeded; this means a refusal-as-prose.)
        echo "✗ post-check: schema specified but output is not parseable JSON" >&2
        echo "  Output (first 200 chars): $(echo "$OUTPUT" | head -c 200)" >&2
        exit 1
    fi

    # Validate against schema using python's jsonschema if available, else
    # fall back to a structural-only check (top-level required fields exist).
    if command -v python3 >/dev/null 2>&1 && python3 -c 'import jsonschema' 2>/dev/null; then
        # The output goes in through the environment: the script itself arrives on stdin.
        VALIDATION_RESULT=$(DELEGATE_OUTPUT="$OUTPUT" python3 - "$SCHEMA" <<'EOF'
import json, os, sys, jsonschema
schema_path = sys.argv[1]
with open(schema_path) as f:
    schema = json.load(f)
data = json.loads(os.environ["DELEGATE_OUTPUT"])
try:
    jsonschema.validate(data, schema)
    print("PASS")
except jsonschema.ValidationError as e:
    print(f"FAIL: {e.message}")
    sys.exit(1)
EOF
)
        if [[ "$VALIDATION_RESULT" != "PASS" ]]; then
            echo "✗ post-check: schema validation failed" >&2
            echo "  $VALIDATION_RESULT" >&2
            exit 1
        fi
    else
        # Fallback: check top-level required fields are present using jq.
        REQUIRED=$(jq -r '.required[]?' < "$SCHEMA" 2>/dev/null)
        if [[ -n "$REQUIRED" ]]; then
            for field in $REQUIRED; do
                if ! echo "$OUTPUT" | jq -e "has(\"$field\")" >/dev/null 2>&1; then
                    echo "✗ post-check: required field missing: $field" >&2
                    exit 1
                fi
            done
            echo "ℹ post-check: structural-only validation (jsonschema not installed)" >&2
        fi
    fi
fi

# ─── token-sanity (best-effort, optional) ─────────────────────────────
# If the caller passes a usage JSON via stderr, sanity-check it.
# Not implemented yet: invoke.sh does not pass usage through.

echo "✓ POST-CHECK PASS" >&2
exit 0
