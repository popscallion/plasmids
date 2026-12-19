# Council failure-class registry

The ways `/document-council` *itself* fails — not flaws in the document, but flaws in the reviewing process. Read before assembling a panel so you guard against them; append a new class when the council misfires.

This file holds **prescriptive recipes**, not incident history. Each entry tells a future run how to detect and avoid the failure. Dated incidents are the *empirical anchor* only.

**Update rule:** append only. Schema:

```
### <class-id>
- detect_keywords: <signals this is happening>
- failure: <what goes wrong>
- guard: <how to prevent / what to do instead>
- validation: <a falsifiable check that the guard worked>
- close_when: <condition under which this class is no longer a risk>
- empirical anchor: <dated incident that revealed it>
```

---

## Entries

### wrong-target-polish
- detect_keywords: "the pipeline already ran", "we have a polished draft", a long refinement history but no recorded purpose/genre decision.
- failure: a full refinement/voice pipeline is run on a document whose *genre or target reader* is wrong; the machinery is excellent and the output worthless.
- guard: Phase 0 purpose-gate is NON-SKIPPABLE. Before any agent runs, record who reads this and what genre/register the genre wants. Sunk cost in prior polish is not evidence the target was right.
- validation: the run's notes contain an explicit purpose/target statement dated at-or-before the first council round.
- close_when: never — this is the most expensive failure and the gate is permanent.
- empirical anchor: a multi-round voice-alignment run on a long-form draft whose genre turned out to be wrong, so the polish was wasted (a voice pass can match a voice; it cannot re-decide what the document is for).

### patchwork-seams
- detect_keywords: "apply just this edit", many small targeted edits across rounds, a concept that appears once and is never picked up again.
- failure: targeted multi-pass edits leave fragments — a concept introduced in one pass that the paragraph meant to pay it off (written earlier) never references.
- guard: rewrite agents REWRITE IN FULL, de-anchored, per round — re-derive the whole document from intent rather than patching lines. Carry the guard registry so protected phrasing survives the rewrite.
- validation: after a round, no concept introduced in the draft lacks a downstream payoff (a referent-auditor pass returns no orphaned-introduction flags).
- close_when: never — inherent to multi-pass editing.
- empirical anchor: a long-form document — a referent-type error ("the model" meaning a statistical model in one paragraph and a physical scale model in the next) survived three prose passes.

### referent-type-mismatch
- detect_keywords: a pronoun/definite-description that "reads smooth"; the same noun ("model", "system", "platform") used for two different things across paragraphs.
- failure: a reference resolves to the wrong, not-yet-introduced, or different-type antecedent; style and voice reviewers pattern-match surface continuity and miss it.
- guard: run the referent-auditor (cohesion round) — it scores referent type-correctness, which no style/voice prior checks.
- validation: every referring expression scores ≥ an agreed certainty threshold for resolving to an already-introduced antecedent of the right type.
- close_when: never — but the referent-auditor reliably catches it.
- empirical anchor: the same document (the case the referent-auditor was written for).

### voice-sanding
- detect_keywords: a cold/AI-tell reviewer flags a phrase as "manufactured", "too neat", "AI tell" — and that phrase is in the author's own voice.
- failure: a generic AI-tell detector run alone strips the author's *real* signature voice as if it were machine residue, flattening the document to anonymous-safe prose.
- guard: never run a cold AI-tell reviewer alone on a real author's writing. Pair it with a voice-fidelity reviewer that reads the author's profile and can PROTECT signature phrases. Apply only where BOTH agree; protect what the profile blesses. Maintain information asymmetry (cold reviewer never sees the profile).
- validation: the guard registry's "protected phrasing" list is non-empty when a voice round runs on an authored document, and no protected phrase was cut without explicit user sign-off.
- close_when: never.
- empirical anchor: the same document — the cold reader flagged two of the author's own signature phrases as AI tells; the voice profile identified them; protected.

### single-objective-fragmentation
- detect_keywords: a "rewrite for X" agent (cohesion, concision, clarity) whose output reads choppier / more disconnected than the input.
- failure: an agent told to optimize one objective over-fits it — e.g. a cohesion agent fragments a threaded narrative into self-contained blocks to make every reference local, severing the connective tissue.
- guard: treat single-objective rewrite output as ADVISORY. Pass the agent an explicit "do not fragment the through-line" guardrail, and screen its output against the other priors before applying. The orchestrator adjudicates; the agent proposes.
- validation: the through-line (named in the guard registry) is still traceable end-to-end after applying the agent's changes.
- close_when: never — inherent to single-objective rewriters.
- empirical anchor: the same document — cohesion-architect proposed a coined abstraction and an antecedent-link that stiffened the prose; declined, since single-objective output is advisory.

### false-consensus
- detect_keywords: all panel agents agree quickly and completely; the panel was assembled from near-identical priors or the same base prompt.
- failure: agents converge not because the fix is right but because they share a prior/model — convergence is read as signal when it's just correlation.
- guard: assemble OPPOSED priors (from reviewer-priors.md), not "more reviewers." Convergence is only meaningful between genuinely different lenses. If two agents share a lens, their agreement is one vote, not two.
- validation: every panel has ≥2 distinct lenses (per reviewer-priors.md entries); a round's "converged" findings come from agents with different `Lens:` lines.
- close_when: never.
- empirical anchor: design-time principle (the source sessions relied on opposed pairs throughout); no in-the-wild incident yet — confirm/falsify on future runs.

### preemptive-round
- detect_keywords: dispatching a council round without a specific user diagnostic; "let's just run all the rounds."
- failure: running rounds the document doesn't need spirals (generic "make it better" never converges) and burns tokens/attention.
- guard: route by uncertainty type (SKILL.md §3). Dispatch a round only in response to a precise diagnostic; skip rounds whose uncertainty isn't live.
- validation: each dispatched round traces to a named, precise diagnostic in the run notes.
- close_when: never.
- empirical anchor: the source sessions converged precisely because each round answered a specific re-framing, never "improve it generally."
