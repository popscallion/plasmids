<!--
last_verified: 2026-05-21
recheck_cadence_days: 999
volatility: LOW
auto_check: disabled
sources: []
notes: Internal log only — no external knowledge dependencies. Frontmatter exists solely to satisfy preflight-check-refs.ts schema; recheck cadence effectively disabled.
-->

# /preflight skill-internal failure log

Empty initial. Accumulates over time as failure classes are observed when /preflight is used on real projects.

Format per entry:

````
## <failure-class-name>

**Observed:** <date> in <repo>@<commit-sha>
**Patch site:** <file:line>
**Detect keywords:** <comma-separated terms to match against future gap reports>
**Validation recipe:** <deterministic reproduction steps>
**Status:** OPEN | CLOSED <YYYY-MM-DD> <commit-sha>

### Symptoms
<one-line>

### Root cause
<analysis>

### Fix
<patch summary>
````

When a class recurs, add its entry here in this shape so the next run can recognize it.
