# Security policy

The current `main` branch is maintained. This repository provides Compose configuration,
Nginx examples, and maintenance scripts using upstream container images.

## Reporting a vulnerability

Use the [private vulnerability form](https://github.com/alaub81/nginxproxy/security/advisories/new)
when the repository offers **Report a vulnerability**. If the form is unavailable,
[open an issue asking for a private contact channel](https://github.com/alaub81/nginxproxy/issues/new).
Share the report after a private channel has been established.

Include the affected component, commit, image tag or digest, impact, and steps to
reproduce the behavior in a test deployment. Remove credentials, private keys,
personal data, and private host names from any logs or configuration you share.
Keep vulnerability details out of public issues until disclosure is coordinated.

Report vulnerabilities confined to an upstream image or dependency to that project's
maintainers. Report issues here when this repository's configuration or scripts
introduce the problem or affect its mitigation.

The [development guide](docs/development.md#secret-scanning) describes the repository's
secret scanning. See [runtime permissions](docs/operations.md#runtime-permissions)
for deployment settings and trust boundaries.
