#!/usr/bin/env bash
# Cut a SemVer release: bump VERSION, tag vX.Y.Z, build the app, attach a zip
# to a GitHub release.
#   scripts/release.sh 0.2.0
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-}"
[ -n "$version" ] || { echo "usage: scripts/release.sh <version>   e.g. scripts/release.sh 0.2.0"; exit 1; }
version="${version#v}"
tag="v$version"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$ ]] || { echo "not a semver version: $version"; exit 1; }
[ -z "$(git status --porcelain)" ] || { echo "working tree not clean — commit or stash first"; exit 1; }

echo "$version" > VERSION
if ! git diff --quiet -- VERSION; then
  git add VERSION
  git commit -q -m "release $tag"
fi
git tag -a "$tag" -m "AI Roster $tag"

bash scripts/bundle.sh
ZIP="dist/AI Roster-$version.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "dist/AI Roster.app" "$ZIP"

git push -q origin main
git push -q origin "$tag"
gh release create "$tag" "$ZIP" --title "AI Roster $version" --generate-notes --verify-tag
