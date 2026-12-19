#!/usr/bin/env bun
/**
 * preflight-launch.ts — Tier 3 control plane for one-time launch submissions.
 *
 * Discovers CDP endpoint, validates gates 1-2 (endpoint exists + alive),
 * and emits a structured action plan per service. The orchestrating skill
 * (Claude reading the report) drives mcp__chrome__* per launch-protocol.md
 * with AskUserQuestion gates per service.
 *
 * Per-service playbooks live in references/launch-protocol.md. This script
 * emits a machine-readable plan so the orchestrator can iterate without
 * re-parsing prose.
 *
 * Usage: bun preflight-launch.ts <url> [--services=gsc,bing,hsts,fb,linkedin]
 *   Default services: fb,linkedin (the cache-refresh group).
 *   Run from the project's root. CDP endpoint: BROWSER_CDP_URL, else
 *   ./.shared-browser.lock.json {"chromeCdpUrl": "http://127.0.0.1:9222"}
 *   (`cdpUrl` is accepted as an alternative key).
 *
 * Element targets in the plan follow the Chrome DevTools MCP snapshot model:
 * `fill`/`click` name a `role` and an optional `name` (a case-insensitive part of
 * the element's accessible name or text). The orchestrator calls take_snapshot,
 * finds the element with that role and name, and passes its uid to fill/click.
 * `wait` and text-`verify` name text for wait_for.
 */

import { existsSync, readFileSync } from 'fs';
import { join } from 'path';

const args = process.argv.slice(2);
const URL_ARG = args[0];
if (!URL_ARG) {
	console.error('✗ preflight-launch.ts requires <url>');
	process.exit(1);
}

const servicesArg = args.find((a) => a.startsWith('--services='))?.split('=')[1] ?? 'fb,linkedin';
const SERVICES = servicesArg.split(',').map((s) => s.trim());

function emit(finding: Record<string, unknown>) {
	console.log(JSON.stringify(finding));
}

// --- Per-platform account resolution (anti-drift) ---
// Each Tier-3 service maps to a platform; the expected account for that platform
// comes from .claude/preflight.accounts.local.yml (GITIGNORED — see overrides/README.md).
// The orchestrator surfaces + confirms the resolved account before any submission, so a
// drifted account is never silently used.
const SERVICE_PLATFORM: Record<string, string> = {
	gsc: 'google',
	bing: 'microsoft',
	linkedin: 'linkedin',
	fb: 'facebook',
};

function loadAccounts(): Record<string, string> {
	const p = join(process.cwd(), '.claude/preflight.accounts.local.yml');
	if (!existsSync(p)) return {};
	try {
		const y = Bun.YAML.parse(readFileSync(p, 'utf-8')) as { accounts?: Record<string, string> } | null;
		return y?.accounts ?? {};
	} catch {
		return {};
	}
}

function resolveExpectedAccount(svc: string, accounts: Record<string, string>): string | undefined {
	const platform = SERVICE_PLATFORM[svc];
	return platform ? accounts[platform] : undefined;
}

// --- DNS-first verification API resolution ---
// verificationDnsApi (cloudflare | manual | another DNS provider's name) drives DNS-based ownership
// verification (Google TXT, Bing CNAME). The DNS provider is NOT host-determined,
// so a per-repo override in .claude/preflight.local.yml wins over the host default
// in stack-profiles.yml; manual is the safe fallback.
function resolveVerificationDnsApi(): { api: string; source: string } {
	// 1. per-repo override (DNS provider is repo-specific, not host-inferable)
	const localPath = join(process.cwd(), '.claude/preflight.local.yml');
	if (existsSync(localPath)) {
		try {
			const y = Bun.YAML.parse(readFileSync(localPath, 'utf-8')) as { verificationDnsApi?: string } | null;
			if (y?.verificationDnsApi) return { api: y.verificationDnsApi, source: '.claude/preflight.local.yml' };
		} catch {
			/* ignore malformed local config */
		}
	}
	// 2. host default from stack-profiles.yml, keyed by the detected host
	try {
		const scriptDir = import.meta.dir;
		const det = Bun.spawnSync(['bash', join(scriptDir, 'detect-stack.sh'), process.cwd()], {
			stdout: 'pipe',
			stderr: 'ignore'
		});
		const host = (JSON.parse(det.stdout.toString().trim()) as { host?: string })?.host ?? 'unknown';
		const prof = Bun.YAML.parse(readFileSync(join(scriptDir, '../references/stack-profiles.yml'), 'utf-8')) as {
			hosts?: Record<string, { verificationDnsApi?: string }>;
		} | null;
		const api = prof?.hosts?.[host]?.verificationDnsApi;
		if (api) return { api, source: `host:${host} default` };
	} catch {
		/* detection/profile unavailable → fallback */
	}
	return { api: 'manual', source: 'fallback' };
}

// CDP discovery. BROWSER_CDP_URL wins; else .shared-browser.lock.json in the project root,
// a file any script of the user's that starts Chrome may write: {"chromeCdpUrl": "..."}
// (`cdpUrl` is accepted as an alternative key).
function discoverCdp(): string | null {
	const envUrl = process.env.BROWSER_CDP_URL;
	if (envUrl) return envUrl;

	const lockPath = join(process.cwd(), '.shared-browser.lock.json');
	if (existsSync(lockPath)) {
		try {
			const lock = JSON.parse(readFileSync(lockPath, 'utf-8'));
			if (lock.chromeCdpUrl) return lock.chromeCdpUrl;
			if (lock.cdpUrl) return lock.cdpUrl;
		} catch {
			/* fall through */
		}
	}
	return null;
}

// Service catalog — each service maps to a trust group + action plan.
// trust shape determines AskUserQuestion intensity:
//   - SUBMISSION group: per-service question at gate-6; high-commitment irreversible
//   - CACHE-REFRESH group: single batched question at start of group
// `role` + `name` locate an element in a take_snapshot result (name: a case-insensitive part of
// its accessible name or text; absent means the element of that role in the form being filled).
type Action =
	| { kind: 'open'; url: string }
	| { kind: 'wait'; text: string; timeoutMs?: number }
	| { kind: 'gate-4-login-wall' }
	| { kind: 'gate-3-account'; expectedAccount?: string }
	| { kind: 'gate-5-challenge' }
	| { kind: 'fill'; role: string; name?: string; value: string }
	| { kind: 'click'; role: string; name?: string }
	| { kind: 'screenshot'; label: string }
	| { kind: 'gate-6-approval'; question: string; level: 'standard' | 'irreversible' }
	| { kind: 'verify'; text?: string; role?: string; timeoutMs?: number }
	| { kind: 'close' };

interface ServicePlan {
	id: string;
	name: string;
	group: 'submission' | 'cache-refresh';
	trust: 'standard' | 'irreversible';
	prerequisites: string[];
	actions: Action[];
	auditField: string;
}

function buildServicePlan(svc: string, targetUrl: string, accounts: Record<string, string>): ServicePlan | null {
	const target = new URL(targetUrl);
	const host = target.hostname;
	const enc = encodeURIComponent(targetUrl);
	const encHost = encodeURIComponent(host);

	switch (svc) {
		case 'gsc':
			return {
				id: 'gsc',
				name: 'Google Search Console — submit sitemap.xml',
				group: 'submission',
				trust: 'standard',
				prerequisites: ['GSC property exists for domain', 'Domain ownership verified (HTML meta tag / DNS TXT / GA)'],
				actions: [
					{ kind: 'open', url: `https://search.google.com/search-console/sitemaps?resource_id=sc-domain:${encHost}` },
					{ kind: 'wait', text: 'Sitemaps', timeoutMs: 10000 },
					{ kind: 'gate-4-login-wall' },
					{ kind: 'gate-3-account', expectedAccount: resolveExpectedAccount('gsc', accounts) },
					{ kind: 'gate-5-challenge' },
					{ kind: 'fill', role: 'textbox', name: 'sitemap', value: 'sitemap.xml' },
					{ kind: 'screenshot', label: 'gsc-pre-submit' },
					{ kind: 'gate-6-approval', question: `Submit sitemap.xml to GSC for ${host}? (this registers the sitemap in Google's index pipeline)`, level: 'standard' },
					{ kind: 'click', role: 'button', name: 'Submit' },
					{ kind: 'verify', text: 'Sitemap submitted successfully', timeoutMs: 15000 },
					{ kind: 'screenshot', label: 'gsc-result' },
					{ kind: 'close' }
				],
				auditField: 'GSC | submit sitemap.xml'
			};

		case 'bing':
			return {
				id: 'bing',
				name: 'Bing Webmaster Tools — submit sitemap',
				group: 'submission',
				trust: 'standard',
				prerequisites: ['Site registered in Bing Webmaster + ownership verified'],
				actions: [
					{ kind: 'open', url: `https://www.bing.com/webmasters/sitemaps?siteUrl=${enc}` },
					{ kind: 'wait', text: 'Sitemaps', timeoutMs: 10000 },
					{ kind: 'gate-4-login-wall' },
					{ kind: 'gate-3-account', expectedAccount: resolveExpectedAccount('bing', accounts) },
					{ kind: 'gate-5-challenge' },
					// The sitemap field sits in a dialog opened by the "Submit sitemap" button.
					{ kind: 'click', role: 'button', name: 'Submit sitemap' },
					// Bing requires full absolute URL, unlike GSC
					{ kind: 'fill', role: 'textbox', name: 'sitemap', value: `https://${host}/sitemap.xml` },
					{ kind: 'screenshot', label: 'bing-pre-submit' },
					{ kind: 'gate-6-approval', question: `Submit https://${host}/sitemap.xml to Bing Webmaster? (also powers DuckDuckGo + Copilot)`, level: 'standard' },
					{ kind: 'click', role: 'button', name: 'Submit' },
					{ kind: 'verify', text: 'Submitted', timeoutMs: 15000 },
					{ kind: 'screenshot', label: 'bing-result' },
					{ kind: 'close' }
				],
				auditField: 'Bing | submit sitemap'
			};

		case 'hsts':
			return {
				id: 'hsts',
				name: 'HSTS preload list submission (IRREVERSIBLE ~1yr)',
				group: 'submission',
				trust: 'irreversible',
				prerequisites: [
					'Strict-Transport-Security: max-age >= 31536000 (1yr minimum)',
					'includeSubDomains directive present',
					'preload directive present',
					'Confirmed STABLE in production for at least 2 weeks (no burn-in shortcut)'
				],
				actions: [
					{ kind: 'open', url: `https://hstspreload.org/?domain=${encHost}` },
					{ kind: 'wait', text: 'Eligibility', timeoutMs: 30000 }, // server-side TLS verification
					{ kind: 'screenshot', label: 'hsts-eligibility' },
					{ kind: 'gate-6-approval', question: `HSTS preload submission for ${host} is IRREVERSIBLE for ~1 year. Removal cooldown is ~1 year. Confirm eligibility passes (see screenshot). Approve PERMANENT submission?`, level: 'irreversible' },
					{ kind: 'click', role: 'checkbox' }, // owner attestation
					{ kind: 'click', role: 'button', name: `Submit ${host} to the preload list` },
					{ kind: 'verify', text: 'submitted successfully', timeoutMs: 10000 },
					{ kind: 'screenshot', label: 'hsts-confirmation' },
					{ kind: 'close' }
				],
				auditField: 'HSTS preload | submit ' + host
			};

		case 'fb':
			return {
				id: 'fb',
				name: 'Facebook Sharing Debugger — cache refresh',
				group: 'cache-refresh',
				trust: 'standard',
				prerequisites: ['Logged into any FB account in CDP-Chrome'],
				actions: [
					{ kind: 'open', url: `https://developers.facebook.com/tools/debug/?q=${enc}` },
					{ kind: 'wait', text: 'Time Scraped', timeoutMs: 15000 },
					{ kind: 'gate-4-login-wall' },
					{ kind: 'click', role: 'button', name: 'Scrape Again' },
					{ kind: 'verify', text: 'Time Scraped', timeoutMs: 10000 },
					{ kind: 'screenshot', label: 'fb-refreshed' },
					{ kind: 'close' }
				],
				auditField: 'FB Debugger | scrape again'
			};

		case 'linkedin':
			return {
				id: 'linkedin',
				name: 'LinkedIn Post Inspector — cache refresh',
				group: 'cache-refresh',
				trust: 'standard',
				prerequisites: ['Logged into LinkedIn in CDP-Chrome'],
				actions: [
					{ kind: 'open', url: `https://www.linkedin.com/post-inspector/?url=${enc}` },
					{ kind: 'wait', text: 'Page Information', timeoutMs: 15000 },
					{ kind: 'gate-4-login-wall' },
					{ kind: 'click', role: 'button', name: 'Inspect' },
					{ kind: 'verify', role: 'img', timeoutMs: 10000 },
					{ kind: 'screenshot', label: 'linkedin-refreshed' },
					{ kind: 'close' }
				],
				auditField: 'LinkedIn Inspector | inspect'
			};

		default:
			return null;
	}
}

async function main() {
	const cdpUrl = discoverCdp();

	if (!cdpUrl) {
		emit({
			domain: 'Z',
			priority: 'P1',
			id: 'Z.launch.gate1.cdp',
			check: 'launch-gate-1-cdp',
			status: 'fail',
			detail: 'No CDP endpoint discovered (BROWSER_CDP_URL unset; no .shared-browser.lock.json in CWD)',
			file: process.cwd(),
			fix: 'Start Chrome with remote debugging (--remote-debugging-port=9222 and its own --user-data-dir), then set BROWSER_CDP_URL=http://127.0.0.1:9222 or write .shared-browser.lock.json {"chromeCdpUrl": "..."} in the project root. /preflight Tier 3 falls through to manual launch checklist.'
		});
		process.exit(1);
	}

	emit({
		domain: 'Z',
		priority: 'P0',
		id: 'Z.launch.gate1.cdp',
		check: 'launch-gate-1-cdp',
		status: 'pass',
		detail: `CDP endpoint discovered: ${cdpUrl}`,
		file: cdpUrl
	});

	// Gate 2: HTTP ping CDP /json/version endpoint.
	// CDP exposes both ws:// (debugger protocol) and http:// (introspection) on
	// the SAME host:port. If cdpUrl is a WebSocket URL like
	//   ws://127.0.0.1:9222/devtools/browser/<UUID>
	// we must derive the HTTP origin (ws→http, wss→https) and hit /json/version.
	// Naively appending /json/version to the ws:// path yields a bogus
	// ws://.../devtools/browser/<UUID>/json/version that Bun's fetch rejects
	// with "protocol must be http:, https: or s3:".
	try {
		let versionUrl: string;
		try {
			const parsed = new URL(cdpUrl);
			const httpProtocol = parsed.protocol === 'wss:' ? 'https:' : 'http:';
			versionUrl = `${httpProtocol}//${parsed.host}/json/version`;
		} catch {
			// Fall back to old behavior for non-URL-parseable inputs.
			versionUrl = cdpUrl.endsWith('/') ? `${cdpUrl}json/version` : `${cdpUrl}/json/version`;
		}
		const res = await fetch(versionUrl, { signal: AbortSignal.timeout(5000) });
		if (!res.ok) throw new Error(`status ${res.status}`);
		const v = (await res.json()) as { Browser?: string };
		emit({
			domain: 'Z',
			priority: 'P0',
			id: 'Z.launch.gate2.alive',
			check: 'launch-gate-2-alive',
			status: 'pass',
			detail: `CDP-Chrome alive: ${v.Browser ?? 'unknown version'}`,
			file: cdpUrl
		});
	} catch (e) {
		emit({
			domain: 'Z',
			priority: 'P0',
			id: 'Z.launch.gate2.alive',
			check: 'launch-gate-2-alive',
			status: 'fail',
			detail: `CDP endpoint configured but Chrome not responding: ${(e as Error).message}`,
			file: cdpUrl,
			fix: 'Start (or restart) Chrome with remote debugging (--remote-debugging-port=9222 and its own --user-data-dir). Re-invoke /preflight --launch after.'
		});
		process.exit(1);
	}

	// Resolve per-platform accounts up front so the orchestrator can confirm
	// each before any submission (anti-drift). expectedAccount is threaded into the
	// gate-3-account actions of submission services (gsc, bing).
	const accounts = loadAccounts();
	const accountSummary = SERVICES.filter((s) => SERVICE_PLATFORM[s]).map(
		(s) => `${s}→${SERVICE_PLATFORM[s]}: ${resolveExpectedAccount(s, accounts) ?? 'NOT CONFIGURED'}`
	);
	const missingSubmission = SERVICES.filter(
		(s) => (s === 'gsc' || s === 'bing') && !resolveExpectedAccount(s, accounts)
	);
	if (accountSummary.length > 0) {
		emit({
			domain: 'Z',
			priority: 'P1',
			id: 'Z.launch.accounts',
			check: 'launch-accounts',
			status: missingSubmission.length > 0 ? 'fail' : 'pass',
			detail:
				missingSubmission.length > 0
					? `Submission service(s) ${missingSubmission.join(', ')} have NO configured account — orchestrator MUST ask the user before submitting (drift risk). Resolved: ${accountSummary.join(' · ')}`
					: `Tier-3 accounts resolved (orchestrator CONFIRMS each before submission): ${accountSummary.join(' · ')}`,
			file: '.claude/preflight.accounts.local.yml',
			fix: 'Configure accounts in .claude/preflight.accounts.local.yml (GITIGNORED) — see overrides/README.md. Orchestrator confirms each via AskUserQuestion before submitting.'
		});
	}

	// Surface the DNS-first verification API for ownership-gated submission services.
	if (SERVICES.some((s) => s === 'gsc' || s === 'bing')) {
		const dns = resolveVerificationDnsApi();
		emit({
			domain: 'Z',
			priority: 'P2',
			id: 'Z.launch.dns-verify',
			check: 'launch-dns-verify',
			status: 'pass',
			detail: `DNS-first ownership verification API: ${dns.api} (${dns.source}). Google=TXT, Bing=CNAME — see launch-protocol.md "DNS-first ownership verification".`,
			file: process.cwd(),
			fix:
				dns.api === 'manual'
					? 'No DNS API resolved — verify ownership manually (add the TXT/CNAME via your DNS dashboard). Set verificationDnsApi in .claude/preflight.local.yml (cloudflare, or your DNS provider\'s name) to automate.'
					: `Use the ${dns.api} API/MCP to add the verification record (Google TXT / Bing CNAME), confirm propagation, then click verify.`
		});
	}

	// Build per-service plans
	const plans: ServicePlan[] = [];
	const unknown: string[] = [];
	for (const svc of SERVICES) {
		if (svc === 'x') {
			// Retired: X removed the Card Validator's preview, leaving only a log lookup, so there is
			// no cache refresh to automate (devcommunity.x.com/t/card-validator-preview-removal/175006).
			emit({
				domain: 'Z',
				priority: 'P2',
				id: 'Z.launch.retired.x',
				check: 'launch-service-retired-x',
				status: 'skip',
				detail: 'x is retired: X removed the Card Validator preview, so there is no cache refresh to automate',
				file: URL_ARG,
				fix: 'Drop x from --services. To check an X card by hand, paste the URL into a new post on x.com and look at the preview (launch-protocol.md section F).'
			});
			continue;
		}
		const plan = buildServicePlan(svc, URL_ARG, accounts);
		if (plan) plans.push(plan);
		else unknown.push(svc);
	}

	if (unknown.length > 0) {
		emit({
			domain: 'Z',
			priority: 'P2',
			id: 'Z.launch.unknown-services',
			check: 'launch-unknown-services',
			status: 'fail',
			detail: `Unknown services requested: ${unknown.join(', ')}. Known: gsc, bing, hsts, fb, linkedin`,
			file: URL_ARG,
			fix: 'Drop unknown service from --services flag; or update preflight-launch.ts service catalog'
		});
	}

	// Probe each service when the script runs: HEAD-check the FIRST `open`
	// action's URL. If the URL is 4xx/5xx, mark the plan as probably-retired and
	// skip it from the executable batch. This catches silent platform retirements
	// (FB Sharing Debugger pattern) before the orchestrator wastes a session.
	const probedPlans: ServicePlan[] = [];
	const retiredServices: { id: string; status: number; url: string }[] = [];
	await Promise.all(
		plans.map(async (plan) => {
			const firstOpen = plan.actions.find((a) => a.kind === 'open') as
				| { kind: 'open'; url: string }
				| undefined;
			if (!firstOpen) {
				probedPlans.push(plan);
				return;
			}
			try {
				const res = await fetch(firstOpen.url, {
					method: 'HEAD',
					redirect: 'manual',
					signal: AbortSignal.timeout(8000),
					headers: { 'User-Agent': 'preflight-launch (/preflight skill probe)' }
				});
				// HEAD on these endpoints often returns 200, 3xx (redirect to login), or 405 (method not allowed).
				// We treat 200/3xx/401/403/405 as "alive" (auth-gated is still alive).
				// 404/410/5xx is "retired or broken".
				if (res.status === 404 || res.status === 410 || res.status >= 500) {
					retiredServices.push({ id: plan.id, status: res.status, url: firstOpen.url });
				} else {
					probedPlans.push(plan);
				}
			} catch (e) {
				// Network error — treat as warning, NOT as auto-skip. Let orchestrator decide.
				emit({
					domain: 'Z',
					priority: 'P2',
					id: `Z.launch.probe.${plan.id}`,
					check: `launch-probe-${plan.id}`,
					status: 'fail',
					detail: `Probe HEAD ${firstOpen.url} failed: ${(e as Error).message}. Proceeding with plan anyway.`,
					file: firstOpen.url
				});
				probedPlans.push(plan);
			}
		})
	);

	for (const r of retiredServices) {
		emit({
			domain: 'Z',
			priority: 'P1',
			id: `Z.launch.retired.${r.id}`,
			check: `launch-service-retired-${r.id}`,
			status: 'fail',
			detail: `Service ${r.id} URL returned HTTP ${r.status} — likely retired or moved (${r.url})`,
			file: r.url,
			fix: `Investigate: visit ${r.url} manually. If retired, consider removing it from preflight-launch.ts`
		});
	}

	const submissionPlans = probedPlans.filter((p) => p.group === 'submission');
	const cachePlans = probedPlans.filter((p) => p.group === 'cache-refresh');

	// Emit batch metadata
	emit({
		domain: 'Z',
		priority: 'P2',
		id: 'Z.launch.batch',
		check: 'launch-batch',
		status: 'pass',
		detail: `Batch ready: ${submissionPlans.length} submission(s) [${submissionPlans.map((p) => p.id).join(',') || 'none'}], ${cachePlans.length} cache-refresh(es) [${cachePlans.map((p) => p.id).join(',') || 'none'}]`,
		file: URL_ARG,
		// Pass through the full structured plan as a JSON-stringified field for
		// the orchestrating skill to consume. report.sh treats this opaquely.
		fix: JSON.stringify({ submissionPlans, cachePlans, cdpUrl })
	});

	// Per-service summary lines (human-readable in report.sh)
	for (const p of plans) {
		emit({
			domain: 'Z',
			priority: 'P2',
			id: `Z.launch.service.${p.id}`,
			check: `launch-service-${p.id}`,
			status: 'pass',
			detail: `[${p.group}/${p.trust}] ${p.name} — ${p.actions.length} steps; prerequisites: ${p.prerequisites.join('; ')}`,
			file: URL_ARG
		});
	}
}

main().catch((e) => {
	console.error(e);
	process.exit(2);
});
