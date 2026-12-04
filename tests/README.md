# Repository checks

Run the same entry points that GitHub Actions uses.

```bash
./tests/linter-check.sh
./tests/test-check.sh
```

For linting, install Git, Python 3.9 or newer, and the ShellCheck and Actionlint versions in
[lint-tools.env](lint-tools.env). Install the Python tools in a virtual environment and activate it before running lint.

```bash
python3 -m venv /tmp/nginxproxy-lint
source /tmp/nginxproxy-lint/bin/activate
python -m pip install -r tests/requirements-lint.txt
```

The behavior check needs OpenSSL, Docker Engine with Docker Compose v2 or newer, and access to a local Docker daemon.
It validates Compose from copies of the example environment files and runs the stack's Nginx and GoAccess images.
It also checks the health-based dependency graph and the labels loaded by the optional Compose overlay.
Docker pulls missing images. The containers share an isolated loopback interface and publish no ports. The check uses
disposable TLS certificates, a sample ACME token, a synthetic access log, and local mock backends for MediaWiki and imgproxy.

It checks Nginx startup, ACME responses, HTTP redirects, reverse proxying, and ResourceLoader cache headers. Image checks
cover cache hits and separation by host, format, and version, `Accept` with `q=0`, origin fallback, and cache lifetimes for
versioned and unversioned responses. The GoAccess check verifies Basic Auth on the generated dashboard and `/ws`, including
a successful upgrade with live data and rejection of missing or incorrect credentials. The ACME URL also works over HTTPS
without credentials.

CI always runs lint and Gitleaks. It skips the behavior check only when the diff contains Markdown and license changes
exclusively. An empty or unavailable diff runs all checks. The `CI required` job requires lint, Gitleaks, and the planned
behavior test result.
