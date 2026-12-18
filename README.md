# AI Roster

<p align="center">
  <img src="docs/branding/app-icon.png" width="128" alt="AI Roster app icon">
</p>

<p align="center">
  <em>Every AI account, one lineup.</em><br>
  A small macOS menu bar app that shows how much of each AI subscription you've used — every Claude account, every ChatGPT account, and LunaRoute — at a glance.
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

- **Worst-first by default** (whatever needs attention is on top) with a
  **Worst / Grouped** toggle when you prefer provider sections.
- **Dense, no-scroll popover** — accounts fit without scrolling; the layout
  handles a handful of accounts comfortably.
- **All account management in Settings** — rename, reorder (drag or Move
  Up/Down), remove, add.
- **Automatic account type** — plan names (`Ultra`, `Pro Lite`, `Teams`) are
  detected from provider responses, never typed.
- **Green / yellow / red** colouring at 70% / 90% (LunaRoute lanes use the
  same thresholds, plus `saturated`).
- **Polite polling** — refresh on launch, every 5 minutes, and on open (with a
  4-minute per-account minimum gap); HTTP 429 backs off 10 → 60 minutes,
  persisted across launches.
- **Menu bar area** respects macOS metrics (16 pt template icons, 13 pt system
  font); template-rendered provider favicons.

## Requirements

- macOS 14 or later
- Xcode command line tools (Swift 6 / `swift build`)
- Optional: the [`codex` CLI](https://github.com/openai/codex) for the ChatGPT
  "Connect with browser…" flow

## Build and run

```bash
bash scripts/bundle.sh
open "dist/AI Roster.app"
```

To keep it around: copy `dist/AI Roster.app` to `/Applications` and add it under
System Settings → General → Login Items.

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
  in a single vault item (`com.joeysimhon.aiusage` / `vault`).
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
swift test                                   # 91 unit tests (Swift Testing)
swift run AIUsage --render-screens /tmp/shots  # 2x PNGs of every screen, for design review
bash scripts/bundle.sh                       # build dist/AI Roster.app
```

The SwiftPM executable target is still named `AIUsage` (hence `swift run AIUsage`); the app itself is **AI Roster**. Internal module names (`AIUsageCore`, `AIUsage`) and the bundle id `com.joeysimhon.aiusage` are kept for continuity with existing Credentials/Keychain data.

Layout: `Sources/AIUsageCore` (models, parsing, providers, Keychain vault,
throttling, `UsageService`), `Sources/AIUsage` (SwiftUI views, menu bar
composite, login windows), `Tests/AIUsageCoreTests`. Design docs live in
`docs/superpowers/`; HTML/TasteLab mocks in `docs/mocks/`. See `AGENTS.md` for
project conventions.

## Disclaimer

Unofficial, not affiliated with or endorsed by Anthropic, OpenAI, or
LunaRoute. Provider favicons are their owners' marks and are used only to
identify the service being shown. Endpoints may break at any time.

## License

MIT — see [LICENSE](LICENSE).
