#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Ritwick Verma <verma1997@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# The git half of a release, for a main that takes merge requests only.
#   dev/release.sh prepare X.Y.Z  cuts release/X.Y.Z from origin/main in a temporary worktree (this
#                                 checkout is not touched), writes VERSION, commits, pushes the
#                                 branch and opens its merge request (make release-prepare)
#   dev/release.sh check X.Y.Z    passes only on a clean checkout at exactly origin/main, where
#                                 the merged release MR set VERSION to X.Y.Z, with no vX.Y.Z tag
#                                 yet (make release-publish runs it before it tags)
# Every check fails closed: a git call that cannot answer stops the release.
set -euo pipefail
cd "$(dirname "$0")/.."

die() { echo "release: $*" >&2; exit 1; }
MODE=${1:-}
VERSION=${2:-}
[[ $MODE == prepare || $MODE == check ]] || die "usage: dev/release.sh prepare|check X.Y.Z"
[[ $VERSION =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "VERSION '$VERSION' is not X.Y.Z"
TAG=v$VERSION
BRANCH=release/$VERSION

# 0: origin has the ref, 1: it does not. ls-remote exits 2 for "not there"; anything else is an
# error, and an origin that cannot answer is never read as "not there".
on_origin() {
  local rc=0
  git ls-remote --exit-code origin "$1" >/dev/null || rc=$?
  case $rc in 0) return 0 ;; 2) return 1 ;; *) die "cannot ask origin about $1" ;; esac
}
no_tag_yet() {
  if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    die "$TAG already exists here (git tag -d $TAG if it never reached origin)"
  fi
  if on_origin "refs/tags/$TAG"; then die "$TAG is already on origin"; fi
}

git fetch -q origin main --tags || die "cannot fetch origin"

if [ "$MODE" = prepare ]; then
  old=$(git show origin/main:VERSION)
  [ "$old" != "$VERSION" ] || die "origin/main is already $VERSION; name the next one: make release-prepare VERSION=X.Y.Z"
  newest=$(printf '%s\n' "$old" "$VERSION" | sort -V | tail -n 1)
  [ "$newest" = "$VERSION" ] || die "$VERSION is older than origin/main's $old"
  no_tag_yet
  if on_origin "refs/heads/$BRANCH"; then die "$BRANCH already exists on origin"; fi
  if git rev-parse -q --verify "refs/heads/$BRANCH" >/dev/null; then die "a local $BRANCH exists; delete it first"; fi
  wt=$(mktemp -d "${TMPDIR:-/tmp}/kwin-canvas-release.XXXXXX")
  rmdir "$wt"
  # The branch lives on origin once pushed; the local copy and the worktree go either way.
  trap 'git worktree remove --force "$wt" 2>/dev/null || true; git branch -D "$BRANCH" >/dev/null 2>&1 || true' EXIT
  git worktree add -q -b "$BRANCH" "$wt" origin/main
  echo "$VERSION" > "$wt/VERSION"
  git -C "$wt" commit -q -m "Version $VERSION" VERSION
  git -C "$wt" push -q origin "$BRANCH" \
    -o merge_request.create -o merge_request.target=main -o merge_request.remove_source_branch \
    -o "merge_request.title=Version $VERSION"
  echo "release: pushed $BRANCH ($old -> $VERSION) with a merge request."
  echo "release: once it is merged: git switch main && git pull --ff-only && make release-publish"
  exit 0
fi

status=$(git status --porcelain)
[ -z "$status" ] || die "the checkout has changes; publish from a clean main"
head=$(git rev-parse --verify HEAD)
main=$(git rev-parse --verify origin/main)
[ "$head" = "$main" ] || die "HEAD $head is not origin/main $main: merge the release MR, then git switch main && git pull --ff-only"
at_head=$(git show HEAD:VERSION)
[ "$at_head" = "$VERSION" ] || die "origin/main is at VERSION $at_head, not $VERSION: merge the release MR first"
# The tag names the merged release MR and nothing else: HEAD must be the commit on main that set
# VERSION (the merge commit, or the squashed or fast-forwarded one). This also stops a publish run
# before the merge from tagging the previous VERSION again.
set_by=$(git log -1 --first-parent --format=%H HEAD -- VERSION)
[ "$set_by" = "$head" ] || die "VERSION $VERSION was set by ${set_by:0:12}, not by HEAD: run this right after the release MR is merged"
no_tag_yet
echo "release: origin/main ${head:0:12} is $VERSION; tagging $TAG"
