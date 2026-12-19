#!/usr/bin/env bun
/**
 * preflight-console.ts — Tier 2 console error capture.
 *
 * Navigates Playwright headless to <url> and captures:
 *   - console errors (page.on('console'), filtered to severity=error)
 *   - uncaught exceptions (page.on('pageerror'))
 *   - failed network requests (page.on('requestfailed'))
 *   - CSP violations (securitypolicyviolation event)
 *
 * Treats errors as P0 findings; warnings as P1 informational.
 *
 * Usage: bun preflight-console.ts <url> [route2 route3...]
 * Default routes: just <url> if no extras given.
 */

import { chromium } from '@playwright/test';

const args = process.argv.slice(2);
if (args.length === 0) {
	console.error('✗ preflight-console.ts requires at least <url> arg');
	process.exit(1);
}
const baseUrl = args[0].replace(/\/$/, '');
const routes = args.length > 1 ? args.slice(1) : ['/'];

function emit(finding: Record<string, unknown>) {
	console.log(JSON.stringify(finding));
}

async function checkRoute(browser: import('@playwright/test').Browser, url: string) {
	const ctx = await browser.newContext();
	const page = await ctx.newPage();

	const errors: string[] = [];
	const pageErrors: string[] = [];
	const failedRequests: string[] = [];
	const cspViolations: string[] = [];

	page.on('console', (msg) => {
		if (msg.type() === 'error') errors.push(msg.text());
	});
	page.on('pageerror', (err) => pageErrors.push(err.message));
	page.on('requestfailed', (req) => {
		// Ignore favicon and analytics 404s — too noisy
		const u = req.url();
		if (u.includes('favicon') || u.includes('analytics') || u.includes('gtag') || u.includes('plausible')) return;
		failedRequests.push(`${req.method()} ${u} (${req.failure()?.errorText})`);
	});

	await page.addInitScript(() => {
		document.addEventListener('securitypolicyviolation', (e) => {
			// Push into a global so we can read after
			(window as unknown as { __cspViolations: string[] }).__cspViolations ??= [];
			(window as unknown as { __cspViolations: string[] }).__cspViolations.push(
				`${e.violatedDirective}: ${e.blockedURI || e.sourceFile}`,
			);
		});
	});

	try {
		await page.goto(url, { waitUntil: 'networkidle', timeout: 30000 });
		const violations = await page.evaluate(() => (window as unknown as { __cspViolations?: string[] }).__cspViolations ?? []);
		cspViolations.push(...violations);
	} catch (e) {
		emit({
			domain: 'B',
			priority: 'P0',
			id: 'B.console.nav',
			check: 'console-navigation',
			status: 'fail',
			detail: `Navigation to ${url} failed: ${(e as Error).message}`,
			file: url,
			fix: 'Verify URL reachable + page does not throw at load',
		});
		await ctx.close();
		return;
	}

	await ctx.close();

	// Emit findings
	if (errors.length === 0 && pageErrors.length === 0) {
		emit({
			domain: 'B',
			priority: 'P0',
			id: 'B.console.errors',
			check: 'console-errors',
			status: 'pass',
			detail: `No console errors on ${url}`,
			file: url,
		});
	} else {
		const all = [...errors, ...pageErrors];
		emit({
			domain: 'B',
			priority: 'P0',
			id: 'B.console.errors',
			check: 'console-errors',
			status: 'fail',
			detail: `${all.length} console error(s) on ${url}: ${all.slice(0, 3).join(' | ').slice(0, 300)}`,
			file: url,
			fix: 'Open DevTools console on this URL; resolve each error',
		});
	}

	if (failedRequests.length > 0) {
		emit({
			domain: 'B',
			priority: 'P1',
			id: 'B.console.failed-requests',
			check: 'failed-network-requests',
			status: 'fail',
			detail: `${failedRequests.length} failed request(s): ${failedRequests.slice(0, 3).join(' | ').slice(0, 300)}`,
			file: url,
			fix: 'Check Network tab; resolve 404s/CORS/blocked resources',
		});
	}

	if (cspViolations.length > 0) {
		emit({
			domain: 'D',
			priority: 'P1',
			id: 'D.console.csp',
			check: 'csp-violations',
			status: 'fail',
			detail: `${cspViolations.length} CSP violation(s): ${cspViolations.slice(0, 3).join(' | ').slice(0, 300)}`,
			file: url,
			fix: 'Loosen CSP for the violated directive OR remove the violating resource. See references/csp-recipes.md',
		});
	}
}

async function main() {
	const browser = await chromium.launch({ headless: true });
	try {
		for (const route of routes) {
			const fullUrl = route.startsWith('http') ? route : `${baseUrl}${route.startsWith('/') ? route : '/' + route}`;
			await checkRoute(browser, fullUrl);
		}
	} finally {
		await browser.close();
	}
}

main().catch((e) => {
	console.error(e);
	process.exit(1);
});
