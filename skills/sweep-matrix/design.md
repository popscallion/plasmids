# sweep-matrix — design

Born from a shader ablation sweep, kept as a general tool for visual benchmarking and troubleshooting whenever
a parameter or treatment sweep is asked for.

## Interview

1. **Triggers** — "parameter sweep", "treatment sweep", "compare these variants side by side",
   "show X across values of Y", "visual benchmark", "A/B these looks", "matrix of …". Model-invoked
   (no hook); the description carries the phrases.
2. **Deliverable** — a PRIVATE Artifact: rows (treatments / parameter values) × columns (positions /
   states), every cell a lossless capture diffed against a reference row, a loupe that flips, blinks,
   sits side by side or shows an amplified difference map at the TARGET device's size; an optional
   cost column when the project has a bench.
3. **Invariants** — ALWAYS: a reference row, and a capture-determinism null (the reference captured
   twice; its difference is the noise floor) before any claim; deterministic state + a settle check
   before each capture; the target device's viewport and pixel density; lossless images, verified by
   decoding; the diff numbers in every cell. NEVER: call a trade "invisible" — the user judges; lossy
   images for the full-size view (thumbnails only).
4. **Non-goals** — live knob-turning (interactive parameter tuning); cross-browser pixel
   parity; a performance tool on its own (the cost column is fed by the project's bench).
5. **New or existing** — new; no other skill does this.
6. **Self-enforcing vs invoked** — invoked (model- or user-), no hooks.
7. **References** — the first sweep's capture/process/viewer scripts (generalized here); the Artifact
   tool's page contract.
8. **What it writes, and for how long** — writes ONLY scratch files (the session's scratchpad) and publishes an
   Artifact (external, ephemeral per sweep). No durable repo files: the calling project records its
   own conclusions (spec, commit message).

## Decisions

- **Capture is pluggable.** `capture-web.ts` (Playwright + a small config) covers web pages and
  canvases; anything else — a renderer, a CLI, a notebook — only has to write `img/<row>-<col>.png`.
  Everything after capture (process, contact, build) reads the manifest, never the source.
- **Screenshots, not canvas readback, by default.** A page screenshot is what the viewer sees
  (overlays and blends included) and needs no `preserveDrawingBuffer`. A bare-canvas capture is the
  config's `apply` hook's business.
- **Settle by draw quiescence.** WebGL draw calls are counted from an init script; a cell is
  captured once nothing has drawn for `quietMs` (on-demand renderers stop drawing when settled). A
  page with no WebGL settles after `quietMs`.
- **Lossless WebP, verified.** sharp's lossless WebP cut the first matrix from 78 MB of PNG to
  59.5 MB and every file decoded bit-identical; the verification stays in the script, because a
  lossy fallback would erase exactly the fine-grain differences a sweep is for (dither, banding).
- **The floor is a row, not an assumption.** The reference row is captured twice; the second copy's
  difference is printed and shown in the legend. A cell whose difference is at or under the floor is
  noise.
- **Rejected:** a generic "diff tool" CLI (the value is the matrix + loupe in one page); JPEG/lossy
  full-size images; storing captures in the repo.

## Iterations

- **The signed mean.** The skill's first real use (one constant replacing a per-sample shader term)
  was a DIAL, and the number that found the setting was
  the signed mean brightness change — its zero crossing at F = 0.40 — which `process.ts` did not
  report; a one-off script did. Now a per-cell stat, a per-row line in the printout, and in every
  cell of the viewer; SKILL.md step 3 says how to tune a dial with it (coarse, follow the sign,
  fine, publish the few rows that matter).

## Open questions

- A `--crop` region for pixel-peeping large pages (not needed yet: 1:1 view + pan covers it).
- Temporal effects (a dither's crawl, flicker) are invisible in stills — a video/GIF row is the
  obvious extension if a sweep ever hinges on motion.
