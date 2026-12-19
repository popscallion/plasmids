---
name: delegate
description: "Delegate scoped tasks to a foreign frontier-quality agent (Codex today; Gemini planned) to save Claude tokens. Caller specifies task + optional JSON schema; the skill enforces hermetic invocation, structured-output verification, and audit-trail receipts. Use when Claude wants to offload a specific structurable task that doesn't need Claude's full session context. Trigger phrases: '/delegate', 'delegate to codex', 'use codex for'. Do NOT use for: tasks needing Claude's session context, tasks where verification cost exceeds the foreign-agent invocation cost, or any task involving secrets in the prompt (both vendors persist conversation logs to disk regardless of --ephemeral)."
argument-hint: "[--vendor codex] [--schema <path>] [--cwd <dir>] [--timeout 300] [--model <model>] -- <task description>"
disable-model-invocation: false
allowed-tools: Read, Write, Bash(bash *), Bash(codex *), Bash(timeout *), Bash(jq *), Bash(rm *), Bash(mkdir *), Bash(stat *), Bash(cat *), Bash(which *)
---


# /delegate — call a foreign agent as a tool

**Purpose:** Cost-optimize Claude tokens by routing tightly-scoped tasks to a foreign frontier-quality agent (Codex, Gemini) via their CLIs. Codex is the only vendor so far. The foreign agent's output is verified deterministically by Claude before integration.

**Why this exists:** Claude tokens are expensive when used for routine structurable tasks (file summarization, structured analysis, benchmark generation). Foreign agents from other vendors offer comparable frontier-quality output via subscriptions the user already has. /delegate provides the bridge.

**Architecture (one-paragraph orientation):** /delegate is a **dispatcher** + **vendor adapters** + **deterministic post-check**. The skill validates the caller's task spec, packages a hermetic prompt, invokes the vendor CLI via `scripts/invoke.sh`, captures stdout/stderr in a private temporary folder removed on exit, runs `scripts/post-check.sh` to validate output shape, records a receipt for audit-trail, and returns the verified output to the caller. Adding a new vendor = drop in one YAML config + one adapter script.

## Status

Codex only, with a receipt for each run. Gemini is planned, once enough real invocations show which task patterns are worth delegating. Why it is built this way, and its threat model: `design.md`.

## When to use

**Good fit**:
- Schema-fittable tasks (Claude can specify a JSON Schema for the expected output)
- Tool-use heavy tasks (Codex's `command_execution` audit trail is more granular than Claude sub-agent telemetry)
- File-summarization, structured-extraction, structured-generation, deterministic-transformation tasks

**Bad fit**:
- Tasks requiring Claude's session context (the project's conventions, decisions made earlier in the session, work in progress)
- Tasks where verification cost approaches doing it natively (very short prose tasks)
- Anything involving secrets in the prompt (both vendors persist conversation logs to disk; `--ephemeral` is partial protection only)
- Multi-turn collaborative work (not supported)

## Invocation

```
/delegate [--vendor codex] [--schema <path>] [--cwd <dir>] \
  [--timeout 300] [--model <model>] -- <task description>
```

Arguments:
- `--vendor` (default `codex`, the only vendor so far) — which foreign agent to call
- `--schema <path>` (optional) — JSON Schema file. **Required for cheap verification.** Without a schema, post-check falls back to content-inspection (heavier).
- `--cwd <dir>` (default: a fresh empty temporary folder, removed after the run) — scope the foreign agent's working directory. Must be a directory it's safe to give read-only access to.
- `--timeout` (default `300`) — seconds before kill. **Mandatory** because schema-prompt conflicts can deadlock at 60s+.
- `--model` (optional) — explicit model selection. Defaults pulled from vendor YAML.
- `--` — separator before task description.

## Protocol

### Step 0 — Validate caller's task spec

Refuse the invocation if any of:
- Task description contains a likely secret: a run of 40 or more characters from `[A-Za-z0-9+/_-]`, after file paths are taken out (`invoke.sh` checks this)
- `--schema` names a file that does not exist or is not valid JSON (`invoke.sh` checks this)
- `--cwd` is a folder holding likely secrets: `.env`, `secrets.env`, `.aws`, `.gnupg`, `.ssh` or `credentials.json` (`invoke.sh` checks this)

### Step 1 — Dispatch to vendor adapter

Run the dispatcher from this skill's own folder:

```
bash "${CLAUDE_SKILL_DIR}/scripts/invoke.sh" --vendor "$VENDOR" --schema "$SCHEMA" --cwd "$CWD" \
  --timeout "$TIMEOUT" --model "$MODEL" -- "$TASK"
```

The dispatcher:
1. Reads vendor YAML to get default flags + model
2. Builds the vendor-specific invocation
3. Wraps in `timeout`
4. Captures stdout (JSONL stream) + stderr (warnings) separately
5. Returns: parsed agent output + token usage + duration

### Step 2 — Post-check the output

```
bash "${CLAUDE_SKILL_DIR}/scripts/post-check.sh" "$OUTPUT_FILE" "$SCHEMA"
```

The post-check:
1. If schema provided: jsonschema-validate the parsed output
2. Token-sanity (not implemented yet: the dispatcher does not pass token use through)
3. Refusal detection: regex against output text (`^I (cannot|can't|won't|am unable)`)
4. Returns 0 = PASS, 1 = HARD_FAIL with reason on stderr

If post-check fails, surface to user via `AskUserQuestion`:
- Retry with a different vendor / model
- Accept the output anyway (caller knows better than the verifier)
- Abort and do the task in Claude natively

### Step 3 — Record receipt

The dispatcher writes one JSON receipt per call to `$DELEGATE_RECEIPTS_DIR`, else `${XDG_STATE_HOME:-~/.local/state}/delegate/receipts/<task-id>.json`:

Set `DELEGATE_TASK_CLASS` (e.g. `summarize`) to label the receipt's `task_class`; set `DELEGATE_NO_RECEIPT=1` to write none.

```json
{"ts":1234567890,"vendor":"codex","model":"gpt-5.5","task_class":"summarize","schema_used":true,"foreign_tokens":{"input":40000,"output":120,"cached":23000},"claude_verification_tokens_estimated":50,"success_outcome":"PASS","duration_ms":4500}
```

The receipts are kept to inform later routing decisions (which task classes pay off, which vendors stay reliable).

### Step 4 — Return verified output to caller

Hand back the structured output to the caller. Caller integrates it into their session normally. The foreign-agent invocation is now indistinguishable from a Tool call return — caller doesn't need to know the vendor.

## Vendor specifics

### Codex

Strong fit because:
- `--output-schema <FILE>` is **server-side enforced** (verified empirically). Schema-fittable tasks get jsonschema-only verification.
- `--ephemeral` skips per-session rollouts (still writes telemetry sqlite — partial)
- Tool-use audit trail more granular than Claude's sub-agent telemetry

Mandatory flags:
```
codex exec --json --ephemeral --sandbox read-only --skip-git-repo-check \
  -C <cwd> --output-schema <schema.json> -m <model>
```

Known gotchas:
- Non-fatal `error` item prepended to every stream (deprecated config warning). Adapter skips it.
- Schema-prompt conflict deadlocks. Timeout wrapper mandatory.
- Refusal indistinguishable structurally from success — schema-validation-failure is the discriminator for schema-fittable tasks; content-inspection for prose.

### Gemini (planned, not implemented)

Heavier verification because:
- No schema enforcement flag
- `tool_result.output` redacted from stream
- Aggressive disk persistence — per-invocation session JSON + shadow git repo. Its adapter must clean these up.

Planned once real Codex runs show the upkeep is worth it.

## What this skill does NOT do (yet)

- **Pass Claude's session context to the foreign agent.** Deliberately not done: the task must stand on its own.
- **Run multiple vendors in parallel for consensus.** Not planned.
- **Auto-tune routing based on past success rates.** Not yet; the receipts are kept to inform it.
- **Sandbox enforcement beyond CLI's own.** Trust floor is acceptable for single-user; not for multi-tenant.

## Sources

- `design.md` — why it is built this way, research findings, threat model
- `scripts/invoke.sh` — dispatcher implementation
- `scripts/codex-adapter.sh` — Codex-specific adapter
- `scripts/post-check.sh` — output verifier
- `vendors/codex.yml` — Codex config

## Requires

- The Codex CLI (`codex`), signed in; `jq`; `timeout` (GNU coreutils; on macOS, Homebrew's `coreutils` with its `gnubin` folder on `PATH`).
- Optional: Python's `jsonschema`, for full schema validation in the post-check (it falls back to a JSON check).

## Tests

`bash "${CLAUDE_SKILL_DIR}/tests/run.sh"` runs the dispatcher and the post-check against a stand-in `codex` (no network, nothing written outside a temporary folder).
