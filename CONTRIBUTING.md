# Contributing

## Branches and history

* `main` has a **linear history of squash commits only**. Every commit on `main` (after the
  initial scaffold) is exactly one squashed branch; there are no merge commits and no direct
  commits.
* All work happens on short-lived branches cut from `main`:

  | Prefix | Use |
  | --- | --- |
  | `feature/*` | new behaviour, refactoring, performance |
  | `bugfix/*` | defect fixes, test fixes |
  | `docs/*` | documentation only |
  | `chore/*` | tooling, build, repository settings |

* Commits on a branch follow [Conventional Commits](https://www.conventionalcommits.org/)
  (`feat(accounts): ...`, `fix(review): ...`) and can be as granular as useful.
* **Branches are kept after they land.** The squash commit on `main` records the branch name
  (`Squashed-branch:`), its tip (`Squashed-tip:`), the list of its commits and their
  `Co-authored-by:` trailers, so the detailed
  history of every feature and bug fix stays available with `git log <branch>`.
* Branches are never deleted and never rewritten after they land.

## One-time setup per clone

```
git config --local include.path ../.gitconfig
```

This enables the versioned settings in [.gitconfig](.gitconfig): the hooks in
[.githooks](.githooks) and the `git squash-merge` alias. Git for Windows runs the hooks with its
bundled `sh`, so this works from PowerShell, cmd and Git Bash.

## Landing a branch

```
git switch feature/my-change
git rebase main                 # or: git merge main; resolve conflicts on the branch
flutter analyze; flutter test
git switch main
git squash-merge feature/my-change "feat(scope): summary of the whole branch"
```

The subject may be omitted when the branch has a single commit; that commit's subject is
used. `git squash-merge` ([tool/git/squash-merge.sh](tool/git/squash-merge.sh)) refuses to run
unless `main` is checked out and clean, the branch name follows the convention, and the branch
already contains the latest `main` (so conflicts are always resolved on the branch, where the
history is kept).

## What enforces it

| Layer | Check |
| --- | --- |
| `pre-merge-commit`, `pre-commit` hooks | no merge commit and no direct commit while `main` is checked out (only a staged `git merge --squash` may be committed) |
| `commit-msg` hook | a commit on `main` must carry the `Squashed-branch:` trailer |
| `pre-push` hook | a push to `main` must not delete or rewrite it (fast-forward only) and must not add merge or non-squash commits |
| CI ([.github/workflows/main-history.yml](.github/workflows/main-history.yml)) | on every push to `main`, the whole history is checked with [tool/git/check-main-history.sh](tool/git/check-main-history.sh); pull requests must come from a correctly named branch |

Hooks are client side and can be bypassed with `--no-verify`. Once the repository is hosted on
GitHub, configure the server side as well:

* **Settings → General → Pull Requests:** allow **squash merging** only (disable merge commits
  and rebase merging); default squash message "Pull request title and commit details"; leave
  **Automatically delete head branches** off so landed branches are kept.
* **Settings → Rules → Rulesets** (or branch protection) for `main`: require a pull request
  before merging, **require linear history**, block force pushes and deletions, and require
  the `linear-squash-history` status check.

A pull request squash-merged on GitHub gets a subject ending in `(#<number>)`, which
`check-main-history.sh` accepts as a squash commit alongside the `Squashed-branch:` trailer.

## History rewrite of December 2026

`main` originally landed branches with `--no-ff` merge commits. It was rewritten once into the
current linear form: each merge commit became one squash commit with an identical tree, the
original author and date, and the trailers above. The original graph is preserved in the tag
`archive/main-merge-history`, and every branch still points at its original commits.
