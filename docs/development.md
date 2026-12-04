# Development and checks

Run these commands from the repository root:

```bash
./tests/linter-check.sh
./tests/test-check.sh
```

The [checks guide](../tests/README.md) lists the required tools and test coverage.
These are also the entry points for the [repository checks workflow](../.github/workflows/ci-lint.yml).
Lint and Gitleaks run for every pull request. The change planner selects the
behavior checks for changes that can affect the stack. The `CI required` job
requires lint and Gitleaks to pass and verifies the planned behavior test result.

Use fixture data for tests. Keep generated configuration, host certificates,
and credentials in the ignored deployment paths. See the [Compose and runtime
settings](configuration.md#compose-selection) for layout details.

## Secret scanning

`Repository checks` calls the [security workflow](../.github/workflows/security.yml)
to scan changed commits on pushes and pull requests, including documentation-only
changes. Weekly and manual runs scan all fetched branches and tags, including
merge-commit changes. The workflow pins Gitleaks and checks the release archive
before running a full scan.

To reproduce the history scan with the workflow's pinned Gitleaks version, use
a checkout with complete history and fetch all branches and tags first. Then run:

```bash
gitleaks git --redact=100 --no-banner --config .gitleaks.toml \
  --log-opts='--all --full-history --diff-merges=first-parent' .
```

The [Gitleaks configuration](../.gitleaks.toml) uses the default detection rules.
The exception matches the public RFC 6455 example key in the GoAccess fixture.

## Dependency updates

[Renovate](../renovate.json) prepares regular updates for the Compose images,
GitHub Actions, Python lint tools, and the ShellCheck, Actionlint, and Gitleaks CLI
archives. The CLI rules track release tags together with archive checksums.
Renovate proposes image digest pins so changes to floating tags can be reviewed
in a PR. The pins take effect only when those PRs are merged.

Regular PRs may be opened on Mondays before 06:00 Europe/Berlin after a three-day
release age. At most three Renovate PRs can be open at once. Review updates in the
Dependency Dashboard and use the repository checks before merging any update.

[Dependabot](../.github/dependabot.yml) is configured for security updates only.
For it to open security PRs, enable the dependency graph, Dependabot alerts, and
Dependabot security updates in GitHub's repository settings. Coverage depends on
the advisories GitHub can match to the repository's manifests.

## MediaWiki cache checks

A compact Bash script to verify end‑to‑end image delivery and HTML/CDN caching for the NGINX / MediaWiki stack
(NGINX reverse proxy + IMGProxy + MediaWiki). It prints focused headers and clear **OK/WARN/FAIL** results for each step.

- Image cache warmup (**MISS → HIT**) with `X-Cache` validation
- Content negotiation via `Accept:` (**AVIF**, **WebP**, PNG fallback)
- Logged‑in/cache‑bypass checks (cookies, `?nocache=1`, `action=edit`, POST)
- Validator passthrough (**ETag**, **Last‑Modified**) and optional fallback detection
- Optional direct tests against **IMGProxy** (including **304 revalidation**)

Edit the script's configuration block for the deployment you want to test.

- `HOST`, `IMG` – target host and an existing image path
- `BASE_URL`, `PAGE_CACHEABLE`, `PAGE_START` – pages used for HTML/CDN checks
- `NEGATE_QS_FOR_NEG` – use image URL without query for negotiation tests (default: `1`)
- `EXPECT_FALLBACK` – set `1` only when you intentionally stop IMGProxy to verify fallback
- `IMGPROXY_LOCAL`, `MW_BACKEND_IMAGEURL` – enable optional direct IMGProxy checks

> Requirements: `bash`, `curl`

```bash
chmod +x ./nginx_imgproxy_testing.sh
./nginx_imgproxy_testing.sh
```

The script prints the relevant response headers and summarizes results at the end.
A non‑zero exit code indicates at least one **FAIL**.
