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
- **Icons.** Menu bar and popover headers use SF Symbols per provider:
  Claude `asterisk`, ChatGPT `hexagon`, LunaRoute `moon.stars`. Menu bar
  label becomes `icon value · icon value …` from `UsageService.barSegments()`.
  `barTitle()` stays (`C 62% · …`) for accessibility/tests.
- **Colors.** Usage bar and percent text are green (≤70%), yellow (70–90%],
  red (>90%). LunaRoute lane status uses the same mapping
  (ok/elevated/saturated → green/yellow/red).
- **LunaRoute lanes.** The `lr_` key's `/v1/usage` has no lane data today.
  `LunaRouteProvider` additionally calls the hosted MCP server
  (`https://mcp.lunaroute.com/mcp`): `initialize`, then `tools/call`
  `get_usage`, and parses the same snapshot the pi-extension expects
  (`plan.name`, `plan.interactiveLanes`, `plan.backgroundLanes`, `totals`,
  `status`, `suggestedAction.message`) into `ProviderReading.lanes`
  (`LunaRouteLanes`). Any MCP failure (unreachable, unknown tool, bad
  payload) falls back silently to token stats only. Popover shows lanes,
  status pill, requests/rejected/queued, then tokens + top models.
  Thread fix: multiple LunaRoute accounts now sum tokens in the bar
  segment instead of showing the first account's value.

## Non-goals

- No live "lanes currently busy" count (not exposed by any endpoint the
  key can reach; `status` + plan lane counts is what exists).
- No editing account labels, no duplicate detection (still deferred).

## Decisions

- Settings as its own window rather than an expanded popover section.
- SF Symbols rather than bundled brand artwork.
- Fail-open on MCP: lanes are additive; token stats and auth errors keep
  their existing behavior.
