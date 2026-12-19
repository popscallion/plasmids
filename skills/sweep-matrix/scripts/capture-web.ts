/**
 * capture-web — screenshot every (row × column) state of a web page, settled, at the target device.
 *
 *   bun capture-web.ts <config.ts> <outDir>
 *
 * The config's default export (see ../references/config-example.ts):
 *   url            base URL (a row's `query` is appended)
 *   viewport       { width, height } in CSS px — the TARGET device's visible area
 *   deviceScaleFactor
 *   rows           [{ id, query? }] — the first row is the REFERENCE
 *   cols           [{ id }]
 *   prepare?(page, row)          after load, once per row (open the thing under test)
 *   apply(page, row, col, i)     put the page in column i's state (deterministic: no timers, no hand)
 *   settle?        { quietMs = 700, maxMs = 6000 }
 *   contextOptions?  extra Playwright context options (isMobile, hasTouch, colorScheme …)
 *
 * Writes <outDir>/img/<row>-<col>.png, plus <outDir>/img/__repeat-<col>.png: the reference row
 * captured a SECOND time on a fresh page — its difference from the first is the capture's noise
 * floor (process.ts prints it). Settled = no WebGL draw call for quietMs (on-demand renderers stop
 * drawing once still); a page that never draws settles after quietMs.
 *
 * COPY this script into a scratch directory whose node_modules has @playwright/test, and run it
 * there: Bun resolves imports from the SCRIPT's location, not the working directory.
 * Uses the installed Google Chrome (channel 'chrome') when there is one, so no download is needed;
 * otherwise Playwright's own Chromium (install it with `bunx playwright install chromium`).
 */
import { chromium, type Page } from '@playwright/test';
import { mkdirSync } from 'node:fs';
import { resolve } from 'node:path';

type Row = { id: string; query?: string };
type Col = { id: string };
type Config = {
	url: string;
	viewport: { width: number; height: number };
	deviceScaleFactor?: number;
	rows: Row[];
	cols: Col[];
	prepare?: (page: Page, row: Row) => Promise<void>;
	apply: (page: Page, row: Row, col: Col, i: number) => Promise<void>;
	settle?: { quietMs?: number; maxMs?: number };
	contextOptions?: Record<string, unknown>;
};

const [configPath, outDir] = process.argv.slice(2);
if (!configPath || !outDir) {
	console.error('usage: bun capture-web.ts <config.ts> <outDir>');
	process.exit(2);
}
const cfg = (await import(resolve(configPath))).default as Config;
const quietMs = cfg.settle?.quietMs ?? 700;
const maxMs = cfg.settle?.maxMs ?? 6000;
mkdirSync(`${outDir}/img`, { recursive: true });

const withQuery = (q?: string) =>
	q ? `${cfg.url}${cfg.url.includes('?') ? '&' : '?'}${q}` : cfg.url;

const browser = (await chromium.launch({ channel: 'chrome', headless: true }).catch(() => chromium.launch({ headless: true })));

async function captureRow(row: Row, fileId: string) {
	const ctx = await browser.newContext({
		viewport: cfg.viewport,
		deviceScaleFactor: cfg.deviceScaleFactor ?? 1,
		...cfg.contextOptions
	});
	const page = await ctx.newPage();
	// Count WebGL draw calls — the settle signal.
	await page.addInitScript(() => {
		const w = window as unknown as { __sweepDraws: number };
		w.__sweepDraws = 0;
		for (const proto of [
			(globalThis as { WebGL2RenderingContext?: { prototype: object } }).WebGL2RenderingContext
				?.prototype,
			(globalThis as { WebGLRenderingContext?: { prototype: object } }).WebGLRenderingContext
				?.prototype
		]) {
			if (!proto) continue;
			const p = proto as Record<string, unknown>;
			for (const name of [
				'drawArrays',
				'drawElements',
				'drawArraysInstanced',
				'drawElementsInstanced',
				'drawRangeElements'
			]) {
				const orig = p[name] as ((...a: unknown[]) => unknown) | undefined;
				if (!orig) continue;
				p[name] = function (this: unknown, ...a: unknown[]) {
					w.__sweepDraws++;
					return orig.apply(this, a);
				};
			}
		}
	});
	await page.goto(withQuery(row.query), { waitUntil: 'load' });
	await page.evaluate(() => document.fonts.ready.then(() => true));
	if (cfg.prepare) await cfg.prepare(page, row);
	const draws = () => page.evaluate(() => (window as unknown as { __sweepDraws: number }).__sweepDraws);
	for (const [i, col] of cfg.cols.entries()) {
		await cfg.apply(page, row, col, i);
		let last = await draws();
		let stableSince = Date.now();
		const t0 = Date.now();
		while (Date.now() - stableSince < quietMs && Date.now() - t0 < maxMs) {
			await page.waitForTimeout(100);
			const d = await draws();
			if (d !== last) {
				last = d;
				stableSince = Date.now();
			}
		}
		const settled = Date.now() - t0 < maxMs;
		await page.screenshot({ path: `${outDir}/img/${fileId}-${col.id}.png` });
		console.log(`${fileId} ${col.id}${settled ? '' : '  ⚠ NOT SETTLED (still drawing at maxMs)'}`);
	}
	await ctx.close();
}

for (const row of cfg.rows) await captureRow(row, row.id);
await captureRow(cfg.rows[0]!, '__repeat'); // the determinism null
await browser.close();
