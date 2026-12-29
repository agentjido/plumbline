# Changelog

<!-- changelog -->

## [v1.0.0-rc.4](https://github.com/agentjido/plumbline/compare/v1.0.0-rc.3...v1.0.0-rc.4) (2026-12-29)

### Breaking changes

- Each check now enforces one rule. Remove goal declarations and the
  `required` option. In reports and plugins, replace `target` with `rule`.
  See the [RC3 migration guide](https://hexdocs.pm/plumbline/1.0.0-rc.4/overview.html#migrate-from-100-rc3).
- Move component links and owners to the `## Components` section of README.md.
  The inventory check no longer reads components.md or other sections.

### Features

- Define project plugins in `.plumbline.exs`. Split CI runs with `--from` and `--except`.
- Reuse local assessments during a climb and show test progress.
- Verify proposed code changes against a spec and the project standard.
- Select additional Credo rules and test isolation and reliability checks.
- Compare the standard with its base branch and inspect each Hex release stage.

### Fixes

- Use the previous release tag as the base for changelog comparisons.
- Invalidate saved evidence when root files, workflows or toolchain variables change.
- Check the active standard and coverage exclusions in ratchet comparisons.
- Verify the staged commit and package checksums before publication.
- Preserve UTF-8 output in the C and POSIX locales.

## [v1.0.0-rc.3](https://github.com/agentjido/plumbline/compare/v1.0.0-rc.2...v1.0.0-rc.3) (2026-12-25)




### Features:

* examples: skip a numbered lesson on platforms that cannot run it by Amp

### Bug Fixes:

* release: finish a staged Hex release on a later run without uploading again by Amp

* record decisions on stale reviews, review load-crashing mutants, and move checks under test/plumbline by Amp

* test: accept excluded parameterized variants with equal identities by Amp

* package_rules: leave module groups unknown at an umbrella root by Amp

* llm: read Harness 3 process Signals in the review runner by Amp

## [v1.0.0-rc.2](https://github.com/agentjido/plumbline/compare/v1.0.0-rc.1...v1.0.0-rc.2) (2026-12-24)




### Features:

* require --live for model calls and read saved reviews with climb --with-llm by mikehostetler

* simplify Plumbline climbs and grouped reviews across Elixir versions by mikehostetler

## [v1.0.0-rc.1](https://github.com/agentjido/plumbline/compare/v0.9.0...v1.0.0-rc.1) (2026-12-24)
### Breaking Changes:

* rewrite Plumbline around composable standards and pure assessment by mikehostetler



### Features:

* add compact assessment and climb output for coding agents by mikehostetler

* run opt-in Amp reviews with Unicode prompts over stdin by mikehostetler

* add opt-in LLM reviews, consumer evals and the Plumbline skill by mikehostetler

* ci: run only protected and independent checks on request by mikehostetler

### Bug Fixes:

* pin release candidates and mark GitHub prereleases by mikehostetler

* compare compiled API contracts across Elixir versions by mikehostetler

* scope Doctor and ExDoc checks to packaged modules by mikehostetler

* scope Doctor docs to public modules and exclude test support from coverage by mikehostetler

### Documentation:

* add a tested observer plugin example and offline consumer checks by mikehostetler

## [v0.9.0](https://github.com/agentjido/plumbline/compare/v0.7.0...v0.9.0) (2026-12-18)
### Breaking Changes:

* contracts: remove yaml_elixir and read survivor decisions as JSON

BREAKING CHANGE: Convert .survivors.yml files to .survivors.json. Use a single inline or block list of unquoted module aliases in Markdown headers. by mikehostetler



### Features:

* climb: rank surviving mutations and protect product boundaries (#8) by mikehostetler

* behavior: run Gherkin scenarios and show proof strength in the climb (#7) by mikehostetler

* show the separate ExCoveralls minimum in the maintainer interview by mikehostetler

* guide a maintainer interview from local quality evidence by mikehostetler

### Bug Fixes:

* fail CI on test failures and prioritize actionable climb repairs (#6) by mikehostetler

* discover Covenant proofs and accept retired-only archives by mikehostetler

* follow local Covenant proof paths and accept retired-only archives by mikehostetler

* preserve host coverage settings and ignore generated Dialyzer caches by mikehostetler

### Documentation:

* lead with the coding agent interview and quality ladder by mikehostetler

## [v0.7.0](https://github.com/agentjido/plumbline/compare/v0.6.0...v0.7.0) (2026-12-17)




### Features:

* contracts: verify ExUnit proofs and run native mutation challenges by mikehostetler

* plugins: require named scenarios in selected test suites by mikehostetler

* plugins: verify project suites and report linked proofs by mikehostetler

### Bug Fixes:

* evidence: reject blank test identities before counting passes by mikehostetler

## 0.6.0

First version for Hex. Plumbline requires Elixir 1.20 or later in the 1.x series.

- Use `mix plumbline.tune` to compare assessments against the same project standard.
- Protect public API tests, behavior cases and required checks with the version 2 lock.
- Check native obligations and Covenant proofs. Test whether a suite detects a known defect.
- Read the installation, comparison, contract and CI guides on HexDocs.

## 0.5.0

The [GitHub release](https://github.com/agentjido/plumbline/releases/tag/v0.5.0)
provided the first quality assessment, API checks and CI commands. It was
available from GitHub only.
