#!/usr/bin/env bun
/**
 * preflight-describe.ts — light-touch meta-description DRAFTING (human-gated).
 *
 * Drafts a meta/OG description from live page content and emits it as a SUGGESTION
 * finding. It NEVER writes to any file — "human-gated, never auto-write" is satisfied
 * by construction: the script only proposes; a human reviews + applies. LinkedIn
 * Post Inspector warns on descriptions under 100 characters.
 *
 * Usage: bun preflight-describe.ts <url>
 * Emits JSON-lines findings to stdout.
 */

const URL_ARG = process.argv[2];
if (!URL_ARG) {
	console.error('✗ preflight-describe.ts requires <url>');
	process.exit(1);
}

function emit(finding: Record<string, unknown>) {
	console.log(JSON.stringify(finding));
}

// Description length policy: LinkedIn wants >= 100 chars; Google truncates ~155-160.
const MIN = 100;
const MAX = 160;

function firstMatch(html: string, re: RegExp): string {
	const m = html.match(re);
	return m ? (m[1] ?? '').trim() : '';
}

function stripTags(s: string): string {
	return s
		.replace(/<[^>]+>/g, ' ')
		.replace(/\s+/g, ' ')
		.trim();
}

function clampToSentence(text: string, max: number): string {
	if (text.length <= max) return text;
	const cut = text.slice(0, max);
	// Prefer to end at a sentence/clause boundary, else last word boundary.
	const lastStop = Math.max(cut.lastIndexOf('. '), cut.lastIndexOf('! '), cut.lastIndexOf('? '));
	if (lastStop > max * 0.6) return cut.slice(0, lastStop + 1).trim();
	const lastSpace = cut.lastIndexOf(' ');
	return (lastSpace > 0 ? cut.slice(0, lastSpace) : cut).trim() + '…';
}

async function main() {
	let html = '';
	try {
		const res = await fetch(URL_ARG, { signal: AbortSignal.timeout(15000) });
		html = await res.text();
	} catch (e) {
		emit({
			domain: 'A',
			priority: 'P2',
			id: 'A.describe.fetch',
			check: 'describe-fetch',
			status: 'fail',
			detail: `Could not fetch ${URL_ARG}: ${(e as Error).message}`,
			file: URL_ARG,
			fix: 'Verify URL is reachable; run against a deployed or local-preview URL'
		});
		return;
	}

	const existing = firstMatch(html, /<meta[^>]*name=["']description["'][^>]*content=["']([^"']*)["']/i);
	const ogTitle = firstMatch(html, /<meta[^>]*property=["']og:title["'][^>]*content=["']([^"']*)["']/i);
	const title = ogTitle || stripTags(firstMatch(html, /<title[^>]*>([\s\S]*?)<\/title>/i));
	const h1 = stripTags(firstMatch(html, /<h1[^>]*>([\s\S]*?)<\/h1>/i));

	// First substantial paragraph (>= 40 chars of visible text).
	let para = '';
	const bodyMatch = html.match(/<body[^>]*>([\s\S]*)<\/body>/i);
	const body = bodyMatch ? bodyMatch[1] : html;
	for (const m of body.matchAll(/<p[^>]*>([\s\S]*?)<\/p>/gi)) {
		const t = stripTags(m[1] ?? '');
		if (t.length >= 40) {
			para = t;
			break;
		}
	}

	// If an existing description is already in policy, report adequate — no draft needed.
	if (existing && existing.length >= MIN && existing.length <= MAX) {
		emit({
			domain: 'A',
			priority: 'P2',
			id: 'A.describe.suggest',
			check: 'describe-suggest',
			status: 'pass',
			detail: `Existing meta description is in policy (${existing.length} chars, ${MIN}-${MAX}): "${existing}"`,
			file: URL_ARG
		});
		return;
	}

	// Draft from the strongest available signal: title + leading paragraph.
	const seedParts = [h1 || title, para].filter(Boolean);
	let draft = clampToSentence(seedParts.join(' — ').replace(/\s+/g, ' ').trim(), MAX);

	if (draft.length < MIN || !draft) {
		emit({
			domain: 'A',
			priority: 'P2',
			id: 'A.describe.suggest',
			check: 'describe-suggest',
			status: 'fail',
			detail: `Not enough page content to draft a >= ${MIN}-char description (got ${draft.length}). Title="${title}", h1="${h1}".`,
			file: URL_ARG,
			fix: 'Add a hand-written meta description (100-160 chars). Page lacks extractable prose for an auto-draft.'
		});
		return;
	}

	const reason = existing
		? `existing description is ${existing.length} chars (policy ${MIN}-${MAX})`
		: 'no meta description present';
	emit({
		domain: 'A',
		priority: 'P2',
		id: 'A.describe.suggest',
		check: 'describe-suggest',
		status: 'skip',
		detail: `DRAFT meta description (${draft.length} chars; ${reason}): "${draft}"`,
		file: URL_ARG,
		fix: 'DRAFT ONLY — review + edit for brand voice, then apply by hand to app.html / +layout.svelte <svelte:head>. NEVER auto-written (human-gated).'
	});
}

main().catch((e) => {
	console.error(e);
	process.exit(1);
});
