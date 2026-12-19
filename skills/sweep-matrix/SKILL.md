---
name: sweep-matrix
description: Build a visual sweep matrix — rows (treatments, parameter values, ablations, variants) × columns (positions, states, keyframes, breakpoints) — as a private Artifact where every cell is a lossless capture diffed against a reference row, with a loupe that flips, blinks, sits side by side or shows an amplified difference map at the target device's size, and an optional cost column. Use whenever the user asks for a parameter sweep, a treatment sweep, to compare variants or looks side by side, to show something across values of a parameter, a visual benchmark, an A/B of visual treatments, or to troubleshoot what a change does to the picture — on any web page, canvas, shader or renderer that can write images. Trigger phrases: "parameter sweep", "treatment sweep", "sweep X over Y", "compare these side by side", "show me X across values of Y", "visual benchmark", "matrix of variants", "/sweep-matrix".
argument-hint: "[what to sweep] [over what]"
disable-model-invocation: false
allowed-tools: Read, Write, Edit, Glob, Grep, Bash, Artifact
---

# /sweep-matrix — see a whole sweep at once, against a reference

**Purpose:** turn "what does each of these treatments do, at each of these states?" into one private
Artifact the user can scan as a matrix and inspect cell by cell against a reference — at the target
device's size, losslessly, with the size of every difference stated. Born from a shader
ablation sweep; works for anything that can be put in a known state and rendered to an image.

## When to invoke / when NOT

- **Invoke:** a parameter or treatment sweep; comparing variants, trades or ablations visually;
  "does X change the picture, and where"; a visual regression across states; a before/after at many
  positions.
- **Not:** live knob-turning with the user editing values (interactive tuning); cross-browser pixel
  parity; a performance question with no picture (use the project's bench — this skill can carry
  its numbers as a cost column, it does not produce them).

## Protocol

### 1 — Define the sweep (show it before capturing)

Settle, and state in chat before capturing anything:
- **Rows** — the treatments / parameter values. The FIRST row is the **reference** (native, current,
  default). Every other cell is diffed against the reference in its column.
- **Columns** — the states each row is seen in. Put them ON meaningful states found in the code
  (keyframes, breakpoints, parameter stops), never "every N seconds".
- **Target device** — viewport (the VISIBLE area on that device) and pixel density.
- **How each state is set exactly** — a URL flag, an injected value, an exact input position. No
  timers, no hand. If there is no such control, adding one (e.g. a URL flag) is the first step.

If any of these is ambiguous, ask (lettered options) — a wrong axis wastes the whole capture.

### 2 — Capture

Work in a scratch directory (the session's scratchpad) with a `node_modules` that has
`@playwright/test` and `sharp` — symlink a project's (`ln -s <project>/node_modules`) or
`bun add @playwright/test sharp` there — and **copy the scripts INTO it**: Bun resolves imports from
the SCRIPT's location, not the working directory, so a script run from the skill folder finds no
`node_modules` and auto-installs (MEASURED: `sharp` stalled at 0 % CPU for 10 minutes). Then copy
`${CLAUDE_SKILL_DIR}/references/config-example.ts`, edit it, and capture (the example sweeps `references/example.html`; serve it with `python3 -m http.server 8765 -d "${CLAUDE_SKILL_DIR}/references"`):

```bash
cp "${CLAUDE_SKILL_DIR}"/scripts/* . && bun ./capture-web.ts config.ts <out>
```

It writes `<out>/img/<row>-<col>.png` per cell, settled (no WebGL draw for 700 ms), plus the
reference row captured again as `__repeat-<col>.png` — the determinism null. Any other renderer
(a CLI, a notebook, a native app's screenshots) just writes the same file names, and should capture
its reference twice too.

### 3 — Manifest + process

Write `<out>/sweep.json` (shape: `${CLAUDE_SKILL_DIR}/references/manifest-example.json` — title, slug, lede, facts,
reference, rows with optional tag/desc, cols with labels, device `{ cssWidth, label }`, notes), then:

```bash
bun ./process.ts <out>
```

It prints the **noise floor** (reference vs its repeat), each row's **signed mean** brightness
change, every cell's Δmax and % of pixels changed by more than 8 levels, and writes `stats.json` +
lossless WebP (each decoded back and compared — it aborts on any mismatch) + thumbnails. **If the
floor is above ~2 levels, stop: the capture is not deterministic** (see `${CLAUDE_SKILL_DIR}/references/traps.md`) — fix
it before reading any cell.

**When the rows are settings of one dial** (a constant, a strength, a scale): sweep it coarsely
across its whole range first and follow the signed mean — where it crosses zero is the setting that
matches the reference on average; sweep finely around that; then publish only the rows worth the
user's eye (the reference, the starting point, the pick and its neighbors), not the whole search.

### 4 — One look

```bash
bun ./contact.ts <out>   # → <out>/contact.png
```

Read `contact.png` once: every row and column captured the thing (not a blank canvas, not a half-
compiled frame, columns actually differ where they should).

### 5 — Build the viewer

Optional cost column: write `<out>/cost.json` — `{ "<rowId>": "<html>", "__note": "<html>" }` — from
the project's bench (interleaved rounds, median + range; say what machine and load). Then:

```bash
bun ./build.ts <out>     # → <out>/<slug>.html
```

### 6 — Publish (private Artifact)

Per the Artifact tool's rules: a first `quickstart` call (intent `other`) for a new artifact, then
publish `<out>/<slug>.html` with `root: <out>`, `files`: every `img/*.webp` (thumbs included), and
`icon: "compare"`. To update (new rows, a cost column), re-run `build.ts` and republish the SAME
file path — images already uploaded are kept. Limits: `process.ts` warns near the 64 MB per-publish cap.

**Without Claude's Artifact tool**, open `<out>/<slug>.html` from a local web server (`python3 -m http.server -d <out>`),
not as a `file://` page: the diff view reads image pixels, which a `file://` page is not allowed to do.

### 7 — Report

The link; per row its worst cell (Δmax, % > 8) and cost if any; the noise floor; what the stills
cannot show (motion, the capture GPU vs the target's). **Never call a difference invisible or a
trade free** — present numbers and pictures; the user judges. Record conclusions in the calling
project (its spec / commit), not in this skill.

## Invariants

- A reference row and a measured noise floor — before any claim about a cell.
- Deterministic state and a settled frame for every capture; the target device's viewport and DPR.
- Lossless, verified images for the full-size view.
- No durable files outside the scratch directory; the Artifact is private.

## Requires

- Bun, and a `node_modules` holding `@playwright/test` and `sharp`, in the scratch folder (step 2). Captures use Google Chrome if it is installed, else Playwright's own Chromium (`bunx playwright install chromium`).
- Claude's Artifact tool to publish privately (optional: step 6 says how to view it locally instead).

## Sources

- `scripts/` — capture-web, process, contact, build, viewer.tpl.html
- `references/config-example.ts`, `references/manifest-example.json`, `references/example.html` — a worked sweep of a tiny page
- `references/traps.md` — what went wrong while building the first sweep, and why the scripts do what they do
- `design.md` — interview answers, decisions, open questions

## Tests

`bash "${CLAUDE_SKILL_DIR}/tests/run.sh"` builds the viewer from a fixture manifest (Bun only; no browser, no network).

## Closing the run

End with two short blocks: `## Summary` (what the sweep covered, rows × columns and device; the noise floor; the
largest differences; the link; three to seven bullets) and `## Follow-ups` (the decisions the matrix feeds: which trade
to take, which cell to re-capture, a row to add). Several questions at once go in chat as lettered options, not as a
form.
