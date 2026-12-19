/**
 * A worked capture config: three blur settings (the rows; the first is the reference) at three positions (the
 * columns) of the tiny page beside this file, at a phone-sized viewport. Copy it next to the output and edit
 * rows / cols / prepare / apply for your own page.
 *
 *   python3 -m http.server 8765 -d "${CLAUDE_SKILL_DIR}/references" &   # serve example.html
 *   bun capture-web.ts config.ts <outDir>
 *
 * Deterministic state: the row is a URL flag (?blur=N) and the column is set exactly by window.setT(t).
 * Never drive state with a timer or a hand; a URL flag, an injected value or an exact input.
 */
import type { Page } from '@playwright/test';

export default {
	url: 'http://localhost:8765/example.html',
	viewport: { width: 390, height: 640 },
	deviceScaleFactor: 3,
	rows: [
		{ id: 'sharp' }, // the REFERENCE — always first
		{ id: 'blur2', query: 'blur=2' },
		{ id: 'blur6', query: 'blur=6' }
	],
	cols: [0, 0.5, 1].map((t, k) => ({ id: `t${k}`, t })),
	async prepare(page: Page) {
		await page.waitForFunction(() => typeof (window as unknown as { setT?: unknown }).setT === 'function');
	},
	async apply(page: Page, _row: unknown, col: { t: number }) {
		await page.evaluate((t) => (window as unknown as { setT: (t: number) => void }).setT(t), col.t);
	},
	settle: { quietMs: 300, maxMs: 3000 }
};
