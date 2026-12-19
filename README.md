# plasmids

Five skills for [Claude Code](https://code.claude.com/docs/en/skills). Each folder under `skills/` is the whole skill: it needs nothing outside itself and finds its own files through `${CLAUDE_SKILL_DIR}`, so a copy works wherever you put it. Where a skill can use something you may already have (another skill, an MCP server), its `SKILL.md` says what it is for and what still works without it.

| Skill | What it does |
|---|---|
| [`context-gauge`](skills/context-gauge/) | Reports how full the current session's context window is, as a number and as a yes/no predicate for a save-and-resume step. Reads the live transcript; writes nothing. |
| [`delegate`](skills/delegate/) | Hands a scoped, structured task to another vendor's agent (the Codex CLI today), checks the output against a JSON schema, and keeps a receipt of each run. |
| [`document-council`](skills/document-council/) | Takes a document from rough to final with a council of reviewer agents with opposed priors, one round at a time (content, structure, cohesion, voice), with you deciding each round. Bundles a referent-integrity auditor agent. |
| [`preflight`](skills/preflight/) | Audits a SvelteKit site's production readiness (other frameworks are detected but not yet profiled; its fixes and templates are SvelteKit-only): static and curl checks, then optional headless-browser checks (hydration, console, WebGL, Lighthouse, axe, bundle, security), then optional launch submissions in a browser you watch. Offers safe auto-fixes. |
| [`sweep-matrix`](skills/sweep-matrix/) | Builds a grid of captures, variants by positions, each diffed against a reference row, with a loupe for flipping, blinking and difference maps. For parameter sweeps and visual A/B comparisons. |

## Install

Copy a skill's folder into your personal skills folder, or into a project's:

```bash
cp -R skills/preflight ~/.claude/skills/
cp -R skills/preflight path/to/project/.claude/skills/
```

Each `SKILL.md` lists what it needs under **Requires** (a CLI, Bun, Playwright, an MCP server). `document-council` can spawn its auditor by name if you also copy `skills/document-council/agents/referent-auditor.md` into `~/.claude/agents/`; without that it runs the same prompt through a general-purpose agent.

## Tests

Each skill has its own, with no network and nothing written outside a temporary folder:

```bash
bash skills/preflight/tests/run.sh
```

## How this is shared

See [`PROPAGULE.md`](PROPAGULE.md). MIT-0 ([`LICENSE`](LICENSE)).
