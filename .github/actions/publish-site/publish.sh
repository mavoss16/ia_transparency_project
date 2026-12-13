#!/usr/bin/env bash
# Publish the rendered site: commit docs/ to the gh-pages branch and
# force-push it. GitHub Pages serves gh-pages from its root.
#
# docs/ is a checkout of gh-pages (a workflow checks it out there; locally it
# is a git worktree, see notes/site/2026-12-13_gh-pages-deploy.md). The branch
# holds one commit, replaced on every publish, so rendered HTML never piles up
# in history. The push is leased on the commit docs/ started from: if someone
# else published in the meantime, it fails rather than overwrite their pages.
#
# Usage, from the repository root:
#   bash .github/actions/publish-site/publish.sh "Render backlog (bills)"
set -euo pipefail

message=${1:?usage: publish.sh "commit message"}
cd "$(git rev-parse --show-toplevel)/docs"

branch=$(git rev-parse --abbrev-ref HEAD)
if [[ "$branch" != "gh-pages" ]]; then
  echo "::error::docs/ is on '$branch', not gh-pages; not publishing."
  exit 1
fi
if [[ ! -f CNAME ]]; then
  echo "::error::docs/CNAME is missing; publishing would drop the custom domain."
  exit 1
fi

base=$(git rev-parse HEAD)
git add -A
if git diff --cached --quiet "$base"; then
  echo "No page changes; nothing to publish."
  exit 0
fi

git -c user.name="${GIT_AUTHOR_NAME:-github-actions[bot]}" \
    -c user.email="${GIT_AUTHOR_EMAIL:-github-actions[bot]@users.noreply.github.com}" \
    commit --quiet --amend --reset-author -m "$message"
git push --force-with-lease="gh-pages:$base" origin HEAD:gh-pages
echo "Published $(git diff --name-only "$base" HEAD | wc -l) changed files to gh-pages."
