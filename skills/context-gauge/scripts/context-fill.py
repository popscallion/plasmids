#!/usr/bin/env python3
"""context-fill — report THIS session's context fill % from the live transcript.

Atomic, composable gauge. It answers one question: "how full is my context right now?" —
as a number a human can read AND a predicate a save-and-resume workflow can branch on
("if over X% -> save state, compact, resume").

MECHANISM (measured, not inferred):
  Claude Code writes a per-assistant-turn `usage` block into the session transcript JSONL.
  The latest block's   input_tokens + cache_read_input_tokens + cache_creation_input_tokens
  == the full prompt the model just ingested == current context occupancy. Divide by the
  model context window -> fill %. (output_tokens is NOT counted — it isn't in-context until
  the next turn appends it, where it then shows up in that turn's input side.)

COMPACTION-AWARENESS (the post-/compact transient):
  A /compact discards the working context and replaces it with a summary, but the transcript
  is append-only: the pre-compaction usage blocks (often the high-water mark that TRIGGERED
  the compaction) still sit in the file. Between the compaction and the FIRST post-compaction
  assistant turn — exactly when a resume step runs — there is no fresh usage
  block yet, so a naive "last usage block" read returns the STALE pre-compaction number (e.g.
  reads 81% right after you dropped to 14%). scan() therefore RESETS at every compaction
  boundary and reports the transient as "just compacted, fill unmeasured-until-next-turn"
  (never "over"), so a consumer never recommends compacting again right after a compact.
  Boundary = the PARSED `isCompactSummary is True` record field, NOT a substring grep: the
  literal string "isCompactSummary" also appears in message CONTENT (a session discussing this
  gauge), so grep-for-string mis-fires — parse the JSON and test the boolean.

DISCOVERY (the session id first, then fallbacks; concurrency-safe):
  0. $CONTEXT_GAUGE_TRANSCRIPT, if set: that file
  1. $CLAUDE_CODE_SESSION_ID  -> glob <config>/projects/*/<id>.jsonl   (deterministic)
  2. fallback: newest-mtime *.jsonl under the cwd-derived project dir   (env missing)
  <config> is $CLAUDE_CONFIG_DIR when set (a second Claude account keeps its sessions there),
  else ~/.claude.
  The session id is the reliable key: a newest-mtime scan picks the WRONG transcript the moment a
  second session / background agent writes to the same project dir (sessions in one
  project share one transcript folder). Glob-by-id sidesteps the dir-munging question.

WINDOW (the denominator — the calibration seam):
  The transcript does NOT carry the window reliably — `message.model` is recorded as the
  bare id ("claude-opus-4-8"), with the [1m] mode tag STRIPPED, and no env var carries it.
  So the window is detected EMPIRICALLY: the smallest standard tier (200k, 1M) strictly
  greater than the MAX context tokens ever observed this session. If we've ever held >200k
  in-context, the window is provably the 1M tier — a measured lower bound, not a string
  inference. (Caveat: a 1M session that has never crossed 200k reads as 200k → OVER-reports
  fill, which is conservative-safe for a "warn me when full" gauge.) The Claude Desktop GUI
  meter may report against an EFFECTIVE limit (auto-compact threshold / reserved headroom),
  not the raw window, so the % here can still differ from the UI bar until calibrated.
  Override with --window N or $CONTEXT_GAUGE_WINDOW once validated against the GUI meter.

MODES:
  (default)   human line   context: 269,529 / 1,000,000 tok (27.0%) - band: OK [model …]
  --json      machine      {"tokens":…,"window":…,"pct":…,"band":…,"model":…,"as_of":…}
  --pct       bare number  27.0
  --over N    predicate    exit 0 if pct >= N else exit 1   (compose: `... --over 70 && ...`)
  --window N  override denominator (or $CONTEXT_GAUGE_WINDOW)
  --quiet     suppress stdout (pair with --over for pure exit-code composition)

EXIT CODES: 0 ok (and, with --over, threshold met) · 1 --over threshold NOT met
            · 3 no transcript found · 4 transcript has no usage block yet
"""
from __future__ import annotations
import argparse
import glob
import json
import os
import sys

# Advisory bands — when to consider saving state and compacting. The real composition lever is
# --over N; bands are just a human-legible label. Tune freely.
BANDS = [(85, "CRITICAL"), (70, "HIGH"), (50, "ELEVATED"), (0, "OK")]


def band_for(pct: float) -> str:
    for threshold, label in BANDS:
        if pct >= threshold:
            return label
    return "OK"


def find_transcript() -> str | None:
    # Highest precedence: an explicit transcript path (tests, or a caller that already knows
    # which JSONL to read). Sidesteps all discovery heuristics.
    explicit = os.environ.get("CONTEXT_GAUGE_TRANSCRIPT")
    if explicit and os.path.exists(explicit):
        return explicit
    config = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
    projects = os.path.join(os.path.expanduser(config), "projects")
    sid = os.environ.get("CLAUDE_CODE_SESSION_ID")
    if sid:
        matches = glob.glob(os.path.join(projects, "*", f"{sid}.jsonl"))
        if matches:
            # Unique by construction; if more than one, newest mtime wins.
            return max(matches, key=os.path.getmtime)
    # Fallback: cwd-derived project dir, newest transcript. Munge mirrors Claude Code's
    # encoding (/ and . -> -). Best-effort only; the session-id path above is the reliable one.
    cwd = os.getcwd()
    munged = cwd.replace("/", "-").replace(".", "-")
    cand = glob.glob(os.path.join(projects, munged, "*.jsonl"))
    if not cand:
        # Last resort: newest transcript anywhere (may be wrong session — flagged in JSON).
        cand = glob.glob(os.path.join(projects, "*", "*.jsonl"))
    return max(cand, key=os.path.getmtime) if cand else None


def _ctx_tokens(u: dict) -> int:
    return (u.get("input_tokens", 0)
            + u.get("cache_read_input_tokens", 0)
            + u.get("cache_creation_input_tokens", 0))


def scan(path: str):
    """Single pass: return (latest_usage_tuple, max_observed_ctx_tokens, post_compaction).

    latest_usage_tuple = (usage_dict, model, timestamp) for the last usage block AFTER the
    most recent compaction boundary, or None. max_observed = the largest context occupancy
    EVER seen this session (across compactions — the empirical window lower-bound stays valid
    because we genuinely DID hold that much once). post_compaction = True when a /compact
    boundary is the last relevant event and NO usage block has been written after it yet (the
    transient post-compaction window): the pre-compact usage blocks measure the OLD, now-
    discarded context, so current occupancy is genuinely UNMEASURED until the next turn writes
    a fresh usage block.

    Compaction-boundary detection is by the PARSED record field `isCompactSummary is True`
    (a `type:"user"` record the harness writes), NOT a substring grep — the literal string
    "isCompactSummary" also appears in ordinary message CONTENT (e.g. a session discussing
    this very gauge), so grep-for-string mis-fires. Parse, then test the boolean field.
    """
    last = None
    max_obs = 0
    post_compaction = False
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            # Fast-skip lines that are neither a usage block nor a possible compaction marker.
            if '"usage"' not in line and '"isCompactSummary"' not in line:
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if not isinstance(d, dict):
                continue
            # Real compaction boundary (parsed boolean field, never a content substring):
            # everything before it measured the pre-compaction context and is now stale.
            if d.get("isCompactSummary") is True:
                last = None
                post_compaction = True
                continue
            msg = d.get("message")
            if not isinstance(msg, dict):
                continue
            u = msg.get("usage")
            if isinstance(u, dict) and (
                "input_tokens" in u or "cache_read_input_tokens" in u
            ):
                last = (u, msg.get("model"), d.get("timestamp"))
                max_obs = max(max_obs, _ctx_tokens(u))
                post_compaction = False  # a real post-compaction turn has now measured it
    return last, max_obs, post_compaction


# Standard context-window tiers, ascending. Empirical detection picks the smallest tier
# strictly greater than the max context tokens ever observed this session.
WINDOW_TIERS = (200_000, 1_000_000)


def detect_window(max_observed: int) -> tuple[int, str]:
    """Return (window, source). Precedence: --window flag (caller) > env > empirical tier."""
    env = os.environ.get("CONTEXT_GAUGE_WINDOW")
    if env:
        try:
            return int(env), "env:CONTEXT_GAUGE_WINDOW"
        except ValueError:
            pass
    for tier in WINDOW_TIERS:
        if max_observed < tier:
            return tier, f"observed<{tier:,}"
    return WINDOW_TIERS[-1], f"observed>={WINDOW_TIERS[-1]:,}"


def main() -> int:
    ap = argparse.ArgumentParser(add_help=True, description="context fill % gauge")
    ap.add_argument("--json", action="store_true", help="machine-readable JSON")
    ap.add_argument("--pct", action="store_true", help="print bare percent only")
    ap.add_argument("--over", type=float, metavar="N",
                    help="exit 0 if fill%% >= N else exit 1 (composition predicate)")
    ap.add_argument("--window", type=int, metavar="N", help="override context window size")
    ap.add_argument("--quiet", action="store_true", help="suppress stdout")
    args = ap.parse_args()

    tr = find_transcript()
    if not tr:
        if not args.quiet:
            print("context-fill: no session transcript found", file=sys.stderr)
        return 3

    found, max_obs, post_compaction = scan(tr)
    if args.window:
        window, window_source = args.window, "flag:--window"
    else:
        window, window_source = detect_window(max_obs)

    if not found:
        # Transient post-compaction window: a /compact just landed and no post-compaction
        # turn has measured the new (small) context yet. Report it as fresh/low — NOT the
        # stale pre-compaction high-water — so a consumer (a save-and-resume step) never recommends
        # compacting again immediately after a compact. Occupancy is honestly UNMEASURED.
        if post_compaction:
            if not args.quiet:
                if args.json:
                    print(json.dumps({
                        "tokens": None, "window": window, "window_source": window_source,
                        "pct": 0.0, "band": "OK", "post_compaction": True,
                        "max_observed": max_obs, "model": None, "as_of": None,
                        "transcript": tr,
                    }))
                elif args.pct:
                    print(0.0)
                else:
                    print(f"context: just compacted — fill resets; the next turn measures the "
                          f"new context (was holding {max_obs:,} tok pre-compact) - band: OK")
            if args.over is not None:
                return 1  # fresh post-compaction is never "over" a fill threshold
            return 0
        if not args.quiet:
            print("context-fill: transcript has no usage block yet (fresh session)",
                  file=sys.stderr)
        return 4

    usage, model, as_of = found
    tokens = _ctx_tokens(usage)
    pct = round(100.0 * tokens / window, 1) if window else 0.0
    band = band_for(pct)

    if not args.quiet:
        if args.json:
            print(json.dumps({
                "tokens": tokens, "window": window, "window_source": window_source,
                "pct": pct, "band": band, "post_compaction": False, "max_observed": max_obs,
                "model": model, "as_of": as_of, "transcript": tr,
            }))
        elif args.pct:
            print(pct)
        else:
            print(f"context: {tokens:,} / {window:,} tok ({pct}%) - band: {band}"
                  + (f"  [model {model}]" if model else ""))

    if args.over is not None:
        return 0 if pct >= args.over else 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
