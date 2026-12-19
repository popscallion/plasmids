#!/usr/bin/env bun
/**
 * preflight-lighthouse.ts — Tier 2 Lighthouse wrapper.
 *
 * Spawns the `lighthouse` CLI as a subprocess. Lighthouse drives an installed
 * Chrome or Chromium (set CHROME_PATH to point it at one, e.g. Playwright's).
 *
 * Usage: bun preflight-lighthouse.ts <url> [--preset=mobile|desktop]
 *                                         [--thresholds=<file>] [--keep-json=<file>]
 *
 *   --preset       mobile (the default, Lighthouse's own default: no flag is passed)
 *                  or desktop (passes Lighthouse's --preset=desktop).
 *   --thresholds   a JSON file printed by compose-overrides.sh; its
 *                  thresholds.lighthouse values replace the built-in defaults below.
 *                  compose-overrides fills in the mobile values for keys the project
 *                  does not set, so a desktop run given that file checks performance
 *                  at 0.90 unless the project sets its own value.
 *   --keep-json    copy Lighthouse's full JSON report to this path. Otherwise the
 *                  report and its temporary folder are removed when the run ends.
 *
 * Built-in thresholds (0.0-1.0):
 *   mobile:  performance 0.90, accessibility 0.95, seo 0.95, best-practices 0.95
 *   desktop: performance 0.95, accessibility 0.95, seo 0.95, best-practices 0.95
 *
 * Finds the binary in ./node_modules/.bin, then on PATH, then in ~/.bun/bin
 * (install with `bun add -d lighthouse` in the project, or globally).
 */

import { spawn } from 'bun';
import { copyFileSync, existsSync, mkdtempSync, readFileSync, rmSync } from 'fs';
import { tmpdir } from 'os';
import { join } from 'path';

const URL_ARG = process.argv[2];
const argValue = (name: string) =>
	process.argv.find((a) => a.startsWith(`--${name}=`))?.slice(name.length + 3);
const PRESET = argValue('preset') === 'desktop' ? 'desktop' : 'mobile';
const THRESHOLDS_FILE = argValue('thresholds');
const KEEP_JSON = argValue('keep-json');

if (!URL_ARG || URL_ARG.startsWith('--')) {
	console.error('✗ preflight-lighthouse.ts requires <url> arg');
	process.exit(1);
}

function emit(finding: Record<string, unknown>) {
	console.log(JSON.stringify(finding));
}

type Thresholds = Record<string, number>;
const defaults: Record<'desktop' | 'mobile', Thresholds> = {
	desktop: { performance: 0.95, accessibility: 0.95, seo: 0.95, 'best-practices': 0.95 },
	mobile: { performance: 0.9, accessibility: 0.95, seo: 0.95, 'best-practices': 0.95 },
};

// Thresholds from compose-overrides.sh's JSON (thresholds.lighthouse), over the built-in defaults.
function loadThresholds(): Thresholds {
	const base = { ...defaults[PRESET] };
	if (!THRESHOLDS_FILE) return base;
	const resolved = JSON.parse(readFileSync(THRESHOLDS_FILE, 'utf-8')) as {
		thresholds?: { lighthouse?: Record<string, unknown> };
	};
	for (const [k, v] of Object.entries(resolved?.thresholds?.lighthouse ?? {})) {
		if (typeof v === 'number' && v >= 0 && v <= 1) base[k] = v;
		else throw new Error(`thresholds.lighthouse.${k} must be a number from 0 to 1 (got ${JSON.stringify(v)})`);
	}
	return base;
}

async function main() {
	let thresholds: Thresholds;
	try {
		thresholds = loadThresholds();
	} catch (e) {
		emit({
			domain: 'B',
			priority: 'P1',
			id: 'B.lighthouse.thresholds',
			check: 'lighthouse-thresholds',
			status: 'fail',
			detail: `Could not read thresholds from ${THRESHOLDS_FILE}: ${(e as Error).message}`,
			file: THRESHOLDS_FILE,
			fix: 'Pass the JSON that compose-overrides.sh prints (save its stdout to a file).',
		});
		return;
	}

	// Find the lighthouse binary: the project's node_modules, then PATH, then Bun's global folder.
	const candidates = [
		'./node_modules/.bin/lighthouse',
		Bun.which('lighthouse'),
		`${process.env.HOME}/.bun/bin/lighthouse`,
	];
	let bin: string | null = null;
	for (const c of candidates) {
		if (c && existsSync(c)) {
			bin = c;
			break;
		}
	}
	if (!bin) {
		emit({
			domain: 'B',
			priority: 'P1',
			id: 'B.lighthouse.dep',
			check: 'lighthouse-binary',
			status: 'skip',
			detail: 'lighthouse not found in ./node_modules/.bin, on PATH, or in ~/.bun/bin',
			file: URL_ARG,
			fix: 'Run: bun add -d lighthouse (in the project), or install it globally',
		});
		return;
	}

	// A private temporary folder for this run, removed in `finally` below.
	const outDir = mkdtempSync(join(tmpdir(), 'preflight-lh-'));
	const outFile = join(outDir, 'lh.json');

	const lhArgs = [
		URL_ARG,
		'--quiet',
		'--output=json',
		`--output-path=${outFile}`,
		'--chrome-flags=--headless=new --no-sandbox',
		// Mobile is Lighthouse's default and has no --preset value; only desktop takes the flag.
		...(PRESET === 'desktop' ? ['--preset=desktop'] : []),
		'--only-categories=performance,accessibility,best-practices,seo',
	];

	try {
		const proc = spawn([bin, ...lhArgs], { stderr: 'pipe', stdout: 'pipe' });
		const exitCode = await proc.exited;

		if (exitCode !== 0) {
			const stderr = await new Response(proc.stderr).text();
			emit({
				domain: 'B',
				priority: 'P1',
				id: 'B.lighthouse.run',
				check: 'lighthouse-run',
				status: 'fail',
				detail: `Lighthouse exited ${exitCode}: ${stderr.slice(0, 200)}`,
				file: URL_ARG,
				fix: 'Check that URL is reachable and Chromium binary works',
			});
			return;
		}

		const report = JSON.parse(readFileSync(outFile, 'utf-8'));
		const cats = report.categories;
		if (KEEP_JSON) copyFileSync(outFile, KEEP_JSON);

		for (const [key, threshold] of Object.entries(thresholds)) {
			const cat = cats[key];
			if (!cat) continue;
			const score = cat.score ?? 0;
			const pct = Math.round(score * 100);
			const thresholdPct = Math.round((threshold as number) * 100);
			if (score >= threshold) {
				emit({
					domain: 'B',
					priority: 'P0',
					id: `B.lighthouse.${key}`,
					check: `lighthouse-${key}`,
					status: 'pass',
					detail: `Lighthouse ${PRESET} ${key}: ${pct} (threshold ${thresholdPct})`,
					file: URL_ARG,
				});
			} else {
				emit({
					domain: 'B',
					priority: 'P0',
					id: `B.lighthouse.${key}`,
					check: `lighthouse-${key}`,
					status: 'fail',
					detail: `Lighthouse ${PRESET} ${key}: ${pct} (below threshold ${thresholdPct})`,
					file: URL_ARG,
					fix: `Improve ${key}; run 'npx lighthouse ${URL_ARG}${PRESET === 'desktop' ? ' --preset=desktop' : ''} --view' for detailed audit`,
				});
			}
		}

	} catch (e) {
		emit({
			domain: 'B',
			priority: 'P1',
			id: 'B.lighthouse.error',
			check: 'lighthouse-run',
			status: 'fail',
			detail: `Lighthouse run failed: ${(e as Error).message}`,
			file: URL_ARG,
			fix: 'Investigate; re-run with --keep-json=<file> to keep Lighthouse\'s full report',
		});
	} finally {
		rmSync(outDir, { recursive: true, force: true });
	}
}

main().catch((e) => {
	console.error(e);
	process.exit(1);
});
