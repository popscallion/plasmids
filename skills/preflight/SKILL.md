---
name: preflight
description: Audit a website's production-readiness against the 2026 consolidated checklist (5 domains × P0/P1/P2). Tier 1 static + curl, Tier 2 headless Playwright (hydration, console, WebGL, Lighthouse, axe, bundle, security), Tier 3 user-visible Chrome MCP for one-time launch submissions. Audit + offer high-confidence auto-fixes; AskUserQuestion for substantive items; emit manual launch checklist for out-of-band steps.
metadata:
  created: 2026-05-21
  references:
    - references/checklist-2026.md         # canonical checklist
    - references/ai-crawler-strings-2026.md
    - references/wcag-22-new-criteria.md
    - references/csp-recipes.md
    - references/og-platform-ceilings.md
    - references/launch-protocol.md        # Tier 3 user-in-the-loop framework
    - references/skill-internal-failures.md
---

# Preflight — production-readiness audit

**Purpose:** verify a website is production-ready against the 2026 consolidated checklist; offer high-confidence auto-fixes; elicit decisions on substantive items via `AskUserQuestion`; emit a manual launch checklist for out-of-band steps.

**Three-tier model:**

| Tier | Mechanism | Cost | Default? |
|---|---|---|---|
| **1** | curl + filesystem | <5s | Yes |
| **2** | Playwright headless + Lighthouse + axe-core | 60-120s | `--full` opt-in |
| **3** | `mcp__chrome__*` against CDP-attached Chrome | varies, human-in-loop | `--launch` opt-in |

The skill is **deterministic at Tiers 1-2 (pure scripts, no sub-agents) and interactive at Tier 3** (AskUserQuestion per substantive item).

---

## Invocation surfaces

| Surface | Trigger | Behavior |
|---|---|---|
| **On-demand** | User invokes `/preflight` (or variants below) | Standard run; produces gap report |
| **Your own hook or CI (not installed by the skill)** | A pre-commit hook or CI job you write runs a script such as `preflight-local.sh` | Must aggregate the findings itself; see the next section |

### Consuming preflight findings outside the orchestrator (fail-closed wrapper REQUIRED)

`preflight-*` scripts are **emitters**: they write JSON-line findings to stdout and exit 0 even when a finding is `status:fail`, because pass/fail aggregation is the orchestrator's job (Claude reading the findings). Any consumer that runs a preflight emitter outside the orchestrator — a CI gate, a deploy webhook, a cron — and treats the script's **exit code** as the verdict gets a silently error-OPEN gate: the script exits 0, the gate goes green, and a dead site ships. The failure mode is invisible (a green check on a broken deploy).

**Required pattern for any out-of-orchestrator consumer:** aggregate the findings yourself and force a non-zero exit on failure — grep the JSON-line output for `priority:P0` + `status:fail` and `exit 1` if any match. Do NOT treat the emitter's own exit code as the gate verdict.

## CLI variants

| Variant | What it runs |
|---|---|
| `/preflight` (default) | Tier 1 local only |
| `/preflight --live <url>` | Tier 1 local + Tier 1 live (curl against deployed URL) |
| `/preflight --full` | Tier 1 + Tier 2 (Lighthouse, axe-core, hydration, console, WebGL, bundle, security) |
| `/preflight --launch` | Tier 3 user-visible Chrome MCP submissions (gated by 6-point pre-flight) |
| `/preflight --domain <seo\|perf\|a11y\|security\|pwa>` | Single-domain focused audit |
| `/preflight --fix-trivial` | After audit, batch-offer auto-fixes |
| `/preflight --refresh-references` | Also fetch the sources behind stale reference docs and report drift (Step 0.5a) |
| `/preflight --profile preview\|staging\|production` | Override verdict-softening profile (default: auto-detect from BASIC_AUTH presence) |

### Running the scripts (agents — read this first)

The Bash tool starts a fresh shell for each call, so a variable set in a terminal is not there and the current folder is the project's, not this skill's. Run every script by its full path inside this skill's folder:

```bash
bash "${CLAUDE_SKILL_DIR}/scripts/preflight-local.sh" .
```

The scripts find their own templates and references from where they sit, so the skill works wherever it is installed.

---

## Self-maintenance — extending the skill when you hit an unhandled stack (MANDATORY for the running agent)

This skill is **layered**, and the running agent is responsible for keeping it current. When you run `/preflight` in a project and detect a stack element the skill does not yet handle, do NOT silently skip it — route it through this protocol.

### The two layers

| Layer | Lives in | Scope | Who benefits |
| --- | --- | --- | --- |
| **Central skill** | this skill's folder (`${CLAUDE_SKILL_DIR}`) | Generalizable checks, recipes, platform support | Every project that runs `/preflight` |
| **Project-local override** | `<repo>/.claude/preflight.local.yml` | Repo-specific thresholds, skip rules, expected values | This repo only |

### Stack detection (do this every run)

Before auditing, fingerprint the project so you know what the skill must cover:

| Dimension | How to detect |
| --- | --- |
| **Framework / adapter** | `svelte.config.js` adapter (`adapter-static`, `svelte-adapter-bun`, `adapter-node`, `adapter-cloudflare`, `adapter-vercel`, `adapter-netlify`) |
| **Hosting platform** | `render.yaml`, `wrangler.jsonc`/`wrangler.toml` (Cloudflare), `vercel.json`, `netlify.toml`, `fly.toml`, `Procfile`, `.do/app.yaml` |
| **Deploy trigger** | platform git-integration (auto on push) vs `deploy` step in `.github/workflows/*` (CLI/API) |
| **Services** | analytics (Plausible/GA/Umami), embeds (YouTube/Vimeo), auth (`BASIC_AUTH_*` in `hooks.server.*`) |

**Executable (Framework + Hosting rows):** `bash "${CLAUDE_SKILL_DIR}/scripts/detect-stack.sh" [repo]` emits a validated descriptor JSON — `{framework, adapter, host, staticDir, routeConvention, hydrationProbe}` — resolving framework/adapter from the config and `staticDir`/`routeConvention`/`hydrationProbe` from `references/stack-profiles.yml`. On unknown/partial/unparseable detection it emits a loud `X.stack.*` finding + non-zero exit (never a silent/partial descriptor) — exit-code contract in the script header. Conditional adapters (`isStatic ? static : bun`) report `adapter: conditional`; a repo with no host config reports `host: unknown` with a soft finding. Prefer it over ad-hoc detection. (`preflight-local.sh`, `preflight-hydration.ts` and `report.sh` run it themselves to pick up the framework's paths, hydration probe and preview-gate files; host CSP-delivery and serve-command fields are not in the descriptor.)

### GATE: unhandled-stack decision procedure

When detection surfaces something the skill has no check/recipe for (a new platform, a new adapter's CSP-delivery quirk, a new service's CSP needs, a deploy mechanism the skill has no check for):

1. **Classify**: is this **generalizable** (other projects on this stack would hit the same gap) or **project-specific** (one-off threshold/idiom)?
2. **Generalizable → offer a central patch.** Surface to the user: *"`/preflight` doesn't yet handle `<X>`. I recommend extending the skill itself so every project gets it."* Produce a concise brief (what's unhandled, proposed check/recipe, evidence/repro, which script/recipe file). Do NOT edit the skill's folder from a session working in the audited project — give the brief to the user. If your copy of this skill is shared across projects, the fix belongs in that shared copy, made from where it is kept.
3. **Project-specific → offer a local extension.** Propose a `.claude/preflight.local.yml` override (skip rule + reason + expiry, or a threshold), per the override schema. This stays in the repo.
4. **Always present the recommendation + rationale and let the user choose** (central patch / local override / defer). Never auto-apply a central skill change from a consumer repo; never bury an unhandled gap.

This is how the skill stays current as the hosting/services stack grows: each run is an opportunity to either extend the skill's single shared copy (centrally, once) or record a deliberate local exception — chosen explicitly, never by silent omission.

---

## Step 0 — before anything is changed

Only `--fix-trivial` (edits files in the project) and `--launch` (acts on outside services) change anything; read-only audits skip this step. Before `--fix-trivial`, check that its edits can be reviewed and undone:

```bash
git rev-parse --is-inside-work-tree      # must print true: fixes outside git cannot be reviewed or undone
git status --porcelain                   # the files the fixes touch must have no uncommitted changes
git fetch --quiet && git rev-list --count HEAD..@{upstream}   # must print 0 (no upstream is fine)
```

If any check fails, STOP and tell the user which one and why, before applying anything.

---

## Step 0.5 — Reference freshness check

Every `/preflight` invocation runs `bun "${CLAUDE_SKILL_DIR}/scripts/preflight-check-refs.ts"` in **passive mode** (no network calls, <1s). The script reads HTML-comment frontmatter from each reference doc (`last_verified`, `recheck_cadence_days`, `volatility`, `auto_check`, `sources[]`) and emits findings:

- **Fresh** (age < 75% of cadence) → P2 pass, informational
- **Aging** (75-100% of cadence) → P2 pass with "recheck approaching" warning
- **Stale** (age > cadence) → P2 fail with action hint
- **No frontmatter** → P2 fail asking to add schema

The references live in this skill's folder (`${CLAUDE_SKILL_DIR}/references/`), so every project that runs `/preflight` reads one copy. A stale finding surfaces in the audited project's report; the reference itself is updated where the skill is kept, not in the audited project.

### Step 0.5a — Active refresh (opt-in via `--refresh-references`)

When user runs `/preflight --refresh-references`, run `bun "${CLAUDE_SKILL_DIR}/scripts/preflight-check-refs.ts" --refresh-references` (the script also accepts the short form `--refresh`); it enters **active mode**: for each ref doc with `auto_check: enabled` whose age > cadence, fetch each `sources[]` URL, compute a coarse fingerprint (length + first/last 200 chars), emit per-fetch findings for orchestrator review.

The script does NOT auto-edit reference docs — drift detection is mechanical; remediation is editorial. Orchestrator (Claude reading the findings) proposes specific edits, made where the skill is kept.

### Step 0.5b — Reference-doc frontmatter schema

```yaml
# Required HTML comment at top of each references/*.md:
last_verified: YYYY-MM-DD       # Date the doc's claims were verified against sources
recheck_cadence_days: <int>     # How often to recheck (90 HIGH, 180 MED, 365 LOW)
volatility: LOW | MEDIUM | HIGH # Drift rate of underlying knowledge
auto_check: enabled | disabled  # Whether --refresh-references should fetch sources[]
sources:                        # URLs whose content backs the doc's claims
  - https://...
  - https://...
notes: <free text>              # Optional context about cadence rationale
```

Volatility ratings (skill default cadence values):

| Volatility | Default cadence | Examples |
|---|---|---|
| HIGH (90d) | AI crawler strings, Tier 3 service URLs and page wording | Vendor docs change quarterly |
| MEDIUM (180d) | Lighthouse versions, OG platform ceilings | Annual-ish drift |
| LOW (365d) | WCAG 2.2 criteria, OWASP headers, OG spec | Multi-year stability |

---

## Step 1 — Load overrides

If `.claude/preflight.local.yml` exists, run `bash "${CLAUDE_SKILL_DIR}/scripts/compose-overrides.sh"` from the project's root and save its stdout (the resolved config as JSON; warnings go to stderr). Exit 1 means the YAML is malformed and 2 a skip rule without a reason: stop and tell the user. Exit 3 means a skip rule has expired: the JSON is still complete, so carry on and list the expired rule in the report. Schema:

```yaml
# .claude/preflight.local.yml
profile: production | staging | preview | archived

thresholds:
  lighthouse:
    performance: 0.90
    accessibility: 0.95
    seo: 0.95
    best-practices: 0.95
  bundle:
    main-js-kb: 200

skip:
  - rule: <finding id, e.g. A.P0.10b>
    reason: "<explanation>"
    expires: <YYYY-MM-DD>

verificationDnsApi: cloudflare | manual | <your-dns-provider>   # Tier 3 only
```

No script applies this config on its own; you (the agent running the skill) do:

- **`skip`** — when composing the report, list each finding a rule names with the rule's reason, instead of counting it as a failure.
- **`thresholds.lighthouse`** — pass the saved JSON to `preflight-lighthouse.ts` as `--thresholds=<file>`.
- **`thresholds.bundle.main-js-kb`** — pass it to `preflight-bundle.sh` as `--budget-kb=<n>`.
- **`profile`** — pass it to `report.sh` as `--profile <value>`.

Skip rules **MUST** include a `reason`; silent skips are a protocol violation. `extend` and `precommit` keys from older versions of this schema are not implemented; `compose-overrides.sh` reports and drops them. Details: [`overrides/README.md`](overrides/README.md).

---

## Step 2 — Tier 1 runs (always)

### Step 2a — Local checks

`scripts/preflight-local.sh` examines static repo state. `scripts/preflight-orphan-deps.sh` scans for orphan dependency references in CSS `@plugin`/`@import` and GLSL `#include` — catches the class of bug where source references survive package.json cleanup (a local build keeps passing on cached `node_modules`, so the break shows up only on the next clean install, often long after the cleanup).

`bash "${CLAUDE_SKILL_DIR}/scripts/preflight-intent-sweep.sh" .` scans the project's git-tracked source and config for hardcoded values that tie it to one machine or account (absolute home-folder paths, email addresses, platform deploy hostnames, the canonical domain repeated across many files) and reports them as P2 `X.intent.*` candidates; it never edits, so classify each with the user (central vs local, per the self-maintenance protocol above).

`scripts/preflight-local.sh` examines:
- `app.html` head completeness (charset, viewport, lang, title, description, OG full set, Twitter Card, JSON-LD presence, theme-color light+dark)
- `static/robots.txt` (presence, `Sitemap:` directive, AI bot policy decisions documented)
- `static/site.webmanifest` (populated, `name`, `short_name`, icons ≥192 + ≥512, maskable hint, `id` field)
- Sitemap presence (`static/sitemap.xml` or `src/routes/sitemap.xml/+server.ts`)
- Favicon stack (.ico, 16, 32, 180 apple-touch, 192, 512)
- `<html lang>` set
- `.gitignore` universal hygiene (.DS_Store, __MACOSX/, desktop.ini, Thumbs.db)

Output: structured findings per check.

### Step 2b — Live checks (if `--live <url>`)

`scripts/preflight-live.sh` runs against deployed URL:
- 200 OK at root
- `og:title`, `og:type`, `og:url`, `og:image` present and non-empty
- og:image fetches (200), has an `image/*` content type, and is under 300 KB (when the server sends its length)
- `twitter:card` present
- robots.txt served with a `Sitemap:` line; sitemap.xml served with `<loc>` entries, and a sample of those URLs (25 by default) return 200, are self-canonical and are not `noindex`
- An unknown path returns HTTP 404
- Security headers present (HSTS, X-Content-Type-Options, Referrer-Policy; Permissions-Policy and CSP, header or `<meta>`, as recommended)
- A restrictive CSP `script-src` alongside an inline `<script>` (a likely hydration block)

It does not check that favicon links resolve or that removed assets return 404; check those by hand if they matter.

Output: structured findings per check.

When the page's meta description is missing or outside 100-160 characters, `bun "${CLAUDE_SKILL_DIR}/scripts/preflight-describe.ts" <url>` drafts one from the page's title and first paragraph and reports it as an `A.describe.suggest` finding. It never writes a file: show the draft to the user, who edits and applies it by hand.

---

## Step 3 — Tier 2 runs (if `--full`)

Each Tier 2 check spawns its own Playwright headless Chromium. They do NOT use the Chrome started for Tier 3 — Tier 2 is intentionally ephemeral.

**Running the TypeScript checks.** Run each one with Bun by its full path, from the project's root, with the deployed (or `vite preview`) URL: `bun "${CLAUDE_SKILL_DIR}/scripts/preflight-hydration.ts" <url>`. Bun resolves `import '@playwright/test'` from the script's own folder, not from the working directory, so a copy installed in the audited project is not found (and with no `node_modules` above the script, Bun may try to download the package by itself). Install the packages once next to the skill:

```bash
cd "${CLAUDE_SKILL_DIR}" && bun add -d @playwright/test @axe-core/playwright && bunx playwright install chromium
```

This writes `package.json`, a lockfile and `node_modules/` into the skill's folder. `preflight-lighthouse.ts` needs no package: it runs the `lighthouse` command (see Step 3a).

### Step 3a — Lighthouse

`scripts/preflight-lighthouse.ts <url>` runs the `lighthouse` command against the target URL (deployed or `vite preview`); it looks in the project's `node_modules/.bin`, then on PATH, then in `~/.bun/bin`, and Lighthouse needs an installed Chrome or Chromium (`CHROME_PATH` can point it at Playwright's). It runs the mobile preset by default (`--preset=desktop` for desktop) and checks the built-in thresholds (mobile: perf 0.90 / a11y 0.95 / seo 0.95 / best-practices 0.95; desktop perf 0.95), or the ones in Step 1's JSON when given `--thresholds=<file>`. Its temporary report is deleted at the end unless `--keep-json=<file>` asks to keep a copy.

### Step 3b — Axe-core a11y

`scripts/preflight-axe.ts` uses `@axe-core/playwright` to scan key routes. Blocks on `serious`+. Reports `moderate`+ as warnings.

### Step 3c — Hydration health (two families)

`scripts/preflight-hydration.ts` checks two distinct failure modes in one Playwright load:

**Family 1 — NO_FCP / crawlability** (content only visible after JS reveal):
1. Fetches raw HTML via `fetch(URL)`; renders via Playwright (`networkidle`)
2. Compares `<body>` text length before/after hydration (delta ratio)
3. Flags JS-gated visibility (`opacity-0` body/h1, `visibility:hidden`)

**Family 2 — dead hydration** ("renders but never wakes up"):
4. Probes for the SvelteKit bootstrap global; if absent AND the page threw at
   load (CSP violation / pageerror), emits `B.hydration.dead` **P0** with
   root-cause attribution (CSP → points to Recipe S).

Family 2 exists because Family 1 is **blind** to CSP-blocked hydration: when
the inline bootstrap is blocked, no content is added post-hydration, so SSR ==
DOM and the delta ratio passes (false green). The bootstrap probe is the only
signal. A hand-written header CSP (for example `csp-recipes.md` Recipe B's
policy delivered as a header instead of through `kit.csp`) blocks SvelteKit's
bootstrap while SSR still paints, FCP fires and Lighthouse stays green, so no
other check sees it. Generic
console/CSP/network capture lives in Step 3d (`preflight-console.ts`); this
module does not re-emit those, only the positive hydration determination.

### Step 3d — Console capture

`scripts/preflight-console.ts <url> [route …]` loads the root, plus each route passed after the URL (e.g. `/about`; pass one detail route yourself, since it finds none on its own); captures:
- `page.on('console')` — all console events
- `page.on('pageerror')` — uncaught errors
- `page.on('requestfailed')` — failed network requests
- `securitypolicyviolation` event — CSP violations

Reports errors as findings; warnings as informational.

### Step 3e — WebGL context

`scripts/preflight-webgl.ts`:
1. Navigates to root via Playwright
2. Evaluates `canvas.getContext('webgl2')` on all canvases
3. If `window.__THREE_DEBUG__` present (three.js sites that expose it), queries scene graph
4. Reports failed contexts or scene init errors

### Step 3f — Bundle size

`scripts/preflight-bundle.sh` runs after `bun run build`; gzips JS chunks; asserts main < threshold from override or 200 KB default.

### Step 3g — Security headers

`scripts/preflight-security.sh` curl -I against deployed URL; asserts:
- `Strict-Transport-Security` present with `max-age >= 31536000`; `includeSubDomains` present (P1); notes `preload`
- `Content-Security-Policy` header present (P1) and naming each of `frame-ancestors`, `form-action`, `base-uri`, `object-src` (P0 each); fails on `'unsafe-eval'` (P1)
- `X-Content-Type-Options: nosniff`
- `Referrer-Policy` present
- `Permissions-Policy` present (P1)

It checks that directives and headers are present, not their values: `frame-ancestors *` or `Referrer-Policy: unsafe-url` passes. Compare the values with `references/csp-recipes.md` yourself and report a weak one as a finding.

---

## Step 4 — Tier 3 runs (if `--launch`)

Tier 3 is interactive. See [`references/launch-protocol.md`](references/launch-protocol.md) for the canonical user-in-the-loop framework and per-service playbooks.

### Step 4a — Invoke control plane

```bash
bun "${CLAUDE_SKILL_DIR}/scripts/preflight-launch.ts" <url> --services=gsc,bing,hsts,fb,linkedin
```

Run it from the project's root. The script:
1. Discovers Chrome's DevTools (CDP) endpoint: the `BROWSER_CDP_URL` environment variable if set; otherwise a `.shared-browser.lock.json` file in the project's root holding `{"chromeCdpUrl": "http://127.0.0.1:9222"}` (`cdpUrl` is accepted as an alternative key), which any script of yours that starts Chrome may write. With neither, start Chrome with remote debugging (`--remote-debugging-port=9222` and its own `--user-data-dir`) and set `BROWSER_CDP_URL=http://127.0.0.1:9222`.
2. Pings CDP `/json/version` to verify Chrome alive
3. HEAD-checks each requested service's page and holds back any that return 404, 410 or 5xx (`Z.launch.retired.<service>`)
4. Builds structured `actions[]` plan per requested service (default services: `fb,linkedin`; X is retired, see launch-protocol.md section F)
5. Emits `Z.launch.batch` JSON-line with full plan in the `fix` field (the orchestrator parses this)

If gates 1-2 fail → fall through to manual launch checklist. NOT a hard error.

### Step 4b — Orchestration loop (Claude executes via `mcp__chrome__*`)

The orchestrating skill parses `Z.launch.batch` to get `submissionPlans[]` and `cachePlans[]`. Two interaction modes:

**Submission group** (high-trust, IRREVERSIBLE for HSTS preload):
For each plan in `submissionPlans`:
1. Run actions in sequence (`open`, `wait`, `gate-4-login-wall`, `gate-3-account`, `gate-5-challenge`, `fill`, `screenshot`)
2. At `gate-6-approval` action: **per-service `AskUserQuestion`** with the plan's `question` and the screenshot evidence
3. If `level: 'irreversible'` (HSTS preload): require explicit "Approve" string from user; do NOT default-to-approve on ambiguous response
4. After approval, run remaining `click` + `verify` + `screenshot` + `close`
5. Record audit row

**Cache-refresh group** (low-trust, idempotent):
- **Single batched ask IN CHAT at start** (a batch with a multi-select does not fit a form, so ask in chat, not with `AskUserQuestion`): "Refresh validator caches on `<URL>` for [FB, LinkedIn]? Approve all / Approve subset / Skip all"
- For each approved service in `cachePlans`, run actions in sequence (no per-service gate-6 since approval was batched)
- Record audit rows

### Step 4c — Escalation on gate failures

When `gate-4-login-wall` or `gate-5-challenge` fires mid-batch:
1. **DO NOT halt the whole batch** — skip THIS service only
2. Record `LOGIN_WALL` or `SECURITY_CHALLENGE` in audit log with the service-specific runbook
3. Continue to next service
4. At end of batch, surface ALL halted services in a SINGLE follow-up IN CHAT as lettered options (a batch does not fit a form):

```
"Sign in to these services in CDP-Chrome and re-run /preflight --launch --services=<halted-list>:
- LinkedIn (https://linkedin.com/login)
- Bing Webmaster (https://www.bing.com/webmasters)
Acknowledge / Investigate further"
```

This avoids one-service-halts-everything anti-pattern. Lets the user batch re-auth.

### Step 4d — Mapping action `kind` to `mcp__chrome__*` calls

The Chrome DevTools MCP server works on a snapshot model: `take_snapshot` returns the page's accessibility tree, each element with its role, name, text and a `uid`; `fill` and `click` take that `uid` (not a CSS selector), and `wait_for` waits for text. The plan's `fill` and `click` actions name a `role` and an optional `name` (a case-insensitive part of the element's accessible name or text); find the one matching element in a fresh snapshot and use its uid. If none or several match, halt this service and record what the snapshot showed. Where your server version takes a `pageId`, pass the id of the page this service opened.

| Action `kind` | MCP call(s) |
|---|---|
| `open` | `mcp__chrome__new_page` with `url` |
| `wait` | `mcp__chrome__wait_for` with `text: [<text>]` and `timeout` = the action's `timeoutMs` |
| `gate-4-login-wall` | `mcp__chrome__take_snapshot` (search its text) + `mcp__chrome__evaluate_script` with `() => location.href`; match against the login patterns in launch-protocol.md |
| `gate-3-account` | `mcp__chrome__take_snapshot`; find the account button and compare its name with `expectedAccount` |
| `gate-5-challenge` | `mcp__chrome__take_snapshot` text against "verify"/CAPTCHA wording, plus `evaluate_script` listing `<iframe>` `src` values (reCAPTCHA / hCaptcha / Cloudflare) |
| `fill` | `mcp__chrome__take_snapshot` → element with the action's `role` + `name` → `mcp__chrome__fill` with its `uid` and `value` |
| `click` | `mcp__chrome__take_snapshot` → element with the action's `role` + `name` → `mcp__chrome__click` with its `uid` |
| `screenshot` | `mcp__chrome__take_screenshot` with `filePath` = `<shots>/<label>.png`, where `<shots>` is a folder made once per run with `mktemp -d` |
| `gate-6-approval` | `AskUserQuestion` with screenshot evidence + plan's `question` text |
| `verify` with `text` | `mcp__chrome__wait_for` with `text: [<text>]`; the result determines audit-row OK/FAIL |
| `verify` with `role` | `mcp__chrome__take_snapshot`; OK if an element with that role is present |
| `close` | `mcp__chrome__close_page` |

Make the screenshot folder with `shots=$(mktemp -d "${TMPDIR:-/tmp}/preflight-launch.XXXXXX")`, not a fixed path: the screenshots show signed-in account pages. Delete it (`rm -rf "$shots"`) once the user has seen the audit log, unless they ask to keep it.

### Step 4e — Audit trail

Emit structured `## Launch actions log` per launch-protocol.md format:

```markdown
| Service | Action | Result | Evidence |
|---|---|---|---|
| GSC | submit sitemap.xml | OK — submitted <ISO ts>, row added | <shots>/gsc-result.png |
| Bing | submit sitemap | SKIPPED — user declined at gate-6 | — |
| HSTS preload | submit <HOST> | HALTED — eligibility failed: "max-age too short" | <shots>/hsts-eligibility.png |
| FB | scrape again | OK — Time Scraped: <ts> | <shots>/fb-refreshed.png |
| LinkedIn | inspect | LOGIN_WALL — user must sign in | <shots>/linkedin-login.png |
```

### Step 4f — Tool-family discipline (NON-NEGOTIABLE)

ALL Tier 3 actions use `mcp__chrome__*` (the Chrome DevTools MCP server, attached to the Chrome started with remote debugging). NEVER use `mcp__claude-in-chrome__*` (an extension in the user's everyday Chrome) — risk of routing to wrong account. If CDP-Chrome down, halt and surface to user; do NOT fall through to extension MCP.

See [`references/launch-protocol.md`](references/launch-protocol.md) for full per-service playbooks with the elements to find in each snapshot, escalation conditions, and per-service gotchas (e.g., Bing requires absolute URL where GSC accepts relative). X's Card Validator is no longer a service: X retired its preview, so there is nothing left to automate (section F there).

---

## Step 5 — Compose report

Pipe every finding (JSON lines) into `bash "${CLAUDE_SKILL_DIR}/scripts/report.sh" --mode <mode> [--profile <profile>] [--site <name>]`, from the project's root. It produces a single markdown report (sections with nothing in them are left out):

```markdown
# Preflight Report — <site> @ <commit-sha>

**Mode:** local | live | full | launch
**Profile:** <production|staging|preview|archived>
**Verdict:** READY | NEEDS-WORK | CRITICAL
**Counts:** P0 <n> pass / <n> fail · P1 … · P2 …
**Generated:** <ISO time>

## P0 Findings (N fail)
| Domain | ID | Check | Detail | File | Fix hint |

## P1 Findings (N fail)
...

## P2 Findings (N fail)
...

## Fix candidates — mechanical text edits (N)
- ...

## Fix candidates — needs design or content input (N)
- ...

## Next-tier improvements available (N)
- ...

## Manual launch checklist
(out-of-band steps that cannot be audited from the repo)
- [ ] ...
```

`report.sh` does not apply skip rules. Before showing the report, take findings named by a `skip` rule out of the failures and list them, with their reasons (and any expired rule), yourself. Add a note of anything that suggests the skill itself is out of date (a stale reference, an unhandled stack), for the user to pass on to whoever keeps the skill.

---

## Step 6 — Interactive resolution

### Step 6a — Batch trivial auto-fixes

Single `AskUserQuestion`:

```
Found N trivial fixes (all idempotent, all reversible).
- <fix 1 description>
- <fix 2 description>
...

Apply all / Apply subset / Skip all?
```

If "Apply all" or subset: from the project's root, pipe the selected finding IDs, one per line, into `bash "${CLAUDE_SKILL_DIR}/scripts/preflight-fix-trivial.sh"`. Idempotent.

The sitemap, robots and `Sitemap:` fixes need the site's canonical origin. The script takes it from `package.json` `"homepage"`, else a `<link rel="canonical" href="https://…">` in `src/`, else the `BROWSER_BASE_URL` environment variable (e.g. `BROWSER_BASE_URL=https://example.com`); with none of these it defers the fix rather than write a placeholder domain.

### Step 6b — Substantive items, per-domain

For each domain with P0 substantive findings, ONE ask IN CHAT with lettered multi-select options (a multi-select does not fit a form, so not `AskUserQuestion`):

```
Domain A (SEO) has 3 P0 substantive findings:
- (a) No sitemap — propose dynamic +server.ts (template available)
- (b) No canonical URL — propose dynamic from $page.url
- (c) AI bot policy unmade — propose Recipe B (block training, allow search)

Select which to apply now: [multi-select]
```

Cap at 5 questions per run. Excess findings go to `## Follow-ups`.

---

## Step 7 — Exit blocks

```markdown
## Summary
<3-7 bullets: mode run, P0/P1/P2 counts, fixes applied, fixes deferred, Tier 3 verdict, manual-checklist length>

## Follow-ups
<actionable items; per-category AskUserQuestion for unresolved substantive findings>

## Manual launch checklist
<out-of-band items: GSC, Bing Webmaster, IndexNow, HSTS preload, social previews refresh>
```

The Summary and Follow-ups headers are always present, even when empty, so the user never hunts for what is next.

---

## Cross-vendor portability

Tier 1 + Tier 2 use plain Bun/Node scripts (Playwright is harness-agnostic). Tier 3 uses `mcp__chrome__*` (Claude-specific) — Codex/Gemini ports would need to swap to their equivalent browser-MCP family; the launch protocol (login-wall halt, security-challenge halt, pre-submit screenshot) is harness-independent.

## When to invoke

- Before deploying to production for the first time (use `--full` then `--launch`)
- After significant changes to head meta / OG / sitemap / robots
- Periodically (monthly)
- After upstream changes to the 2026 checklist (re-validate)

**Don't invoke for:** general dev iteration (use `bun run check` + `bun test`); minor copy edits; non-site-facing code changes.

## Idempotency

Tier 1 + Tier 2 are read-only when invoked without `--fix-trivial`. Reruns produce identical reports given same inputs. Tier 3 with `--launch` is NOT idempotent (it mutates external service state on the user's behalf) — every action requires explicit approval.

## Requires

- **bash, git, python3, curl and Bun** for Tier 1; Bun runs the TypeScript scripts and parses `.claude/preflight.local.yml`.
- **Tier 2:** `@playwright/test` (with its Chromium) and `@axe-core/playwright` installed next to the skill, where Bun finds them from the scripts' folder (`cd "${CLAUDE_SKILL_DIR}" && bun add -d @playwright/test @axe-core/playwright && bunx playwright install chromium`; a copy in the audited project is not found, see Step 3). The `lighthouse` command, in the project's `node_modules/.bin`, on PATH, or in `~/.bun/bin`, with an installed Chrome or Chromium.
- **Tier 3 (`--launch`):** the Chrome DevTools MCP server, attached to a Chrome started with remote debugging and signed in to the accounts that own the site. The steps above call it under the server name `chrome` (`mcp__chrome__*`); if yours is registered under another name, read that prefix as yours. Two other browser servers are named only to be avoided: `mcp__claude-in-chrome__*` (an extension in the user's everyday Chrome, which can act as the wrong account) and `mcp__computer-use__*`.

## Tests

`bash "${CLAUDE_SKILL_DIR}/tests/run.sh"` runs the Tier 1 scripts against a small fixture site it builds in a temporary folder (no network, no browser).
