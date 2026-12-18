# AI Roster

<p align="center">
  <img src="docs/branding/app-icon.png" width="128" alt="AI Roster app icon">
</p>

<p align="center">
  <strong>Know which account has room and which is close to its limit. See when it resets.</strong><br>
  A macOS menu bar app for Claude, ChatGPT, and LunaRoute usage, with every account in one list.<br>
  <a href="https://joeysim.github.io/ai-roster/">Website</a> · <a href="https://github.com/joeysim/ai-roster/releases/latest">Releases</a>
</p>

<p align="center">
  <img src="docs/screenshots/popover.png" width="340" alt="AI Roster popover">
</p>

The menu bar shows each provider's favicon with its headline number:

<p align="center">
  <img src="docs/screenshots/menubar.png" width="167" alt="AI Roster menu bar">
</p>

- **Claude / ChatGPT** — the worst account window (e.g. `62%`)
- **LunaRoute** — used lanes (`3/10`) from its capacity endpoint, or 7-day
  tokens when capacity is unavailable

Click it for the per-account breakdown; the gear opens Settings.

<p align="center">
  <img src="docs/screenshots/settings.png" width="520" alt="AI Roster settings">
</p>

## Features

- **Closest limit first** — the account nearest its limit rises to the top.
  Switch to Grouped for provider sections. Dense popover, no scrolling for a
  handful of accounts.
- **Every account** — multiple Claude and ChatGPT accounts and LunaRoute share
  one list, each with a usage bar, reset countdown, and plan badge.
- **Early alerts** — notifications at 70% and 90% flag heavy use while there
  is still time to switch accounts.
- **Plans detected** — `Ultra`, `Pro Lite`, `Teams` come from provider
  responses; you never enter a plan by hand.
- **LunaRoute lanes** — used lanes, overflow, seven-day peaks and queues, plus
  tokens by model.
- **Polite refreshes** — five-minute timer, four-minute per-account minimum
  gap, and HTTP 429 backoff from 10 to 60 minutes, saved across launches.
- **Keychain only** — credentials stay in the login Keychain. No logging,
  telemetry, analytics, or third-party dependencies.
- **Your controls** — Settings tabs for launch at login, menu-bar providers,
  refresh cadence, and 70% / 90% alerts; rename, drag-reorder, remove, and
  connect accounts.
- **Liquid Glass look** — translucent panel, glass toggles, usage bars,
  animated numbers, and a refresh tooltip. Green / yellow / red at 70% / 90%.
- **Updates built in** — Settings → General has **Check now** and an **Update
  automatically** toggle (checks GitHub Releases on launch and installs a newer
  zip in place); a newer release also shows an Install pill in the popover
  footer.
- **Menu bar** — 16 pt template icons, 13 pt system font, each provider's
  favicon and headline number.

## Requirements

- macOS 14 or later
- Xcode command line tools (Swift 6 / `swift build`)
- Optional: the [`codex` CLI](https://github.com/openai/codex) for the ChatGPT
  "Connect with browser…" flow

## Install

**Download** the latest release zip from
[Releases](https://github.com/joeysim/ai-roster/releases/latest), unzip it, and
move `AI Roster.app` to `/Applications`. Releases are ad-hoc signed (not
notarized yet), so the first launch needs right-click → **Open**, or System
Settings → Privacy & Security → **Open Anyway**.

**Or build from source:**

```bash
bash scripts/bundle.sh
open "dist/AI Roster.app"
```

To keep it around: copy `dist/AI Roster.app` to `/Applications` and add it under
System Settings → General → Login Items (or toggle **Launch at login** in
Settings → General).

`scripts/bundle.sh` signs ad-hoc by default. Keychain "Always Allow" is tied to
the code signature, so each rebuild resets it (one prompt for the vault item,
not one per account). To keep "Always Allow" across rebuilds, sign with a
stable identity: set `SIGN_IDENTITY="Your Cert"` or have any code-signing
identity in your login keychain (the script picks the first one).

Tests: `swift test`.

## Accounts

On first launch the app imports this Mac's existing logins (Claude Code
keychain item, `~/.codex/auth.json`, `~/.pi/agent/auth.json`). To add more,
open **Settings → Add account**:

| Provider | Easiest | Or paste |
| --- | --- | --- |
| Claude | **Connect with browser…** — signs in to claude.ai in an in-app window and captures the session automatically | the Claude Code credential JSON: `security find-generic-password -s "Claude Code-credentials" -w`, or `~/.claude-work/.credentials.json` after `CLAUDE_CONFIG_DIR=~/.claude-work claude auth login` |
| ChatGPT | **Connect with browser…** — runs `codex login` in an isolated profile and imports the session | the contents of `~/.codex/auth.json` (or `$CODEX_HOME/auth.json` from another account) |
| LunaRoute | — | the `lr_…` key (`lunaroute.access` in `~/.pi/agent/auth.json`) |

A pasted credential is validated with one live usage call before the account is
saved. Use **Use a different account** in the Claude login window to connect a
second account (it clears the claude.ai cookies from the in-app browser).

## How it works

| Provider | Endpoint(s) | Auth |
| --- | --- | --- |
| Claude (direct) | `GET api.anthropic.com/api/oauth/usage` | OAuth bearer (refreshed automatically via `console.anthropic.com/v1/oauth/token`) |
| Claude (cookie fallback) | `GET claude.ai/api/organizations/{org}/usage` (+ `/api/bootstrap` once for org & plan) | `sessionKey` cookie captured by the in-app browser login |
| ChatGPT | `GET chatgpt.com/backend-api/wham/usage` | OAuth bearer from the Codex credential (refreshed on 401) |
| LunaRoute | `GET api.lunaroute.com/v1/usage?group_by=model\|key` and `GET api.lunaroute.com/v1/capacity` | `lr_…` key (`Bearer` / `LUNAROUTE-API-KEY`) |

LunaRoute's capacity endpoint is slow (observed 4–40 s), so it runs with a 90 s
timeout and fails open to the 7-day token stats. The Claude cookie endpoint is
used when a Claude account was added via the browser login, because Anthropic's
OAuth usage endpoint rate-limits aggressively and `claude.ai` rejects OAuth
tokens.

**Documented-but-changing surfaces.** Claude and ChatGPT usage come from the
same private endpoints their CLIs use; they are undocumented and can change
without notice.

## Privacy and security

- Credentials (tokens, session keys, API keys) live only in the login Keychain,
  in a single vault item (`com.joeysimhon.ai-roster` / `vault`).
- Account labels, org/account ids, plan names and throttle timestamps live in
  `~/Library/Application Support/AI Roster/` — no secrets there.
- No logging, no telemetry, no analytics, no third-party dependencies. Network
  calls go only to the provider hosts listed above over HTTPS.
- The app is not sandboxed (it reads your existing CLI credential files for
  auto-import).
- The claude.ai `sessionKey` also persists in the app's WebView data store so
  reconnecting usually doesn't require a fresh login.

## Development

```bash
swift test                                   # 96 unit tests (Swift Testing)
swift run AIRoster --render-screens /tmp/shots  # 2x PNGs of every screen, for design review
bash scripts/bundle.sh                       # build dist/AI Roster.app
```

The SwiftPM targets are `AIRosterCore` (library) and `AIRoster` (executable, hence `swift run AIRoster`).

Layout: `Sources/AIRosterCore` (models, parsing, providers, Keychain vault,
throttling, `UsageService`), `Sources/AIRoster` (SwiftUI views, menu bar
composite, login windows), `Tests/AIRosterCoreTests`. Design docs live in
`docs/superpowers/`; HTML/TasteLab mocks in `docs/mocks/`. See `AGENTS.md` for
project conventions.

### Versioning and releases

[Semantic Versioning](https://semver.org): `MAJOR.MINOR.PATCH`, tags `vX.Y.Z`.
While pre-1.0, breaking changes bump MINOR, features bump MINOR, fixes bump
PATCH. The version lives in `VERSION` and is injected into the app bundle by
`scripts/bundle.sh`.

```bash
scripts/release.sh 0.2.0   # bumps VERSION, tags v0.2.0, builds, pushes, creates a GitHub release with a zip
```

## Disclaimer

Unofficial, not affiliated with or endorsed by Anthropic, OpenAI, or
LunaRoute. Provider favicons are their owners' marks and are used only to
identify the service being shown. Endpoints may break at any time.

## License

MIT — see [LICENSE](LICENSE).
