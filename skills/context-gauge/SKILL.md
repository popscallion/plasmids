---
name: context-gauge
description: Query the current session's context fill percentage — how full the context window is right now — as a human-readable number AND a composable predicate. Reads the live transcript's latest usage block; no GUI, no writes. Use from any session (esp. on a phone, where the context meter is hard to see) to check headroom, or as the "is it worth compacting?" check inside a save-and-resume workflow. Triggers — "how full is my context", "context check", "what's my context fill", "context percent", "how much context left", "am I near the limit", "/context-gauge".
argument-hint: "[--over N | --json | --pct]"
disable-model-invocation: false
allowed-tools: Bash(python3 *), Read, Glob
---

# /context-gauge — query the current context fill %

**Purpose:** a tiny, composable instrument that answers one question — *"how full is my context window right now?"* — without opening the GUI. Another workflow can use it as a predicate: decide *whether* to save state and compact, instead of guessing.

## The mechanism (measured, not inferred)

Claude Code writes a per-assistant-turn `usage` block into the session transcript JSONL. The latest block's `input_tokens + cache_read_input_tokens + cache_creation_input_tokens` **is** the full prompt the model just ingested — the current context occupancy. Divide by the model window to get the fill %. (`output_tokens` is excluded: it isn't in-context until the next turn appends it, where it shows on the input side.)

- **Transcript discovery is deterministic:** `$CLAUDE_CODE_SESSION_ID`, then the transcript of that id under `<config>/projects/*/`, where `<config>` is `$CLAUDE_CONFIG_DIR` if set, else `~/.claude`. A newest-mtime scan would pick the *wrong* transcript the moment a second session or a background agent writes to the same project folder, so mtime is the fallback only when the id is absent. `CONTEXT_GAUGE_TRANSCRIPT=<path>` names a transcript outright.
- **The window (denominator) is the calibration seam.** The transcript records the bare model id with the long-context mode tag stripped, and no variable carries the window, so it is detected empirically: the smallest standard tier (200k, 1M) strictly greater than the most context ever observed this session. A long-context session that never crossed 200k reads as 200k, which *over*-reports fill: the safe direction for a "warn me when full" gauge.

## Compaction-aware

A compaction replaces the working context with a summary, but the transcript is append-only, so the usage blocks from before it (usually the high-water mark that *triggered* it) are still in the file. Between the compaction and the first turn after it, no fresh usage block exists, and a naive "last usage block" read returns the stale, high number. The gauge resets at every compaction boundary (the parsed `isCompactSummary` field, never a substring match, since the string can appear in message text) and reports that moment as *"just compacted — fill resets"*; `--over N` then answers not-over. A high reading right after a compaction is that stale number; trust the next turn's.

## Calibrating against the Desktop meter (once, then trust)

The gauge reports fill against the raw window. The Desktop app's meter may report against an **effective** limit (the auto-compaction threshold or reserved headroom), so it can read higher for the same tokens. Once, with both in view:

1. Run the gauge (`--json`) and read the Desktop meter at the same moment.
2. If they disagree, the meter uses an effective limit: `effective_window ≈ gauge_tokens / (meter_pct / 100)`.
3. Set `CONTEXT_GAUGE_WINDOW=<effective>` in your environment, or pass `--window`. From then on the gauge's % matches the meter.

`max_observed` in `--json` is the most context this session has held. If an automatic compaction has happened in it, that compaction fired somewhere above this number.

## Usage

Run the script from this skill's own folder:

```sh
python3 "${CLAUDE_SKILL_DIR}/scripts/context-fill.py"                  # context: 305,656 / 1,000,000 tok (30.6%) - band: OK
python3 "${CLAUDE_SKILL_DIR}/scripts/context-fill.py" --json           # {"tokens":…,"window":…,"pct":…,"band":…,"max_observed":…}
python3 "${CLAUDE_SKILL_DIR}/scripts/context-fill.py" --pct            # 30.6
python3 "${CLAUDE_SKILL_DIR}/scripts/context-fill.py" --over 70 --quiet  # exit 0 if fill >= 70%, else 1
python3 "${CLAUDE_SKILL_DIR}/scripts/context-fill.py" --window 640000  # against a calibrated effective window
```

Bands (labels only; the real lever is `--over N`): `OK` <50 · `ELEVATED` 50–69 · `HIGH` 70–84 · `CRITICAL` ≥85.

**Exit codes:** 0 ok (with `--over`: threshold met) · 1 `--over` threshold not met · 3 no transcript found · 4 the transcript has no usage block yet. A caller must treat 3 and 4 as *unknown*, never as "not over".

## When invoked directly

1. Run the script (default or `--json`): one Bash call, read-only.
2. Report the %, the band and the window it was measured against, naming the window's source (empirical or calibrated).
3. If the gauge has not been calibrated against the Desktop meter on this machine, say so once and offer the steps above.

## Composing it

```sh
if python3 "${CLAUDE_SKILL_DIR}/scripts/context-fill.py" --over 70 --quiet; then
    # 1. save state (your workflow's handoff step)
    # 2. tell the user to type /compact (an agent cannot start a compaction itself)
    # 3. after compaction, resume from the saved state
fi
```

## When to invoke, and when not

- **Invoke:** to know your headroom before a big task; to decide whether to compact; in a long session on a phone, where the meter is hard to see; as the predicate inside a save-and-resume workflow.
- **Not:** in place of the meter when you can see it; in a tight loop (it re-reads the transcript each call); on a fresh session with no usage block yet (exits 4).

## Tests

`bash "${CLAUDE_SKILL_DIR}/tests/run.sh"` runs the gauge against fixture transcripts (no network, nothing written outside a temporary folder).
