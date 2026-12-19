<!--
last_verified: 2026-05-21
recheck_cadence_days: 180
volatility: MEDIUM
auto_check: disabled
sources:
  - https://ogp.me/
  - https://developers.facebook.com/docs/sharing/best-practices
  - https://developer.x.com/en/docs/x-for-websites/cards/overview/abouts-cards
  - https://www.linkedin.com/help/linkedin/answer/a521928
notes: OG Protocol spec frozen; per-platform size ceilings shift occasionally (WhatsApp 300KB has been hard cap since ~2022).
-->

# OG Image Platform Ceilings (2026-Q2)

**Last verified:** 2026-05-21

## File size ceilings (hardest constraint wins)

| Platform | Max file size | Dropped silently if exceeded |
|---|---|---|
| **WhatsApp** | **300 KB** | **Yes** — strictest, the canonical hard cap |
| Telegram | 5 MB | Yes |
| LinkedIn | 5 MB | Yes |
| Facebook / Instagram | 8 MB | Yes |
| X / Twitter | 5 MB | Yes |
| Slack | 8 MB | Yes |
| Discord | 8 MB | Yes |
| iMessage Rich Link | ~1 MB | Yes |

**Operative ceiling: 300 KB for universal coverage.** JPEG q80 at 1200×630 typically lands 80-150 KB.

## Dimensions

| Platform | Optimal | Min | Aspect |
|---|---|---|---|
| Facebook | 1200×630 | 600×315 | 1.91:1 |
| LinkedIn | 1200×627 | 200×200 | 1.91:1 |
| X / Twitter (large card) | 1200×675 | 300×157 | 16:9 |
| X / Twitter (summary) | 1200×630 (works) | 144×144 | 1:1 ideal |
| WhatsApp | 1200×630 inherits OG | — | 1.91:1 |
| iMessage | 1200×630 | — | 1.91:1 |
| Slack | 1200×630 | — | 1.91:1 |

**Universal sweet spot: 1200×630 (1.91:1).** Works on every platform; LinkedIn/FB optimized; X auto-cropped to 16:9 acceptably.

If you want X-optimized: 1200×675 (16:9). LinkedIn/FB will letterbox or crop.

## Safe zone

Keep critical content within ~1080×565 (90% of 1200×630). Platforms crop differently:
- FB/LinkedIn: usually full image
- WhatsApp: full image but downsized
- iMessage: crops to roughly square preview
- Telegram: may crop tall content

## Format

| Format | Size at 1200×630 q80 | Universal support |
|---|---|---|
| **JPEG** | ~80-150 KB | Yes — universal, recommended default |
| WebP | ~50-100 KB | Most platforms support; FB/LinkedIn yes; some older platforms fall back to fetching `<img>` src |
| AVIF | ~30-70 KB | Mixed; some platforms reject; not recommended for OG |
| PNG | ~300-800 KB | Often exceeds 300 KB WhatsApp cap — avoid unless graphic with no photographic content |

**Recommendation: JPEG q80.** Universal, predictable size, under WhatsApp cap.

## Required OG tags (Open Graph spec)

```html
<meta property="og:type" content="website" />
<meta property="og:url" content="https://example.com/" />
<meta property="og:title" content="..." />
<meta property="og:image" content="https://example.com/og.jpg" />
```

## Strongly recommended

```html
<meta property="og:description" content="..." />
<meta property="og:site_name" content="..." />
<meta property="og:locale" content="en_US" />
<meta property="og:image:width" content="1200" />
<meta property="og:image:height" content="630" />
<meta property="og:image:type" content="image/jpeg" />
<meta property="og:image:alt" content="..." />
```

Why declare width/height: some crawlers won't fetch the image without explicit dimensions (they assume slow / malformed otherwise).

## Twitter / X Cards

```html
<meta name="twitter:card" content="summary_large_image" />
<meta name="twitter:title" content="..." />
<meta name="twitter:description" content="..." />
<meta name="twitter:image" content="https://example.com/og.jpg" />
```

X falls back to OG when twitter-specific tags missing. Declare twitter tags only when content should differ from OG.

`twitter:site` and `twitter:creator` are optional in 2026; include for attribution if you want the byline-on-card UI.

## Per-page OG generation

A single static `og.jpg` is enough for the home page. For per-route OG (per project, per article):
- Generate at build time with @vercel/og or similar Satori-based renderer
- Or static cache per route
- Avoid runtime generation — too slow

## Cache refresh after change

When you change OG content, platforms cache aggressively. Refresh via:
- **Facebook:** developers.facebook.com/tools/debug/?q=URL → "Scrape Again"
- **LinkedIn:** linkedin.com/post-inspector/?url=URL
- **X / Twitter:** no refresh tool: X retired its Card Validator preview. Paste the URL into a new post on x.com to see the card
- **WhatsApp:** no manual refresh; cache TTL ~7 days

`/preflight --launch` automates the Facebook and LinkedIn refreshes in Tier 3 (see `launch-protocol.md`).

## Sources

- [Open Graph Protocol — ogp.me](https://ogp.me/)
- [Facebook Sharing Best Practices](https://developers.facebook.com/docs/sharing/best-practices)
- [LinkedIn — Making your website shareable](https://www.linkedin.com/help/linkedin/answer/a521928)
- [X — About Twitter Cards](https://developer.x.com/en/docs/x-for-websites/cards/overview/abouts-cards)
- [WhatsApp Sharing Limits — empirical](https://krumzi.com/blog/open-graph-image-sizes-for-social-media-the-complete-2026-guide) (300 KB ceiling)
