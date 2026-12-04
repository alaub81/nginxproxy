# Nginx Reverse‑Proxy Stack (Nginx + Certbot + imgproxy + GoAccess)

A production‑ready Docker Compose stack that fronts your web apps (e.g., MediaWiki)
with **Nginx**, handles **TLS automation with Certbot**, serves **next‑gen images via imgproxy**
(AVIF/WebP negotiation with caching & failover), and provides **real‑time traffic analytics with GoAccess**
(WebSocket proxied, behind Basic Auth). It also includes sane **log rotation** and **proxy cache** settings.

> The stack is designed to run on a single host with Docker, expose multiple virtual hosts,
> and keep configuration tidy via reusable “includes”.

---

## Features

- **TLS automation (Let’s Encrypt / Certbot)**
  - Webroot HTTP‑01 challenge via a dedicated `/.well-known/acme-challenge/` location.
  - One‑shot issuance script from a `domains.list` file (one certificate per line).
  - Safe renewals (no need to stop Nginx) and dry‑run support.
  - Ready for OCSP stapling (subject to CA certificate OCSP URL availability).

- **Hardened reverse proxy**
  - HTTP/2, SNI, and strict security headers (HSTS, X‑Content‑Type‑Options, etc.).
  - Clean separation via `includes/` for security headers, caching, certbot, and upstream maps.
  - ENV‑driven backend mapping so TEST/PROD switches are minimal.

- **Smart image delivery with imgproxy**
  - Content negotiation: AVIF → WebP → PNG/JPEG fallback based on `Accept`.
  - Long‑lived, immutable caching with variant‑aware cache keys.
  - **Failover:** if imgproxy is unavailable, Nginx falls back to origin thumbnails.
  - SVG passthrough (no accidental raster conversion).

- **Real‑time analytics with GoAccess**
  - Uses a single **virtual‑host aware** access log (per‑vhost analytics).
  - Real‑time HTML dashboard via WebSockets proxied at `/ws`.
  - **Basic Auth** protects the dashboard and WebSocket endpoint. GoAccess also validates the WebSocket origin.
  - Custom **bot list** and referrer filters to keep “Unique Visitors” sane.
  - Persistent DB so historical stats survive container restarts.

- **Logging & rotation**
  - Unified `access_all.log` + error logs per vhost (optional).
  - **logrotate sidecar** with `copytruncate` for zero‑downtime rotation.
  - Size/time‑based retention with compression.

---

## Prerequisites

- Docker Engine on Linux with Docker Compose v2. Nginx and imgproxy use host networking.
- A free port 80 for the HTTP quickstart. For public HTTPS, free ports 80 and 443 and DNS records for your domains
  pointing to this host. Publish AAAA records only when the server is reachable over IPv6.
- A backend for the HTTPS application example. The example uses MediaWiki on `127.0.0.1:8080`.

## Quickstart

### 1. Start the HTTP service

Clone the repository into a writable directory and run the initialization commands from the checkout.
These copy commands are for a fresh installation. On an existing installation, keep your local configuration and
`data/letsencrypt/`.

```bash
git clone https://github.com/alaub81/nginxproxy.git
cd nginxproxy

cp .env.example .env
cp geoipupdate.env.example geoipupdate.env
cp domains.list.example domains.list

for example in data/nginx/conf.d/{default_vhost,global}.conf.example data/nginx/conf.d/includes/*.conf.example; do
    cp "$example" "${example%.example}"
done
mkdir -p data/letsencrypt/{conf,webroot,lib,logs}

docker compose config --quiet
docker compose up -d nginx certbot
docker compose exec -T nginx nginx -t
docker compose exec -T nginx curl --fail --silent --show-error http://127.0.0.1/
```

The last command prints `nginxproxy is ready`. Only Nginx and Certbot start. The copied
`geoipupdate.env` supplies the file Compose expects. MaxMind credentials are only needed if you enable GoAccess.

### 2. Issue certificates for your domains

Edit `domains.list` to replace the example domains with names you control. The first name on each line is the
certificate name under `data/letsencrypt/conf/live/`. The initial HTTP vhost serves the ACME webroot for all of
these names before any HTTPS vhost is enabled.

Set a real registration email. Run a dry run first, then issue the real certificate when the test succeeds.

```bash
export CERTBOT_EMAIL=admin@example.com
./issue-from-list.sh
CERTBOT_STAGING=false CERTBOT_DRY_RUN=false ./issue-from-list.sh
```

The first invocation tests against Let's Encrypt staging. The second saves the certificate and key. Keep HTTP port 80
reachable for automatic renewal. The Certbot container checks for renewals daily, and Nginx reloads its certificates
periodically. You can also reload Nginx after a successful renewal.

### 3. Enable the HTTPS application vhost

Copy the MediaWiki example and edit the copy. Replace `example.com`, `www.example.com` and the certificate directory
with the names used in step 2. The apex and `www` names in the example share one certificate. If MediaWiki runs on a
different address, update the `website_prod` upstream in `data/nginx/conf.d/global.conf`, the image source in the
vhost and `IMGPROXY_ALLOWED_SOURCES` in `.env`.

```bash
cp data/nginx/conf.d/www.example.com.conf.example data/nginx/conf.d/www.example.com.conf
# Edit the copied vhost before starting imgproxy and reloading Nginx.
docker compose up -d imgproxy
docker compose exec -T nginx nginx -t
docker compose exec -T nginx nginx -s reload
```

With the application running, open `https://www.example.com/wiki/Main_Page` using your real host name.
The page should load over HTTPS. An HTTP request to the same host should redirect to HTTPS, and Certbot's
HTTP-01 challenge path remains available on port 80.

### Optional GoAccess and log rotation

For live analytics, add your stats host to `domains.list` and issue its certificate as in step 2. Fill in the
MaxMind credentials in `geoipupdate.env` and set `GA_SSL_CERT`, `GA_SSL_KEY`, `GA_ORIGIN` and `GA_WS_URL` in
`.env` for that host. Copy the following examples, then edit the stats vhost to match the host and certificate.
[Create its Basic Auth password file](#generate-basic-auth-password-file-htpasswd) before activating it.

```bash
cp data/goaccess/goaccess.conf.example data/goaccess/goaccess.conf
cp data/goaccess/browsers.list.example data/goaccess/browsers.list
cp data/nginx/conf.d/stats.example.com.conf.example data/nginx/conf.d/stats.example.com.conf
# After editing the vhost and creating .htpasswd:
docker compose exec -T nginx nginx -t
docker compose up -d goaccess
docker compose exec -T nginx nginx -s reload
```

Open your stats host over HTTPS, sign in, and verify that the report shows its live connection. GoAccess starts after
GeoIPUpdate has downloaded its databases.

If you want log rotation, activate it separately:

```bash
cp data/logrotate/nginx-access.example data/logrotate/nginx-access
docker compose up -d logrotate
```

### Local settings and migration

For host-specific mounts or labels, copy [`compose.local.yml.example`](compose.local.yml.example) to `compose.local.yml`
or add the entries to your existing local file. Set the following in `.env` to load it after the shared stack:

```dotenv
COMPOSE_FILE=compose.yml:compose.local.yml
```

When updating an existing checkout, keep your current `.env`, project name, and named volumes. Change explicit
`-f docker-compose.yml` arguments to `-f compose.yml` and include `-f compose.local.yml` if needed. Move any existing
`docker-compose.override.yml` settings into `compose.local.yml` before activating it, including custom TLS bind mounts.
Run `docker compose config --quiet` before applying the migration.

The local example opts every service into existing Autoheal and Watchtower instances that use label selection.
Remove individual labels from your local copy if a service should be excluded.

### Health and startup order

| Service | Health check | Waits for |
|---|---|---|
| Nginx | Local HTTP listener | Starts independently |
| imgproxy | Built-in `/health` probe | Starts independently |
| Certbot | Daily renewal loop heartbeat | Healthy Nginx for HTTP-01 |
| GeoIPUpdate | Nonempty City, ASN, and Country databases | Starts independently |
| GoAccess | Generated report and listening WebSocket port | Healthy Nginx and GeoIPUpdate |
| Logrotate | Running cron daemon and valid rotation rule | Starts independently and can rotate existing logs |

GoAccess also needs its configured TLS files and a vhost writing the access log. Issue the stats certificate before
starting GoAccess when using its TLS mode. Review Certbot's logs for renewal results, as its health check tracks the
background loop.

---

## Development and checks

Run `./tests/linter-check.sh` and `./tests/test-check.sh` from the checkout.
The [repository checks guide](tests/README.md) lists the tools and explains the Compose and Nginx checks.

## Folder layout (typical)

```txt
.
├─ compose.yml
├─ compose.local.yml.example
├─ .env
├─ geoipupdate.env
├─ data/
│  ├─ nginx/
│  │  └─ conf.d/
│  │     ├─ global.conf
│  │     ├─ <vhosts>.conf
│  │     └─ includes/
│  │        ├─ security.conf
│  │        ├─ certbot.conf
│  │        ├─ cache.conf
│  │        └─ upstreams.map.conf
│  ├─ letsencrypt/
│  │  ├─ conf/            # certs (mounted read-only into nginx)
│  │  └─ webroot/         # HTTP-01 challenge files
│  └─ goaccess/
│     ├─ goaccess.conf
│     └─ browsers.list
├─ issue-from-list.sh
├─ domains.list
├─ nginx_imgproxy_testing.sh
└─ goaccess-referrer-ignore.sh

```

---

## Configuration highlights

### 1) Certbot challenge (works for issuance **and** renewals)

Include `certbot.conf` in each port 80 vhost that serves an HTTP-01 challenge. Put the HTTPS redirect inside
`location /` so the challenge location can serve the token directly. A server-level `return` runs before location selection.

```nginx
# includes/certbot.conf
location ^~ /.well-known/acme-challenge/ {
    root /srv/certbot/www;
    default_type "text/plain";
    add_header Cache-Control "no-store";
    try_files $uri =404;
    auth_basic off;
    allow all;
}
```

### 2) Image negotiation and caching

The [global Nginx example](data/nginx/conf.d/global.conf.example) and
[MediaWiki vhost example](data/nginx/conf.d/www.example.com.conf.example) configure image delivery through imgproxy.
The cache key includes the public host, full request URI and selected format. Imgproxy fetches the source by path.

AVIF and WebP are preferred when explicitly accepted. PNG is the compatibility fallback. An explicit `q=0` excludes
that format. If imgproxy cannot produce an accepted format, Nginx tries the original image and returns HTTP 406 if the
client also excludes the original format. Image responses vary by `Accept`.

Use `?v=<content-hash>` with 8 to 64 hexadecimal characters for images whose URL changes whenever the bytes change.
Versioned images served by imgproxy and versioned SVGs use `max-age=2592000, immutable` (30 days). Unversioned images
and responses served by the origin fallback use `max-age=3600` (one hour).

### 3) Stats vhost (GoAccess) with Basic Auth & WebSocket proxy

The [stats vhost example](data/nginx/conf.d/stats.example.com.conf.example) uses the same Basic Auth credentials for
the HTML dashboard and WebSocket at `/ws`. [Generate the `.htpasswd` file](#generate-basic-auth-password-file-htpasswd)
before opening the dashboard. Set `GA_WS_URL` to the WebSocket URL on the dashboard's HTTPS host and `GA_ORIGIN` to
the dashboard's public HTTPS origin. The Certbot challenge location is available without credentials.

### 4) Access log with virtual host + UA

```nginx
# http {} block
log_format vcombined '$host $remote_addr - $remote_user '
                     '[$time_local] "$request" $status $body_bytes_sent '
                     '"$http_referer" "$http_user_agent"';
access_log /var/log/nginx/access_all.log vcombined;
```

---

## Environment Configuration (`.env`) — Reference

This chapter documents every variable in `nginxproxy/.env.example` and when/how to change it. Copy the file to `.env` and adjust the values for your setup.

---

### Project basics

| Variable | Example | Purpose | Notes |
|---|---|---|---|
| `PROJECT_NAME` | `nginxproxy` | Docker Compose project name | Used as container/network prefix. Keep it short and stable. |

---

### GoAccess (real-time analytics)

| Variable | Example | Purpose | Notes |
|---|---|---|---|
| `GOACCESS_PORT` | `127.0.0.1:7890` | Bind address for GoAccess WebSocket server | Keep it on `127.0.0.1` and proxy it via NGINX; don’t expose publicly. |
| `GA_SSL_KEY` | `/etc/letsencrypt/live/stats.example.com/privkey.pem` | TLS key used by GoAccess itself | Use certs that match your stats domain. |
| `GA_SSL_CERT` | `/etc/letsencrypt/live/stats.example.com/fullchain.pem` | TLS full chain for GoAccess | Same certificate pair as your stats vhost. |
| `GA_WS_URL` | `wss://stats.example.com/ws` | External WS URL GoAccess advertises to the HTML page | Must be `wss://…` when served behind HTTPS. |
| `GA_ORIGIN` | `https://stats.example.com` | Allowed browser origin for WebSocket connections | Must match the public URL serving the dashboard. |

**Tips**

- To terminate TLS at Nginx, clear `GA_SSL_KEY` and `GA_SSL_CERT` and use `proxy_pass http://goaccess_backend` in the
  `/ws` location. Keep `GOACCESS_PORT` bound to `127.0.0.1`.
- Ensure your NGINX vhost forwards `Upgrade` and `Connection` headers for WebSocket.

---

### imgproxy (on-the-fly image optimization)

| Variable | Example | Purpose | Notes |
|---|---|---|---|
| `IMGPROXY_BIND` | `127.0.0.1:8989` | Bind address for imgproxy | Keep it on loopback; vhost proxies requests. |
| `IMGPROXY_ALLOWED_SOURCES` | `http://127.0.0.1:8080` | Comma-separated list of allowed source origins | Add all backends that serve your original images (MediaWiki, test env, etc.). |
| `IMGPROXY_ALLOW_LOOPBACK_SOURCE_ADDRESSES` | `true` | Allow `127.0.0.1`/`localhost` as image sources | Useful in container-to-container setups. |
| `IMGPROXY_ENFORCE_WEBP` | `false` | Force WebP output for all clients | Usually keep `false` and negotiate by `Accept`. |
| `IMGPROXY_PREFER_WEBP` | `false` | Prefer WebP when client supports it | You can negotiate in NGINX; leaving `false` is fine. |
| `IMGPROXY_QUALITY` | `75` | Default quality for non-WebP formats | 70–80 is a good balance. |
| `IMGPROXY_WEBP_QUALITY` | `75` | Quality for WebP output | Can often be a bit lower for similar visual quality. |
| `IMGPROXY_STRIP_METADATA` | `true` | Remove EXIF/ICC/etc. | Saves bytes and avoids leaking camera/location data. |
| `IMGPROXY_MAX_SRC_RESOLUTION` | `50` | Max source megapixels (width × height ÷ 1e6) | Protects against huge inputs; set `0` to disable. |
| `IMGPROXY_DOWNLOAD_TIMEOUT` | `5` | Max seconds to fetch source image | Tune if backends are slow. |
| `IMGPROXY_READ_REQUEST_TIMEOUT` | `5` | Max seconds to read request | Safety limit for slow clients. |

**Security recommendations**

- Keep imgproxy bound to `127.0.0.1` and only reachable via NGINX.

---

### Timezone

| Variable | Example | Purpose |
|---|---|---|
| `TZ` | `Europe/Berlin` | Container timezone for logs and time-based tasks. |

---

## goaccess

### `goaccess-referrer-ignore.sh`

## generate Basic Auth Password file (.htpasswd)

Use the Apache HTTP Server image to create the password file. Replace `stats` with your username when running these
commands. The command prompts for a password.

```bash
# First time only: create .htpasswd for the first user.
docker run --rm -it \
  --mount "type=bind,source=$PWD/data/nginx/conf.d,target=/work" \
  httpd:2-alpine \
  htpasswd -c /work/.htpasswd stats

# Add or update a user in an existing file.
docker run --rm -it \
  --mount "type=bind,source=$PWD/data/nginx/conf.d,target=/work" \
  httpd:2-alpine \
  htpasswd /work/.htpasswd stats
```

## Issue and renew certificates

For an additional domain, point its DNS to this server and add a line to `domains.list`. See
[the certificate issuance step](#2-issue-certificates-for-your-domains) for the staging and production commands.
A nonzero exit from `issue-from-list.sh` means at least one certificate could not be issued.

To test renewal for the example certificate, substitute your certificate name below.

```bash
docker compose exec -T certbot certbot renew --cert-name example.com --dry-run
```

## NGINX + IMGProxy Cache Test Suite `nginx_imgproxy_testing.sh`

A compact Bash script to verify end‑to‑end image delivery and HTML/CDN caching for the NGINX / MediaWiki stack
(NGINX reverse proxy + IMGProxy + MediaWiki). It prints focused headers and clear **OK/WARN/FAIL** results for each step.

- Image cache warmup (**MISS → HIT**) with `X-Cache` validation
- Content negotiation via `Accept:` (**AVIF**, **WebP**, PNG fallback)
- Logged‑in/cache‑bypass checks (cookies, `?nocache=1`, `action=edit`, POST)
- Validator passthrough (**ETag**, **Last‑Modified**) and optional fallback detection
- Optional direct tests against **IMGProxy** (including **304 revalidation**)

### Configuration

The script is self‑contained. Edit the **CONFIGURATION** block at the top:

- `HOST`, `IMG` – target host and an existing image path
- `BASE_URL`, `PAGE_CACHEABLE`, `PAGE_START` – pages used for HTML/CDN checks
- `NEGATE_QS_FOR_NEG` – use image URL without query for negotiation tests (default: `1`)
- `EXPECT_FALLBACK` – set `1` only when you intentionally stop IMGProxy to verify fallback
- `IMGPROXY_LOCAL`, `MW_BACKEND_IMAGEURL` – enable optional direct IMGProxy checks

> Requirements: `bash`, `curl`

## Usage

```bash
chmod +x ./nginx_imgproxy_testing.sh
./nginx_imgproxy_testing.sh
```

The script prints the relevant response headers and summarizes results at the end.
A non‑zero exit code indicates at least one **FAIL**.
