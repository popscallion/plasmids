<!--
last_verified: 2026-05-21
recheck_cadence_days: 90
volatility: HIGH
auto_check: enabled
sources:
  - https://support.claude.com/en/articles/8896518
  - https://developers.openai.com/api/docs/bots
  - https://developers.google.com/search/docs/crawling-indexing/google-common-crawlers
  - https://docs.perplexity.ai/docs/resources/perplexity-crawlers
  - https://support.apple.com/en-us/119829
  - https://developers.facebook.com/docs/sharing/webmasters/web-crawlers/
  - https://docs.mistral.ai/robots
-->

# AI Crawler User-Agent Strings (2026-Q2)

**Last verified:** 2026-05-21 (added MistralAI-User + Meta-ExternalFetcher; Grok/DeepSeek caveats)
**Source:** vendor documentation per row; re-verify quarterly per machine-readable frontmatter above (`/preflight --refresh-references` checks the sources).

## Three-tier opt-out model

| Tier | Effectiveness | Mechanism |
|---|---|---|
| 1 | **High** (well-behaved bots only; not enforceable) | `robots.txt` User-agent rules. Major AI vendors document their crawler strings and honor disallow. |
| 2 | **Medium** (voluntary; no W3C standard) | `<meta name="robots" content="noai, noimageai">`. OpenAI/Anthropic/Perplexity/Amazon documented as respecting. |
| 3 | **Low** (navigation aid, not gatekeeping) | `/llms.txt` — markdown index helping LLMs cite content accurately. ~10% adoption per SE Ranking 2026. Does NOT block training. |

## Crawler strings by purpose

### Training crawlers (block these to opt out of LLM training)

| String | Vendor | Purpose | Confirmed 2026 |
|---|---|---|---|
| `GPTBot` | OpenAI | GPT model training | ✓ |
| `ClaudeBot` | Anthropic | Claude model training | ✓ (replaces deprecated `Claude-Web`, `anthropic-ai`) |
| `Google-Extended` | Google | Gemini training (distinct from Googlebot — Search still works) | ✓ |
| `CCBot` | Common Crawl | Open training dataset | ✓ |
| `Bytespider` | ByteDance | Training | ✓ |
| `Meta-ExternalAgent` | Meta | Training | ✓ |
| `Amazonbot` | Amazon | Training | ✓ |
| `Applebot-Extended` | Apple | Training (Apple Intelligence) | ✓ |
| `Diffbot` | Diffbot | Knowledge graph | ✓ |
| `cohere-ai` | Cohere | Training | ✓ (community-documented; no formal vendor doc) |
| `Omgili`, `omgilibot` | Webz.io | Web archive | ✓ |
| `FacebookBot` | Meta | Llama training | ✓ |
| `PetalBot` | Huawei | Training | ✓ |
| **`Meta-ExternalFetcher`** | **Meta** | **Meta AI on-demand fetch with attribution** | ✓ added 2026-05-21 |
| `GrokBot` / `xAI-Grok` / `Grok-DeepSearch` | xAI | Training + answer | ⚠ **observed traffic spoofs browser UAs; robots.txt blocks have signaling value only** |
| `DeepSeekBot` (community-documented) | DeepSeek | Training | ⚠ **vendor publishes NO official UA; crawls anonymously. Block is signaling-only** |

### Search/answer-engine crawlers (drive traffic back — typically allow)

| String | Vendor | Purpose | Confirmed 2026 |
|---|---|---|---|
| `OAI-SearchBot` | OpenAI | ChatGPT Search crawl | ✓ |
| `ChatGPT-User` | OpenAI | On-demand user fetch (real-time) | ✓ |
| `Claude-SearchBot` | Anthropic | Claude search index | ✓ |
| `Claude-User` | Anthropic | On-demand user fetch | ✓ |
| `PerplexityBot` | Perplexity | Search index | ✓ |
| `Perplexity-User` | Perplexity | On-demand fetch | ✓ |
| `YouBot` | You.com | Search | ✓ |
| **`MistralAI-User`** | **Mistral** | **Le Chat on-demand fetch** | ✓ added 2026-05-21 |

### Standard search engine crawlers (always allow — these are your SEO)

| String | Vendor | Purpose |
|---|---|---|
| `Googlebot` | Google | Google Search (NOT same as Google-Extended for AI training) |
| `Bingbot` | Microsoft | Bing Search + powers DuckDuckGo, Copilot |
| `DuckDuckBot` | DuckDuckGo | Fallback to Bing index |
| `YandexBot` | Yandex | Yandex Search |
| `Baiduspider` | Baidu | Baidu Search |

## Deprecated / dead strings (don't bother blocking)

- `Claude-Web` — Anthropic deprecated; no longer active
- `anthropic-ai` — Anthropic deprecated; no longer active
- Old Twitterbot variants — X uses generic crawlers now

## Sample robots.txt recipes

### Recipe A: allow everything (default for public portfolio)

```
User-agent: *
Disallow:

Sitemap: https://example.com/sitemap.xml
```

### Recipe B: block AI training, allow AI search

```
# Training crawlers — block
User-agent: GPTBot
Disallow: /

User-agent: ClaudeBot
Disallow: /

User-agent: Google-Extended
Disallow: /

User-agent: CCBot
Disallow: /

User-agent: Bytespider
Disallow: /

User-agent: Meta-ExternalAgent
Disallow: /

User-agent: Amazonbot
Disallow: /

User-agent: Applebot-Extended
Disallow: /

# Everything else (including search-tier AI bots, Googlebot, Bingbot)
User-agent: *
Disallow:

Sitemap: https://example.com/sitemap.xml
```

### Recipe C: block all AI (training + search) — strongest opt-out

Add Recipe B's training blocks PLUS:

```
User-agent: OAI-SearchBot
Disallow: /

User-agent: ChatGPT-User
Disallow: /

User-agent: Claude-SearchBot
Disallow: /

User-agent: Claude-User
Disallow: /

User-agent: PerplexityBot
Disallow: /

User-agent: Perplexity-User
Disallow: /
```

Note: this removes you from AI-search citations. Most portfolio sites want the opposite (visibility in AI answers).

## Meta tag complement (Tier 2)

For sites that want belt-and-suspenders signaling:

```html
<meta name="robots" content="noai, noimageai">
```

Or per-spec attribute on AI-specific content:

```html
<img src="..." data-ai-training="no">
```

Neither is W3C standard; both are voluntary conventions.

## llms.txt (Tier 3, optional navigation aid)

Place at `/llms.txt`:

```
# Your Site

> One-line description.

## Main content

- [Page title](https://example.com/page1.md): Description
- [Page title](https://example.com/page2.md): Description

## Optional content

- [Less critical](https://example.com/extra.md)
```

Does NOT block training. Helps LLMs cite your content accurately when they encounter it.

## When to re-verify

Annually, or when:
- A new major LLM launches
- Lighthouse / Search Console flags unknown bot in logs
- robots.txt rules stop having expected effect
- This file's "Last verified" date is over 12 months stale
