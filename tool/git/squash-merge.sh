#!/bin/sh
# Lands a feature/*, bugfix/*, docs/* or chore/* branch on main as exactly one
# squash commit. The branch itself is left untouched, so its individual commits
# stay available; the squash commit records the branch name, the list of its
# commits, the tip it was squashed from and the branch's Co-authored-by trailers.
#
# Usage (after the one-time setup in CONTRIBUTING.md):
#   git switch main
#   git squash-merge <branch> ["type(scope): summary"]
#
# The subject is required when the branch has more than one commit.
set -eu

die() {
  echo "squash-merge: $*" >&2
  exit 1
}

[ $# -ge 1 ] && [ $# -le 2 ] || die "usage: git squash-merge <branch> [\"type(scope): summary\"]"
branch=$1

case $branch in
  feature/* | bugfix/* | docs/* | chore/*) ;;
  *) die "branch must be named feature/*, bugfix/*, docs/* or chore/*" ;;
esac

git rev-parse --verify -q "refs/heads/$branch" >/dev/null || die "no local branch '$branch'"
[ "$(git symbolic-ref --short -q HEAD || true)" = main ] || die "switch to main first"
git diff --quiet && git diff --cached --quiet || die "the working tree has uncommitted changes"
git merge-base --is-ancestor main "$branch" ||
  die "'$branch' does not contain the latest main; run 'git rebase main' (or 'git merge main') on '$branch' and resolve conflicts there first"

count=$(git rev-list --count --no-merges "main..$branch")
[ "$count" -gt 0 ] || die "'$branch' has no commits that are not already on main"

if [ $# -eq 2 ]; then
  subject=$2
elif [ "$count" -eq 1 ]; then
  subject=$(git log -1 --no-merges --format=%s "main..$branch")
else
  die "'$branch' has $count commits; pass a subject: git squash-merge $branch \"type(scope): summary\""
fi

plural=s
[ "$count" -eq 1 ] && plural=

tip=$(git rev-parse "$branch")
msg=$(git rev-parse --git-path SPAREMINT_SQUASH_MSG)
{
  printf '%s\n\nSquash-merge of %s (%s commit%s):\n\n' "$subject" "$branch" "$count" "$plural"
  git log --no-merges --reverse --format='* %h %s' "main..$branch"
  printf '\nSquashed-branch: %s\nSquashed-tip: %s\n' "$branch" "$tip"
  git log --no-merges --format='%(trailers:key=Co-authored-by,unfold)' "main..$branch" | grep . | sort -u || true
} >"$msg"

git merge --squash --quiet "$branch" >/dev/null
if ! git commit --quiet --no-edit -F "$msg"; then
  rm -f "$msg"
  die "commit failed; the squashed changes are still staged on main"
fi
rm -f "$msg"

git log -1 --format='Landed %h %s' HEAD
echo "Branch '$branch' was kept with its full history."
