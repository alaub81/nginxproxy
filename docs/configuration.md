# Configuration reference

Run Compose from the checkout. The [Quickstart](../README.md#quickstart) shows
how to prepare the files for a fresh installation. Edit the local files for your
deployment and use the examples as a reference during upgrades.

## Compose selection

| Variable | Example | Purpose |
|---|---|---|
| `COMPOSE_FILE` | `compose.yml` | Active Compose file list. |
| `PROJECT_NAME` | `nginxproxy` | Suffix for the Linux bridge interface `app-${PROJECT_NAME}`. Use at most 11 characters. |
| `COMPOSE_PROJECT_NAME` | `nginxproxy` | Optional Compose project identity for containers and named volumes. Compose normally derives it from the checkout name. The `-p` flag can also set it. |
| `TZ` | `Europe/Berlin` | Default timezone for container logs and scheduled tasks. |

For host-specific mounts or labels, copy
[`compose.local.yml.example`](../compose.local.yml.example) to `compose.local.yml`,
or merge its settings into your existing local file. Set
`COMPOSE_FILE=compose.yml:compose.local.yml` in `.env` to apply the local file last.
If you pass explicit `-f` arguments, include both files.

The local template selects all services for an existing Autoheal instance that
monitors `autoheal=true` and an existing Watchtower instance that uses label
selection. Select individual services by editing their labels in the local copy.

### Image tags

The six image tag variables in [`.env.example`](../.env.example) are commented
out. Uncomment and edit a variable in your local `.env` to choose a tag for
that service. When the variable is unset or empty, Compose uses the default
from `compose.yml`. Renovate maintains these defaults, including their digests.

An override replaces the entire tag and digest suffix. To pin an override,
use a value of the form `tag@sha256:<digest>`. Re-comment or remove the
variable to pick up Compose updates again. Check the effective references with
`docker compose config --images`.

## Nginx and Certbot

- Nginx loads the active `*.conf` files under `data/nginx/conf.d/`. Copy the
  corresponding `*.example` files before editing them. The
  [shared configuration](../data/nginx/conf.d/global.conf.example) defines the
  upstream addresses and cache policies.
- Keep HTTP-01 challenges reachable through the shared
  [Certbot include](../data/nginx/conf.d/includes/certbot.conf.example). Put HTTPS
  redirects in `location /` so the challenge location can return tokens on port 80.
- In `domains.list`, the first domain on a line names the certificate. Certbot
  stores its configuration and certificates beneath `data/letsencrypt/conf`.
- `issue-from-list.sh` uses `CERTBOT_EMAIL` for account registration. It defaults
  to `CERTBOT_STAGING=true` and `CERTBOT_DRY_RUN=true`. Set both to `false` for
  a real issuance after a successful dry run.

### Content Security Policy

The [CSP template](../data/nginx/conf.d/includes/csp.conf.example) is copied to
`data/nginx/conf.d/includes/csp.conf` by the Quickstart. The application vhost
includes the local file. Its default policy is enforced. Add any trusted origins
required by your application to the local policy.

To try a policy without blocking resources, comment out the enforcing header
and uncomment the report-only header. Inspect violations in the browser
developer console. The policy also points browsers to `/csp-report`. The example
vhost returns HTTP 204 and records request metadata in
`/var/log/nginx/csp_reports.log`. Use a dedicated collector if you need the
report bodies.

After editing the policy, run `docker compose exec -T nginx nginx -t` and reload
with `docker compose exec -T nginx nginx -s reload`.

## GoAccess and GeoIPUpdate

| Variable | Example | Purpose |
|---|---|---|
| `GOACCESS_PORT` | `127.0.0.1:7890` | Host binding of the WebSocket server. Use the loopback binding from `.env.example` when Nginx is the public endpoint. |
| `GA_SSL_CERT` | `/etc/letsencrypt/live/stats.example.com/fullchain.pem` | Certificate chain for the GoAccess WebSocket server. |
| `GA_SSL_KEY` | `/etc/letsencrypt/live/stats.example.com/privkey.pem` | Private key for that certificate. |
| `GA_WS_URL` | `wss://stats.example.com:443/ws` | WebSocket URL advertised by the generated dashboard. |
| `GA_ORIGIN` | `https://stats.example.com` | Allowed origin for WebSocket requests. Match the dashboard's public origin. |

If Nginx terminates TLS for GoAccess, use empty `GA_SSL_CERT` and `GA_SSL_KEY`
values and set `proxy_pass http://goaccess_backend` in the `/ws` location.
Keep the WebSocket upgrade headers and the loopback host binding.

The [GoAccess example](../data/goaccess/goaccess.conf.example) parses
`/var/log/nginx/access_all.log` using the `goaccess_logging` format defined in the
[shared Nginx example](../data/nginx/conf.d/global.conf.example). Add this directive
to each application vhost that should contribute to the dashboard:

```nginx
access_log /var/log/nginx/access_all.log goaccess_logging;
```

In [`geoipupdate.env.example`](../geoipupdate.env.example), set
`GEOIPUPDATE_ACCOUNT_ID` and `GEOIPUPDATE_LICENSE_KEY` in your local
`geoipupdate.env`. Keep the City, ASN, and Country editions in
`GEOIPUPDATE_EDITION_IDS` for the supplied GoAccess configuration and healthcheck.
`GEOIPUPDATE_DB_DIR=/usr/share/GeoIP` matches the shared volume.
`GEOIPUPDATE_FREQUENCY` is the update interval in hours.

### Referrer filters

Use [`goaccess-referrer-ignore.sh`](../goaccess-referrer-ignore.sh) with Bash,
`curl`, and GNU awk to manage a marked block of rules from the Matomo referrer
spam list. Run the following against an existing local GoAccess configuration:

```bash
./goaccess-referrer-ignore.sh --dry-run --no-backup
./goaccess-referrer-ignore.sh
docker compose up -d --force-recreate goaccess
```

The first command previews the changes. The update creates a timestamped backup
by default and replaces the file. Recreating GoAccess picks up the new file at
the bind mount. Use `--delete` to remove the generated block or `--url` to select
another trusted source.

## imgproxy

| Variable | Example or Compose default | Purpose |
|---|---|---|
| `IMGPROXY_BIND` | `127.0.0.1:8989` | Listener for requests from Nginx. Match the upstream address in `global.conf`. |
| `IMGPROXY_ALLOWED_SOURCES` | `http://127.0.0.1:8080` | Comma-separated source URL prefixes. Match the origin URLs in the vhost. Set this in `.env`. |
| `IMGPROXY_ENFORCE_WEBP` | `false` | Force WebP output independently of the client's preferences. |
| `IMGPROXY_PREFER_WEBP` | `false` in `.env.example` | Prefer WebP when supported. The Compose fallback is `true`. |
| `IMGPROXY_QUALITY`, `IMGPROXY_WEBP_QUALITY` | `75` | Output quality for general formats and WebP. |
| `IMGPROXY_STRIP_METADATA` | `true` | Remove source metadata from converted images. |
| `IMGPROXY_MAX_SRC_RESOLUTION` | `50` | Maximum input resolution in megapixels. `0` disables the limit. |
| `IMGPROXY_DOWNLOAD_TIMEOUT`, `IMGPROXY_READ_REQUEST_TIMEOUT` | `5`, `10` | Source download and request read timeouts in seconds. |
| `IMGPROXY_LOG_LEVEL` | `info` | Container log verbosity. |
| `IMGPROXY_USE_ETAG`, `IMGPROXY_USE_LAST_MODIFIED` | `true` | Enable upstream cache validators. |
| `IMGPROXY_ETAG_BUSTER` | `1` | Value used to invalidate imgproxy ETags when needed. |

Compose enables `IMGPROXY_ALLOW_LOOPBACK_SOURCE_ADDRESSES` for the example
MediaWiki origin. Set it in a local Compose environment override if you need to
change that behavior. Keep the listener on loopback and restrict the allowed
sources to the backends that supply your images.
