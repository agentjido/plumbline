# Security Policy

## Supported Versions

Plumbline is in its 1.0 release-candidate series. New features and fixes,
including security fixes, ship as the next 1.0 release candidate. The 0.9 line
receives no further releases; upgrade with the
[0.9 migration guide](https://hexdocs.pm/plumbline/1.0.0-rc.3/overview.html#migrate-from-the-0-9-project-api).
Published security advisories identify the affected versions and the version
that contains the fix.

See the list of
[published security advisories](https://github.com/agentjido/plumbline/security/advisories).

## Report a Vulnerability

Report a suspected vulnerability in Plumbline or its release process with
[GitHub private vulnerability reporting](https://github.com/agentjido/plumbline/security/advisories/new).

Do not report a vulnerability in a public issue, discussion, or pull request.

Include this information when possible:

- A clear description of the vulnerability
- The affected versions or commit
- Reproduction steps or a proof of concept
- The affected files, functions, or Mix tasks
- The possible confidentiality, integrity, or availability impact
- Known workarounds or a proposed fix
- Whether you shared the information with another party
- Whether you want public credit

Do not include real API keys, access tokens, private source code, model
replies with private data, or user data.

## What to Expect

We aim to acknowledge a report within two business days. We will assess its
scope and severity, keep the reporter informed of important changes, and
develop and test a fix in private.

We use coordinated vulnerability disclosure. We will agree on a public
disclosure date with the reporter and other coordinators. The date can depend
on severity, active exploitation, fix complexity, and downstream risk.

For vulnerabilities in the Hex package, we can coordinate CVE assignment and
publication with the Erlang Ecosystem Foundation CVE Numbering Authority.

We will give public credit when the reporter requests it.

## Research Guidelines

Make a good-faith effort to:

- Avoid privacy violations
- Avoid service disruption or data destruction
- Access only the data that is necessary to demonstrate the vulnerability
- Keep vulnerability details private during the coordinated disclosure

We will not start legal action for good-faith security research that follows
this policy.

This project does not operate a bug bounty program or promise payment for
reports.
