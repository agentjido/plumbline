---
title: Release Plumbline
status: current
last-reviewed: 2026-12-27
---

# Release Plumbline

Start the [release workflow](../../.github/workflows/release.yml) manually
on `main`. A push or merge does not publish a release. The default run
checks the package and previews the version and changelog.

## Check the state first

Before you publish, approve or recover a release, read its status. Replace
`vX.Y.Z` with the version. Run it locally with read access, or start the
[status workflow](../../.github/workflows/release-status.yml). Neither
needs the `hex` approval or `HEX_API_KEY`.

```sh
TAG_NAME=vX.Y.Z GITHUB_REPOSITORY=agentjido/plumbline bash .github/scripts/hex-release.sh status
gh workflow run release-status.yml --ref main -f tag_name=vX.Y.Z
```

It reports the release PR and push CI, the tag, `main` against the
release commit, the upload record, Hex, the staged and public checksums,
HexDocs and the GitHub release. It ends with one next step from this
runbook and who can take it. Add `--json` for a JSON report. It exits
non-zero only when it cannot read a stage, and names that stage.
A local run sees a draft release only with push access to the repository.

The status command uses `jq` to read the UTC expiry on macOS and Linux.
If it cannot read the expiry, check the upload record on Hex. Keep the
draft until you confirm the release state.

Before approval or publication, check that the release PR merged, its
push CI passed, and `main` still points to its merge commit. If the tag
exists, it must point to that commit. A staged draft must also target
that commit. Check that each package checksum has 64 hexadecimal digits.
If the staged or public checksum is missing or invalid, keep the draft
and check the upload on Hex.

After publication, `main` can advance. The report still checks the tag,
package and HexDocs before it reports that the release is complete.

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

- **Awaiting approval** — Run status again. If `main` moved or push CI
  failed, keep the draft and investigate before approval. Otherwise,
  follow the approval instructions above.
- **Expired or rejected:** the job cannot see a rejection, so it reports the
  release as waiting until the expiry passes. Confirm on Hex that nothing is
  pending or public. Delete the draft release for the tag, then run publish
  again to upload once more.
- **Failed upload:** the draft records the exit status. Check Hex for a
  staged or public version first. Delete the draft only if Hex has neither.
- **Checksum, docs or tag mismatch:** the job stops before the GitHub
  release. Investigate before you change anything. Never replace a public
  version to make a checksum match.
- **`main` moved after Hex approval:** the job checks that the release
  commit is the tip of `main`, so no run can finish the release. Do not
  run publish again. Check that the tag points to the release commit and
  that `mix hex.build` of the tagged source gives the public Hex checksum.
  Then publish the GitHub release by hand. If a draft exists, update it
  with `tag_name` set to the tag, `draft` false and `prerelease` true for
  a tag with a suffix, so exactly one release remains. v1.0.0-rc.3 was
  finished this way.
