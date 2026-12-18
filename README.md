# AI Usage

A small macOS menu bar app showing usage across Claude accounts, ChatGPT
accounts, and LunaRoute.

The menu bar shows each provider's favicon with its headline number:
Claude and ChatGPT show the worst account window (e.g. `62%`), LunaRoute
shows used lanes (`3/10`) from its capacity endpoint (or 7-day tokens when
capacity is unavailable). Click it for the per-account breakdown, the gear
for the Settings window listing every account, and **Add account** to add
more.

## Build and run

```bash
bash scripts/bundle.sh
open dist/AIUsage.app
```

Requires macOS 14+ and Xcode command line tools. Tests: `swift test`.

Design review: `swift run AIUsage --render-screens /tmp/screens` writes 2x
PNGs of the popover, settings window, add-account view and menu bar title.

## Accounts

On first launch the app imports this Mac's existing logins (Claude Code
keychain item, `~/.codex/auth.json`, `~/.pi/agent/auth.json`). To add more
accounts, click **Add account** and paste that account's credential:

| Provider | What to paste |
| --- | --- |
| Claude | easiest: **Connect with browser…** in Add account (signs in to claude.ai, captures the session cookie). Or paste the Claude Code credential JSON: `security find-generic-password -s "Claude Code-credentials" -w`, or `~/.claude-work/.credentials.json` after `CLAUDE_CONFIG_DIR=~/.claude-work claude auth login` |
| ChatGPT | easiest: **Connect with browser…** in Add account (runs `codex login` in an isolated profile and imports the session). Or paste the contents of `~/.codex/auth.json` (or `$CODEX_HOME/auth.json` from another account) |
| LunaRoute | the `lr_…` key (`lunaroute.access` in `~/.pi/agent/auth.json`) |

Credentials are stored in the login Keychain (service `com.joeysimhon.aiusage`)
in a single vault item; account labels live in
`~/Library/Application Support/AIUsage/accounts.json`. A paste is validated
with one live usage call before the account is saved. Rename or remove an
account from the `⋯` menu in Settings.

**Keychain password prompts.** macOS prompts once per Keychain item the first
time a new build reads it. `scripts/bundle.sh` signs ad-hoc by default, which
changes the code signature every rebuild, so "Always Allow" is reset per
build — with the single vault item that is one prompt (not one per account).
To keep "Always Allow" across rebuilds, sign with a stable identity: set
`SIGN_IDENTITY="Your Cert"` or have any code-signing identity in the login
keychain (the script picks the first one automatically).

## Notes

- Claude and ChatGPT usage come from the same private endpoints their CLIs
  use; they are undocumented and can change without notice.
- LunaRoute capacity comes from `GET https://api.lunaroute.com/v1/capacity`
  (`LUNAROUTE-API-KEY` header), the endpoint the
  [luna-doctor](https://github.com/jesserobbins/luna-doctor) tool documents:
  live priority-pool `in_use / limit`, overflow lanes, plan, and 7-day
  peak/avg/p95/queued. It can take up to ~40s; the app gives it a 90s
  timeout and falls back to the 7-day token stats when it fails.
- Usage refreshes on launch, every 5 minutes, and when the popover opens.
  Expired tokens are refreshed automatically where a refresh token exists;
  otherwise the row shows "Re-auth needed".
