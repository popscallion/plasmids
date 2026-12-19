<!--
last_verified: 2026-05-21
recheck_cadence_days: 90
volatility: HIGH
auto_check: enabled
sources:
  - https://search.google.com/search-console/sitemaps
  - https://www.bing.com/webmasters/sitemaps
  - https://hstspreload.org/
  - https://developers.facebook.com/tools/debug/
  - https://www.linkedin.com/post-inspector/
notes: |
  Tier 3 service tooling is the highest-volatility surface in /preflight.
  X Card Validator preview was retired 2024-2025 (dropped from this skill).
  Meta has a pattern of silently retiring developer tools — quarterly probe
  via /preflight --refresh-references catches future retirements before users
  hit broken-flow errors. scripts/preflight-launch.ts also HEAD-checks each
  requested service's URL on every /preflight --launch run.
-->

# Tier 3 Launch Protocol

**Scope of this doc:** How `/preflight --launch` drives user-visible Chrome via `mcp__chrome__*` to execute one-time launch submissions (Google Search Console sitemap, Bing Webmaster, HSTS preload, social validator cache-refresh) WITHOUT triggering bot-detection countermeasures, account lockouts, or silent failures.

---

## Tool-family discipline (NON-NEGOTIABLE)

| Tool family | When to use | Why |
|---|---|---|
| **`mcp__chrome__*`** (Chrome DevTools MCP, attached to a Chrome started with remote debugging) | **All Tier 3 actions.** Drives that Chrome, which has its own profile signed in to the site owner's accounts. | Predictable account context; no mis-routing to user's personal browsing. |
| `mcp__claude-in-chrome__*` (extension in the user's everyday Chrome) | **NEVER for Tier 3.** | High risk of routing to wrong account (user's personal Gmail vs site-owner account). Account lockout consequences. |
| `mcp__computer-use__*` (full desktop) | Only when CDP unavailable AND user explicitly approves elevated-risk fallback. | Most invasive; no per-action permission. |

**Rule:** if `mcp__chrome__*` fails its pre-flight, STOP. Do not fall through.

---

## Pre-flight gate (6-point, before any Tier 3 action)

### Gate 1: CDP endpoint discoverable

Check the `BROWSER_CDP_URL` env var. Fallback: read `.shared-browser.lock.json` from the project's root, a small JSON file any script of the user's that starts Chrome may write: `{"chromeCdpUrl": "http://127.0.0.1:9222"}` (`cdpUrl` is accepted as an alternative key). If neither resolves, emit:

```
✗ Tier 3 BLOCKED — no CDP endpoint available.
  Start Chrome with remote debugging (--remote-debugging-port=9222 and its own
  --user-data-dir), then set BROWSER_CDP_URL=http://127.0.0.1:9222
  or write .shared-browser.lock.json with chromeCdpUrl.
  Tier 1 + Tier 2 results above; manual launch checklist below.
```

→ Falls through to manual launch checklist. NOT a hard error.

### Gate 2: CDP-Chrome alive

Call `mcp__chrome__list_pages`. Must return non-empty page list. If empty or error:

```
✗ Tier 3 BLOCKED — CDP endpoint configured but Chrome not responding.
  Start (or restart) Chrome with remote debugging. Re-invoke `/preflight --launch` after.
```

### Gate 3: Correct account per service

The expected account per service comes from the `expectedAccount` field on the
`gate-3-account` action — resolved by `preflight-launch.ts` from
`.claude/preflight.accounts.local.yml` (gsc→google, bing→microsoft). The
`Z.launch.accounts` finding summarizes resolved accounts up front; a submission
service with no configured account makes it a P1 **fail**.

For each service the user will use this run (GSC / Bing Webmaster / FB Debugger / LinkedIn):

- **Confirm the expected account FIRST** via `AskUserQuestion` ("Using Google `<expectedAccount>` for GSC — correct?") before any submission action. If the account is `NOT CONFIGURED`, ASK which account to use — never proceed silently (anti-drift: a browser signed in to several accounts can submit from the wrong one without any visible error).
- Navigate to service's account-status page (e.g., `myaccount.google.com` for GSC; `bing.com/webmasters` for Bing)
- Screenshot
- `mcp__chrome__take_snapshot` and search its text for the confirmed account identifier
- If account chip shows wrong account or "Sign in" link present, halt this service's actions; emit:

```
✗ Tier 3 partial — wrong account for <service>: expected <X>, got <Y>.
  Switch profiles in CDP-Chrome and re-invoke; or set the account in .claude/preflight.accounts.local.yml.
```

### DNS-first ownership verification (standard primitive)

Ownership verification is the prerequisite for GSC/Bing sitemap submission. DNS-first is
the default method: uniform across engines, scriptable, and avoids per-repo deploys +
cross-service OAuth linking.

- **Google Search Console** → add a **TXT** record (`google-site-verification=...`).
- **Bing Webmaster** → add a **CNAME** record (or import from GSC).

The DNS provider's API comes from the `Z.launch.dns-verify` finding (resolved by
`preflight-launch.ts`: `.claude/preflight.local.yml` `verificationDnsApi` override →
`hosts:` default in `stack-profiles.yml` → `manual`):

- **cloudflare** → Cloudflare API to add the record.
- **any other provider name** → that DNS provider's API or MCP server (create the TXT/CNAME,
  then list the zone's records to confirm).
- **manual** → add via the DNS dashboard.

Whichever path, ALWAYS re-read the record from the zone's authoritative name server
(`dig @<authoritative-ns> <name> TXT`); an API's create/delete success message is not proof.

Confirm propagation (record visible at the authoritative NS) BEFORE clicking the service's
"Verify" button — premature verification fails and may rate-limit retries.

### Gate 4: No login wall on target URL

Before any action, navigate to the target URL. Screenshot. Check for:
- URL contains `/login`, `/signin`, `/auth`
- Page text contains "Sign in" / "Log in" near a form
- HTTP 302 redirect to login domain

If any: STOP this action. Emit:

```
✗ Login wall encountered at <url>.
  Sign in to CDP-Chrome manually (do NOT delegate to agent).
  Re-invoke `/preflight --launch` after signed in.
```

**Never attempt agent-side login.** An invariant of the protocol. Halt + surface.

### Gate 5: No security challenge

Before any submit click, check page for:
- CAPTCHA image / iframe
- "Confirm it's you" prompts
- Phone-verification UI
- "Are you a robot" challenges

If any: STOP. Emit:

```
✗ Security challenge at <url>: <CAPTCHA | confirm-it's-you | phone-verify | other>.
  Resolve manually in CDP-Chrome. Re-invoke after challenge cleared.
```

**Never attempt to solve.** No bot-CAPTCHA solvers; no human-simulation. Halt + surface.

### Gate 6: Pre-submit screenshot review

For any irreversible action (click Submit, Send, Save, Verify, Publish):
1. Screenshot the form / page state
2. Surface screenshot inline to user via `AskUserQuestion`
3. Wait for explicit "approve" response
4. Only then click

```
AskUserQuestion: "About to click Submit on <service> with <field>=<value>...
  Approve / Modify / Cancel?"
```

---

## Block taxonomy

Categorize every Tier 3 failure as static or dynamic.

### Static block (NOT temporal; STOP, await user)

Examples:
- GSC ownership not yet verified for this domain
- Bing Webmaster account not authenticated
- HSTS preload max-age < 2yr threshold
- Domain not yet DNS-resolvable from Google's edge
- Service requires API key not configured

**Handling:** add a follow-up item to the report with the exact action the user must take. Halt this Tier 3 dispatch. Re-invoke after user confirms fix.

### Dynamic block (temporal; retry next session)

Examples:
- Rate limit reached (e.g., FB Debugger 60 scrapes/hr)
- Service edge transiently 503
- CAPTCHA fired this session (not generic to account)

**Handling:** emit warning; retry in a later `/preflight --launch` run. Do NOT count as permanent failure.

---

## Per-service playbooks

Each playbook documents the concrete `mcp__chrome__*` call sequence the orchestrating skill should execute. The 6-point pre-flight gate is identical across services; **the per-service difference is the post-gate action sequence + the escalation triggers**.

### Tool call vocabulary

The skill drives these tools of the Chrome DevTools MCP server (names as that server defines them; where your server version takes a `pageId`, pass the id of the page this service opened):

| Call | Purpose |
|---|---|
| `mcp__chrome__list_pages` | Gate 2: confirm CDP-Chrome alive |
| `mcp__chrome__new_page` | Open a fresh tab at a `url` (don't reuse user's working tabs) |
| `mcp__chrome__navigate_page` | Navigate an open tab to a URL |
| `mcp__chrome__take_snapshot` | The page as an accessibility tree: every element's role, name and text, each with a `uid`. The source of page text for Gates 3-5 and of the uids `fill`/`click` need |
| `mcp__chrome__evaluate_script` | Read something the snapshot does not show (e.g. `() => location.href`, or an `<iframe>`'s `src`) |
| `mcp__chrome__take_screenshot` | Gate 6 evidence + post-action verification (`filePath` saves it to the run's screenshot folder) |
| `mcp__chrome__fill` / `mcp__chrome__fill_form` | Enter a value into the element with a given `uid` |
| `mcp__chrome__click` | Click the element with a given `uid` |
| `mcp__chrome__wait_for` | Wait until given `text` appears (a list of strings; case-sensitive; `timeout` in ms) |
| `mcp__chrome__close_page` | Clean up after each service |

**Finding an element (the snapshot model).** `fill` and `click` take a `uid`, never a CSS selector. Take a fresh snapshot, find the element whose role and accessible name match what the step names (the plan's `role` and `name`; `name` is a case-insensitive part of the element's name or text), and pass its `uid`. Uids change between snapshots, so take a new snapshot after any navigation, dialog or click that changes the page. If no element matches, or more than one does, stop this service and record what the snapshot showed; do not guess.

**Screenshot folder.** Before the first screenshot of a run, make a private folder with `mktemp -d` (e.g. `shots=$(mktemp -d "${TMPDIR:-/tmp}/preflight-launch.XXXXXX")`) and save every screenshot there. The screenshots show signed-in account pages: once the user has seen the audit log, delete the folder (`rm -rf "$shots"`), unless the user asks to keep it.

### Gate detection patterns (universal across services)

**Gate 4 — Login wall** (any of the following → STOP, halt this service):
- The page's URL (`evaluate_script` with `() => location.href`) contains `/login`, `/signin`, `/oauth/authorize`, `accounts.google.com/ServiceLogin`, `login.microsoftonline.com`, `www.facebook.com/login`, `linkedin.com/login`
- That URL is on a domain different from the target service's primary host (a redirect)
- The snapshot's text contains "Sign in to continue" / "Log in to continue" next to a form

**Gate 5 — Security challenge** (any of the following → STOP, halt):
- The snapshot's text contains "Verify it's you" / "Confirm it's you" / "We've detected unusual activity"
- An `<iframe>` from `recaptcha.net` / `hcaptcha.com` / `challenges.cloudflare.com` (`evaluate_script`: `() => [...document.querySelectorAll('iframe')].map(f => f.src)`)
- The page asks for phone verification / "Send code" / "Confirm via SMS"

**Gate 6 — Pre-submit screenshot** (irreversible-action checkpoint):
- `take_screenshot` the form state into the run's screenshot folder
- AskUserQuestion: "About to <action> on <service>: <summary>. Approve / Modify / Cancel?"
- Block until explicit "Approve" or "Modify" response

---

### A. Google Search Console — sitemap submission (SUBMISSION group)

**Trust shape:** high-commitment (sitemap registration), recoverable but visible in GSC log
**Auth:** Google OAuth — CDP-Chrome must be logged into the account that owns the GSC property
**Prerequisites:** GSC property exists + domain ownership verified (HTML meta tag / DNS TXT / GA tracking)

**Action sequence:**

```
1. open_tab     mcp__chrome__new_page url=https://search.google.com/search-console/sitemaps?resource_id=sc-domain:<HOST>
                (if domain-property; otherwise use resource_id=https://<HOST>/ for URL-prefix property)

2. wait         mcp__chrome__wait_for text=["Sitemaps"] timeout=10000

3. gate-4       mcp__chrome__take_snapshot → search its text for "Sign in"; evaluate_script () => location.href
                → check for accounts.google.com
                HALT if matched → follow-up item: "Log into the Google account that owns the <HOST> GSC property in CDP-Chrome"

4. gate-3       same snapshot → find the account button (upper right; its name holds the account's name or email)
                If it doesn't match the expected account → HALT
                follow-up item: "Wrong Google account active in CDP-Chrome (got <X>, expected <Y>)"

5. gate-5       Universal challenge detection per "Gate 5" pattern above

6. fill         snapshot → the textbox whose name contains "sitemap" (e.g. "Enter sitemap URL")
                mcp__chrome__fill uid=<its uid> value="sitemap.xml"

7. gate-6       mcp__chrome__take_screenshot filePath=<shots>/gsc-pre-submit.png
                AskUserQuestion: "Submit sitemap.xml to GSC for <HOST>? Approve / Skip"

8. submit       snapshot → the button named "Submit"; mcp__chrome__click uid=<its uid>

9. verify       mcp__chrome__wait_for text=["Sitemap submitted successfully"] timeout=15000
                (or take a snapshot and look for the new sitemap's row)

10. evidence    mcp__chrome__take_screenshot filePath=<shots>/gsc-result.png → audit log
                mcp__chrome__close_page
```

**Audit row:** `GSC | submit sitemap.xml | OK / SKIP / HALT-<reason> | <screenshot-path>`

---

### B. Bing Webmaster Tools — sitemap submission (SUBMISSION group)

**Trust shape:** identical to GSC (high-commitment, OAuth-protected)
**Auth:** Microsoft account
**Prerequisites:** site registered in Bing Webmaster + ownership verified

**Action sequence:** identical pattern to GSC, with:
- URL: `https://www.bing.com/webmasters/sitemaps?siteUrl=https://<HOST>/`
- Login-wall pattern: `login.microsoftonline.com` / `login.live.com`
- Account check: the top-right account button in the snapshot (its name holds the account)
- Sitemap input: open via the top-right **"Submit sitemap"** button (verified 2026-Q2 per Bing Webmaster Blog Jul 2025; previously labeled "Add a new sitemap"). The button opens a dialog containing the URL textbox.
- Finding that button in the snapshot: a button named "Submit sitemap" first, then one named "Add a new sitemap" (the older label), then any button whose name contains "sitemap". Click it by uid, then take a new snapshot to find the dialog's textbox.

**Bing-specific gotcha:** Bing Webmaster sitemap input requires the **full absolute URL** (not the relative path GSC accepts). Pre-fill with `https://<HOST>/sitemap.xml`.

---

### C. HSTS preload submission (SUBMISSION group, no OAuth)

**Trust shape:** **maximum commitment** — list inclusion is sticky for 1+ year. Removal takes ~1yr cooldown. **MUST NOT submit without explicit, informed user approval.**
**Auth:** none (anyone can submit any domain — server-side TLS verification gates inclusion)
**Prerequisites (preflight-security.sh must confirm):**
- `Strict-Transport-Security: max-age >= 31536000` (1yr minimum; 2yr recommended)
- `includeSubDomains` directive present
- `preload` directive present
- Confirmed stable in production for **at least 2 weeks** (no burn-in shortcut)

**Action sequence:**

```
1. open_tab     mcp__chrome__new_page url=https://hstspreload.org/?domain=<HOST>

2. wait         mcp__chrome__wait_for text=["Status", "Eligibility"] timeout=30000 (the server verifies TLS)

3. read_status  mcp__chrome__take_snapshot → search its text for the status block
                Possible states:
                  (a) "Status: <HOST> is preloaded" → already done, exit OK
                  (b) "Status: pending submission" → already submitted, awaiting Chrome team, exit OK
                  (c) "Eligibility: passes all preload requirements" → proceed
                  (d) "Eligibility: error" → HALT, list the specific eligibility failures as follow-up items in the report

4. gate-6       mcp__chrome__take_screenshot filePath=<shots>/hsts-eligibility.png
                AskUserQuestion: "HSTS preload submission for <HOST> is IRREVERSIBLE for ~1 year.
                                  Removal cooldown is ~1 year. Eligibility passes (see screenshot).
                                  Approve PERMANENT submission / Skip"
                **CRITICAL: do NOT default-to-approve. Require explicit "Approve" string from user.**

5. checkbox     snapshot → the attestation checkbox(es) ("I am the site owner …"); mcp__chrome__click uid=<each uid>

6. submit       snapshot → the button named "Submit <HOST> to the preload list"; mcp__chrome__click uid=<its uid>

7. verify       mcp__chrome__wait_for text=["submitted successfully"] timeout=10000

8. evidence     mcp__chrome__take_screenshot filePath=<shots>/hsts-confirmation.png → audit log
                mcp__chrome__close_page
```

**Escalation:** if step 4 returns anything other than the exact string "Approve", treat as Skip. Do NOT proceed.

---

### D. Facebook Sharing Debugger — cache refresh (CACHE-REFRESH group)

**Trust shape:** low-commitment, idempotent (cache invalidation only)
**Auth:** FB account
**Prerequisites:** none beyond CDP-Chrome logged into any FB account

**Action sequence (batchable with E via a single lettered ask IN CHAT — batches never use `AskUserQuestion`):**

```
1. open_tab     mcp__chrome__new_page url=https://developers.facebook.com/tools/debug/?q=<URL-encoded-target>

2. wait         mcp__chrome__wait_for text=["Scrape Again", "Time Scraped"] timeout=15000

3. gate-4       Login-wall check per universal pattern; if matched HALT this service only (don't abort the batch)

4. read_freshness  mcp__chrome__take_snapshot → search its text for "Time Scraped: <timestamp>"
                  If timestamp is within last 5min, exit OK (already fresh)

5. click        same snapshot → the button named "Scrape Again"; mcp__chrome__click uid=<its uid>

6. verify       take a new snapshot after a few seconds and compare "Time Scraped" with step 4's timestamp
                (wait_for cannot tell an updated timestamp from the old one; retry for up to 10s)

7. evidence     mcp__chrome__take_screenshot filePath=<shots>/fb-refreshed.png → audit log
                mcp__chrome__close_page
```

**Batched ask IN CHAT, lettered options** (asked once at start of cache-refresh group, not per-service — a batch, so not `AskUserQuestion`):
"Refresh validator caches on <URL> for [FB, LinkedIn]? Approve all / Approve subset / Skip all"

---

### E. LinkedIn Post Inspector — cache refresh (CACHE-REFRESH group)

**Trust shape:** same as FB
**Auth:** LinkedIn account
**URL:** `https://www.linkedin.com/post-inspector/?url=<URL-encoded-target>`

**Action sequence:** identical to FB Debugger with:
- Login-wall pattern: `linkedin.com/login`
- Refresh button: the button named "Inspect" in the snapshot (the page refreshes the preview on submit)
- Verification: a new snapshot shows the preview image (role `img`) and a populated "Page Information" panel

**LinkedIn-specific gotcha:** the inspector tool may show a "stale cache up to 7 days" warning. The action force-refreshes the cache for ~7 days going forward.

---

### F. X / Twitter Card Validator — **RETIRED** (X removed its preview in 2024-2025, so this skill no longer automates it)

**Status:** removed from the active service catalog. Per [X devcommunity — Card Validator preview removal](https://devcommunity.x.com/t/card-validator-preview-removal/175006), the preview functionality was stripped and only a domain-allowlist log lookup remains. There is no actionable cache-refresh path. X's official guidance is "use the Tweet Composer to preview" — which is a human workflow, not an automatable one.

**Manual workaround** for users who must verify X cards:

1. Open a tab in CDP-Chrome to https://x.com/compose/post (signed in to an X account)
2. Paste the URL in the composer
3. Wait ~10s for the card preview to render below
4. Take a screenshot for audit log
5. Discard the draft post

This flow is documented for completeness but NOT scripted in /preflight Tier 3 — it requires user interaction with X's authenticated UI in ways that are too unstable to automate. If you need to refresh X's card cache, just post + delete a tweet with the URL once.

**The X case study is the canonical example** for why the skill's reference docs are tagged `volatility: HIGH` for platform-controlled cache-refresh tools. Meta could retire FB Sharing Debugger the same way at any time; LinkedIn Post Inspector survives by being pre-auth. Quarterly probe via `/preflight --refresh-references` (see Step 0.5 in SKILL.md) detects this class of retirement before users hit broken-flow errors.

---

## Audit log shape (required output)

After all services attempted, emit a single structured block:

```markdown
## Launch actions log

| Service | Action | Result | Evidence |
|---|---|---|---|
| GSC | submit sitemap.xml | OK — submitted 2026-05-21T14:33:18Z, row added to table | <shots>/gsc-result.png |
| Bing | submit sitemap | SKIPPED — user declined at gate 6 | — |
| HSTS preload | submit <HOST> | HALTED — eligibility failed: "max-age too short (need ≥31536000, got 0)" | <shots>/hsts-eligibility.png |
| FB Debugger | scrape again | OK — Time Scraped: 2026-05-21T14:33:42Z | <shots>/fb-refreshed.png |
| LinkedIn | inspect | LOGIN_WALL — user must sign in to CDP-Chrome LinkedIn account | <shots>/linkedin-login.png |
```

`<shots>` is the run's `mktemp -d` screenshot folder (see "Screenshot folder" above). After the user has seen this log, delete it.

**Failure-mode constraints:**
- A halt on one service MUST NOT abort the batch — proceed to next service
- A halt on a SUBMISSION group service for login-wall / security-challenge → a follow-up item in the report with the EXACT user action required
- A halt on a CACHE-REFRESH group service → informational (cache will refresh next session)

## Escalation flow (login-wall mid-batch)

When gate-4 fires mid-batch, the skill should:

1. Skip this service (don't halt the whole launch run)
2. Record `LOGIN_WALL — user must sign in to <service> in CDP-Chrome` in the audit log
3. Continue to next service
4. At end of batch, surface ALL login-wall services in a single follow-up message IN CHAT (a batch, so not `AskUserQuestion`):

```
"Sign in to these services in CDP-Chrome and re-run /preflight --launch --services=<halted-list>:
- LinkedIn (https://linkedin.com/login)
- Bing Webmaster (https://www.bing.com/webmasters)
- ...
Acknowledge / Investigate further"
```

This avoids the "one halt aborts everything" anti-pattern and lets the user batch their re-auth.

---

## Submission group vs cache-refresh group

For batching, split into two groups (batched asks go IN CHAT as lettered options, never `AskUserQuestion`):

**Submission group (high-trust, one-time per launch):**
- A. GSC
- B. Bing
- C. HSTS

`AskUserQuestion` per service: "Submit <service>? Approve / Skip / Defer."

**Cache-refresh group (lower-trust, can run repeatedly):**
- D. FB Debugger
- E. LinkedIn Inspector

(F, the X Card Validator, is retired; see section F.)

Ask once IN CHAT as lettered options (batch + multi-select): "Refresh validator caches on <URL> for <FB, LinkedIn>? Approve all / Approve subset / Skip all."

---

## Receipt / audit trail

`/preflight --launch` MUST emit a structured log:

```markdown
## Launch actions log

| Service | Action | Result | Screenshot |
|---|---|---|---|
| GSC | sitemap submit (https://example.com/sitemap.xml) | OK — submitted 2026-05-21T14:33:18Z | <shots>/gsc-result.png |
| Bing | sitemap submit | SKIPPED — user declined | — |
| HSTS preload | submit | HALTED — max-age 31536000 below 2yr threshold | <shots>/hsts-eligibility.png |
| FB Debugger | cache refresh | OK | <shots>/fb-refreshed.png |
| LinkedIn | cache refresh | OK | — |
```

Screenshots are non-mandatory (cost) but the log row is mandatory. Delete the screenshot folder once the user has seen the log.

---

## Empty-state flows

| State | What `/preflight --launch` does |
|---|---|
| All gates pass, user approves all | Full automation; emits log + screenshots |
| Some services blocked (login wall, security challenge) | Partial automation; emits log with halted services + manual instructions |
| CDP endpoint unavailable | Skip Tier 3 entirely; emit manual launch checklist (text-only, from checklist-2026.md) |
| User declines all `AskUserQuestion` prompts | No actions taken; emit "no Tier 3 actions performed" with manual checklist appended |
