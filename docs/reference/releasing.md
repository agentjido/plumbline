---
title: Release Plumbline
status: current
last-reviewed: 2026-12-18
---

# Release Plumbline

The [release workflow](../../.github/workflows/release.yml) calls
[Jido Release](https://github.com/agentjido/github-actions/blob/fa16d77ff51210b52c1c283e96875eb9d5ca668c/.github/workflows/jido-release.yml).
Start it on `main` after [CI](../../.github/workflows/ci.yml) passes.
A push to `main` does not publish a release.

## Publish 0.6.0 once

The [0.5.0 release](https://github.com/agentjido/plumbline/releases/tag/v0.5.0)
was available only on GitHub. The [Mix project](../../mix.exs) already specifies
0.6.0. Use the approved, clean commit on `main` for this first Hex release.
Do not run the version bump for this release.

1. Use Elixir 1.20.5 and OTP 29. Check the package and docs.

   ```sh
   git status --short
   mix deps.get --check-locked
   mix test
   mix plumbline.ci
   mix hex.audit
   mix plumbline.package_rules
   mix docs --warnings-as-errors
   mix hex.publish --dry-run --yes
   ```

2. With approval, sign in as the intended [Hex owner](https://hex.pm/docs/publish)
   in your terminal. Publish from the same commit.

   ```sh
   mix hex.user auth
   mix hex.publish
   ```

3. Approve the release on Hex if requested. Verify the package and HexDocs.
   Create the GitHub release and tag at the published commit.

   ```sh
   gh release create v0.6.0 --target "$(git rev-parse HEAD)" --generate-notes
   ```

4. Create a [Hex key](https://hex.pm/docs/keys) with `publish:plumbline`
   and `api:read`. Enter it at the GitHub CLI prompt to set the repository
   secret. Keep the value out of chat, files and shell history.

   ```sh
   gh secret set HEX_API_KEY -R agentjido/plumbline
   ```

## Publish later versions

Use Conventional Commits. [GitOps](../../config/config.exs) updates the
version, installation examples and changelog. Preview the release first.

```sh
gh workflow run release.yml --ref main
```

Review the proposed version and notes. With approval, run the following
command. It authorizes the release commit, tag, Hex publication and GitHub
release. The workflow needs permission to push to `main` and create tags.

```sh
gh workflow run release.yml --ref main -f dry_run=false
```

To request a specific version, pass the same bare version to both runs.
Check the preview before you start the second run.

```sh
gh workflow run release.yml --ref main -f operation=prepare -f version_override=0.9.0 -f dry_run=true
gh workflow run release.yml --ref main -f operation=prepare -f version_override=0.9.0 -f dry_run=false
```

Check both the prepare and publish runs. If Hex stages the release, approve
it on Hex. If the GitHub release is missing after publication, create it
from the existing tag with `gh release create TAG --verify-tag --generate-notes`.
Only retry publication if Hex has no public or pending release for the tag.

```sh
gh workflow run release.yml --ref main -f operation=publish -f tag_name=TAG -f dry_run=false
```
