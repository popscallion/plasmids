# Reviewer-prior catalog

The panel members `/document-council` can draw on. Each is a **prior** — a lens that *wants something specific* — so that pairing two of them produces productive disagreement.

Populated empirically across runs. Each entry is a prior that proved useful on a real document — NOT speculation.

**Update rule:** append only. One entry per prior. Never rewrite prior entries; recency + the dated anchor break ties. Format:

```
### <prior-name>
- Lens: <what it optimizes for / wants>
- Catches: <the class of problem it surfaces>
- Pairs against: <the opposing prior it's most productive with>
- Discovered on: <doc-type + date>
```

---

## Entries

### coverage-auditor
- Lens: literal requirements coverage — reads the target spec, brief or requirements with the document beside it and checks off what's addressed.
- Catches: requirement gaps, unaddressed asks, strengths the document fails to state. Reads absence as risk → prescribes *adding*.
- Pairs against: stakeholder-skeptic.
- Discovered on: a long-form document.

### stakeholder-skeptic
- Lens: the actual decision-maker's first-read impression — does the document make them *believe* it, or does anything ring hollow / over-reach / mismatch the audience.
- Catches: over-claim, padding, hollow abstraction, credibility wobbles, signs the text was written to please rather than to inform. Reads over-claim as risk → prescribes *cutting*.
- Pairs against: coverage-auditor. (Their collision yields "tighten the front, enrich the back" — neither would propose it alone.)
- Discovered on: a long-form document.

### micro-consistency
- Lens: sentence/claim-level internal consistency — every "this/that/it/both" has a clear antecedent; claims set up are paid off; terminology is stable.
- Catches: orphaned/dropped threads, claims asserted-then-abandoned, repeated-phrase wobble, connectives that don't hold.
- Pairs against: macro-architecture.
- Discovered on: a long-form document.

### macro-architecture
- Lens: the document as an *argument* across paragraphs — promise/payoff, paragraph necessity, integration of new material, arc shape.
- Catches: bolted-on sections, lopsided "braids" (a promised thread that goes dark), reset-vs-accumulate between paragraphs.
- Pairs against: micro-consistency.
- Discovered on: a long-form document.

### cold-first-reader
- Lens: a busy reader on a SINGLE linear pass, no re-reading. Pure first-pass followability.
- Catches: places where the thread is lost, backtracking needed to resolve a reference, an idea that must be held across a paragraph gap. Diagnostic only — does not rewrite.
- Pairs against: cohesion-architect (diagnosis vs. proposed cure).
- Discovered on: a long-form document.

### referent-auditor  *(bundled as an agent: `agents/referent-auditor.md`)*
- Lens: systematic referential integrity — enumerate EVERY referring expression (pronouns, demonstratives, definite descriptions) and score certainty each resolves to an already-introduced antecedent of the right type.
- Catches: the class plain style/voice review misses — a reference that reads smooth but points at the wrong thing, a not-yet-introduced thing, or a different-type thing (e.g. "the model" meaning a statistical model in one paragraph and a physical scale model in the next). Forward-references, type-mismatches, two-antecedent pronouns, long reach-backs.
- Pairs against: cohesion-architect (locate/score vs. fix).
- Discovered on: a long-form document — invented because three prose passes missed a referent-type error.

### cohesion-architect  *(advisory — screen against fragmentation)*
- Lens: full de-anchored rewrite optimizing referential clarity + paragraph flow.
- Catches: long reach-back references, vague demonstratives. BUT a single-objective rewriter: will fragment a threaded narrative into self-contained blocks if unguarded. Treat output as advisory; screen for narrative fragmentation; decline over-fixes.
- Pairs against: cold-first-reader / referent-auditor (it proposes, they verify the proposal didn't break the thread).
- Discovered on: a long-form document.

### prose-craft
- Lens: line-editing — transitions, sentence rhythm, eliminating seams from a multi-pass edit history.
- Catches: stiff/nominal openers, awkward joins, fragments left by targeted edits.
- Pairs against: voice-fidelity (mechanics vs. authorial sound).
- Discovered on: a long-form document.

### voice-fidelity
- Lens: does it sound like THIS author — reads the author's voice profile / anchor samples and judges fidelity, not generic "good writing."
- Catches: drift into generic-academic or LLM-default voice; ALSO **protects** the author's signature moves that a cold reader would wrongly "fix" as AI tells. (Information-asymmetry note: the cold reader must NOT see the profile; the voice-fidelity reviewer must.)
- Pairs against: cold-first-reader / cold AI-tell reader.
- Discovered on: a long-form document.
- Note: if a voice-alignment skill is installed, its red team covers this role — use it instead.

### terminological-realist (adjudicating third)
- Lens: what is the ACTUAL formal object the artifact/method produces, what is it correctly *called* in the relevant technical field, and does the naming stay consistent with sibling documents. Cares about defensibility AND cross-doc consistency, not about winning either rhetorical extreme.
- Catches: term-of-art collisions (a term that means something stricter in a neighboring field), false formal implicatures ("DAG" implies acyclic; "graph" does not), and noun inconsistency across related documents. Resolves skeptic↔advocate deadlocks by answering the *empirical terminology question* underneath the taste fight.
- Pairs against: stakeholder-skeptic (wants narrowing) + an advocate for the author's intent, or coverage-auditor (wants breadth) — it is the deciding third that converts a 1–1 taste split into a defensible synthesis (typically "keep the precise noun, carry the ambition in a subtitle/scope clause").
- Use: breaks a deadlock between a skeptic and an advocate for the author's intent by establishing which candidate term was formally correct for the object.

### structural-proposer (Phase 1 divergence)
- Lens: generates a genuinely different *architecture* for the whole document (e.g. bottleneck-cascade / project-anchored / integrated-prose / inverted-pyramid), or a different *thematic* anchor.
- Catches: nothing — it's divergent, not evaluative. Run N in parallel to explore the structure space before refining within one. Archive the alternates.
- Pairs against: the user's judgment (they pick/hybridize).
- Discovered on: a long-form document (4 structural proposers + 3 thematic-anchor agents).
