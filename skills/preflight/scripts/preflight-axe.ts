#!/usr/bin/env bun
/**
 * preflight-axe.ts — Tier 2 axe-core a11y scan via Playwright.
 *
 * Runs @axe-core/playwright (if available) against <url>. Blocks on 'serious'+
 * impact; reports 'moderate'+ as warnings.
 *
 * Usage: bun preflight-axe.ts <url>
 *
 * Requires: `@playwright/test` and `@axe-core/playwright` where Bun can find them from
 * this script's folder (Bun resolves imports from the script, not the working directory):
 * `cd <this skill's folder> && bun add -d @playwright/test @axe-core/playwright`.
 */

import { chromium } from '@playwright/test';

const URL_ARG = process.argv[2];
if (!URL_ARG) {
	console.error('✗ preflight-axe.ts requires <url> arg');
	process.exit(1);
}

function emit(finding: Record<string, unknown>) {
	console.log(JSON.stringify(finding));
}

async function main() {
	let AxeBuilder: typeof import('@axe-core/playwright').default;
	try {
		const mod = await import('@axe-core/playwright');
		AxeBuilder = mod.default;
	} catch {
		emit({
			domain: 'C',
			priority: 'P1',
			id: 'C.axe.dep',
			check: 'axe-dep',
			status: 'skip',
			detail: '@axe-core/playwright not installed',
			file: URL_ARG,
			fix: `Install it next to this skill: cd "${import.meta.dir}/.." && bun add -d @axe-core/playwright`,
		});
		return;
	}

	const browser = await chromium.launch({ headless: true });
	try {
		const ctx = await browser.newContext();
		const page = await ctx.newPage();
		await page.goto(URL_ARG, { waitUntil: 'networkidle', timeout: 30000 });

		const results = await new AxeBuilder({ page })
			.withTags(['wcag2a', 'wcag2aa', 'wcag22a', 'wcag22aa'])
			.analyze();

		const buckets = { critical: 0, serious: 0, moderate: 0, minor: 0 };
		const summaries: string[] = [];

		for (const v of results.violations) {
			const impact = (v.impact ?? 'minor') as keyof typeof buckets;
			if (impact in buckets) buckets[impact]++;
			summaries.push(`${impact}: ${v.id} — ${v.nodes.length} node(s)`);
		}

		const serious = buckets.critical + buckets.serious;

		if (serious === 0 && buckets.moderate === 0 && buckets.minor === 0) {
			emit({
				domain: 'C',
				priority: 'P0',
				id: 'C.axe.clean',
				check: 'axe-clean',
				status: 'pass',
				detail: 'axe-core: 0 violations across WCAG 2.1/2.2 AA',
				file: URL_ARG,
			});
		} else if (serious > 0) {
			emit({
				domain: 'C',
				priority: 'P0',
				id: 'C.axe.serious',
				check: 'axe-serious',
				status: 'fail',
				detail: `axe-core: ${buckets.critical} critical + ${buckets.serious} serious violations. ${summaries.slice(0, 3).join(' | ')}`,
				file: URL_ARG,
				fix: 'Run axe-core devtools extension or `npx axe-core ' + URL_ARG + '` for detailed remediation per rule',
			});
		}

		if (buckets.moderate > 0) {
			emit({
				domain: 'C',
				priority: 'P1',
				id: 'C.axe.moderate',
				check: 'axe-moderate',
				status: 'fail',
				detail: `axe-core: ${buckets.moderate} moderate violation(s)`,
				file: URL_ARG,
				fix: 'Review and remediate; not merge-blocking but quality cost',
			});
		}

		if (buckets.minor > 0) {
			emit({
				domain: 'C',
				priority: 'P2',
				id: 'C.axe.minor',
				check: 'axe-minor',
				status: 'fail',
				detail: `axe-core: ${buckets.minor} minor violation(s)`,
				file: URL_ARG,
			});
		}

		// Note 2.5.8 target size: axe doesn't enforce by default; needs separate check
		emit({
			domain: 'C',
			priority: 'P1',
			id: 'C.wcag22.target-size',
			check: 'wcag22-target-size',
			status: 'skip',
			detail: 'WCAG 2.2 2.5.8 target-size (≥24×24 CSS px) requires manual check; axe-core does not enforce by default',
			file: URL_ARG,
			fix: 'See references/wcag-22-new-criteria.md',
		});
	} finally {
		await browser.close();
	}
}

main().catch((e) => {
	console.error(e);
	process.exit(1);
});
