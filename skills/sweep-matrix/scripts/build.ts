/**
 * build — the viewer page: viewer.tpl.html + the manifest + stats (+ an optional cost column).
 *
 *   bun build.ts <outDir>          → <outDir>/<slug>.html   (slug from the manifest's `slug`)
 *
 * Inlines <outDir>/sweep.json, stats.json and, when present, cost.json ({ <rowId>: html,
 * __note: html }) — the page reads the images from img/ next to it. Publish the HTML with the
 * Artifact tool, img/*.webp as its `files` (see SKILL.md step 6). Re-running build and
 * republishing the same file path updates the same Artifact.
 */
import { existsSync } from 'node:fs';

const outDir = process.argv[2];
if (!outDir) {
	console.error('usage: bun build.ts <outDir>');
	process.exit(2);
}
const manifest = await Bun.file(`${outDir}/sweep.json`).json();
const stats = await Bun.file(`${outDir}/stats.json`).text();
const cost = existsSync(`${outDir}/cost.json`) ? await Bun.file(`${outDir}/cost.json`).text() : 'null';
const tpl = await Bun.file(new URL('./viewer.tpl.html', import.meta.url)).text();
const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;');
// Inline data as JSON with every < written \u003c, so nothing in it can close the <script>; and pass
// replacements as functions, so $& or $' in the data is not expanded by String.replace.
const inline = (v: unknown) => JSON.stringify(v).replace(/</g, '\\u003c');
const html = tpl
	.replace('__TITLE__', () => esc(manifest.title))
	.replace('__MANIFEST__', () => inline(manifest))
	.replace('__STATS__', () => inline(JSON.parse(stats)))
	.replace('__COST__', () => inline(JSON.parse(cost)));
// The page's own script must parse — a template error would otherwise publish a blank matrix.
const script = /<script>([\s\S]*)<\/script>/.exec(html)?.[1] ?? '';
new Function(script);
const out = `${outDir}/${manifest.slug ?? 'sweep-matrix'}.html`;
await Bun.write(out, html);
console.log(`${out} (${(html.length / 1024).toFixed(0)} KB, script parses, cost ${cost === 'null' ? 'absent' : 'present'})`);
