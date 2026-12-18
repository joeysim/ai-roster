## Review

### 1. VERDICT: **REVISE**

| Checklist section | Result | Evidence |
|---|---|---|
| Product Fit — real workflow, no invented metrics | Pass | 8 feature cards and 3 steps describe shipped behaviour (70/90 alerts, 4-min throttle, Keychain); no fake KPIs |
| Product Fit — marketing hero allowed | Pass | `docs/index.html:126-133` is a landing page; the task explicitly asks for one |
| Layout — cards only for repeated items, distinct scope | Pass | `.grid` = 8 sibling feature blurbs (`:143-152`), not nested field cards |
| Visual Style — no glassmorphism / gradients / glow / blobs | **Fail** | `.glow` fixed 4-stop radial aurora (`:44-48`); `.card` `backdrop-filter: blur(24px)` + `linear-gradient` (`:90-94`); `.btn` glass (`:66-72`) |
| Visual Style — restrained radius unless design system says otherwise | Conflict (design system wins) | 18px cards / 30px icon / 999px pills match `committee-consensus.html` radii |
| Visual Style — subtle shadows | **Fail** | `0 24px 60px` (`:60`), `0 30px 80px` (`:82`) exceed the 24px-blur ceiling |
| Visual Style — themes respect user choice | Partial | Dark-only; no `prefers-color-scheme`/light counterpart, though the consensus ships both |
| Motion — hover = color/shadow only | Pass | No transforms, bounce, or entrance animation in the stylesheet |
| Copy — no middle dots / em dashes as separators | **Fail** | `:131` meta line, `:156-158` "Claude — OAuth…", `:164-166` "1 · Download or build" |
| Copy — remove repeated totals/headings | **Fail** | Step numbers render twice: `.step::before` counter (`:102`) *and* literal "1 ·" in `<b>` (`:164`) |
| Copy — no eyebrow + headline | Pass | `h2` alone (`:137`, `:154`, `:160`) |
| Copy — no vague SaaS filler | Pass | "Know which account has room and which is close to its limit" is concrete |
| Accessibility — names survive, contrast | **Fail** | `--text-3` = 50% white (`:32`) on `.meta` (`:77`, over the glow) ≈ 3.3:1; `alt="Popover"`/`"Settings"` (`:135-136`) |

### 2. FINDINGS
1. **P1** `.glow` (`:44-48`) — four coloured radial gradients fixed behind the whole page; fails "No glassmorphism, decorative gradients, glow, or floating background blobs."
2. **P1** `.card` (`:90-95`) — frosted glass + tinted gradient on 8 content cards; fails the glassmorphism ban and contradicts the project's own consensus note 1 ("content stays on standard material; glass only on the control layer").
3. **P1** `:102` + `:164-166` — CSS counter prints "1" and the heading also prints "1 ·"; visible duplicated numbering.
4. **P1** `--text-3` (`:32`) on `.meta`/footer — 13px text over glow stops falls under 4.5:1; skill's boundary puts accessibility above aesthetics.
5. **P2** `:156-158` pill row — decorative pills plus em-dash separators; both are banned ("Pill buttons everywhere", "avoid … em dashes as separators").
6. **P2** `:60`, `:82` — 60px/80px blur shadows.

### 3. CONFLICT
Aurora glow, 999px pills, 16–18px radii and the accent gradient button *are* AI Roster's Liquid Glass language (`committee-consensus.html` `--desk`, `--glass`, `.cluster`, `.primary`). Per the Activation Boundary, keep them as brand cues — don't ban them outright. But the glow's *scope* is the problem: the consensus confines it to a framed app-preview desk, not a full-viewport backdrop behind body text. Keep a narrowed hero glow, drop glass on content cards.

### 4. GENUINE FIXES
1. **Contrast scrim**: add a `linear-gradient(180deg, rgba(8,8,11,.10), rgba(8,8,11,.88) 55%)` layer over `.glow`, and raise `--text-3` to `.62` (consensus uses `.56`).
2. **Copy/numbers**: delete the literal "1 · / 2 · / 3 ·" prefixes and keep the counter; replace `.meta`'s `·` with spaced items and `—` in `.pill` with colons.
3. **Content surface**: change `.card` background to `rgba(255,255,255,.05)` + `1px solid var(--stroke)` with no `backdrop-filter`; cut shot shadows to `0 18px 50px` (consensus panel value). Documented, per-panel `prefers-color-scheme` and richer `alt` text are follow-ons.

**Merge verdict: OK with notes** (report-only review; no files edited).