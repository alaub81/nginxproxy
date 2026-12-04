#!/bin/sh
set -eu

stats_request() {
    path=$1
    shift
    curl --silent --show-error --insecure --http1.1 --noproxy '*' \
        --resolve stats.example.com:443:127.0.0.1 "$@" "https://stats.example.com$path"
}

websocket_request() {
    stats_request /ws \
        --header 'Origin: https://stats.example.com' \
        --header 'Upgrade: websocket' --header 'Connection: Upgrade' \
        --header 'Sec-WebSocket-Version: 13' --header 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' "$@"
}

assert_status() {
    expected=$1
    shift
    status=$("$@" --max-time 5 --output /dev/null --write-out '%{http_code}') || [ "$?" = 28 ]
    if [ "$status" != "$expected" ]; then
        printf 'Expected HTTP %s, received %s for %s.\n' "$expected" "$status" "$1" >&2
        exit 1
    fi
}

for attempt in 1 2 3 4 5 6 7 8 9 10; do
    if [ -s /srv/goaccess/www/index.html ]; then
        break
    fi
    if [ "$attempt" = 10 ]; then
        printf 'GoAccess did not generate the dashboard.\n' >&2
        exit 1
    fi
    sleep 1
done

assert_status 401 stats_request /
assert_status 401 stats_request / --user fixture:wrong-password
assert_status 401 websocket_request
assert_status 401 websocket_request --user fixture:wrong-password
stats_request / --max-time 5 --dump-header - --output /dev/null |
    tr -d '\r' | grep -Fqxi 'WWW-Authenticate: Basic realm="Restricted Area"'

report=$(stats_request / --user fixture:demo-password --max-time 5 --fail)
printf '%s\n' "$report" | grep -Fq 'wss://stats.example.com:443/ws'
token=$(stats_request /.well-known/acme-challenge/demo --max-time 5 --fail)
[ "$token" = 'demo-challenge' ]
assert_status 404 stats_request /.well-known/acme-challenge/missing

response_dir=$(mktemp -d)
trap 'rm -rf -- "$response_dir"' EXIT
# The live connection stays open, so a client timeout after receiving data is expected.
websocket_request --user fixture:demo-password --max-time 3 \
    --dump-header "$response_dir/headers" --output "$response_dir/frames" \
    --stderr "$response_dir/curl.log" || {
    if [ "$?" != 28 ]; then
        cat "$response_dir/curl.log" >&2
        exit 1
    fi
}
tr -d '\r' < "$response_dir/headers" | grep -qi '^HTTP/1.1 101 '
tr -d '\r' < "$response_dir/headers" | grep -Fqxi 'Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo='
grep -aFq '/goaccess-auth-test' "$response_dir/frames"
printf 'GoAccess dashboard, authenticated WebSocket with live data, and public ACME checks passed.\n'
