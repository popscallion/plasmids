# design.md — document-council

**Author context:** distilled from real long-form drafting sessions, each taken through many versions.

This file is the **why**. `SKILL.md` is the **how**. Read this before iterating the skill, so a change is informed by what was already considered and rejected.

## Problem it solves

Long-form editing-by-agent tends to fail in three recurring ways, all observed in the sessions it was distilled from:
1. **Wrong-target polish.** A full voice-alignment pipeline (multi-round red team) was once run on a draft whose *genre* was wrong for its reader. The machinery was excellent and the output worthless. Lesson: *a voice pass can match a voice; it cannot re-decide what the document is for.*
2. **Patchwork seams.** Iterating through many targeted edits leaves fragments — a concept introduced in one pass that the paragraph meant to pay it off (written in an earlier pass) never picks up. The worst kind: a referent error ("the model" meaning a statistical model in one paragraph and a physical scale model in the next) that survives several prose passes because each reviewer pattern-matched surface continuity, not referent type.
3. **Single-objective over-fitting.** An agent told to "rewrite for cohesion" will fragment a threaded narrative into self-contained blocks to make every reference local. The fix it proposes is locally right and globally wrong.

## The shape, and why

A **funnel**: Phase 0 purpose-gate → Phase 1 optional divergence → Phase 2 convergent rounds (content → structure → cohesion → voice), each round a pair of **opposed priors**, adjudicated with the user.

- **Opposed priors** because the signal is in the disagreement. A coverage prior reads absence as risk and prescribes *adding*; a credibility prior reads over-claim as risk and prescribes *cutting*. Neither alone would propose "tighten the front, enrich the back." The decision rule that fell out: **converged independent priors = structural (apply); divergence = taste (user decides).**
- **Coarse-to-fine, voice last** because polishing the cadence of a sentence you might cut for structure is wasted, and reference-checking prose you're about to rewrite is wasted.
- **Routing by uncertainty type** because the cheapest possible step — naming whether the live question is purpose / structure / coverage / cohesion / voice — prevents the most expensive mistake (running a refinement pipeline when the real uncertainty is genre).
- **The guard registry** because full de-anchored rewrites (which fix seams) will drift on protected phrasing unless the protections are carried as explicit hard constraints into each prompt. The cold-reader-vs-voice-profile split is the canonical case: a generic AI-tell detector flags the author's *real* voice as a tell; only a reviewer reading the voice profile knows to protect it.

## The referent-auditor

Those sessions showed that style and voice reviewers do **not** check referent *type-correctness* — smooth prose can point at the wrong or not-yet-introduced antecedent. A typical voice red team checks references, claim strength and drift in meaning, but **none** of it scores whether every pronoun / demonstrative / definite description resolves to an already-introduced antecedent of the right type. The referent-auditor fills that gap and is the skill's most reusable single artifact — it generalizes to any threaded document (proposals, specs, papers). Bundled as its own agent (`agents/referent-auditor.md`) so it can be invoked on its own.

## Rejected alternatives

- **Reinventing the voice tier inline.** Rejected where a voice-alignment skill is installed: it already *is* the council for voice. The skill uses it and adds only the referent-auditor, the one check such skills lack.
- **Running all dimensions in one pass.** Rejected — defeats coarse-to-fine; you cannot adjudicate a structural fork and a comma in the same breath.
- **Making the skill autonomous (apply without per-round adjudication).** Rejected — every substantive fork is a user decision; the skill's job is to *surface* the fork well, not to resolve it.
- **Guarding it like a tool that edits project-wide instruction files.** Rejected — document-council edits one *working document*, and every round is approved by the user. **Re-open if** a future version writes a project's instruction or state files.

## Open questions (deferred to future iterations)

- **Models.** Each panel prior's model comes from `SUBAGENT_MODEL_COUNCIL_<PRIOR>` when set, else the strongest model available: editorial judgment is load-bearing and councils are infrequent.
- **Fold the referent-auditor into a voice skill's red team?** It would centralize the check, but tie it to one voice skill. Kept standalone for portability.
- **Tier automation.** Tiers 1/2/3 are currently a judgment call; could be inferred from a `--tier` flag or from document stakes.
- **A fixture test.** Could add a fixture asserting "a panel always has ≥2 distinct lenses" so persona-collapse fails a test rather than rotting.

## Iteration protocol

The skill is meant to grow: new reviewer-priors and council failure-classes accumulate in `references/` (append-only) per SKILL.md §7. Structural changes to the funnel or the principles update *this file first* (record the new decision + why the old one was wrong), then SKILL.md.
