#!/usr/bin/env bash
# Adds the release commit to the current branch, so that the last feature PR of
# a version also carries its version bump. Merging that PR is the release.
#
# Usage: scripts/release-pr.sh
#
# Run it last, on a feature branch that is clean and contains <remote>/main. It
# runs `cz bump --changelog` (version files, Cargo.lock, CHANGELOG.md, one
# `release(sift): vX.Y.Z` commit), checks the result, and fast-forwards your
# branch to it. It pushes nothing and opens no PR: it prints those commands, so
# you can first add upgrade notes to the changelog in a commit of their own.
#
# The bump runs in a temporary worktree. Your branch and files change only in
# the final fast-forward, after every check has passed, so a failure has nothing
# to undo on your side. cz's tag is always deleted: CI is the only tag author.
#
# Nothing to release (cz exit 3 = no commits since the last tag, exit 21 =
# commits but none bumpable) is not an error: the script says so and exits 0.
# When cz fails, the script exits with cz's exit code.

set -euo pipefail

CZ="commitizen==4.19.1"

case "${1-}" in
  "") ;;
  -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
  *) echo "release-pr: unknown argument: $1 (see --help)" >&2; exit 2 ;;
esac

die() { echo "release-pr: $*" >&2; exit 1; }

for tool in git node cargo uvx; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool is required but not on PATH"
done

cd "$(git rev-parse --show-toplevel)"

BRANCH="$(git symbolic-ref -q --short HEAD)" || die "HEAD is detached; switch to the feature branch first"
[ "$BRANCH" != main ] || die "on main; the bump goes through a PR, so switch to a branch first"

# The bump starts from the last commit, so uncommitted work would be left out of
# the release without a word. Untracked files count: they may be a forgotten add.
if [ -n "$(git status --porcelain)" ]; then
  git status --short >&2
  die "working tree is not clean; commit your changes first"
fi

# Remote name: local clones call it anything (e.g. LittleCoinCoin), CI says origin.
REMOTE="${REMOTE:-$(git config branch.main.remote || echo origin)}"
git fetch "$REMOTE" --tags
# --tags alone skips the branches when the remote has no default refspec.
git fetch -q "$REMOTE" "+refs/heads/main:refs/remotes/$REMOTE/main"
START="$(git rev-parse HEAD)"
git merge-base --is-ancestor "refs/remotes/$REMOTE/main" "$START" \
  || die "$BRANCH does not contain $REMOTE/main; rebase first: git rebase $REMOTE/main"

# 0 when the remote has the tag, 1 when it does not. An unreachable remote must
# not read as "no tag".
remote_has_tag() {
  local out
  out="$(git ls-remote --tags "$REMOTE" "refs/tags/$1")" || die "cannot list the tags of $REMOTE"
  [ -n "$out" ]
}

# The version in the tree must be a released one. Otherwise it is already bumped
# (here, or on main with its release still running) and cz would bump it again.
CURRENT="$(node scripts/check-release-config.mjs --print-version)" \
  || die "version files disagree (see node scripts/check-release-config.mjs)"
if ! remote_has_tag "v$CURRENT"; then
  die "v$CURRENT is already bumped but not released. To redo the bump on this branch, drop its release commit with git rebase -i $REMOTE/main; if main carries it, wait for its release"
fi

nothing_to_release() {
  case "$1" in
    3) echo "release-pr: no commits since the last tag; nothing to release." ;;
    21) echo "release-pr: commits since the last tag, but none is bumpable (feat, fix, perf or a breaking change); nothing to release." ;;
    *) echo "release-pr: cz bump failed with exit code $1" >&2; exit "$1" ;;
  esac
  exit 0
}

NEXT="$(uvx --from "$CZ" cz bump --get-next)" || nothing_to_release $?
TAG="v$NEXT"
if remote_has_tag "$TAG"; then
  die "$REMOTE already has tag $TAG; this version was already released"
fi
# With a leftover local tag, cz would commit and then fail to tag.
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  die "local tag $TAG already exists (left over from an earlier run?); delete it with: git tag -d $TAG"
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/release-pr.XXXXXX")"
WORK="$TMP/sift"

# Tags are shared by every worktree of the repository. Delete the new one only
# if it points at a commit made here, never one that something else created.
drop_tag() {
  local tagged
  tagged="$(git rev-parse -q --verify "refs/tags/$TAG^{commit}")" || return 0
  if git -C "$WORK" rev-list "$START..HEAD" | grep -xF "$tagged" >/dev/null; then
    git tag -d "$TAG" >/dev/null
  fi
}
cleanup() {
  local rc=$?
  trap - EXIT
  set +e
  drop_tag
  git worktree remove --force "$WORK" >/dev/null 2>&1
  rm -rf "$TMP"
  git worktree prune
  [ "$rc" -eq 0 ] || echo "release-pr: failed (exit $rc); $BRANCH was not changed" >&2
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

git worktree add -q --detach "$WORK" "$START"
(cd "$WORK" && uvx --from "$CZ" cz bump --changelog --yes) || {
  rc=$?
  echo "release-pr: cz bump failed with exit code $rc" >&2
  exit "$rc"
}
RELEASE="$(git -C "$WORK" rev-parse HEAD)"

VERSION="$(node "$WORK/scripts/check-release-config.mjs" --print-version)" \
  || die "version files disagree after the bump"
[ "$VERSION" = "$NEXT" ] || die "expected version $NEXT after the bump, found $VERSION"

# cz commits with -a and runs hooks: the release commit may touch only these.
[ "$(git rev-list --count "$START..$RELEASE")" -eq 1 ] || die "expected exactly one release commit"
SUBJECT="$(git log -1 --format=%s "$RELEASE")"
[ "$SUBJECT" = "release(sift): $TAG" ] || die "unexpected release commit subject: $SUBJECT"
for f in $(git diff --name-only "$START" "$RELEASE"); do
  case "$f" in
    CHANGELOG.md|package.json|src-tauri/Cargo.toml|src-tauri/Cargo.lock) ;;
    *) die "release commit touches unexpected file: $f" ;;
  esac
done

# The release workflow refuses a version without a changelog section.
awk -v h="## $TAG (" 'index($0, h) == 1 { f = 1; next } /^## v/ { f = 0 } f' "$WORK/CHANGELOG.md" \
  | grep '[^[:space:]]' >/dev/null || die "CHANGELOG.md has no '## $TAG (...)' section"

drop_tag
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  die "tag $TAG does not point at the release commit; not deleting it"
fi

# --ff-only refuses if the branch gained commits meanwhile, or if a file it
# would write has local changes.
[ "$(git symbolic-ref -q --short HEAD)" = "$BRANCH" ] || die "HEAD moved off $BRANCH during the bump"
git merge -q --ff-only "$RELEASE" || die "could not fast-forward $BRANCH to the release commit"

cat <<MSG
release-pr: added 'release(sift): $TAG' to $BRANCH (no local tag, nothing pushed).

Next:
  1. Review it: git show
  2. Optional: add '### Upgrade notes' to the $TAG section of CHANGELOG.md, in
     its own commit: docs(release): ...
  3. git push --set-upstream $REMOTE $BRANCH
     (add --force-with-lease if you rebased a branch that was already pushed)
  4. Open the PR, or retitle the one that is open:
     gh pr create --base main --title "release(sift): $TAG, <what changed>"
Merging it, with a merge commit, is the release decision.
MSG
