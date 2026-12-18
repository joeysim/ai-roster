# AGENTS.md — AI Roster

Guidance for contributors and coding agents working in this repo.

## What this is

A macOS menu bar app (SwiftUI `MenuBarExtra`, `LSUIElement`) showing usage across
Claude, ChatGPT and LunaRoute accounts. SwiftPM package:

- `Sources/AIRosterCore` — models, parsing, providers, Keychain vault, throttle, `UsageService` (unit-tested, no UI deps)
- `Sources/AIRoster` — SwiftUI views, menu bar composite, login windows, screen-dump harness
- `Tests/AIRosterCoreTests` — Swift Testing; run with `swift test`
- `scripts/bundle.sh` — `swift build -c release` → `dist/AI Roster.app`
- `docs/superpowers/` — design docs and plans; `docs/mocks/` — HTML/TasteLab mocks

## Conventions

- **No manual input for derived data.** Account type/plan, emails, org ids are
  pulled automatically from provider responses and cached (e.g. `Account.plan`).
- **Secrets only in the Keychain vault** (`com.joeysimhon.ai-roster` / `vault`,
  `WhenUnlocked`). Never in `accounts.json`, `throttle.json`, logs or error text.
  Error messages must not echo response bodies or tokens.
- **No logging, no telemetry, no third-party dependencies.** Only HTTPS to the
  fixed provider hosts.
- **Be polite to providers**: per-account persisted throttle (4-min min gap),
  escalating 10–60 min backoff on HTTP 429, one refresh run at a time, no
  refetch-on-open bursts. Refresh cadence is the 5-min timer.
- **Validate credentials before saving** (one live usage call).
- **UI**: native macOS feel — dense rows, no cards, worst-first default with a
  Worst/Grouped toggle, compact no-scroll popover, account management in
  Settings only (rename/reorder/remove there), provider favicons as template
  images, 16 pt menu bar icons / 13 pt system text, green ≤70% / yellow ≤90% /
  red >90%.
- **Copy**: never use em dashes (—) or en dashes as separators in UI copy, site text, docs, or posts.
- **TDD**: core behavior gets a failing test first in `Tests/AIRosterCoreTests`.
- **SemVer releases**: version in `VERSION`, tags `vX.Y.Z`, cut with
  `scripts/release.sh <version>` (builds and attaches a zip to a GitHub release).
- **Work lands on `main`**; verify with `swift test`, `swift build`,
  `bash scripts/bundle.sh`, then relaunch `dist/AI Roster.app`.
- **Don't commit secrets or personal identifiers** (real emails, account/org
  ids); use `alex@example.com`-style placeholders and fake tokens in fixtures.
- `AIRoster --render-screens <dir>` writes 2x PNGs of every screen for design
  review without needing a screenshot permission.
