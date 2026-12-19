<!--
last_verified: 2026-05-21
recheck_cadence_days: 180
volatility: MEDIUM
auto_check: enabled
sources:
  - https://web.dev/articles/vitals
  - https://developers.google.com/search/docs/appearance/core-web-vitals
  - https://developer.chrome.com/docs/lighthouse/performance/performance-scoring/
  - https://www.w3.org/TR/WCAG22/
  - https://owasp.org/www-project-secure-headers/
  - https://ogp.me/
-->

# 2026 Pre-flight Checklist

**Last updated:** 2026-05-21
**Scope:** Small professional/portfolio sites; SvelteKit-class assumed but framework-agnostic at the check layer.

> **Tooling note (Lighthouse 13, Oct 2025).** As of 2025-10-10, Lighthouse 13 is the current major (in PageSpeed Insights since 2025-10-20, stable in Chrome 143+). Performance scoring weights are UNCHANGED from LH 10 (LCP 25% / TBT 30% / CLS 25% / FCP 10% / SI 10%). **However**, LH 13 consolidated several audit IDs — `layout-shifts`, `non-composited-animations`, and `unsized-images` merged into `cls-culprits-insight`; `preload-fonts` and `font-size` removed. If you key any custom checks against specific LH audit IDs, expect silent drops. The /preflight skill uses category scores (perf, a11y, seo, best-practices) which are stable across versions. See [developer.chrome.com/blog/lighthouse-13-0](https://developer.chrome.com/blog/lighthouse-13-0).

This is the authoritative consolidated checklist. Five domains × three priority bands. Each item has: rationale, verification method, fix hint.

The checklist is **date-tagged** because some items are time-sensitive (AI-crawler strings, sitemap field validity, WCAG version). Re-validate with primary sources annually or when a check produces unexpected results.

---

## Domain A — SEO + Crawlability + Social

### A.P0 (must)

- **A.P0.1 — `<html lang>` set.** Lighthouse SEO; primary lang for the page. Most sites: `<html lang="en">`. Verify: `curl -s URL | grep -oE '<html[^>]*lang'`.

- **A.P0.2 — Unique `<title>` per route, 50-60 chars.** Drives SERP CTR. Detect duplicates: Screaming Frog (free <500 URLs) or Search Console Coverage. Mobile truncation ~580px.

- **A.P0.3 — Unique `<meta name="description">` per route, 150-160 chars desktop / front-load critical info in first 110 chars for mobile.** Not a ranking factor but drives CTR. Detect duplicates same as above.

- **A.P0.4 — `<link rel="canonical">` absolute URL on every page.** Critical when site has multiple hostnames (apex + www + alias). Pattern: `<link rel="canonical" href="https://canonical.example.com${pathname}">`.

- **A.P0.5 — OG meta full set: `og:title`, `og:type`, `og:url`, `og:image`.** Plus `og:description`, `og:site_name`, `og:image:width`, `og:image:height`, `og:image:type`, `og:image:alt`. Verify: Facebook Sharing Debugger, opengraph.dev.

- **A.P0.6 — `og:image` is 1200×630, <300 KB (WhatsApp ceiling).** LinkedIn 5 MB, FB 8 MB, but WhatsApp drops previews >300 KB and is the strictest. JPEG q80 typically lands 80-150 KB at 1200×630.

- **A.P0.7 — `twitter:card=summary_large_image`.** Plus `twitter:title`, `twitter:description`, `twitter:image`. X falls back to OG, but explicit twitter tags allow X-specific overrides.

- **A.P0.8 — JSON-LD `Person` schema on home/about page.** Required `name`. Recommended: `url`, `description`, `image`, `sameAs` (array of canonical social URLs), `jobTitle`, `email`. Validator: Google Rich Results Test + validator.schema.org.

- **A.P0.9 — `sitemap.xml` with absolute URLs + `<lastmod>` only.** **Google ignores `<priority>` and `<changefreq>` as of 2026** — drop them. Generate dynamically from content layer. Reference from robots.txt.

- **A.P0.10 — `robots.txt` with `Sitemap:` directive.** Default `User-agent: *` allows everything indexable. Do NOT block CSS/JS — Googlebot needs them to render.

- **A.P0.11 — Hard 404 returning HTTP 404.** Not soft-200. SvelteKit: `+error.svelte` with thrown `error(404, ...)`. Verify: `curl -I /nonexistent` returns status 404.

- **A.P0.12 — No JS-gated content visibility.** Crawlers (Googlebot, AI search bots) may not execute JS or may not wait for hydration. Avoid `opacity-0` / `display:none` / `visibility:hidden` defaults that flip on `$effect` / `useEffect`. The NO_FCP class. Verify: view-source HTML must contain h1/body/critical-content; DevTools "Disable JavaScript" reload renders the page.

### A.P1 (should)

- **A.P1.1 — `og:locale`, `og:site_name`.** Improves social previews; `og:locale: en_US` default.

- **A.P1.2 — `BreadcrumbList` JSON-LD on detail pages.** Helps SERP breadcrumb rendering for hierarchical sites.

- **A.P1.3 — `<meta name="theme-color">` with light + dark `media` variants.** Safari 15+ honors media attribute. Avoid pure black `#000` (Safari rejects).

- **A.P1.4 — AI crawler policy explicit.** See `ai-crawler-strings-2026.md`. Decision tree: allow training (do nothing), block training (User-agent blocks for GPTBot/ClaudeBot/Google-Extended/CCBot/Bytespider/Meta-ExternalAgent/Amazonbot/Applebot-Extended), allow search-tier bots (OAI-SearchBot, ChatGPT-User, Claude-SearchBot, Claude-User, PerplexityBot).

- **A.P1.5 — Full favicon stack** per `og-platform-ceilings.md` (16, 32, .ico, apple-touch 180, android 192, android 512). SVG favicon with dark-mode media query is supported Chrome/Firefox/Edge; Safari still prefers PNG/ICO.

- **A.P1.6 — Populated `site.webmanifest` with maskable icon and `id` field.** Required for installability: `name`, `start_url`, `display`, `icons` ≥192 + ≥512. Recommended: `short_name`, `description`, `theme_color`, `background_color`, `scope`, `id` (stable identifier — 2026 addition).

- **A.P1.7 — Every `sitemap.xml` `<loc>` is indexable: returns 200 (not 3xx), is self-canonical, no `noindex`.** A sitemap must advertise only indexable URLs. Listing a URL that redirects → GSC **"Page with redirect"**; that 200s but whose `<link rel=canonical>` points elsewhere → GSC **"Alternate page with proper canonical tag"**; that carries `<meta name=robots content=noindex>` → GSC **"Excluded by noindex tag"**. These surface only via GSC email weeks post-deploy, never at build time — so gate at deploy. **Common cause:** a sitemap generator that enumerates content routes which a later refactor turned into redirect shims or disabled (SPA query-param redirects, MVP route guards). Verify: `preflight-live.sh` `sitemap-loc-redirect` / `sitemap-loc-canonical` / `sitemap-loc-noindex` checks (sample-capped, `PREFLIGHT_SITEMAP_SAMPLE`). A sitemap whose content routes all redirect into one page leaves only that page indexable, and nothing at build time says so.

### A.P2 (nice)

- **A.P2.1 — `<meta name="robots" content="noai, noimageai">`.** Unofficial, voluntarily honored by OpenAI/Anthropic/Perplexity/Amazon. Low cost, no W3C standard.

- **A.P2.2 — `/llms.txt`.** Jeremy Howard's proposal. Helps LLMs cite content accurately. Does NOT block training. ~10% adoption per SE Ranking 2026.

- **A.P2.3 — IndexNow ping endpoint.** Free, push-based, instant indexing for Bing/Yandex/Naver/Seznam. Google does NOT support as of 2026.

- **A.P2.4 — Image sitemap extension.** `<image:image>` per URL in sitemap. Helps portfolio image discovery; small site can rely on inline `<img>` crawling.

---

## Domain B — Performance

### B.P0 (must)

- **B.P0.1 — Core Web Vitals at p75 (CrUX field data when available, lab fallback).**
  - LCP ≤ 2.5s (poor > 4.0s)
  - INP ≤ 200ms (poor > 500ms) — **replaced FID March 2024**
  - CLS ≤ 0.1 (poor > 0.25)
  Mobile and desktop same threshold. Mobile typically harder.

- **B.P0.2 — Single `fetchpriority="high"` on LCP image, NOT lazy.** Only one per page. Verify: Lighthouse "Largest Contentful Paint image was lazily loaded" + DevTools Network priority column.

- **B.P0.3 — Explicit `width`/`height` on all images.** Reserves CLS-safe layout. Even with CSS `width: 100%`, the intrinsic dimensions enable aspect-ratio calculation.

- **B.P0.4 — `<picture>` source order: AVIF → WebP → JPEG/PNG fallback.** Compression ratio AVIF > WebP > JPEG for photographic content.

- **B.P0.5 — `font-display: swap` on critical fonts.** Or `optional` for purely decorative. Avoids invisible text during load.

- **B.P0.6 — `loading="lazy" decoding="async"` on below-fold images.** Above-fold images: NO `loading="lazy"` (would defer LCP).

### B.P1 (should)

- **B.P1.1 — Variable fonts subsetted.** Latin or per-page glyph set saves 60-90% of file size.

- **B.P1.2 — `<link rel="preload" as="font" crossorigin>` for above-fold critical fonts only.** Over-preloading delays the resources that matter.

- **B.P1.3 — Route-level code splitting + dynamic imports for non-LCP JS.** Initial main bundle ≤ 200 KB gzipped (≤ 100 KB ideal for portfolio). Hard ceiling 300 KB.

- **B.P1.4 — `renderer.compileAsync()` for WebGL shader compile off LCP path.** Threlte / Three.js sites: shader compile can be 100s of ms; defer to page-load idle.

- **B.P1.5 — `preconnect` to ≤ 2 critical cross-origin domains; `dns-prefetch` for less-critical.** Over-use harmful — preconnect floods the connection pool.

### B.P2 (nice)

- **B.P2.1 — OffscreenCanvas for heavy 3D.** Chromium 69+, Firefox 105+, Safari 17+.

- **B.P2.2 — Render-on-demand (not unconditional RAF) when scene is static.** Gate on `IntersectionObserver`. Saves battery + CPU.

- **B.P2.3 — WebGPU baseline with WebGL2 fallback.** Three.js r171+ does this automatically. Mobile Linux/Android Firefox still gaps as of 2026-Q2.

- **B.P2.4 — `size-adjust`/`ascent-override` on fallback `@font-face`.** Eliminates font-swap CLS by matching x-height of fallback to brand font.

---

## Domain C — Accessibility (WCAG 2.2 AA)

WCAG 2.2 finalized 2023-10-05; current normative standard. See `wcag-22-new-criteria.md` for new-in-2.2 items.

### C.P0 (must)

- **C.P0.1 — Semantic landmarks.** `<header>`, `<nav>`, `<main>`, `<footer>`, `<aside>`. Single `<main>` per page. ARIA landmarks override semantic ones — avoid conflict.

- **C.P0.2 — Skip link.** First focusable element; `<a href="#main">Skip to content</a>`. Visible on focus.

- **C.P0.3 — Visible focus indicator on all interactive elements.** Default browser ring is acceptable; custom focus styles must meet 3:1 contrast against background.

- **C.P0.4 — Alt text on all `<img>`.** `alt=""` for decorative is correct (announces empty). Missing `alt` attribute is wrong (screen readers may announce filename).

- **C.P0.5 — Color contrast WCAG 2.1/2.2 AA.** 4.5:1 normal text, 3:1 large text (≥18pt or ≥14pt bold), 3:1 non-text UI components. **APCA is NOT WCAG 3 — still use WCAG 2.x.**

- **C.P0.6 — Keyboard-only walk passes.** Disable mouse; navigate full page via Tab/Shift-Tab/Enter/Space/Arrows. No traps. No invisible focus.

### C.P1 (WCAG 2.2 new criteria)

See `wcag-22-new-criteria.md` for full detail.

- **C.P1.1 — 2.4.11 Focus Not Obscured (Min) AA.** Focused element not fully hidden by sticky headers/footers.
- **C.P1.2 — 2.5.7 Dragging Movements AA.** Any drag has single-pointer (tap/click) alternative.
- **C.P1.3 — 2.5.8 Target Size (Min) AA.** Interactive targets ≥ 24×24 CSS px. (Apple HIG / Material says 44 — use 44 if you can.)
- **C.P1.4 — 3.3.7 Redundant Entry A.** Don't re-ask for info already provided in same flow.
- **C.P1.5 — 3.2.6 Consistent Help A.** Help mechanisms in same relative order across pages.

### C.P2 (nice)

- **C.P2.1 — axe-core via Playwright in CI.** Catches ~50-57% of WCAG issues (vs Lighthouse a11y ~30%). Block on `serious`+.
- **C.P2.2 — Manual NVDA + Firefox / VoiceOver + Safari pass.** The other ~50% of WCAG issues automated tools miss.
- **C.P2.3 — `prefers-reduced-motion` full audit.** Every CSS `transition`, `animation`, `@keyframes`, WAAPI call gated on `no-preference` or wrapped.

---

## Domain D — Security

### D.P0 (must)

- **D.P0.1 — TLS 1.3 enabled; TLS 1.0/1.1 disabled.** TLS 1.2 acceptable fallback. SSL Labs grade ≥ A.

- **D.P0.2 — HSTS: `Strict-Transport-Security: max-age=63072000; includeSubDomains; preload`.** OWASP 2yr recommendation. Ramp up: 5min → 1d → 1yr → 2yr → preload submission.

- **D.P0.3 — Content-Security-Policy minimum.** At least `frame-ancestors 'none'; form-action 'self'; base-uri 'self'; object-src 'none'`. See `csp-recipes.md` for full templates per site type.

- **D.P0.4 — `X-Content-Type-Options: nosniff`.** Prevents MIME-type confusion attacks.

- **D.P0.5 — `Referrer-Policy: strict-origin-when-cross-origin`.** Balances analytics utility with cross-origin privacy.

### D.P1 (should)

- **D.P1.1 — `Permissions-Policy` denying unused features.** Replaces deprecated Feature-Policy. Example: `camera=(), microphone=(), geolocation=(), interest-cohort=()`.

- **D.P1.2 — SSL Labs grade A+.** Requires HSTS preload + strong cipher suites.

- **D.P1.3 — HSTS preload list submission.** Only after `max-age=63072000` confirmed stable on production. hstspreload.org.

### D.P2 (nice)

- **D.P2.1 — `Cross-Origin-Opener-Policy: same-origin`.** Enables `crossOriginIsolated`.

- **D.P2.2 — `Cross-Origin-Embedder-Policy: require-corp` or `credentialless`.** Only if needed for SharedArrayBuffer / high-res timers; breaks 3rd-party iframes/images without CORP.

- **D.P2.3 — `Cross-Origin-Resource-Policy: same-origin` on own assets.** Prevents hotlinking.

---

## Domain E — PWA / Observability / Privacy

### E.P0 (must)

- **E.P0.1 — Populated `site.webmanifest`.** `name`, `start_url`, `display: standalone` (or `minimal-ui`), `icons` ≥192 PNG + ≥512 PNG. Recommended `short_name`, `description`, `theme_color`, `background_color`.

### E.P1 (should)

- **E.P1.1 — Maskable icon variant.** `"purpose": "any maskable"` or separate maskable icon. Android adaptive icons. Keep important content in central 80% (40% radius safe zone).

- **E.P1.2 — `id` field in webmanifest.** Stable identifier for install prompts; 2026 addition to spec.

- **E.P1.3 — Cookie-free analytics (Plausible / Umami / Fathom / Simple Analytics).** Avoids GDPR consent banner; no bounce from banner; no Schrems II exposure. GA4 requires Consent Mode v2 banner.

### E.P2 (nice)

- **E.P2.1 — Service worker with stale-while-revalidate for HTML, cache-first for hashed assets, network-first for API.** Recommended for offline + repeat-visit caching. Optional in 2026 (Chrome/Edge install prompt no longer requires SW).

- **E.P2.2 — Runtime error capture.** Sentry / GlitchTip / Bugsink. Free tier sufficient for portfolio. Lightest: `window.onerror` + `unhandledrejection` → analytics event.

- **E.P2.3 — `web-vitals` library shipping metrics to backend.** Real-user p75 visibility before CrUX has enough data.

---

## Manual launch checklist (out-of-band, post-deploy)

These cannot be audited from the repo or via curl — they require user action against external services.

- [ ] **Google Search Console** — verify ownership, submit sitemap.xml, monitor Coverage + Performance reports
- [ ] **Bing Webmaster Tools** — verify ownership, submit sitemap (drives DuckDuckGo, ChatGPT Search citations, Copilot)
- [ ] **HSTS preload list submission** — only after `max-age=63072000` (2yr) burn-in. hstspreload.org
- [ ] **Facebook Sharing Debugger** — visit after OG change to refresh FB/IG cache (`developers.facebook.com/tools/debug/?q=<url>`, click "Scrape Again")
- [ ] **LinkedIn Post Inspector** — visit after OG change (`linkedin.com/post-inspector/?url=<url>`)
- [ ] **X / Twitter card** — X retired its Card Validator preview (only a log lookup remains); paste the URL into a new post on x.com to see the card, then discard the draft
- [ ] **IndexNow ping** (optional, if Bing/Yandex coverage matters) — POST to api.indexnow.org with key
- [ ] **DNS health check** — verify SPF/DKIM/DMARC if site sends email; verify CAA records (Let's Encrypt CAA)
- [ ] **404 page user-acceptance check** — render in browser; confirm helpful nav back to home
- [ ] **Mobile real-device check** — actual iOS Safari + Android Chrome; not just DevTools mobile emulation

---

## Tools / linters / validators (canonical reference)

| Tool | What it checks | URL | Cost |
|---|---|---|---|
| Google Rich Results Test | JSON-LD eligibility for rich snippets | search.google.com/test/rich-results | Free |
| Schema Markup Validator | Pure schema.org spec conformance | validator.schema.org | Free |
| Google Search Console | Indexing, Coverage, sitemap, CWV | search.google.com/search-console | Free (auth) |
| Bing Webmaster Tools | Bing indexing + IndexNow | bing.com/webmasters | Free (auth) |
| Lighthouse CI | Perf, a11y, best-practices, SEO | github.com/GoogleChrome/lighthouse-ci | Free |
| PageSpeed Insights | Lab + CrUX field p75 | pagespeed.web.dev | Free |
| web-vitals npm | Real-user CWV measurement | npmjs.com/package/web-vitals | Free |
| @axe-core/playwright | WCAG 2.2 via Playwright | npmjs.com/package/@axe-core/playwright | Free |
| pa11y-ci | WCAG via HTML CodeSniffer | npmjs.com/package/pa11y-ci | Free |
| size-limit | Bundle budget enforcement | github.com/ai/size-limit | Free |
| Facebook Sharing Debugger | OG validation + cache refresh | developers.facebook.com/tools/debug/ | Free |
| LinkedIn Post Inspector | LinkedIn OG validation | linkedin.com/post-inspector | Free |
| opengraph.dev | Multi-platform OG preview | opengraph.dev | Free tier |
| realfavicongenerator.net | Favicon stack + manifest | realfavicongenerator.net/favicon_checker | Free |
| Screaming Frog | Site-wide duplicate detection | screamingfrog.co.uk/seo-spider | Free <500 URLs |
| securityheaders.com | Header grade A-F | securityheaders.com | Free |
| ssllabs.com/ssltest | TLS config grade | ssllabs.com/ssltest | Free |
| Mozilla Observatory | Combined security score | observatory.mozilla.org | Free |
| hstspreload.org | HSTS preload eligibility | hstspreload.org | Free |

---

## Sources (cite when updating this checklist)

- [Core Web Vitals — Google Search Central](https://developers.google.com/search/docs/appearance/core-web-vitals) — INP replaced FID 2024-03-12
- [Web Vitals — web.dev](https://web.dev/articles/vitals)
- [WCAG 2.2 W3C Recommendation](https://www.w3.org/TR/WCAG22/) — finalized 2023-10-05
- [OWASP Secure Headers Project](https://owasp.org/www-project-secure-headers/)
- [OWASP HSTS Cheat Sheet](https://cheatsheetseries.owasp.org/cheatsheets/HTTP_Strict_Transport_Security_Cheat_Sheet.html)
- [Google Search Central — Build and submit a sitemap](https://developers.google.com/search/docs/crawling-indexing/sitemaps/build-sitemap)
- [schema.org/Person](https://schema.org/Person), [schema.org/ProfilePage](https://schema.org/ProfilePage)
- [Open Graph Protocol (ogp.me)](https://ogp.me/)
- [Anthropic — Does Claude crawl, and how to block](https://support.claude.com/en/articles/8896518)
- [Web Almanac 2025 — PWA chapter](https://almanac.httparchive.org/en/2025/pwa)
- [MDN — Web app manifest](https://developer.mozilla.org/en-US/docs/Web/Manifest)

Re-validate sources annually or when a check produces unexpected results.
