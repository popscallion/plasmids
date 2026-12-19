#!/usr/bin/env bun
/**
 * preflight-webgl.ts — Tier 2 WebGL context + Three.js scene-graph probe.
 *
 * For sites that use WebGL (Three.js / Threlte / regl / direct WebGL):
 *   1. Navigates Playwright headless to <url>
 *   2. Queries all <canvas> elements for getContext('webgl2') success + dims
 *   3. If window.__THREE_DEBUG__ exists (three.js sites that expose it), queries scene graph
 *   4. Reports failed contexts, scene-init errors, and 0-size canvases
 *   5. CLIENT-PREFERENCE PASS: re-probes under prefers-reduced-motion:reduce and
 *      flags any canvas that is non-zero normally but collapses to 0×0 under the
 *      pref — the "display:none on a JS-measured canvas" bug class. A measured
 *      WebGL element hidden via a motion-safe/reduced-motion gate reads 0×0 →
 *      degenerate camera frustum → stretched/blank render, visible ONLY to users
 *      with that OS accessibility setting.
 *
 * On repos without WebGL, this script reports n/a status and exits cleanly.
 *
 * Usage: bun preflight-webgl.ts <url>
 */

import { chromium, type Browser } from '@playwright/test';

const URL_ARG = process.argv[2];
if (!URL_ARG) {
	console.error('✗ preflight-webgl.ts requires <url> arg');
	process.exit(1);
}

function emit(finding: Record<string, unknown>) {
	console.log(JSON.stringify(finding));
}

type CanvasResult = {
	index: number;
	width: number;
	height: number;
	cssWidth: number;
	cssHeight: number;
	id: string;
	className: string;
	webglVersion: '2' | '1' | 'none';
	contextLost: boolean | null;
};
type Probe = { canvasCount: number; results: CanvasResult[]; threeReport: Record<string, unknown> | null };

async function probe(browser: Browser, reducedMotion: boolean): Promise<Probe> {
	const ctx = await browser.newContext(reducedMotion ? { reducedMotion: 'reduce' } : {});
	const page = await ctx.newPage();
	try {
		await page.goto(URL_ARG, { waitUntil: 'networkidle', timeout: 30000 });
		// Canvases are often mounted by client hydration AFTER networkidle (Threlte
		// <Canvas>, lazy scenes). Wait for one to appear + a short settle so the
		// drawing buffer is sized before we measure. No canvas → resolves to skip.
		await page.waitForSelector('canvas', { timeout: 8000 }).catch(() => {});
		await page.waitForTimeout(1500);
		return await page.evaluate(() => {
			const canvases = Array.from(document.querySelectorAll('canvas')) as HTMLCanvasElement[];
			const results = canvases.map((c, i) => {
				const gl2 = c.getContext('webgl2');
				const gl1 = gl2 ? null : c.getContext('webgl');
				let webglVersion: '2' | '1' | 'none' = 'none';
				if (gl2) webglVersion = '2';
				else if (gl1) webglVersion = '1';
				const rect = c.getBoundingClientRect();
				return {
					index: i,
					width: c.width,
					height: c.height,
					cssWidth: Math.round(rect.width),
					cssHeight: Math.round(rect.height),
					id: c.id || `(canvas-${i})`,
					className: c.className,
					webglVersion,
					contextLost: gl2 ? gl2.isContextLost() : gl1 ? gl1.isContextLost() : null,
				};
			});

			// Three.js debug probe (if exposed)
			const threeDebug = (window as unknown as { __THREE_DEBUG__?: unknown }).__THREE_DEBUG__;
			let threeReport: Record<string, unknown> | null = null;
			if (threeDebug && typeof threeDebug === 'object') {
				try {
					threeReport = {
						available: true,
						summary:
							typeof (threeDebug as { summary?: () => unknown }).summary === 'function'
								? (threeDebug as { summary: () => unknown }).summary()
								: 'present but no summary() method',
					};
				} catch (e) {
					threeReport = { available: true, error: (e as Error).message };
				}
			}

			return { canvasCount: canvases.length, results, threeReport };
		});
	} finally {
		await ctx.close();
	}
}

async function main() {
	const browser = await chromium.launch({ headless: true });
	try {
		const base = await probe(browser, false);

		if (base.canvasCount === 0) {
			emit({
				domain: 'B',
				priority: 'P2',
				id: 'B.webgl.canvas-count',
				check: 'webgl-canvas-presence',
				status: 'skip',
				detail: 'No <canvas> elements found — WebGL checks N/A for this site',
				file: URL_ARG,
			});
			await browser.close();
			return;
		}

		emit({
			domain: 'B',
			priority: 'P2',
			id: 'B.webgl.canvas-count',
			check: 'webgl-canvas-presence',
			status: 'pass',
			detail: `${base.canvasCount} <canvas> element(s) on page`,
			file: URL_ARG,
		});

		for (const r of base.results) {
			if (r.webglVersion === 'none') {
				emit({
					domain: 'B',
					priority: 'P1',
					id: `B.webgl.context.${r.index}`,
					check: 'webgl-context',
					status: 'fail',
					detail: `Canvas ${r.id} (${r.width}×${r.height}) failed to obtain WebGL2 or WebGL1 context`,
					file: URL_ARG,
					fix: 'Verify Three.js fallback path; check shader compile errors in console',
				});
			} else if (r.contextLost) {
				emit({
					domain: 'B',
					priority: 'P0',
					id: `B.webgl.lost.${r.index}`,
					check: 'webgl-context-lost',
					status: 'fail',
					detail: `Canvas ${r.id} WebGL context is LOST at load`,
					file: URL_ARG,
					fix: 'Investigate; may be GPU resource exhaustion or driver crash',
				});
			} else {
				emit({
					domain: 'B',
					priority: 'P1',
					id: `B.webgl.context.${r.index}`,
					check: 'webgl-context',
					status: 'pass',
					detail: `Canvas ${r.id} WebGL${r.webglVersion} context healthy`,
					file: URL_ARG,
				});
			}

			// 0-size guard (independent of any preference) — a canvas with a valid
			// context but 0 drawing-buffer or 0 CSS box renders nothing / degenerate.
			if (r.webglVersion !== 'none' && (r.width === 0 || r.height === 0 || r.cssWidth === 0 || r.cssHeight === 0)) {
				emit({
					domain: 'B',
					priority: 'P1',
					id: `B.webgl.zero-size.${r.index}`,
					check: 'webgl-canvas-zero-size',
					status: 'fail',
					detail: `Canvas ${r.id} is 0-sized at load (buffer ${r.width}×${r.height}, css ${r.cssWidth}×${r.cssHeight}) despite a live context — measurement likely failed (display:none ancestor, pre-layout measure, or DPR clamp).`,
					file: URL_ARG,
					fix: 'Ensure the canvas/container is laid out before measurement; do not display:none a measured canvas.',
				});
			}
		}

		if (base.threeReport) {
			emit({
				domain: 'B',
				priority: 'P2',
				id: 'B.webgl.three-debug',
				check: 'three-debug-probe',
				status: 'pass',
				detail: `__THREE_DEBUG__ probe found: ${JSON.stringify(base.threeReport).slice(0, 300)}`,
				file: URL_ARG,
			});
		}

		// === CLIENT-PREFERENCE PASS: prefers-reduced-motion ===
		const rm = await probe(browser, true);
		const baseByIndex = new Map(base.results.map((r) => [r.index, r]));
		let collapses = 0;
		for (const r of rm.results) {
			const b = baseByIndex.get(r.index);
			const baseOk = b && b.width > 0 && b.height > 0 && b.cssWidth > 0 && b.cssHeight > 0;
			const rmCollapsed = r.width === 0 || r.height === 0 || r.cssWidth === 0 || r.cssHeight === 0;
			if (baseOk && rmCollapsed) {
				collapses++;
				emit({
					domain: 'B',
					priority: 'P1',
					id: `B.webgl.reduced-motion-collapse.${r.index}`,
					check: 'reduced-motion-canvas-collapse',
					status: 'fail',
					detail: `Canvas ${r.id} is ${b!.cssWidth}×${b!.cssHeight} normally but collapses to ${r.cssWidth}×${r.cssHeight} under prefers-reduced-motion:reduce. A JS-measured WebGL element is being hidden by a motion-safe/reduced-motion gate (e.g. Tailwind \`hidden motion-safe:block\`) → 0-size measurement → degenerate/stretched render, visible only to users with Reduce Motion enabled.`,
					file: URL_ARG,
					fix: "Never gate a JS-measured element's display on a preference query. If the render is static (no animation), don't gate it at all. If it animates, conditionally MOUNT a static fallback vs the live canvas — never display:none the measured canvas.",
				});
			}
		}
		if (rm.canvasCount < base.canvasCount) {
			emit({
				domain: 'B',
				priority: 'P2',
				id: 'B.webgl.reduced-motion-count',
				check: 'reduced-motion-canvas-count',
				status: 'fail',
				detail: `${base.canvasCount - rm.canvasCount} canvas(es) disappear under prefers-reduced-motion:reduce (count ${base.canvasCount} → ${rm.canvasCount}). Confirm this is intentional (a static fallback shown instead) and not a measurement break.`,
				file: URL_ARG,
				fix: 'If a static fallback replaces the canvas under reduced-motion, ensure the fallback is laid out and the canvas is unmounted (not display:none while still measured).',
			});
		}
		if (collapses === 0 && rm.canvasCount === base.canvasCount) {
			emit({
				domain: 'B',
				priority: 'P1',
				id: 'B.webgl.reduced-motion',
				check: 'reduced-motion-canvas-collapse',
				status: 'pass',
				detail: `All ${base.canvasCount} canvas(es) keep non-zero size under prefers-reduced-motion:reduce`,
				file: URL_ARG,
			});
		}

		await browser.close();
	} catch (e) {
		emit({
			domain: 'B',
			priority: 'P0',
			id: 'B.webgl.error',
			check: 'webgl-probe',
			status: 'fail',
			detail: `Playwright probe failed: ${(e as Error).message}`,
			file: URL_ARG,
			fix: 'Verify Playwright + Chromium installed',
		});
		await browser.close().catch(() => {});
	}
}

main().catch((e) => {
	console.error(e);
	process.exit(1);
});
