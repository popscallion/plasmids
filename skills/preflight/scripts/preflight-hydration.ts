#!/usr/bin/env bun
/**
 * preflight-hydration.ts — Tier 2 hydration health check (two failure families).
 *
 * FAMILY 1 — NO_FCP / crawlability (content visible only after JS hydration):
 *   opacity-0 → opacity-100 via $effect, display:none → block. Headless
 *   Chromium (Lighthouse / Googlebot / archive.org) may not wait for hydration
 *   → blank page → fatal SEO failure. Detected via SSR-vs-DOM text delta +
 *   body/h1 opacity/visibility fingerprints.
 *
 * FAMILY 2 — CSP-blocked / dead hydration (the JS never runs at all):
 *   A too-strict CSP (e.g. `script-src 'self'` with no hash for SvelteKit's
 *   inline bootstrap), or any uncaught exception during hydration, leaves the
 *   SSR shell painted but the client never wakes up. INVISIBLE to Family 1 and
 *   to curl/Lighthouse — the SSR content is present, FCP fires, delta ratio
 *   looks fine. Only a real-browser console-error listener catches it.
 *   See references/csp-recipes.md "Recipe S". Detected via console-error / pageerror / CSP-violation capture
 *   + a generic SvelteKit-bootstrap-ran probe.
 *
 * Usage: bun preflight-hydration.ts <url>
 * Emits JSON-lines findings to stdout.
 */

import { chromium } from '@playwright/test';

const URL_ARG = process.argv[2];
if (!URL_ARG) {
	console.error('✗ preflight-hydration.ts requires <url> arg');
	process.exit(1);
}

function emit(finding: Record<string, unknown>) {
	console.log(JSON.stringify(finding));
}

// Hydration-probe registry — keyed by the `hydrationProbe` selector from
// references/stack-profiles.yml. Each spec is fully serializable so it can be
// passed into page.evaluate(). A framework "bootstrapped" if any global key
// matches a prefix or an exact key. SvelteKit sets a `__sveltekit_*` global
// once its inline bootstrap runs.
// Extension point: add a row (next/astro/nuxt) when a non-SvelteKit consumer
// exists — e.g. Next sets `__NEXT_DATA__`, Nuxt sets `__NUXT__`.
type HydrationProbeSpec = { globalPrefixes?: string[]; globalKeys?: string[] };
const HYDRATION_PROBES: Record<string, { spec: HydrationProbeSpec; label: string }> = {
	sveltekit: { spec: { globalPrefixes: ['__sveltekit'] }, label: 'SvelteKit' },
};

// Self-detect the framework's hydration probe from the repo on disk (cwd),
// defaulting to the SvelteKit probe so behavior is unchanged when detection
// fails or the framework is unprofiled.
async function resolveHydrationProbe(): Promise<{ selector: string; spec: HydrationProbeSpec; label: string }> {
	let selector = 'sveltekit';
	try {
		const proc = Bun.spawn(['bash', `${import.meta.dir}/detect-stack.sh`, process.cwd()], {
			stdout: 'pipe',
			stderr: 'ignore',
		});
		const out = await new Response(proc.stdout).text();
		await proc.exited;
		const probe = JSON.parse(out.trim())?.hydrationProbe;
		if (probe && HYDRATION_PROBES[probe]) selector = probe;
	} catch {
		// detection unavailable (no bun/bash, non-repo cwd, unparseable) → keep default
	}
	return { selector, ...HYDRATION_PROBES[selector] };
}

async function main() {
	const hydrationProbe = await resolveHydrationProbe();

	// 1. Fetch raw HTML (SSR view)
	let ssrText = '';
	let ssrLen = 0;
	try {
		const res = await fetch(URL_ARG);
		const html = await res.text();
		// Strip script and style tags; extract <body> content; count visible text length
		const bodyMatch = html.match(/<body[^>]*>([\s\S]*)<\/body>/i);
		const bodyHtml = bodyMatch ? bodyMatch[1] : html;
		ssrText = bodyHtml
			.replace(/<script[\s\S]*?<\/script>/gi, '')
			.replace(/<style[\s\S]*?<\/style>/gi, '')
			.replace(/<[^>]+>/g, ' ')
			.replace(/\s+/g, ' ')
			.trim();
		ssrLen = ssrText.length;
	} catch (e) {
		emit({
			domain: 'B',
			priority: 'P0',
			id: 'B.live.hydration',
			check: 'hydration-fetch',
			status: 'fail',
			detail: `SSR fetch failed: ${(e as Error).message}`,
			file: URL_ARG,
			fix: 'Verify URL is reachable',
		});
		return;
	}

	// 2. Render via Playwright; compare hydrated body text length
	let browser;
	try {
		browser = await chromium.launch({ headless: true });
		const ctx = await browser.newContext();
		const page = await ctx.newPage();

		// FAMILY 2 capture — must attach BEFORE goto so we catch load-time errors.
		const consoleErrors: string[] = [];
		const cspViolations: string[] = [];
		page.on('console', (msg) => {
			if (msg.type() !== 'error') return; // warnings (e.g. font-preload timing) are not failures
			const text = msg.text();
			consoleErrors.push(text);
			if (/content security policy/i.test(text)) cspViolations.push(text);
		});
		page.on('pageerror', (err) => consoleErrors.push(`pageerror: ${err.message}`));

		await page.goto(URL_ARG, { waitUntil: 'networkidle', timeout: 30000 });

		// Get hydrated body text length
		const hydratedLen = await page.evaluate(() => document.body.innerText.length);

		// FAMILY 2 probe — framework bootstrap signal, selected via the resolved
		// hydrationProbe spec (default SvelteKit). The inline bootstrap sets a
		// framework global once it runs; a CSP-blocked bootstrap never sets it.
		// Soft signal (unprofiled frameworks won't match).
		const bootstrapRan = await page
			.evaluate((spec: HydrationProbeSpec) => {
				const keys = Object.keys(globalThis);
				const byPrefix = (spec.globalPrefixes ?? []).some((p) => keys.some((k) => k.startsWith(p)));
				const byKey = (spec.globalKeys ?? []).some((k) => k in globalThis);
				return byPrefix || byKey;
			}, hydrationProbe.spec)
			.catch(() => false);

		// Check critical-element visibility
		const criticalVisibility = await page.evaluate(() => {
			const bodyOpacity = parseFloat(getComputedStyle(document.body).opacity);
			const bodyVisibility = getComputedStyle(document.body).visibility;
			// Check first h1 if any
			const h1 = document.querySelector('h1');
			const h1Opacity = h1 ? parseFloat(getComputedStyle(h1).opacity) : 1;
			const h1Visible = h1 ? getComputedStyle(h1).visibility !== 'hidden' : true;
			return { bodyOpacity, bodyVisibility, h1Opacity, h1Visible, h1Present: !!h1 };
		});

		await browser.close();

		// Findings
		const ratio = ssrLen > 0 ? hydratedLen / ssrLen : Infinity;

		if (ssrLen === 0) {
			emit({
				domain: 'B',
				priority: 'P0',
				id: 'B.hydration.ssr-empty',
				check: 'hydration-delta',
				status: 'fail',
				detail: `SSR body is empty (no text rendered server-side); hydrated body has ${hydratedLen} chars`,
				file: URL_ARG,
				fix: 'Enable SSR or prerendering for indexable routes; content must be present in initial HTML',
			});
		} else if (ratio > 5) {
			emit({
				domain: 'B',
				priority: 'P0',
				id: 'B.hydration.ratio',
				check: 'hydration-delta',
				status: 'fail',
				detail: `Hydration delta ratio ${ratio.toFixed(1)}x — most content (${hydratedLen} chars) only appears after JS executes (SSR: ${ssrLen} chars)`,
				file: URL_ARG,
				fix: 'Reduce JS-gated content; ensure crawlers see hero/h1/main body in SSR HTML',
			});
		} else if (ratio > 2) {
			emit({
				domain: 'B',
				priority: 'P1',
				id: 'B.hydration.ratio',
				check: 'hydration-delta',
				status: 'fail',
				detail: `Hydration delta ratio ${ratio.toFixed(1)}x — significant content appears after hydration`,
				file: URL_ARG,
				fix: 'Review which sections render only after JS; favor SSR for above-fold critical content',
			});
		} else {
			emit({
				domain: 'B',
				priority: 'P0',
				id: 'B.hydration.ratio',
				check: 'hydration-delta',
				status: 'pass',
				detail: `Hydration delta ratio ${ratio.toFixed(1)}x (acceptable; SSR ${ssrLen} → DOM ${hydratedLen} chars)`,
				file: URL_ARG,
			});
		}

		// NO_FCP fingerprint checks
		if (criticalVisibility.bodyOpacity < 0.5) {
			emit({
				domain: 'B',
				priority: 'P0',
				id: 'B.hydration.body-opacity',
				check: 'no-fcp-body-opacity',
				status: 'fail',
				detail: `<body> computed opacity = ${criticalVisibility.bodyOpacity} (NO_FCP class — headless Chrome may see blank page)`,
				file: URL_ARG,
				fix: 'Remove JS-gated opacity on body; body must be opaque by default in CSS',
			});
		}

		if (criticalVisibility.bodyVisibility === 'hidden') {
			emit({
				domain: 'B',
				priority: 'P0',
				id: 'B.hydration.body-visibility',
				check: 'no-fcp-body-visibility',
				status: 'fail',
				detail: `<body> computed visibility = hidden (NO_FCP class)`,
				file: URL_ARG,
				fix: 'Remove JS-gated visibility:hidden on body',
			});
		}

		if (criticalVisibility.h1Present && (criticalVisibility.h1Opacity < 0.5 || !criticalVisibility.h1Visible)) {
			emit({
				domain: 'B',
				priority: 'P0',
				id: 'B.hydration.h1-hidden',
				check: 'no-fcp-h1-hidden',
				status: 'fail',
				detail: `<h1> hidden/transparent at load (opacity=${criticalVisibility.h1Opacity}, visible=${criticalVisibility.h1Visible}) — may cause NO_FCP for headless crawlers`,
				file: URL_ARG,
				fix: 'Ensure h1 is visible by default; if entrance animation, gate via prefers-reduced-motion path that defaults to visible',
			});
		}

		// --- FAMILY 2: dead hydration ("renders but never wakes up") ---
		//
		// Generic console/CSP/network capture is owned by preflight-console.ts.
		// This module adds the ONE thing nothing else has: a positive "did the
		// client app actually hydrate" determination, with root-cause attribution
		// when it didn't. We avoid re-emitting generic console errors here so
		// `/preflight --full` doesn't show the same error twice under two IDs.
		const loadErrored = cspViolations.length > 0 || consoleErrors.length > 0;
		const cspCause = cspViolations.length > 0;

		if (!bootstrapRan && loadErrored) {
			// High-confidence dead-hydration: bootstrap global absent AND the page
			// threw at load: the signature of a page that renders but never hydrates.
			emit({
				domain: 'B',
				priority: 'P0',
				id: 'B.hydration.dead',
				check: 'hydration-dead',
				status: 'fail',
				detail: cspCause
					? `app did not hydrate — client bootstrap never ran and a CSP violation fired: ${cspViolations[0].slice(0, 120)}`
					: `app did not hydrate — client bootstrap never ran and the page threw at load: ${consoleErrors[0].slice(0, 120)}`,
				file: URL_ARG,
				fix: cspCause
					? 'CSP is blocking the inline hydration bootstrap. For SvelteKit use kit.csp (mode:hash) — see references/csp-recipes.md Recipe S. (Generic CSP/console findings are in the console check.)'
					: 'An exception during hydration killed the client app. Triage via preflight-console.ts findings / DevTools console.',
			});
		} else if (bootstrapRan) {
			emit({
				domain: 'B',
				priority: 'P0',
				id: 'B.hydration.dead',
				check: 'hydration-dead',
				status: 'pass',
				detail: loadErrored
					? `client hydrated — ${hydrationProbe.label} bootstrap ran, but the page logged ${consoleErrors.length} error(s) at load, ${cspViolations.length} of them CSP violations (the console check reports them)`
					: `client hydrated — ${hydrationProbe.label} bootstrap ran with no load-time errors`,
				file: URL_ARG,
			});
		} else {
			// No bootstrap global and no errors: likely a non-SvelteKit site, or a
			// framework whose global we don't probe. Informational, not a failure.
			emit({
				domain: 'B',
				priority: 'P2',
				id: 'B.hydration.dead',
				check: 'hydration-dead',
				status: 'skip',
				detail: `no ${hydrationProbe.label} bootstrap global detected and no load errors — non-${hydrationProbe.label} site or unprobed framework`,
				file: URL_ARG,
				fix: `For non-${hydrationProbe.label} sites, rely on preflight-console.ts (console/CSP errors) for hydration-failure signal`,
			});
		}
	} catch (e) {
		if (browser) await browser.close().catch(() => {});
		emit({
			domain: 'B',
			priority: 'P0',
			id: 'B.hydration.error',
			check: 'hydration-delta',
			status: 'fail',
			detail: `Playwright navigation failed: ${(e as Error).message}`,
			file: URL_ARG,
			fix: 'Verify Playwright is installed (`bunx playwright install chromium`); verify URL is reachable',
		});
	}
}

main().catch((e) => {
	console.error(e);
	process.exit(1);
});
