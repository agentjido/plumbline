#!/usr/bin/env bash
set -euo pipefail

case "$1" in
  --dry-run) ;;
  --yes)
    git config user.name 'github-actions[bot]'
    git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
    ;;
  *) exit 2 ;;
esac

args=("$1")
if [[ -n "$VERSION_OVERRIDE" ]]; then
  [[ "$VERSION_OVERRIDE" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] || exit 2
  args+=(--override "v$VERSION_OVERRIDE")
fi
mix git_ops.release "${args[@]}"
