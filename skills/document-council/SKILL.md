---
name: document-council
description: Orchestrate a multi-agent editorial council that takes a document from rough to final — a purpose/genre gate first, optional divergent restructuring, then a convergent funnel of opposed-prior reviewer pairs (content → structure → cohesion → voice) adjudicated with the user each round. Includes a referent-integrity auditor that catches references pointing at the wrong or not-yet-introduced antecedent — the class plain style/voice review misses. Uses a voice-alignment skill for the voice tier when one is installed. Use when the user says "run a council on this", "council review", "workshop this draft", "polish this with agents", "multi-agent review of <doc>", or "/document-council". Do NOT use for: small mechanical fixes, single-pass proofreading, or source-code review (use /code-review).
argument-hint: "[target-doc] [--tier 1|2|3] [--diverge]"
disable-model-invocation: false
allowed-tools: Read, Edit, Write, Glob, Grep, Task, AskUserQuestion, Bash(test:*), Bash(ls:*), Bash(wc:*)
---

# /document-council — multi-agent editorial council

> The skill grows: refine it as more documents pass through the council (§7).
> **Read `references/reviewer-priors.md` and `references/failure-classes.md` BEFORE assembling a panel**, and run the Self-update loop (§7) AFTER the run.

**Purpose:** Drive a document from rough to final through a deliberately ordered set of agent councils. The unit of work is a *round*: dispatch 2–3 sub-agents with **opposed priors**, surface where they collide, adjudicate with the user, apply. The skill's value is in the ordering (fix purpose before structure before cohesion before voice) and in the opposition (the disagreement between priors is where the real decision lives).

## Core principles (load-bearing — violating them is how this fails)

1. **Fix the purpose before you optimize the artifact.** The most expensive failure is polishing a document whose genre/target is wrong. Phase 0 is non-skippable.
2. **Opposed priors, not "more reviewers."** Pick agents that *want different things*. Convergence between independent priors = a structural fix (apply confidently). Divergence = taste (the user decides).
3. **Coarse-to-fine, voice last.** Never voice-tune a sentence you might cut for structure, or check references on prose you're about to rewrite.
4. **Full de-anchored rewrites per round, not patchwork.** Targeted multi-pass edits create *seams* (a concept introduced in one pass; the paragraph that should pay it off was written earlier and never heard of it). Each rewrite agent re-derives the whole document from intent — but **within a carried guard registry** (§5) so protected phrasing and locked claims don't drift.
5. **The orchestrator adjudicates; agents propose.** A "rewrite for X" agent over-optimizes X (e.g. a cohesion agent will fragment a narrative to make every paragraph self-contained). Screen every proposal against the other priors and the guard registry. Decline over-fixes.

## Protocol

### Phase 0 — Purpose/genre gate (NON-SKIPPABLE)
Before any agent runs, establish with the user — **four questions at once: ask them in chat, as lettered options where options help (a four-question batch with free-text answers does not fit a form)**: **who reads this, what is their stance, what genre/register/length the genre wants, and what "done" means.** Record it as the run's north star. If the user already knows, confirm in one line and move on. If a draft exists that was optimized toward a *different* purpose, say so — sunk cost in prior polish is not evidence the target was right.

### Phase 1 — Diverge (OPTIONAL; only if structure/frame is unsettled)
When the right architecture isn't obvious, explore the space *before* refining within one:
- **Structural proposers** — spawn N de-anchored agents, each building a genuinely different architecture (e.g. bottleneck-cascade / project-anchored / integrated-prose / inverted-pyramid), or each anchored to a different *theme*.
- Present the alternates; the user picks or hybridizes. **Archive the roads not taken** (don't delete — a later re-decision may want them).
Skip this phase when the structure is already settled; jump to Phase 2.

### Phase 2 — Converge (the funnel, routed by where the uncertainty lives)
Run rounds in this order, but **only the rounds whose uncertainty is live** (see §3 routing). Each round: assemble the panel from `references/reviewer-priors.md`, dispatch in parallel via `Task`, synthesize, adjudicate, apply.

| Round | Opposed-prior pair (default) | Catches |
|-------|------------------------------|---------|
| **Content** | coverage-auditor ↔ stakeholder-skeptic | requirement gaps vs. credibility/over-claim |
| **Structure** | micro-consistency ↔ macro-architecture | dropped threads, promise/payoff, bolted-on sections |
| **Cohesion** | cold-first-reader + **referent-auditor** (+ cohesion-architect, advisory) | followability + references resolving to the right, already-introduced antecedent |
| **Voice** | a voice-alignment skill if installed; else a cold-reader + voice-fidelity pair | AI tells, tonal drift, voice-fidelity |

**Panel models.** Each panel prior's model: the environment variable `SUBAGENT_MODEL_COUNCIL_<PRIOR>` if you have set one to pin it (e.g. `SUBAGENT_MODEL_COUNCIL_COVERAGE_AUDITOR=opus`), else the strongest model available (editorial judgment is load-bearing; councils are infrequent). Spawn `subagent_type: Explore` for the synthesis-only priors, and the referent-auditor as below.

### Phase 3 — Adjudication loop (every round)
Synthesize the panel into a short report: where they **converged** (recommend applying), where they **diverged** (a fork for the user). Offer forks as lettered options in chat (not a form) (a fork set is multi-select), with a recommendation marked. The user adjudicates; you apply via a full rewrite under the guard registry, then screen the result against the other priors. Review with the user before the next round.

## 3. Routing — match machinery to where the uncertainty is

Diagnose the *type* of uncertainty first; it's the cheapest step and prevents the most expensive mistake:
- "What is this for?" → Phase 0 only. No council helps.
- "Which structure/frame?" → Phase 1 diverge.
- "Does it say the right things / cover what the brief asks?" → Content round.
- "Does it hold together / any dropped threads?" → Structure round.
- "Can a first reader follow it / do the references resolve?" → Cohesion round (+ referent-auditor).
- "Does it read clean / sound like the author?" → Voice round.

Dispatch a round **in response to a precise diagnostic**, never preemptively. Generic "make it better" passes spiral; targeted rounds converge.

## 4. Tiering (match cost to stakes)

- **Tier 1 (any draft):** referent-auditor + one cold first-read. Cheap, catches the worst.
- **Tier 2 (goes to a stakeholder):** + the opposed-prior content and voice pairs, adjudicated.
- **Tier 3 (high-stakes, under the user's name):** the full funnel + claim-verification scout (below).

## 5. The guard registry (carry into EVERY agent prompt)

Before dispatching any rewrite agent, assemble and pass an explicit registry so full rewrites don't drift:
- **Locked content** — claims/examples/structure the user has settled.
- **Protected phrasing** — the author's signature phrases a cold reader might "fix" as an AI tell. (Voice-fidelity, reading the author's profile, identifies these; the cold reader, by design, does not.)
- **Hallucination guard** — what must NOT appear (unverifiable claims, confidential material, anything not in the source of truth).
Rewrite agents work freely *within* these hard constraints.

## 6. Claim verification (Tier 3 / any claim going out under the user's name)
When a claim's strength is uncertain, do not guess: interview the user for specifics, then dispatch a **read-only scout** against the real artifacts (repositories, source documents, records) to verify and **calibrate the altitude to what is defensible**. A scout that *downgrades* a claim ("design-stage, not shipped") is doing its job.

## 7. Self-update loop (run at END of every invocation)

When you discover a **new reviewer-prior** that caught something the existing panel missed, append it to `references/reviewer-priors.md` (append-only, one dated entry). When the **council itself fails** (false consensus, a reviewer rubber-stamps, a single-objective agent fragments the work), append a class to `references/failure-classes.md` with `detect_keywords` + a falsifiable `validation` recipe. **Never rewrite prior entries — append only; recency + the dated anchor break ties.** Rationale for *why* a prior or rule exists lives in `design.md`, not here.

## 8. Actionable findings (closing output — MANDATORY)

A council surfaces concrete follow-on work (a claim to verify, a structural fix deferred to a later pass, a source to chase) that the user settles for the *document* but which then dies because nothing tracked it. At the END of every invocation, emit a `## Actionable findings` block classifying each consensus finding that implies work BEYOND this document into exactly one disposition:

- **PROMOTE** — name the action + a one-line acceptance criterion; the user puts it wherever the project tracks work.
- **DEFER** — with a reason (so "consciously parked" ≠ "forgot").
- **NO ACTION** — resolved within this pass.

Empty block permitted (NONE — purely-editorial pass); the header is the forcing function. The council never writes to a tracker itself (the user decides, same as every other fork).

## Composition & graceful degradation
- **Voice tier:** if a voice-alignment skill is installed, invoke it (Skill tool) for the voice round rather than reinventing it. If none is, run a cold-reader + voice-fidelity pair inline.
- **Voice profile:** probe for a voice profile (e.g. `**/voice_profile.json`). Present → the voice-fidelity reviewer reads it (and keeps the **information-asymmetry rule**: cold/AI-tell reviewers never see it). Absent → degrade to generic AI-tells + tonal review only.
- **referent-auditor agent:** bundled at `agents/referent-auditor.md`. Spawn `subagent_type: referent-auditor` where the harness has it installed; otherwise spawn `general-purpose` with the prompt from `${CLAUDE_SKILL_DIR}/agents/referent-auditor.md`.

## When to invoke
- "run a council on this", "council review", "workshop this draft", "polish this with agents", "multi-agent review of <doc>"
- "/document-council"

## When NOT to invoke
- Small mechanical fixes or a single proofreading pass (just do it).
- Source-code review (use `/code-review`).
- When the purpose itself is unresolved and the user isn't ready to decide it — settle Phase 0 conversationally first.

## Sources
- `references/reviewer-priors.md` — the panel catalog (read before assembling; append after).
- `references/failure-classes.md` — the council's own failure modes (read before; append after).
- `design.md` — why the funnel and the priors are shaped this way.
- `agents/referent-auditor.md` — the referential-integrity red-team agent (bundled; copy it into your agents folder to spawn it by name).
- A voice-alignment skill (if installed) — the composed voice tier.

## Tests

`bash "${CLAUDE_SKILL_DIR}/tests/run.sh"` checks the skill's own files are present and consistent (no agents are run).

---

## Summary
<3–7 bullets: which phases/rounds ran, the panel used, the key converged fixes applied, and the live forks the user adjudicated. Keep the heading even when there is nothing under it.>

## Follow-ups
<Actionable items or multi-branch decisions left open — next round, companion artifacts, claim verifications still needed. When batching several questions or offering a multi-select, present them as lettered options in chat (not a form). Plus: any new reviewer-prior or failure-class appended this run (§7). Keep the heading even when there is nothing under it.>
