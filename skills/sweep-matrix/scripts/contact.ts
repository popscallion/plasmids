/**
 * contact — one PNG of the whole matrix at thumbnail size, for the agent's own look before publishing.
 *
 *   bun contact.ts <outDir>        → <outDir>/contact.png
 *
 * Reads the captures (img/<row>-<col>.png) straight from disk; nothing is published.
 */
import { chromium } from '@playwright/test';

const outDir = process.argv[2];
if (!outDir) {
	console.error('usage: bun contact.ts <outDir>');
	process.exit(2);
}
type Manifest = { rows: { id: string }[]; cols: { id: string; label?: string }[] };
const m = (await Bun.file(`${outDir}/sweep.json`).json()) as Manifest;
const abs = (await import('node:path')).resolve(outDir);
const html =
	`<body style="margin:0;background:#222;color:#ddd;font:12px sans-serif"><table cellspacing=2><tr><td></td>` +
	m.cols.map((c) => `<td>${c.label ?? c.id}</td>`).join('') +
	'</tr>' +
	m.rows
		.map(
			(r) =>
				`<tr><td>${r.id}</td>` +
				m.cols.map((c) => `<td><img src="file://${abs}/img/${r.id}-${c.id}.png" width=140></td>`).join('') +
				'</tr>'
		)
		.join('') +
	'</table></body>';
await Bun.write(`${abs}/contact.html`, html);
const b = (await chromium.launch({ channel: 'chrome', headless: true }).catch(() => chromium.launch({ headless: true })));
const p = await b.newPage({ viewport: { width: 1000, height: 800 } });
await p.goto(`file://${abs}/contact.html`);
await p.waitForTimeout(1500);
await p.screenshot({ path: `${abs}/contact.png`, fullPage: true });
await b.close();
console.log(`${abs}/contact.png`);
