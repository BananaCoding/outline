#!/usr/bin/env bash
#
# Update our develop branch to a new upstream Outline version.
#
# Steps:
#   1. Check the repo: on develop, clean, in sync with origin/develop.
#   2. Pick the tag: the one given as $1, or the latest stable upstream tag.
#   3. Merge the upstream tag into develop. On conflicts, stop and leave
#      them in place so you can fix them.
#   4. Regenerate .dokku/Dockerfile from the upstream Dockerfile.base +
#      Dockerfile (bin/build-dokku-dockerfile.sh). If it changed, show the
#      diff and commit it separately.
#   5. Ask for confirmation, then push: git push origin develop <tag>.
#
# It does NOT back up or deploy. When you are ready:
#   bin/backup-outline.sh
#   git push dokku develop:main
#
# No secrets are read or written: access uses your SSH key.
#
# Settings (env vars, all optional):
#   OUTLINE_UPSTREAM_REMOTE  Git remote of upstream Outline (default: upstream)
#
# Usage:
#   bin/update-outline.sh [tag]     e.g. bin/update-outline.sh v1.13.0

set -euo pipefail

UPSTREAM="${OUTLINE_UPSTREAM_REMOTE:-upstream}"
BRANCH="develop"

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

for tool in git jq sort; do
  command -v "$tool" >/dev/null || fail "'$tool' is not installed."
done

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

[ -t 0 ] || fail "Run this in a terminal: it asks for confirmation before push."

for remote in "$UPSTREAM" origin; do
  git remote get-url "$remote" >/dev/null 2>&1 || fail "No git remote '$remote'."
done

echo "1/5 Checking the repo..."
[ "$(git symbolic-ref --short HEAD)" = "$BRANCH" ] || fail "Switch to '$BRANCH' first."
[ -z "$(git status --porcelain)" ] || fail "Working tree is not clean. Commit or stash first."
git fetch --quiet origin "$BRANCH"
BEHIND=$(git rev-list --count "HEAD..origin/$BRANCH")
AHEAD=$(git rev-list --count "origin/$BRANCH..HEAD")
[ "$BEHIND" -eq 0 ] || fail "$BRANCH is $BEHIND commit(s) behind origin/$BRANCH. Pull first."
[ "$AHEAD" -eq 0 ] || fail "$BRANCH has $AHEAD unpushed commit(s). Push them first."

echo "2/5 Picking the version..."
TAG="${1:-$("$REPO_ROOT/bin/check-outline-version.sh" --latest)}"
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "'$TAG' is not a stable tag like v1.2.3."
CURRENT=$(jq -r .version package.json)
TARGET="${TAG#v}"
if [ "$CURRENT" = "$TARGET" ]; then
  echo "Already on $TARGET. Nothing to do."
  exit 0
fi
NEWEST=$(printf '%s\n%s\n' "$CURRENT" "$TARGET" | sort -V | tail -1)
[ "$NEWEST" = "$TARGET" ] || fail "$TAG is older than the current version $CURRENT."
echo "    $CURRENT -> $TARGET"

git fetch --quiet --no-tags "$UPSTREAM" "refs/tags/$TAG:refs/tags/$TAG" \
  || fail "Could not fetch $TAG from '$UPSTREAM'."

echo "3/5 Merging $TAG into $BRANCH..."
BEFORE=$(git rev-parse HEAD)
if ! git merge --no-ff --no-edit -m "chore: Merge upstream Outline $TAG" "$TAG"; then
  CONFLICTS=$(git diff --name-only --diff-filter=U)
  [ -n "$CONFLICTS" ] || fail "Merge failed, but no conflicted files were found. Check 'git status'."
  echo >&2
  echo "Merge has conflicts. They are left in place for you to fix:" >&2
  echo "$CONFLICTS" | sed 's/^/    /' >&2
  echo >&2
  echo "To continue:" >&2
  echo "    1. Fix the files above" >&2
  echo "    2. git add <files>" >&2
  echo "    3. git commit --no-edit" >&2
  echo "    4. bin/build-dokku-dockerfile.sh, then commit .dokku/Dockerfile if it changed" >&2
  echo "    5. git push origin $BRANCH $TAG" >&2
  echo "To cancel instead: git merge --abort" >&2
  exit 2
fi
[ "$(jq -r .version package.json)" = "$TARGET" ] \
  || echo "WARNING: package.json version is not $TARGET after the merge. Check it."

echo
echo "Merged. Commits added from upstream: $(git rev-list --count "$BEFORE..HEAD")"

echo "4/5 Regenerating .dokku/Dockerfile..."
"$REPO_ROOT/bin/build-dokku-dockerfile.sh" \
  || fail "Could not regenerate .dokku/Dockerfile. The merge is still on local $BRANCH. Fix the script, then run it again."
if [ -n "$(git status --porcelain -- .dokku/Dockerfile)" ]; then
  git --no-pager diff -- .dokku/Dockerfile
  git add .dokku/Dockerfile
  git commit --quiet -m "build(dokku): Regenerate Dockerfile for Outline $TAG"
  echo "    Committed the new .dokku/Dockerfile."
else
  echo "    No change."
fi

echo
echo "5/5 Push to GitHub: git push origin $BRANCH $TAG"
read -r -p "Push now? [y/N] " ANSWER
if [ "$ANSWER" != "y" ] && [ "$ANSWER" != "Y" ]; then
  echo "Not pushed. The merge is only local."
  echo "Push later: git push origin $BRANCH $TAG"
  echo "Or undo it: git reset --hard $BEFORE"
  exit 0
fi
git push origin "$BRANCH" "refs/tags/$TAG" || fail "Push failed. The merge is still on local $BRANCH."

echo
echo "Done: $BRANCH is on Outline $TARGET."
echo "To deploy, run these yourself:"
echo "    bin/backup-outline.sh"
echo "    git push dokku $BRANCH:main"
