#!/usr/bin/env bash
# Publish only the successful main build that merged the named release branch.
set -euo pipefail

[[ "$TAG_NAME" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || exit 2
test "$(git rev-parse HEAD)" = "$GITHUB_SHA"
test "$(sed -n 's/^  @version "\([^"]*\)"$/v\1/p' mix.exs)" = "$TAG_NAME"
grep -Fq "## [$TAG_NAME]" CHANGELOG.md
if git show-ref --verify --quiet "refs/tags/$TAG_NAME"; then
  test "$(git rev-parse "refs/tags/$TAG_NAME^{commit}")" = "$GITHUB_SHA"
fi

repo="repos/$GITHUB_REPOSITORY"
test "$(gh api "$repo/branches/main" --jq .commit.sha)" = "$GITHUB_SHA"
gh api "$repo/commits/$GITHUB_SHA/pulls" |
  jq -e --arg sha "$GITHUB_SHA" --arg head "release/$TAG_NAME" --arg repo "$GITHUB_REPOSITORY" '
    any(.[]; .base.ref == "main" and .head.ref == $head and .head.repo.full_name == $repo
      and .merged_at != null and .merge_commit_sha == $sha)'
gh api "$repo/actions/workflows/ci.yml/runs?event=push&branch=main&head_sha=$GITHUB_SHA&per_page=1" |
  jq -e --arg sha "$GITHUB_SHA" '
    .workflow_runs[0] | .head_sha == $sha and .status == "completed" and .conclusion == "success"'
