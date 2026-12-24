---
title: Release Plumbline
status: current
last-reviewed: 2026-12-22
---

# Release Plumbline

Start the [release workflow](../../.github/workflows/release.yml) manually
on `main`. A push or merge does not publish a release. The default run
checks the package and previews the version and changelog.

## Prepare a pull request

1. Wait for [CI](../../.github/workflows/ci.yml) to pass on `main`. Preview
   the next version. [GitOps](../../config/config.exs) uses Conventional
   Commits. To specify a version, add `-f version_override=X.Y.Z` to both
   prepare commands. Omit the `v` prefix. For a release candidate use
   `-f version_override=1.0.0-rc.1`. Pin this exact version in the installation
   examples. The workflow marks tags with a suffix as GitHub prereleases.

   ```sh
   gh workflow run release.yml --ref main
   ```

2. Review the preview. With approval, prepare the release branch.

   ```sh
   gh workflow run release.yml --ref main -f operation=prepare -f dry_run=false
   ```

3. Run the `gh pr create` command from the job summary as a maintainer.
   This opens the PR from `release/vX.Y.Z` and starts normal PR checks.
   The workflow pushes only the branch. The tag stays on the runner.
   Review the version, examples and changelog. Merge after the
   `Plumbline standard` and `CI gate` checks pass.

## Publish a merged version

Wait for the push checks on the merge commit. Keep that commit at the
tip of `main` through publication. Replace `vX.Y.Z` with the merged version.
Run the first command and review its result before the second command.

```sh
gh workflow run release.yml --ref main -f operation=publish -f tag_name=vX.Y.Z
gh workflow run release.yml --ref main -f operation=publish -f tag_name=vX.Y.Z -f dry_run=false
```

Only `@mikehostetler` can approve the `hex` deployment. Check the commit
and version before approval. The job [checks the merged PR and CI again](../../.github/scripts/verify-release.sh),
creates the protected tag at that commit, publishes with `HEX_API_KEY`,
and checks Hex before it creates the GitHub release.

If publication stops, check the tag, [Hex](https://hex.pm/packages/plumbline)
and any pending Hex approval first. Never move a release tag. Retry only
if the version is absent from Hex and there is no pending release.
If only the GitHub release is missing, verify the public package, docs
and tag before you run `gh release create vX.Y.Z --verify-tag --generate-notes`.
