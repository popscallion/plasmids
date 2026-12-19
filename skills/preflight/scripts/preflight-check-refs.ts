#!/usr/bin/env bun
/**
 * preflight-check-refs.ts — Self-update infrastructure for /preflight references.
 *
 * Two modes:
 *
 *   1. PASSIVE (default; runs on every /preflight invocation as Step 0.5):
 *      Read HTML-comment frontmatter from each reference doc; emit P2 findings
 *      when last_verified > recheck_cadence_days. No network calls. <1s.
 *
 *   2. ACTIVE (--refresh-references or --refresh, opt-in; user-triggered when reviewing P2 findings;
 *      the skill-level option is /preflight --refresh-references):
 *      For each ref doc with auto_check: enabled AND age > cadence, fetch each
 *      source[] URL, extract relevant text snippets, emit drift findings if
 *      content has changed materially since last commit.
 *
 * The references live in this skill's own folder (../references), wherever it is installed, so every
 * project that runs /preflight reads one copy. Updates to reference frontmatter timestamps are made in the
 * skill's folder (not the audited project). Active mode emits structured proposals; the user reviews and
 * commits them where the skill is kept.
 *
 * Usage:
 *   bun preflight-check-refs.ts                 # passive age check only
 *   bun preflight-check-refs.ts --refresh-references   # active fetch + diff (alias: --refresh)
 *   bun preflight-check-refs.ts --refs-dir=...  # override references/ location
 *
 * Output: JSON-lines findings to stdout, consumable by report.sh.
 */

import { readdir, readFile } from 'fs/promises';
import { join, basename } from 'path';

const args = process.argv.slice(2);
const REFRESH = args.includes('--refresh') || args.includes('--refresh-references');
const refsDirArg = args.find((a) => a.startsWith('--refs-dir='));
const REFS_DIR = refsDirArg?.split('=')[1] ?? join(import.meta.dir, '..', 'references');

function emit(finding: Record<string, unknown>) {
	console.log(JSON.stringify(finding));
}

interface RefMeta {
	file: string;
	last_verified?: string;
	recheck_cadence_days?: number;
	volatility?: 'LOW' | 'MEDIUM' | 'HIGH';
	auto_check?: 'enabled' | 'disabled';
	sources?: string[];
	notes?: string;
	raw?: string;
}

/**
 * Parse HTML-comment frontmatter from a markdown file's first comment block.
 * Expects a leading `<!-- ... -->` containing YAML-like `key: value` lines.
 */
function parseFrontmatter(content: string, filePath: string): RefMeta | null {
	const match = content.match(/^\s*<!--\s*([\s\S]*?)-->/);
	if (!match) return null;
	const block = match[1];
	const meta: RefMeta = { file: filePath };

	// Parse simple key: value lines + array via leading "- "
	const lines = block.split('\n').map((l) => l.replace(/^\s+/, ''));
	let currentArrayKey: string | null = null;
	let currentMultilineKey: string | null = null;
	let multilineBuffer: string[] = [];

	for (const raw of lines) {
		const line = raw.trimEnd();
		if (!line) continue;

		if (currentMultilineKey) {
			if (line.startsWith('  ') || line.startsWith('\t')) {
				multilineBuffer.push(line.trim());
				continue;
			} else {
				// End of multiline
				(meta as Record<string, unknown>)[currentMultilineKey] = multilineBuffer.join(' ');
				currentMultilineKey = null;
				multilineBuffer = [];
			}
		}

		if (line.startsWith('- ')) {
			if (currentArrayKey) {
				((meta as Record<string, unknown>)[currentArrayKey] as string[]).push(line.slice(2).trim());
				continue;
			}
		}

		currentArrayKey = null;

		const kvMatch = line.match(/^([a-z_]+):\s*(.*)$/);
		if (!kvMatch) continue;

		const [, key, value] = kvMatch;
		if (value === '' || value === '|') {
			// Could be start of array (if next lines are `- ...`) or multiline literal
			if (value === '|') {
				currentMultilineKey = key;
				continue;
			}
			(meta as Record<string, unknown>)[key] = [];
			currentArrayKey = key;
		} else {
			// Coerce numbers + known string fields
			if (key === 'recheck_cadence_days') {
				meta.recheck_cadence_days = parseInt(value, 10);
			} else {
				(meta as Record<string, unknown>)[key] = value;
			}
		}
	}

	if (currentMultilineKey) {
		(meta as Record<string, unknown>)[currentMultilineKey] = multilineBuffer.join(' ');
	}

	return meta;
}

function daysSince(iso: string): number {
	const then = Date.parse(iso);
	if (Number.isNaN(then)) return Infinity;
	return Math.floor((Date.now() - then) / (1000 * 60 * 60 * 24));
}

async function passiveCheck(): Promise<RefMeta[]> {
	const files = await readdir(REFS_DIR);
	const mdFiles = files.filter((f) => f.endsWith('.md'));
	const results: RefMeta[] = [];

	for (const f of mdFiles) {
		const path = join(REFS_DIR, f);
		const content = await readFile(path, 'utf-8');
		const meta = parseFrontmatter(content, path);

		if (!meta) {
			emit({
				domain: 'X',
				priority: 'P2',
				id: `X.refs.no-fm.${basename(f, '.md')}`,
				check: 'ref-frontmatter',
				status: 'fail',
				detail: `Reference doc ${f} lacks <!-- last_verified: ... --> frontmatter`,
				file: path,
				fix: 'Add frontmatter: last_verified, recheck_cadence_days, volatility, auto_check, sources[]'
			});
			continue;
		}

		results.push(meta);

		const age = meta.last_verified ? daysSince(meta.last_verified) : Infinity;
		const cadence = meta.recheck_cadence_days ?? 365;

		if (age > cadence) {
			emit({
				domain: 'X',
				priority: 'P2',
				id: `X.refs.stale.${basename(f, '.md')}`,
				check: 'ref-stale',
				status: 'fail',
				detail: `${f} last verified ${age}d ago (cadence ${cadence}d for volatility:${meta.volatility ?? 'unknown'})`,
				file: path,
				fix: meta.auto_check === 'enabled' ? `Run /preflight --refresh-references to auto-validate against ${meta.sources?.length ?? 0} source(s)` : 'Manual review needed; auto_check disabled for this doc'
			});
		} else if (age > cadence * 0.75) {
			// Soft warning at 75% of cadence
			emit({
				domain: 'X',
				priority: 'P2',
				id: `X.refs.aging.${basename(f, '.md')}`,
				check: 'ref-aging',
				status: 'pass',
				detail: `${f} aging: ${age}d/${cadence}d (recheck approaching)`,
				file: path
			});
		} else {
			emit({
				domain: 'X',
				priority: 'P2',
				id: `X.refs.fresh.${basename(f, '.md')}`,
				check: 'ref-fresh',
				status: 'pass',
				detail: `${f} fresh: ${age}d/${cadence}d (vol:${meta.volatility})`,
				file: path
			});
		}
	}

	return results;
}

async function activeRefresh(refs: RefMeta[]): Promise<void> {
	const auto = refs.filter((r) => r.auto_check === 'enabled' && r.sources?.length);

	for (const ref of auto) {
		for (const url of ref.sources ?? []) {
			try {
				const res = await fetch(url, {
					signal: AbortSignal.timeout(10000),
					headers: { 'User-Agent': 'preflight-check-refs/1.0 (+/preflight skill self-update)' }
				});
				if (!res.ok) {
					emit({
						domain: 'X',
						priority: 'P1',
						id: `X.refs.fetch.${basename(ref.file, '.md')}.${encodeURIComponent(url).slice(0, 20)}`,
						check: 'ref-source-fetch',
						status: 'fail',
						detail: `Source ${url} returned HTTP ${res.status} (referenced by ${basename(ref.file)})`,
						file: url,
						fix: 'URL may have moved; manually check and update sources[] in frontmatter'
					});
					continue;
				}
				const text = await res.text();
				// Coarse content hash: length + first/last 200 chars. Production-grade
				// content diff would extract semantic regions per ref-type, but length+endpoints
				// is sufficient to detect "page restructured" / "page deleted" cases.
				const fingerprint = `${text.length}:${text.slice(0, 200).replace(/\s+/g, ' ').trim().slice(0, 100)}...${text.slice(-200).replace(/\s+/g, ' ').trim().slice(-100)}`;
				emit({
					domain: 'X',
					priority: 'P2',
					id: `X.refs.fetched.${basename(ref.file, '.md')}.${url.split('/').pop()?.slice(0, 20)}`,
					check: 'ref-source-fetched',
					status: 'pass',
					detail: `Fetched ${url} (${text.length} bytes); fingerprint: ${fingerprint.slice(0, 120)}`,
					file: url,
					fix: 'No automated diff — orchestrator should sanity-check fingerprint against committed reference doc and propose updates if drift suspected'
				});
			} catch (e) {
				emit({
					domain: 'X',
					priority: 'P1',
					id: `X.refs.fetch.error.${basename(ref.file, '.md')}`,
					check: 'ref-source-fetch-error',
					status: 'fail',
					detail: `Failed to fetch ${url}: ${(e as Error).message}`,
					file: url
				});
			}
		}
	}
}

async function main() {
	const refs = await passiveCheck();
	if (REFRESH) {
		await activeRefresh(refs);
	}
}

main().catch((e) => {
	console.error(e);
	process.exit(1);
});
