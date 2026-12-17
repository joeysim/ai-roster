# AI Usage

A small macOS menu bar app showing usage across Claude accounts, ChatGPT
accounts, and LunaRoute.

The menu bar reads e.g. `C 62% · G 40% · LR 21.1M` — worst Claude account
window, worst ChatGPT account window, LunaRoute 7-day tokens. Click it for the
per-account breakdown, refresh, and add/remove accounts.

## Build and run

```bash
bash scripts/bundle.sh
open dist/AIUsage.app
```

Requires macOS 14+ and Xcode command line tools. Tests: `swift test`.

## Accounts

On first launch the app imports this Mac's existing logins (Claude Code
keychain item, `~/.codex/auth.json`, `~/.pi/agent/auth.json`). To add more
accounts, click **Add account** and paste that account's credential:

| Provider | What to paste |
| --- | --- |
| Claude | the Claude Code credential JSON: `security find-generic-password -s "Claude Code-credentials" -w` |
| ChatGPT | the contents of `~/.codex/auth.json` |
| LunaRoute | the `lr_…` key (`lunaroute.access` in `~/.pi/agent/auth.json`) |

Credentials are stored in the login Keychain (service `com.joeysimhon.aiusage`);
account labels live in `~/Library/Application Support/AIUsage/accounts.json`.
A paste is validated with one live usage call before the account is saved.

## Notes

- Claude and ChatGPT usage come from the same private endpoints their CLIs
  use; they are undocumented and can change without notice.
- Usage refreshes on launch, every 5 minutes, and when the popover opens.
  Expired tokens are refreshed automatically where a refresh token exists;
  otherwise the row shows "Re-auth needed".
