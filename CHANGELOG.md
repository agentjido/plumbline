# Changelog

<!-- changelog -->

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
