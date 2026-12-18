# Security Policy

## Reporting a vulnerability

Please **don't open a public issue** for security problems. Use GitHub's
private vulnerability reporting on this repository (Security → Report a
vulnerability) and include:

- a description of the issue and its impact,
- steps to reproduce (or a proof of concept),
- the version / commit you tested.

You can expect an acknowledgement within a few days.

## Scope notes

- Credentials are stored in the login Keychain (single vault item, service
  `com.joeysimhon.ai-roster`); `accounts.json` and `throttle.json` are non-secret.
- The app talks only to the provider hosts named in the README over HTTPS.
- The claude.ai `sessionKey` captured by the in-app browser login also persists
  in the app's WebView data store (`~/Library/HTTPStorages/com.joeysimhon.ai-roster.binarycookies`),
  which is readable by processes running as the same user — same exposure as
  browser cookies.
- Ad-hoc signed builds (`scripts/bundle.sh` default) are not notarized; use a
  stable signing identity and notarize for distribution.
