<!--
last_verified: 2026-05-21
recheck_cadence_days: 365
volatility: LOW
auto_check: disabled
sources:
  - https://owasp.org/www-project-secure-headers/
  - https://cheatsheetseries.owasp.org/cheatsheets/Content_Security_Policy_Cheat_Sheet.html
  - https://www.w3.org/TR/CSP3/
  - https://developer.mozilla.org/en-US/docs/Web/HTTP/CSP
notes: OWASP Secure Headers is slow-moving; CSP Level 3 is the current spec. Recipes here are starting points; per-site CSP tuning required.
-->

# Content-Security-Policy Recipes

**Last updated:** 2026-05-21

CSP is the most operationally fiddly security header. These recipes are starting points; tune `script-src` / `connect-src` / `img-src` to your actual third parties.

---

## ⚠️ READ FIRST if your site is SvelteKit (or any framework that hydrates)

> **Do NOT hand-write a strict `script-src` into a response header for a hydrating app.**
> SvelteKit injects an **inline bootstrap `<script>`** to start client-side hydration. A header CSP of `script-src 'self'` (no hash/nonce/`unsafe-inline`) **blocks that inline script → the entire app fails to hydrate**. The page still server-renders (so it *looks* fine, FCP fires, Lighthouse stays green) but is completely non-interactive, and no curl or Lighthouse check notices. See Recipe S.
>
> **Recipes A–E below show the *resulting policy*, not the *delivery mechanism*.** For SvelteKit, the policy must be produced by `kit.csp` (which hashes the inline bootstrap), NOT by a hand-written header. Recipe S is mandatory reading before adopting any of them.

---

## Recipe S: SvelteKit — let the framework hash inline scripts (START HERE)

SvelteKit's `kit.csp` augments your directives with hashes/nonces for the inline `<script>`/`<style>` **it generates**, so `script-src` stays strict *and* hydration works. Configure it in `svelte.config.js`, not in a header:

```js
// svelte.config.js
kit: {
  csp: {
    mode: 'hash', // 'hash' for prerendered (adapter-static); 'auto' for mixed/SSR
    directives: {
      'default-src': ['self'],
      'script-src': ['self'],            // SvelteKit appends the bootstrap hash automatically
      'style-src': ['self', 'unsafe-inline'], // see gotcha #2
      'img-src': ['self', 'data:'],
      'font-src': ['self'],
      'connect-src': ['self'],
      'frame-ancestors': ['none'],       // see gotcha #1 — delivery differs by adapter
      'form-action': ['self'],
      'base-uri': ['self'],
      'object-src': ['none'],
      'upgrade-insecure-requests': true
    }
  }
}
```

**Delivery differs by adapter — this is the part that bites:**

| Adapter | Pages are | SvelteKit delivers CSP via | `frame-ancestors` works? |
| --- | --- | --- | --- |
| `adapter-node` / `svelte-adapter-bun` (SSR) | server-rendered | **response header** | ✅ yes (in the header) |
| `adapter-static` (prerendered) | static HTML | **`<meta http-equiv>` tag** | ❌ **ignored in meta** |

**Gotcha #1 — `frame-ancestors` on prerendered/static sites.** Because `<meta>` CSP ignores `frame-ancestors`, an `adapter-static` site (e.g., Cloudflare Pages) must send it a *second* way: a `_headers` file (Cloudflare/Netlify) or the platform's header config. Don't rely on `kit.csp` alone for clickjacking protection on static hosts.

**Gotcha #2 — never hand-set CSP in `hooks.server.ts` alongside `kit.csp` (SSR).** `response.headers.set('Content-Security-Policy', …)` in a `handle` hook **overwrites** SvelteKit's hashed header → re-breaks hydration. Let `kit.csp` own the whole CSP. (If you must set non-CSP headers there, fine — just not CSP.)

**Gotcha #3 — `style-src` must keep `'unsafe-inline'`.** Svelte transitions create runtime inline `<style>` elements *after* hydration; these can't be hashed at build time. Specifying a style hash makes the browser ignore `unsafe-inline` and breaks transitions. Keep `'unsafe-inline'` (or leave `style-src` unspecified).

**Gotcha #4 — element `onload`/`onerror` handlers.** Svelte 5 compiles `<img onload={…}>` to an inline `onload="this.__e=event"` SSR-capture attribute. CSP hashes do **not** apply to event-handler attributes, so it's blocked (needs `'unsafe-hashes'` or `'unsafe-inline'`, both undesirable). Instead use `bind:this` + an `$effect` that checks `img.complete` and `addEventListener('load', …)`.

> **Verify it.** After adopting any CSP, load the deployed page in a real browser and check the console for `Content Security Policy` violations — or run `/preflight --full` (the hydration check) / a CI smoke gate that fails on console errors. Curl and Lighthouse cannot see CSP-blocked hydration.

---

## Recipe A: Static site, no third parties, no inline scripts

For a portfolio that pre-renders fully via SvelteKit `adapter-static`. **Produce this via Recipe S's `kit.csp`, not a hand-written header** (the inline bootstrap still needs hashing even on static builds).

```
Content-Security-Policy:
  default-src 'self';
  script-src 'self';
  style-src 'self';
  img-src 'self' data:;
  font-src 'self';
  connect-src 'self';
  frame-ancestors 'none';
  form-action 'self';
  base-uri 'self';
  object-src 'none';
  upgrade-insecure-requests;
```

**Gotchas:** Vite injects inline `<style>` in dev mode — set this CSP for production only, or add `style-src 'self' 'unsafe-inline'` and accept slightly weaker CSS XSS protection.

---

## Recipe B: Site with WebGL / Three.js

Three.js typically needs `'wasm-unsafe-eval'` for some loaders (DRACO, KTX2, Meshopt decoders). **If this is a SvelteKit site, produce the policy via Recipe S's `kit.csp` (`'script-src': ['self', 'wasm-unsafe-eval']`), NOT a hand-written header — otherwise the inline hydration bootstrap is blocked and the WebGL never initializes.**

```
Content-Security-Policy:
  default-src 'self';
  script-src 'self' 'wasm-unsafe-eval';
  style-src 'self' 'unsafe-inline';
  img-src 'self' data: blob: https:;
  font-src 'self' data:;
  connect-src 'self';
  worker-src 'self' blob:;
  frame-ancestors 'none';
  form-action 'self';
  base-uri 'self';
  object-src 'none';
  upgrade-insecure-requests;
```

**Why each addition:**
- `'wasm-unsafe-eval'` — WebAssembly decoders (DRACO loader etc.)
- `img-src ... blob:` — Three.js textures generated client-side
- `worker-src 'self' blob:` — Web Workers for decoders, sometimes spawned via blob URL
- `style-src ... 'unsafe-inline'` — Three.js / Vite occasionally inject style attributes

---

## Recipe C: Site with embeds (YouTube, Vimeo, Spotify, Twitter)

```
Content-Security-Policy:
  default-src 'self';
  script-src 'self'
    https://www.youtube.com
    https://player.vimeo.com
    https://platform.twitter.com;
  style-src 'self' 'unsafe-inline';
  img-src 'self' data: https:;
  font-src 'self' data:;
  connect-src 'self';
  frame-src
    https://www.youtube.com
    https://player.vimeo.com
    https://platform.twitter.com;
  frame-ancestors 'none';
  form-action 'self';
  base-uri 'self';
  object-src 'none';
  upgrade-insecure-requests;
```

**Why:** Embed scripts need to load from their origins; iframes need explicit `frame-src` allowance.

---

## Recipe D: Site with analytics

For Plausible (cookie-free, recommended):

```
script-src 'self' https://plausible.io;
connect-src 'self' https://plausible.io;
```

For Umami (self-hosted):

```
script-src 'self' https://umami.example.com;
connect-src 'self' https://umami.example.com;
```

For Google Analytics 4 (heaviest; requires Consent Mode v2 banner separately):

```
script-src 'self' https://www.googletagmanager.com;
connect-src 'self' https://www.google-analytics.com https://analytics.google.com;
img-src 'self' data: https://www.google-analytics.com;
```

---

## Recipe E: Strict CSP via nonces (highest security)

Eliminates `'unsafe-inline'` from `style-src` via per-request nonces. Requires server-side rendering with nonce injection.

```
Content-Security-Policy:
  default-src 'self';
  script-src 'self' 'nonce-{random}';
  style-src 'self' 'nonce-{random}';
  img-src 'self' data: blob:;
  font-src 'self';
  connect-src 'self';
  frame-ancestors 'none';
  form-action 'self';
  base-uri 'self';
  object-src 'none';
  require-trusted-types-for 'script';
  upgrade-insecure-requests;
```

SvelteKit hooks can generate per-request nonces. See SvelteKit docs on CSP nonces. **Not recommended for first-pass /preflight gating** — high friction. Reserve for sites that handle sensitive user data.

---

## Common pitfalls

- **`upgrade-insecure-requests`** — automatically upgrades http:// references to https://. Cheap insurance; always include.
- **`base-uri 'self'`** — prevents `<base>` tag injection redirecting all relative links. Always include.
- **`object-src 'none'`** — blocks legacy `<object>` and `<embed>`. Always include.
- **`frame-ancestors 'none'`** — modern replacement for `X-Frame-Options: DENY`. CSP wins when both present.
- **`form-action 'self'`** — prevents form hijacking to third-party endpoint. Always include unless intentional cross-origin form (Stripe, etc.).

## Report-only mode for migration

When adopting CSP on a site that didn't have one, deploy in **report-only mode first** to see what breaks:

```
Content-Security-Policy-Report-Only: <policy>;
report-uri /csp-report-endpoint
```

Browsers send violation reports without blocking. Tune policy based on real violations, then switch to enforcing.

## Tools

- **CSP Evaluator (Google):** csp-evaluator.withgoogle.com — pastes policy, flags weak directives
- **CSP Browsing:** csp-browsing.com — visualizes policy graph
- **Report URI:** report-uri.com — managed report endpoint (free tier)

---

## How /preflight uses these

`scripts/preflight-security.sh` reads the deployed CSP header via `curl -I` and:
1. Asserts a `frame-ancestors` directive is present (P0)
2. Asserts a `form-action` directive is present (P0)
3. Asserts a `base-uri` directive is present (P0)
4. Asserts an `object-src` directive is present (P0)
5. Fails on `'unsafe-eval'` (P1)

It checks that each directive is there, not its value: `frame-ancestors *` passes. Compare the values with the recipes above by hand (or with CSP Evaluator). It reads the header only; a CSP delivered in a `<meta>` tag is seen by `preflight-live.sh`, not here.

`scripts/preflight-live.sh` adds a **CSP-vs-inline-script heuristic** (curl-only): if the CSP `script-src` is restrictive (`'self'` present, but no `'unsafe-inline'` / `sha256-` / `nonce-`) yet the HTML contains an inline `<script>` without a matching hash, it flags a likely **hydration-block** (P0). This catches Recipe S gotchas at Tier 1.

`scripts/preflight-hydration.ts` (Tier 2, `/preflight --full`) is the authoritative check: it loads the deployed page in headless Chromium and fails (`B.hydration.dead`, P0) when the framework's bootstrap never ran **and** the page logged a console error, CSP violation or uncaught exception at load. An error on a page that did hydrate is not a failure here; `preflight-console.ts` reports every console error and CSP violation. This is the only check that catches "renders but never hydrates" — curl and Lighthouse can't (the SSR shell paints fine).

Add a skip rule (with its reason) in `.claude/preflight.local.yml` if the site is intentionally permissive (e.g., a sandbox subdomain).

---

## Sources

- [MDN — Content Security Policy](https://developer.mozilla.org/en-US/docs/Web/HTTP/CSP)
- [OWASP CSP Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/Content_Security_Policy_Cheat_Sheet.html)
- [CSP Evaluator — Google](https://csp-evaluator.withgoogle.com/)
- [W3C CSP Level 3 Working Draft](https://www.w3.org/TR/CSP3/)
