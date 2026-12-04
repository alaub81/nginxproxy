#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
for tool in docker openssl python3; do
    command -v "$tool" >/dev/null || { printf 'Missing %s. See tests/README.md.\n' "$tool" >&2; exit 1; }
done
docker compose version >/dev/null

test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
cp docker-compose.yml "$test_dir/"
cp .env.example "$test_dir/.env"
cp geoipupdate.env.example "$test_dir/geoipupdate.env"

# Use only the copied examples, even if the caller has exported production values.
docker_cli=$(command -v docker)
compose_config=$(cd "$test_dir" && env -i PATH="$PATH" HOME="$HOME" "$docker_cli" compose config --format json)
nginx_image=$(python3 -c 'import json, sys; print(json.load(sys.stdin)["services"]["nginx"]["image"])' <<<"$compose_config")
printf 'Compose configuration passed. Testing Nginx with %s.\n' "$nginx_image"

mkdir -p "$test_dir"/{conf.d/includes,certs,webroot/.well-known/acme-challenge}
for example in data/nginx/conf.d/*.conf.example data/nginx/conf.d/includes/*.conf.example; do
    config=${example#data/nginx/}
    cp "$example" "$test_dir/${config%.example}"
done
# Serve the same image locations for two Host values using the shared cache zone.
wiki_config="$test_dir/conf.d/www.example.com.conf"
sed 's/server_name www\.example\.com;/server_name www.example.com images.example.test;/' \
    "$wiki_config" > "$test_dir/wiki-with-alias.conf"
mv "$test_dir/wiki-with-alias.conf" "$wiki_config"
cp data/nginx/conf.d/includes/csp.conf "$test_dir/conf.d/includes/"
cp tests/fixtures/upstreams.conf "$test_dir/conf.d/"
printf 'demo-challenge\n' > "$test_dir/webroot/.well-known/acme-challenge/demo"
chmod 755 "$test_dir" "$test_dir"/webroot "$test_dir"/webroot/.well-known{,/acme-challenge}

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
docker run --rm --network none \
    --mount "type=bind,source=$test_dir/conf.d,target=/etc/nginx/conf.d,readonly" \
    --mount "type=bind,source=$test_dir/certs,target=/etc/letsencrypt,readonly" \
    --mount "type=bind,source=$test_dir/webroot,target=/srv/certbot/www,readonly" \
    --mount "type=bind,source=$PWD/tests/fixtures/nginx-smoke.sh,target=/nginx-smoke.sh,readonly" \
    --entrypoint /bin/sh "$nginx_image" /nginx-smoke.sh
