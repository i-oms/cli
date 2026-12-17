# Security policy

The toolbox manages firewalls, users, SSH keys, certificates and services, so
security reports are taken seriously.

## Supported versions

Only the newest release (the latest `vX.Y.Z` tag) gets security fixes. Run
`toolbox update` to move to it.

## Reporting a vulnerability

**Please do not open a public issue.** Report it privately through GitHub:
[Security → Report a vulnerability](https://github.com/i-oms/cli/security/advisories/new).

Include what you can:

- the tool and the command or key that triggers it;
- your system (macOS, Linux distribution or Windows + Git Bash) and
  `toolbox version`;
- the steps to reproduce, and what an attacker gains.

You can expect a first answer within a week. Once a fix is released, the
advisory is published and the reporter is credited unless they ask not to be.

## Scope

In scope: anything in this repository, such as command injection through
file names, config values or tool output; secrets written to disk or logs;
guards (lockout, typed-name confirmations) that can be bypassed; unsafe
file permissions.

Out of scope: weaknesses in the programs a tool drives (docker, nginx,
certbot, …) — report those upstream.
