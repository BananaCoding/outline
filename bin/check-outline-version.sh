#!/usr/bin/env bash
#
# Compare the Outline version on our branch with the latest stable
# upstream release. Also warn when .dokku/Dockerfile on the branch does not
# match the upstream Dockerfile.base + Dockerfile. Read-only: it only lists
# remote tags, it does not fetch, merge or change anything.
#
# Stable = tags like v1.2.3. Pre-releases (v1.2.3-0, v1.2.3-beta) are skipped.
#
# Settings (env vars, all optional):
#   OUTLINE_UPSTREAM_REMOTE  Git remote of upstream Outline  (default: upstream)
#   OUTLINE_BRANCH           Branch to read the version from (default: develop)
#
# Usage:
#   bin/check-outline-version.sh            Human-readable report
#   bin/check-outline-version.sh --latest   Print only the latest stable tag
#
# Exit codes: 0 = up to date, 10 = update available, 1 = error.

set -euo pipefail

UPSTREAM="${OUTLINE_UPSTREAM_REMOTE:-upstream}"
BRANCH="${OUTLINE_BRANCH:-develop}"

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

for tool in git jq sort; do
  command -v "$tool" >/dev/null || fail "'$tool' is not installed."
done

cd "$(dirname "${BASH_SOURCE[0]}")/.."

git remote get-url "$UPSTREAM" >/dev/null 2>&1 \
  || fail "No git remote '$UPSTREAM'. Add it: git remote add $UPSTREAM https://github.com/outline/outline.git"

LATEST_TAG=$(git ls-remote --tags --refs "$UPSTREAM" \
  | awk -F'refs/tags/' '{print $2}' \
  | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' \
  | sort -V | tail -1) || true
[ -n "$LATEST_TAG" ] || fail "Could not read stable tags from '$UPSTREAM'."

if [ "${1:-}" = "--latest" ]; then
  echo "$LATEST_TAG"
  exit 0
fi

CURRENT=$(git show "$BRANCH:package.json" | jq -r .version) \
  || fail "Could not read version from $BRANCH:package.json."
LATEST="${LATEST_TAG#v}"

echo "Current ($BRANCH): $CURRENT"
echo "Latest stable:     $LATEST"

# Warn only: the exit code stays about the Outline version.
if ! DOKKU_CHECK=$(bin/build-dokku-dockerfile.sh --check "$BRANCH" 2>&1); then
  echo "WARNING ($BRANCH): $DOKKU_CHECK"
fi

if [ "$CURRENT" = "$LATEST" ]; then
  echo "Up to date."
  exit 0
fi

NEWEST=$(printf '%s\n%s\n' "$CURRENT" "$LATEST" | sort -V | tail -1)
if [ "$NEWEST" = "$CURRENT" ]; then
  echo "Branch is ahead of the latest stable release."
  exit 0
fi

echo "Update available: run bin/update-outline.sh $LATEST_TAG"
exit 10
