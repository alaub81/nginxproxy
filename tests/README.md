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
It validates Compose from copies of the example environment files and uses the stack's Nginx image for the smoke test.
Docker pulls the image if it is missing. The test container has no external network or published ports and uses disposable
TLS certificates, a sample ACME token, and local mock backends. It checks Nginx startup, ACME responses, an HTTP redirect,
reverse proxying, and ResourceLoader cache headers. Image checks cover cache hits and separation by host, format, and
version, `Accept` with `q=0`, origin fallback, and cache lifetimes for versioned and unversioned responses.

CI always runs lint. It skips the behavior check only when the diff contains Markdown and license changes exclusively.
An empty or unavailable diff runs all checks. The `CI required` job reports the result of the planned checks.
