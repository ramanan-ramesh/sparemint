#!/bin/sh
# Verifies that the commits selected by the rev-list arguments (default: main)
# form a linear, squash-only history:
#   * no merge commits, and
#   * every non-root commit is a squash commit, recognised by a
#     "Squashed-branch:" trailer (written by `git squash-merge`) or by the
#     "(#123)" suffix GitHub adds to the subject of a squash-merged pull request.
set -eu

[ $# -gt 0 ] || set -- main

status=0

merges=$(git rev-list --merges "$@")
if [ -n "$merges" ]; then
  echo "error: merge commits are not allowed on main:" >&2
  for c in $merges; do
    git log -1 --format='  %h %s' "$c" >&2
  done
  status=1
fi

for c in $(git rev-list --no-merges --min-parents=1 "$@"); do
  if git log -1 --format=%B "$c" | grep -q '^Squashed-branch: '; then
    continue
  fi
  if git log -1 --format=%s "$c" | grep -Eq '\(#[0-9]+\)$'; then
    continue
  fi
  git log -1 --format='error: not a squash commit: %h %s' "$c" >&2
  status=1
done

if [ "$status" -ne 0 ]; then
  echo "hint: land branches on main with 'git squash-merge <branch>' (see CONTRIBUTING.md)" >&2
fi
exit "$status"
