/**
 * process — diff every cell against the reference row, encode lossless WebP (verified) + thumbnails.
 *
 *   bun process.ts <outDir>
 *
 * Reads <outDir>/sweep.json (the manifest — ../references/manifest-example.json) and
 * <outDir>/img/<row>-<col>.png; writes <outDir>/img/<row>-<col>.webp (lossless, decoded back and
 * compared to the PNG — any mismatch aborts), <row>-<col>-thumb.webp (360 px wide, lossy: the grid
 * only), and <outDir>/stats.json: per cell { max, mean, signed, over2, over8 } against the reference
 * row's image in the same column (8-bit levels; over2/over8 = % of pixels whose largest channel
 * change exceeds 2 / 8 levels; `signed` = the mean LUMINANCE change, negative = darker — the number
 * to follow when a row is one setting of a dial: its zero crossing is the setting that matches the
 * reference on average), plus __size { w, h } and __floor — the largest difference of the reference
 * captured twice (img/__repeat-<col>.png, when present). A cell at or under the floor is capture
 * noise, not the treatment.
 *
 * COPY this script next to a node_modules that has `sharp` — Bun resolves imports from the
 * script's location (run from the skill folder, it auto-installs and stalls on sharp's binary).
 */
import sharp from 'sharp';
import { existsSync } from 'node:fs';

const outDir = process.argv[2];
if (!outDir) {
	console.error('usage: bun process.ts <outDir>');
	process.exit(2);
}
type Manifest = { reference: string; rows: { id: string }[]; cols: { id: string }[] };
const m = (await Bun.file(`${outDir}/sweep.json`).json()) as Manifest;
const img = (r: string, c: string, ext = 'png') => `${outDir}/img/${r}-${c}.${ext}`;

async function rgb(path: string) {
	const { data, info } = await sharp(path).removeAlpha().raw().toBuffer({ resolveWithObject: true });
	return { data, w: info.width, h: info.height };
}
function diff(a: Buffer, b: Buffer) {
	let max = 0,
		sum = 0,
		signed = 0,
		over2 = 0,
		over8 = 0;
	const px = a.length / 3;
	for (let i = 0; i < a.length; i += 3) {
		// a = the reference, b = the cell: positive = the cell is brighter
		signed +=
			0.299 * (b[i]! - a[i]!) + 0.587 * (b[i + 1]! - a[i + 1]!) + 0.114 * (b[i + 2]! - a[i + 2]!);
		let d = 0;
		for (let c = 0; c < 3; c++) {
			const x = Math.abs(a[i + c]! - b[i + c]!);
			sum += x;
			if (x > d) d = x;
		}
		if (d > 2) over2++;
		if (d > 8) over8++;
		if (d > max) max = d;
	}
	return {
		max,
		mean: +(sum / (px * 3)).toFixed(2),
		signed: +(signed / px).toFixed(2),
		over2: +((100 * over2) / px).toFixed(1),
		over8: +((100 * over8) / px).toFixed(1)
	};
}

const stats: Record<string, unknown> = {};
let floor = 0;
let full = 0,
	thumbs = 0,
	biggest = 0;
for (const col of m.cols) {
	const ref = await rgb(img(m.reference, col.id));
	stats.__size ??= { w: ref.w, h: ref.h };
	const rep = img('__repeat', col.id);
	if (existsSync(rep)) floor = Math.max(floor, diff(ref.data, (await rgb(rep)).data).max);
	for (const row of m.rows) {
		const src = img(row.id, col.id);
		const cur = await rgb(src);
		if (cur.w !== ref.w || cur.h !== ref.h)
			throw new Error(`${row.id}-${col.id} is ${cur.w}×${cur.h}, the reference ${ref.w}×${ref.h}`);
		stats[`${row.id}-${col.id}`] = diff(ref.data, cur.data);
		const base = sharp(src).removeAlpha();
		const webp = await base.clone().webp({ lossless: true, effort: 4 }).toBuffer();
		const back = await sharp(webp).removeAlpha().raw().toBuffer();
		if (Buffer.compare(back, cur.data) !== 0) throw new Error(`WebP not lossless: ${row.id}-${col.id}`);
		await Bun.write(img(row.id, col.id, 'webp'), webp);
		full += webp.length;
		biggest = Math.max(biggest, webp.length);
		const th = await base.clone().resize({ width: 360 }).webp({ quality: 82 }).toBuffer();
		await Bun.write(`${outDir}/img/${row.id}-${col.id}-thumb.webp`, th);
		thumbs += th.length;
	}
}
stats.__floor = existsSync(img('__repeat', m.cols[0]!.id)) ? floor : null;
await Bun.write(`${outDir}/stats.json`, JSON.stringify(stats));

const mb = (n: number) => (n / 1e6).toFixed(1);
console.log(
	`capture noise floor (reference captured twice): ${stats.__floor === null ? 'NOT MEASURED — no __repeat images' : `max ${floor} levels`}`
);
for (const row of m.rows) {
	const cells = m.cols.map(
		(c) => stats[`${row.id}-${c.id}`] as { max: number; over8: number; signed: number }
	);
	const rowSigned = cells.reduce((t, s) => t + s.signed, 0) / cells.length;
	console.log(
		row.id.padEnd(16),
		`mean ${(rowSigned >= 0 ? '+' : '') + rowSigned.toFixed(2)} |`,
		cells
			.map((s, i) => `${m.cols[i]!.id} Δ${String(s.max).padStart(3)} >8:${String(s.over8).padStart(5)}%`)
			.join(' | ')
	);
}
console.log(
	`lossless WebP ${mb(full)} MB (largest ${mb(biggest)} MB) · thumbnails ${mb(thumbs)} MB — all decoded bit-identical`
);
if (full + thumbs > 63e6)
	console.log('⚠ near the 64 MB cap of one Artifact publish — publish the images in two batches');
if (biggest > 15e6) console.log('⚠ a file over 15 MB: the Artifact limit per binary file');
