#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
for tool in docker openssl python3; do
    command -v "$tool" >/dev/null || { printf 'Missing %s. See tests/README.md.\n' "$tool" >&2; exit 1; }
done
docker compose version >/dev/null

test_dir=$(mktemp -d)
nginx_container=''
goaccess_container=''
cleanup() {
    status=$?
    for container in "$goaccess_container" "$nginx_container"; do
        [[ -n "$container" ]] || continue
        if [[ $status != 0 ]]; then
            docker logs --tail 25 "$container" >&2 || true
        fi
        docker rm -f "$container" >/dev/null 2>&1 || true
    done
    rm -rf -- "$test_dir"
}
trap cleanup EXIT
cp compose.yml "$test_dir/"
cp compose.local.yml.example "$test_dir/compose.local.yml"
cp .env.example "$test_dir/.env"
cp geoipupdate.env.example "$test_dir/geoipupdate.env"

# Use only the copied examples, even if the caller has exported production values.
docker_cli=$(command -v docker)
(
    cd "$test_dir"
    env -i PATH="$PATH" HOME="$HOME" "$docker_cli" compose config --format json > base.json
    env -i PATH="$PATH" HOME="$HOME" COMPOSE_FILE=compose.yml:compose.local.yml \
        "$docker_cli" compose config --format json > local.json
    cat >> .env <<'ENV'
NGINX_VERSION=ci-nginx
IMGPROXY_VERSION=ci-imgproxy
CERTBOT_VERSION=ci-certbot
GOACCESS_VERSION=ci-goaccess
GEOIPUPDATE_VERSION=ci-geoipupdate
LOGROTATE_VERSION=ci-logrotate
ENV
    env -i PATH="$PATH" HOME="$HOME" "$docker_cli" compose config --format json > overridden.json
)
images=$(python3 - "$test_dir" <<'PY'
import json
import sys
from pathlib import Path

directory = Path(sys.argv[1])
base = json.loads((directory / "base.json").read_text())["services"]
local = json.loads((directory / "local.json").read_text())["services"]
overridden = json.loads((directory / "overridden.json").read_text())["services"]
dependencies = {"certbot": {"nginx"}, "goaccess": {"nginx", "geoipupdate"}}
watchtower = "com.centurylinklabs.watchtower.enable"
for name, service in base.items():
    if not service.get("healthcheck", {}).get("test"):
        raise SystemExit(f"Missing healthcheck for {name}.")
    actual = {target: settings["condition"] for target, settings in service.get("depends_on", {}).items()}
    if actual != dict.fromkeys(dependencies.get(name, ()), "service_healthy"):
        raise SystemExit(f"Unexpected startup dependencies for {name}: {actual}")
    if {"autoheal", watchtower} & service.get("labels", {}).keys():
        raise SystemExit(f"Monitoring labels for {name} must come from the local overlay.")
    labels = local[name]["labels"]
    if labels.get("autoheal") != "true" or labels.get(watchtower) != "true":
        raise SystemExit(f"Unexpected local monitoring labels for {name}: {labels}")
    repository = service["image"].split("@", 1)[0].rsplit(":", 1)[0]
    if overridden[name]["image"] != f"{repository}:ci-{name}":
        raise SystemExit(f"The local image tag override did not resolve for {name}.")

print(*(base[name]["image"] for name in ("nginx", "goaccess")))
PY
)
read -r nginx_image goaccess_image <<<"$images"
printf 'Compose configuration passed. Testing with %s and %s.\n' "$nginx_image" "$goaccess_image"

mkdir -p "$test_dir"/{conf.d/includes,certs,goaccess,www,webroot/.well-known/acme-challenge}
for example in data/nginx/conf.d/*.conf.example data/nginx/conf.d/includes/*.conf.example; do
    config=${example#data/nginx/}
    cp "$example" "$test_dir/${config%.example}"
done
# Serve the same image locations for two Host values using the shared cache zone.
wiki_config="$test_dir/conf.d/www.example.com.conf"
sed 's/server_name www\.example\.com;/server_name www.example.com images.example.test;/' \
    "$wiki_config" > "$test_dir/wiki-with-alias.conf"
mv "$test_dir/wiki-with-alias.conf" "$wiki_config"
cp tests/fixtures/upstreams.conf "$test_dir/conf.d/"
printf 'demo-challenge\n' > "$test_dir/webroot/.well-known/acme-challenge/demo"
chmod 755 "$test_dir" "$test_dir"/webroot "$test_dir"/webroot/.well-known{,/acme-challenge}
password_hash=$(openssl passwd -apr1 -salt fixture demo-password)
printf 'fixture:%s\n' "$password_hash" > "$test_dir/conf.d/.htpasswd"
printf '%s\n' '192.0.2.1 - - [01/Jun/2026:00:00:00 +0000] "GET /goaccess-auth-test HTTP/1.1" 200 3 "-" "GoAccess Fixture"' \
    > "$test_dir/goaccess/access.log"

# The example vhosts use multiple certificate directories. Give each the same disposable certificate.
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj '/CN=www.example.com' \
    -keyout "$test_dir/key.pem" -out "$test_dir/cert.pem" >"$test_dir/openssl.log" 2>&1 || {
    cat "$test_dir/openssl.log" >&2
    exit 1
}
while IFS= read -r cert_dir; do
    destination="$test_dir/certs/$cert_dir"
    mkdir -p "$destination"
    cp "$test_dir/key.pem" "$destination/privkey.pem"
    cp "$test_dir/cert.pem" "$destination/fullchain.pem"
    cp "$test_dir/cert.pem" "$destination/chain.pem"
done < <(awk '$1 == "ssl_certificate" && $2 ~ /^\/etc\/letsencrypt\/live\/[a-zA-Z0-9._-]+\/fullchain\.pem;$/ {
    sub("^/etc/letsencrypt/", "", $2)
    sub("/fullchain[.]pem;$", "", $2)
    print $2
}' "$test_dir"/conf.d/*.conf | sort -u)

docker info >/dev/null
nginx_container=$(docker run --detach --network none \
    --mount "type=bind,source=$test_dir/conf.d,target=/etc/nginx/conf.d,readonly" \
    --mount "type=bind,source=$test_dir/certs,target=/etc/letsencrypt,readonly" \
    --mount "type=bind,source=$test_dir/webroot,target=/srv/certbot/www,readonly" \
    --mount "type=bind,source=$test_dir/www,target=/srv/goaccess/www,readonly" \
    --mount "type=bind,source=$PWD/tests/fixtures/nginx-smoke.sh,target=/nginx-smoke.sh,readonly" \
    --mount "type=bind,source=$PWD/tests/fixtures/goaccess-smoke.sh,target=/goaccess-smoke.sh,readonly" \
    --entrypoint nginx "$nginx_image" -g 'daemon off;')
docker exec "$nginx_container" nginx -t
docker exec "$nginx_container" /bin/sh /nginx-smoke.sh

# GoAccess shares only the isolated loopback interface and writes a real live report.
goaccess_container=$(docker run --detach --network "container:$nginx_container" \
    --user "$(id -u):$(id -g)" \
    --mount "type=bind,source=$test_dir/goaccess,target=/fixture,readonly" \
    --mount "type=bind,source=$test_dir/www,target=/report" \
    --mount "type=bind,source=$test_dir/certs,target=/etc/letsencrypt,readonly" \
    --entrypoint goaccess "$goaccess_image" /fixture/access.log --no-global-config --log-format=COMBINED \
    --real-time-html --output=/report/index.html --addr=127.0.0.1 --port=7890 \
    --ssl-key=/etc/letsencrypt/live/stats.example.com/privkey.pem \
    --ssl-cert=/etc/letsencrypt/live/stats.example.com/fullchain.pem \
    --origin=https://stats.example.com --ws-url=wss://stats.example.com:443/ws)
docker exec "$nginx_container" /bin/sh /goaccess-smoke.sh
