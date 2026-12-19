# sweep-matrix — capture traps

Each of these produced a wrong reading or a broken page while the skill's first sweep was built. The scripts already avoid them; read this before
writing a new `apply` hook or a non-web capture.

## State

- **Drive state exactly, never by time or by hand.** A URL flag, an injected value, or an input at
  an exact position (e.g. cursor x = i/5 · width when a scene's six keyframes sit at i/5). A sweep
  whose columns are "after 2 s" measures the machine's speed, not the treatment.
- **Put columns ON the meaningful states** (keyframes, breakpoints, parameter stops) — find them in
  the code first; a column between two keyframes shows a blend nobody designed.
- **Capture the TARGET device**: its visible viewport (a phone in Safari shows ~18 % less height
  than its screen — toolbars) and its pixel density. A matrix at the desktop default answers a
  question nobody asked.

## Settling

- **On-demand renderers stop drawing when still** — "no draw for 700 ms" is the settle signal
  (`capture-web.ts` counts WebGL draw calls). Continuous renderers (a turntable) never settle: set
  `settle.maxMs`, freeze them (reduced motion), or accept the ⚠ NOT SETTLED line and say so.
- **First opens compile.** A shader compile or texture bake can take seconds on first use — the
  `prepare` hook waits for it, or the first column captures a half-built frame.
- **A hidden Browser pane does not render** (the Claude desktop app suspends it): rAF never fires,
  canvases stay blank, clicks fail. Capture with headless Playwright, not the pane.
- **A frame of motion needs a stepped clock.** `capture-web.ts` settles on real time ("no draw for
  `quietMs`"), so it only ever captures rest. A mid-motion column (a speed smear, a spring) is
  captured frame by frame on a fake clock (a probe that steps `requestAnimationFrame` and the page's clock
  itself) and written under the same names (`<row>-<col>.png`, `__repeat-<col>.png`), so `process.ts` reads it
  as one more column.
- **CSS animations keep the compositor's clock while a fake one is frozen.** A page's own entrance
  (a lightbox's title fading in) ran on in real time after the stepped clock froze, so the reference
  and its repeat caught it at different points: a 21-level floor, all of it in the title's band.
  Before freezing the clock, wait until `document.getAnimations()` shows nothing running.

## Pixels

- **Screenshot, don't read the canvas** — unless the question is the bare canvas. A WebGL canvas
  without `preserveDrawingBuffer` reads BLANK from any task after the frame that drew it; a page
  screenshot comes from the compositor and shows what the viewer sees, overlays and blends included.
- **Lossless or nothing for the full-size view.** The differences a sweep exists for (a dither's
  grain, one level of banding) are exactly what JPEG and lossy WebP erase. `process.ts` decodes every
  WebP back and aborts on any mismatch; thumbnails may be lossy — they only pick a cell.
- **Measure the floor.** The reference row is captured twice on fresh pages; its difference is the
  capture's noise floor (GPU non-determinism, font hinting, a timestamp in the page). A cell at or
  under the floor is noise. A floor above ~2 levels means the capture is not deterministic — fix
  that before reading any cell.
- **The capture device is not the target GPU.** A desktop GPU computes `mediump` at full precision;
  a phone does not. Compare rows with each other; say so in the notes when it matters.

## Running the scripts

- **Copy the scripts next to `node_modules`.** Bun resolves a script's imports from the SCRIPT's
  directory, not the working directory. Run from the skill folder, `sharp` was auto-installed and
  stalled at 0 % CPU for 10 minutes; the same script copied into the scratch dir ran in 58 s.

## The viewer and the Artifact

- **Serve over http for canvas reads.** The loupe's difference map reads both images into a canvas;
  from `file://` they are cross-origin and the canvas is tainted. The Artifact serves them same-origin.
- **One look before publishing** — the contact sheet (`contact.ts`) for the matrix, or one render of
  the loupe at phone width. Don't loop on screenshots.
- **Limits**: 64 MB per publish, 15 MB per binary file, 255 files per publish. `process.ts` warns.
  A republish of the same file path keeps already-uploaded images (files left out are kept).
- **Never call a trade invisible.** Report the numbers and the floor; the user judges the pictures.
