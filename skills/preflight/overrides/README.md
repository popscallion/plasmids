# Project-local preflight overrides

Place `.claude/preflight.local.yml` at your repo root to customize `/preflight` behavior.

## How the file is used

`scripts/compose-overrides.sh` reads the file, validates it, and prints the resolved config (your values merged over the defaults) as JSON on stdout. Warnings go to stderr. No other script reads that JSON by itself:

- the agent running `/preflight` applies `skip` and `thresholds` when it composes the report (a skipped finding is listed with its reason instead of counting as a failure);
- `preflight-lighthouse.ts` takes the JSON with `--thresholds=<file>` and uses its `thresholds.lighthouse` values;
- `preflight-bundle.sh` does not read it: the agent passes `thresholds.bundle.main-js-kb` as `--budget-kb=<n>`;
- `preflight-launch.ts` reads `verificationDnsApi` from the file directly.

Exit codes: 0 ok; 1 the YAML is malformed; 2 a skip rule has no `reason`; 3 ok, but a skip rule has expired (the JSON is still printed).

## Schema

```yaml
# Optional. Default: production.
profile: production | staging | preview | archived

# Optional. Your DNS provider's API, for DNS-first ownership verification (Google TXT, Bing CNAME).
# Overrides the host default in stack-profiles.yml — DNS provider is NOT host-determined.
# cloudflare, manual, or your DNS provider's name (the agent uses that provider's API or MCP server).
verificationDnsApi: cloudflare | manual | <your-dns-provider>

# Optional. Threshold overrides for Tier 2 checks.
thresholds:
  lighthouse:
    performance: 0.90       # 0.0–1.0
    accessibility: 0.95
    seo: 0.95
    best-practices: 0.95
  bundle:
    main-js-kb: 200         # gzipped main bundle ceiling

# Optional. Skip rules MUST include a reason. An expired rule is reported (exit 3).
skip:
  - rule: A.P0.10b
    reason: "robots.txt deliberately has no Sitemap: line"
    expires: 2027-01-01
```

Not implemented: `extend` (custom checks) and `precommit` (a pre-commit hook). Older versions of this document described them; `compose-overrides.sh` now reports either key on stderr and drops it. To run Tier 1 from your own pre-commit hook or CI, see "Consuming preflight findings outside the orchestrator" in SKILL.md.

## Example: preview site (intentionally non-indexed)

```yaml
profile: preview
skip:
  - rule: A.P0.10c
    reason: "robots.txt has Disallow: / because this preview must stay out of search"
    expires: 2027-01-01
  - rule: A.P0.9
    reason: "No sitemap for non-indexed preview site"
    expires: 2027-01-01
```

## Example: production with strict thresholds

```yaml
profile: production
thresholds:
  lighthouse:
    performance: 0.95
    accessibility: 1.00
    seo: 1.00
    best-practices: 1.00
  bundle:
    main-js-kb: 150
```

## Skip rule discipline

Every skip rule MUST have a `reason`. Silent skips are a protocol violation.

If you find yourself adding a skip rule because a check is wrong (not because your site is intentionally different), fix the check in your copy of the skill instead (see SKILL.md's self-maintenance protocol).

If `expires` is past today's date, `compose-overrides.sh` prints a warning on stderr and exits 3. Update or remove the rule.

## Account config (Tier 3 launch) — separate, GITIGNORED file

Per-platform accounts for `/preflight --launch` submissions live in a **separate
gitignored** file, NOT in `preflight.local.yml` (which is committed repo policy):

`.claude/preflight.accounts.local.yml`:

```yaml
accounts:
  google: you@example.com # GSC (gsc service)
  microsoft: you@example.com # Bing Webmaster (bing service)
  linkedin: you@example.com # LinkedIn Post Inspector (linkedin service)
  facebook: you@example.com # FB Sharing Debugger (fb service)
```

**MUST be gitignored** — add `.claude/preflight.accounts.local.yml` (or
`*.accounts.local.yml`) to `.gitignore`. Account identifiers are per-person and the
skill is portable across repos that may be public.

`preflight-launch.ts` resolves the per-service account (gsc→google, bing→microsoft,
linkedin→linkedin, fb→facebook) and threads it into the `gate-3-account` action's
`expectedAccount`. The orchestrator surfaces + confirms it before any submission, so a
drifted/old account is never silently used. A submission service (gsc/bing) with no configured account produces a P1
`Z.launch.accounts` finding prompting the user to confirm before proceeding.
