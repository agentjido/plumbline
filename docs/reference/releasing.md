---
title: Release Plumbline
status: current
last-reviewed: 2026-12-24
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
creates the protected tag at that commit and uploads with `HEX_API_KEY`.
[A script](../../.github/scripts/hex-release.sh) then verifies Hex and
creates the GitHub release.

## Approve a staged release on Hex

Hex can stage the package and docs for a second approval. Then the job
succeeds with a warning, and its summary shows the approval link, expiry
and package and docs SHA-256. No runner waits for the approval.

1. Open the link, compare the package SHA-256 and approve the release on Hex.
2. Keep the release commit at the tip of `main`. Run the publish command
   with `-f dry_run=false` again and approve the `hex` deployment.

The second run does not upload. It checks that Hex serves the version, that
its checksum matches a fresh build of the tagged commit and the staged
package, that HexDocs serves the docs and that the tag still points to the
commit. It then publishes the GitHub release, marked as a prerelease for a
tag with a suffix. Later runs find the release and change nothing.

## Recover from a stopped run

The job records each upload in a draft GitHub release for the tag. A retry
never uploads while that draft exists, and the job never moves a tag.

- **Not yet approved:** approve on Hex, then run publish again.
- **Expired or rejected:** the job cannot see a rejection, so it reports the
  release as waiting until the expiry passes. Confirm on Hex that nothing is
  pending or public. Delete the draft release for the tag, then run publish
  again to upload once more.
- **Failed upload:** the draft records the exit status. Check Hex for a
  staged or public version first. Delete the draft only if Hex has neither.
- **Checksum, docs or tag mismatch:** the job stops before the GitHub
  release. Investigate before you change anything. Never replace a public
  version to make a checksum match.
