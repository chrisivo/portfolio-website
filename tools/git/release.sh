#!/usr/bin/env bash
# Tags HEAD and pushes the tag, which triggers .github/workflows/deploy.yml.
# Usage: tools/git/release.sh sit|prod [--dry-run]   (normally `git release-sit` / `git release-prod`)
#
# Enable the aliases once per clone (path is relative to .git/config):
#   git config --local include.path ../tools/git/aliases.gitconfig
#
# sit  : any commit already pushed to origin.
# prod : only a commit on origin/master; the run then opens a GitHub issue and waits for approval.
set -euo pipefail

stage="${1:-}"
case "$stage" in
  sit) prefix="sit" ;;
  prod) prefix="release" ;;
  *) echo "Usage: $0 sit|prod [--dry-run]" >&2; exit 1 ;;
esac
case "${2:-}" in
  "" | --dry-run) ;;
  *) echo "Usage: $0 sit|prod [--dry-run]" >&2; exit 1 ;;
esac

cd "$(git rev-parse --show-toplevel)"
short=$(git rev-parse --short HEAD)

if [ -n "$(git status --porcelain)" ]; then
  echo "Working tree is not clean. Commit or stash first." >&2
  exit 1
fi

git fetch --quiet --tags origin

if [ -z "$(git branch -r --contains HEAD)" ]; then
  echo "HEAD ($short) is not on any remote branch. Push your branch first." >&2
  exit 1
fi

if [ "$stage" = "prod" ] && ! git merge-base --is-ancestor HEAD origin/master; then
  echo "HEAD ($short) is not on origin/master. Land it there before deploying to prod." >&2
  exit 1
fi

tag="$prefix-$(date +%Y%m%d-%H%M%S)"
if [ "${2:-}" = "--dry-run" ]; then
  echo "Dry run: would tag $(git log --oneline -1) as $tag. Nothing created."
  exit 0
fi

git tag -a "$tag" -m "Deploy $short to $stage"
git push origin "$tag"

echo "Tagged $(git log --oneline -1) as $tag."
echo "Deploy: https://github.com/chrisivo/portfolio-website/actions"
if [ "$stage" = "prod" ]; then
  echo "Prod waits for you to reply \"approve\" (or \"deny\") within 60 minutes: https://github.com/chrisivo/portfolio-website/issues"
fi
