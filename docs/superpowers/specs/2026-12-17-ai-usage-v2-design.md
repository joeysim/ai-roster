# AI Usage — v2 addendum (settings, icons, colors, LunaRoute lanes)

**Date:** 2026-12-17
**Extends:** `2026-12-17-ai-usage-design.md`

## Intent

Second pass on the menu bar app: a settings window listing every account,
provider icons instead of letters, green/yellow/red usage colors, and
LunaRoute lane stats when the server exposes them.

## Changes

- **Settings window.** A SwiftUI `Settings` scene (opened with a gear
  `SettingsLink` in the popover footer, or ⌘,). Lists every account grouped
  by provider: provider icon, label, account key (selectable), usage
  summary, status badge (ok / stale / re-auth / error), remove; header has
  **Add account** which swaps in the existing add view.
- **Add-account hints.** Per-provider hint names the exact source:
  Claude → `security find-generic-password -s "Claude Code-credentials" -w`
  or `.credentials.json` under another `CLAUDE_CONFIG_DIR`; ChatGPT →
  `~/.codex/auth.json` or `$CODEX_HOME/auth.json`; LunaRoute → `lr_…` key
  (`lunaroute.access` in `~/.pi/agent/auth.json`).
- **Icons.** Menu bar, popover headers and settings rows use each provider's
  own favicon (template-rendered so it reads in light and dark; SF Symbol
  fallback if the asset is missing): `Assets/claude.png`, `chatgpt.png`,
  `lunaroute.png` in the app bundle's `Contents/Resources`. The menu bar
  title is composed into one template `NSImage` (`MenuBarTitle`) — a custom
  HStack inside `MenuBarExtra`'s label drew only its first item at intrinsic
  size — with `barTitle()` as its accessibility label. ChatGPT's favicon is
  converted to alpha-on-black so template rendering keeps the knot instead
  of a solid square.
- **Colors.** Usage bar and percent text are green (≤70%), yellow (70–90%],
  red (>90%), drawn with a custom capsule `UsageBar` because macOS's linear
  `ProgressView` ignores `.tint`. LunaRoute lane usage uses the same
  thresholds (saturated = red).
- **Design review harness.** `AIRoster --render-screens <dir>` writes 2x
  snapshots of the popover, settings window, add-account view and menu bar
  title via offscreen `NSHostingView` windows, then exits.

## Popover v4 — direction chosen via TasteLab (2026-12-18)

TasteLab round 1 (`docs/mocks/tastelab/round1/`): accepted dense rows and
worst-first, rejected gauge grid, rejected cards as too spacious/no
scrolling; references: Dropbox + Tailscale Mac apps, native macOS controls.
Round 2 (`docs/mocks/tastelab/round2/`): order = **worst-first with a
toggle to group**, rename = **Settings only**, native inset groups rejected
("doesn't look like liquid glass").

Implementation:
- Popover header: title, updated time, Worst/Grouped segmented toggle
  (persisted in `@AppStorage("sortMode")`), refresh / add / settings icons.
- Dense rows (`DenseAccountRow`): favicon, account label + provider (hidden
  in grouped mode), 14pt monospaced-digit value colored green/yellow/red,
  5pt capsule bar, one 10pt meta line (window + reset, or LunaRoute
  lanes/overflow/peak/tokens). No cards, no per-row actions, no ScrollView
  up to 8 accounts.
- States inline: stale dims the row and appends "· stale"; needs-auth and
  errors show "—" in red with a one-line cause.
- `UsageService.sortedWorstFirst()` orders by `ProviderReading.severityPercent`
  (worst window %, else lane %), unread last, ties by label.
- Settings rows use a `⋯` menu: Rename… (alert with TextField → 
  `renameAccount`) and Remove Account… (confirm alert → `removeAccount`).
- Static reference mock: `docs/mocks/ui-mock.html` (v4).
- **LunaRoute lanes (`GET /v1/capacity`).** Per the luna-doctor tool's notes,
  the `lr_` key reads the account's capacity at
  `https://api.lunaroute.com/v1/capacity` (`LUNAROUTE-API-KEY` header):
  `now { in_use, limit, available, saturated, background { … } }`,
  `config { plan, priority_lanes, background_lanes }`,
  `history.last_7d { peak_lanes, avg_lanes, p95_lanes, queued_pct }`.
  Parsed into `ProviderReading.capacity` (`LunaRouteCapacity`) with the null
  contract kept: null = unknown (never 0), `limit: 0` = closed pool. The
  request runs with a 90s timeout and fails open to `nil` (slow tail; the
  endpoint has been observed at 4–40s). Popover shows `Lanes used N / limit`
  with the green/yellow/red bar, overflow lanes, plan and 7-day peak/p95/avg/
  queued, then tokens + top models. Menu bar segment shows `used/limit` when
  capacity is known, else the summed 7-day tokens. Multiple LunaRoute
  accounts sum tokens (or lanes when all have capacity).

## Non-goals

- No live "lanes currently busy" count beyond `now.in_use` (what the
  capacity endpoint reports).
- No editing account labels, no duplicate detection (still deferred).

## Decisions

- Settings as its own window rather than an expanded popover section.
- Provider favicons (template-rendered) rather than SF Symbols.
- Capacity fetch is fail-open and additive; token stats and auth errors keep
  their existing behavior.
