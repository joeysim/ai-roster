# AI Usage menu bar app — design

**Date:** 2026-12-17
**Status:** approved in conversation (approach A)

## Intent

A tiny macOS menu bar app that shows, at a glance, how much of each AI
subscription has been used: every Claude account, every ChatGPT account, and
LunaRoute usage stats. One click opens a popover with the breakdown.

## Goals

- Menu bar text: one short segment per provider — `C 62%` (worst Claude
  account), `G 40%` (worst ChatGPT account), `LR 12.4M` (LunaRoute 7-day
  tokens). Drops a segment when that provider has no accounts.
- Popover: grouped by provider. Claude rows show the 5-hour and 7-day windows
  with % and "resets in 2h 13m"; ChatGPT rows show the primary/secondary rate
  windows the same way; LunaRoute shows 7-day requests + tokens and a small
  per-model / per-key split.
- Add account by pasting that account's credential blob (Claude Code
  credential JSON, Codex `auth.json`, or an `lr_` key). Label is optional.
  A paste is validated with one live usage call before the account is saved.
- On first launch, auto-import this Mac's existing Claude (Keychain
  `Claude Code-credentials`) and ChatGPT (`~/.codex/auth.json` and
  `~/.pi/agent/auth.json`) logins.
- Refresh every 5 minutes and on popover open; cached last-good values are
  shown immediately on launch. A failed refresh keeps the last value marked
  stale; a 401 marks the row "Re-auth needed" with a paste-new-token action.

## Non-goals

- No dashboard, history charts, cost estimation, or spend budgets.
- No notifications, no launch-at-login toggle (add the app in System Settings
  › General › Login Items if wanted).
- No OAuth login flow inside the app; tokens are pasted (approach A).
- No backend, no third-party dependencies.

## Approaches considered

- **A. Paste a credential per account** (picked): one "Add account" sheet,
  works for any number of accounts, no login flow to build.
- **B. Read existing config dirs** (rejected): zero setup but only works if
  separate `CLAUDE_CONFIG_DIR` / Codex homes are already maintained.
- **C. In-app browser OAuth** (rejected): smoothest, but a full PKCE flow per
  provider is most of the work and still can't cover extra accounts cleanly.

## How it works

**Stack / shape.** Swift + SwiftUI (`MenuBarExtra`, `LSUIElement`, no Dock
icon), SwiftPM package with an `AIUsageCore` library (providers, parsing,
persistence — unit-tested) and an `AIUsage` executable target (SwiftUI views).
`scripts/bundle.sh` wraps the built binary into `dist/AIUsage.app` with an
Info.plist (bundle id `com.joeysimhon.aiusage`). Target macOS 14+.

**Storage.** Non-secret account fields (id, provider, label, account id, sort
order) in `~/Library/Application Support/AIUsage/accounts.json`. Credentials
in the login Keychain, service `com.joeysimhon.aiusage`, account = account id.

**Providers** (all over plain HTTPS, `URLSession`, injectable HTTP transport
so tests use fixture JSON):

- **Claude** — `GET https://api.anthropic.com/api/oauth/usage`, header
  `anthropic-beta: oauth-2025-04-20`. Response has `five_hour` and `seven_day`
  windows (`utilization` 0–100, `resets_at` ISO8601), plus optional
  `seven_day_opus` / `seven_day_sonnet`. Credential = OAuth blob with
  `accessToken`, `refreshToken`, `expiresAt`. Expired access token → refresh
  via `POST https://console.anthropic.com/v1/oauth/token` (Claude Code's
  public client id, `grant_type=refresh_token`); rotated tokens are written
  back to Keychain.
- **ChatGPT** — `GET https://chatgpt.com/backend-api/wham/usage`, headers
  `Authorization: Bearer <access_token>` + `ChatGPT-Account-Id`. Response has
  `email`, `plan_type`, `rate_limit.primary_window` / `secondary_window`
  (`used_percent`, `limit_window_seconds`, `reset_at` unix seconds). Credential
  = Codex `auth.json` tokens (`access_token`, `account_id`, optional
  `refresh_token`). Same refresh-when-expired rule; if no usable refresh
  token the row shows "Re-auth needed".
- **LunaRoute** — `GET https://api.lunaroute.com/v1/usage?group_by=model`
  (and `key`) with `Authorization: Bearer lr_...`. Returns the trailing 7 days:
  `groups[]` with `key`, optional `name`, `requests`, `total_tokens`. No %
  exists in this API, so the row reports totals and top-3 shares.

**Refresh loop.** `UsageService` is `@Observable`; owns the account list, a
per-account `UsageReading` (value, fetchedAt, state: ok / stale / needsAuth /
error) and the timer. Popover actions: refresh now, add account, remove
account, edit label, quit.

**Failure handling.** Network/parse errors never crash or clear the last good
value; they flip the row to stale with the fetched time. Adding an account
that fails validation shows the provider error inline and saves nothing.

## Decisions I made (not asked)

- Auto-imports the two logins already on this Mac.
- Dropped notifications and launch-at-login from the first version (named as
  non-goals above).
- Menu bar shows worst-case account % per provider (not per-account segments,
  which don't fit in the bar).

## What's left to the builder

- Exact SwiftUI layout/copy of the popover and Add-account sheet.
- Window-label wording for non-standard `limit_window_seconds` values.
- Whether the menu bar segment hides a provider that is stale.
