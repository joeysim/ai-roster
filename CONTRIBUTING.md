# Contributing

Thanks for taking a look! Issues and pull requests are welcome.

## Ground rules

- Core behavior gets a failing test first in `Tests/AIRosterCoreTests`
  (Swift Testing). `swift test` must pass.
- No third-party dependencies — system frameworks only.
- No logging, telemetry, or analytics. Secrets (tokens/keys) stay in the
  Keychain vault and never appear in `accounts.json`, logs, or error text.
- Be polite to providers: respect the throttle (min gap + 429 backoff) — don't
  add polling that fires on UI events without a gate.
- Fixtures and docs must not contain real emails, tokens, or account/org ids
  (use `alex@example.com` and fake tokens).
- See `AGENTS.md` for the project conventions and layout.

## Before opening a PR

```bash
swift test
swift build
bash scripts/bundle.sh
```

If you changed something visual, run
`swift run AIRoster --render-screens /tmp/shots` and attach the PNGs.

## Releases

Semantic Versioning (`VERSION` file, tags `vX.Y.Z`). Cut a release with
`scripts/release.sh <version>` — it commits `VERSION` if needed, tags, builds
`dist/AI Roster.app`, attaches a zip to a GitHub release and pushes. While
pre-1.0: breaking changes and features bump MINOR, fixes bump PATCH.

## Adding a provider

Add a `UsageProvider` in `Sources/AIRosterCore/Providers.swift`, parsing in
`Parsing.swift`, models in `Models.swift`, tests with stubbed HTTP in
`Tests/AIRosterCoreTests`, and wire it into `AIRosterApp` and the UI
(`ProviderStyle` for the favicon, `Provider` enum). Keep the provider's
credential parse in `CredentialParser` and validate accounts with one live call
before saving.
