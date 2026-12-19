<!--
last_verified: 2026-05-21
recheck_cadence_days: 365
volatility: LOW
auto_check: disabled
sources:
  - https://www.w3.org/TR/WCAG22/
  - https://www.w3.org/WAI/standards-guidelines/wcag/new-in-22/
  - https://www.w3.org/TR/wcag-3.0/
notes: WCAG 2.2 finalized 2023-10-05; WCAG 3 in March 2026 draft (CR projected 2026-2027). APCA remains independent from W3C.
-->

# WCAG 2.2 — New Criteria (vs WCAG 2.1)

**WCAG 2.2 finalized:** 2023-10-05
**Current normative standard.**

> **WCAG 3 watchlist (2026-05-21):** W3C published a March 2026 draft renaming "outcomes" → "requirements" (174 requirements total). Candidate Recommendation projected 2026-2027; Recommendation 2027-2028. **WCAG 2.2 AA remains the operative legal/normative standard.** APCA is NOT part of WCAG 3 — removed from working draft 2023-07; spun off as independent "APCA Readability Criterion".

This doc covers ONLY the criteria new in 2.2. All 2.1 AA criteria still apply. APCA is NOT WCAG 3 — still use WCAG 2.x contrast (4.5:1 normal, 3:1 large + non-text).

---

## 2.4.11 Focus Not Obscured (Minimum) — AA — NEW

**Rule:** When an element has keyboard focus, it must not be entirely hidden by author-created content (sticky headers, sticky footers, opened dialogs).

**Common failure:** Sticky header covers a focused form field as you tab down a page.

**Verify:**
1. Tab through page from top to bottom
2. Watch for focused elements that disappear under sticky chrome
3. Most common offender: sticky nav with `position: fixed` that doesn't account for `scroll-padding-top`

**Fix:**
- Add `scroll-padding-top: <header-height>` to `html` or `:root`
- Or remove sticky positioning
- Or shrink sticky elements on scroll

---

## 2.5.7 Dragging Movements — AA — NEW

**Rule:** Any functionality requiring drag has a single-pointer alternative (tap, click, double-click) — unless the drag is essential (e.g., signature pad).

**Common failure:** Drag-to-reorder lists with no click-to-move-up/down buttons. Map pan with no zoom controls.

**Verify:**
- Try every drag interaction with a single pointer (no drag)
- Confirm equivalent functionality reachable

**Fix:**
- Add explicit "Move up" / "Move down" buttons on draggable list items
- Add zoom buttons on maps
- Provide keyboard alternatives for any pointer-drag action

---

## 2.5.8 Target Size (Minimum) — AA — NEW

**Rule:** Interactive targets ≥ **24×24 CSS px** (or have inline equivalent / be agent-resizable).

**Common failure:** Icon-only buttons at 20×20. Inline links in dense text.

**Verify:**
- Inspect element; check computed `width` and `height`
- Or use accessibility audit tool (axe, Lighthouse)

**Fix:**
- Padding to reach 24×24 (visual button can stay small if hit-target larger)
- For inline links in text: WCAG exempts inline text targets, but consider readability

**Note:** Apple HIG / Material Design specify 44×44. **Use 44×44 if you can** — it's better UX and exceeds 2.2 requirement.

---

## 3.2.6 Consistent Help — A — NEW

**Rule:** If your site provides help mechanisms (contact link, FAQ, chat widget), they appear in the same relative order across pages.

**Common failure:** Help link in footer on most pages, but moved to header on contact page.

**Verify:**
- Walk site map; note help-mechanism positions
- Should be predictable across pages

**Fix:**
- Centralize help mechanisms in layout component
- Don't override per-page

---

## 3.3.7 Redundant Entry — A — NEW

**Rule:** In a multi-step flow, don't re-ask for info already provided unless: re-entering is essential, info is no longer valid, or info verifies security.

**Common failure:** Checkout step 1 asks for email; step 3 asks for email again unprompted.

**Verify:**
- Walk through any multi-step process
- Note if you ever re-enter the same data

**Fix:**
- Persist form state across steps
- Auto-populate from previous steps with edit affordance
- "Same as billing address" toggle on shipping

---

## 3.3.8 Accessible Authentication (Minimum) — AA — NEW

**Rule:** Authentication must not require a cognitive function test (e.g., remember a password, solve a puzzle, recognize objects) WITHOUT providing an alternative.

**Acceptable alternatives:**
- Password manager autofill (modern browsers + 1Password / Bitwarden / etc.)
- Passkeys / WebAuthn
- Email or SMS magic links
- OAuth via Google / Apple / Microsoft

**Common failure:** Site disables password-manager autofill via `autocomplete="off"`.

**Verify:**
- Try to log in with a password manager
- Confirm autofill works

**Fix:**
- Remove `autocomplete="off"` on password fields
- Use `autocomplete="current-password"` / `autocomplete="username"`
- Offer passkey / magic link as alternative

---

## 3.3.9 Accessible Authentication (Enhanced) — AAA

Same as 3.3.8 but stricter (no exception for "object recognition" tests like CAPTCHA images of street signs).

**Generally not applicable for small portfolio sites** unless they have user accounts.

---

## Summary table for /preflight gap detection

| Criterion | Auto-detectable? | Detection hint |
|---|---|---|
| 2.4.11 Focus Not Obscured | Partially | Lighthouse a11y partial; manual tab walk required |
| 2.5.7 Dragging Movements | No | Manual review of drag interactions |
| 2.5.8 Target Size | **Yes** | Measure all `[role="button"]`, `<button>`, `<a>` computed dimensions; flag <24×24 |
| 3.2.6 Consistent Help | No | Manual cross-page review |
| 3.3.7 Redundant Entry | No | Manual flow review |
| 3.3.8 Accessible Auth | Partially | Detect `autocomplete="off"` on password fields |

**Most-leverage `/preflight` automated check:** 2.5.8 target size — measurable, frequently violated, fixable with padding.

---

## Sources

- [WCAG 2.2 W3C Recommendation](https://www.w3.org/TR/WCAG22/)
- [Understanding WCAG 2.2](https://www.w3.org/WAI/WCAG22/Understanding/) — per-criterion guidance
- [What's new in WCAG 2.2 — W3C](https://www.w3.org/WAI/standards-guidelines/wcag/new-in-22/)
