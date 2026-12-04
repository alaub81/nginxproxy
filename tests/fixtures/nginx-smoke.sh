#!/bin/sh
set -eu

nginx -t
nginx

assert_equal() {
    if [ "$1" != "$2" ]; then
        printf 'Expected [%s], received [%s]\n' "$2" "$1" >&2
        exit 1
    fi
}

get_http() {
    printf 'GET %s HTTP/1.1\r\nHost: %s\r\nConnection: close\r\n\r\n' "$2" "$1" |
        busybox nc -w 5 127.0.0.1 80 | tr -d '\r'
}

get_wiki() {
    busybox wget -q -O - -T 5 --no-check-certificate \
        --header 'Host: www.example.com' --header "Accept: $1" "https://127.0.0.1$2"
}

for host in acme.example.test stats.example.com www.example.com example.com; do
    challenge=$(get_http "$host" /.well-known/acme-challenge/demo)
    assert_equal "$(printf '%s\n' "$challenge" | head -n 1)" 'HTTP/1.1 200 OK'
    printf '%s\n' "$challenge" | grep -Fqxi 'Cache-Control: no-store'
    assert_equal "$(printf '%s\n' "$challenge" | tail -n 1)" 'demo-challenge'
    missing=$(get_http "$host" /.well-known/acme-challenge/missing)
    assert_equal "$(printf '%s\n' "$missing" | head -n 1)" 'HTTP/1.1 404 Not Found'
done

check_redirect() {
    redirect=$(get_http "$1" "$2")
    assert_equal "$(printf '%s\n' "$redirect" | head -n 1)" 'HTTP/1.1 301 Moved Permanently'
    printf '%s\n' "$redirect" | grep -Fqxi "Location: $3"
}

check_redirect stats.example.com '/report?range=7' 'https://stats.example.com/report?range=7'
for host in www.example.com example.com; do
    check_redirect "$host" '/wiki/demo?oldid=42' 'https://www.example.com/wiki/demo?oldid=42'
    check_redirect "$host" '/?lang=en' 'https://www.example.com/wiki/Startseite?lang=en'
done

assert_equal "$(get_wiki '*/*' /wiki/demo)" 'origin /wiki/demo'

get_wiki_headers() {
    busybox wget -S -O /dev/null -T 5 --no-check-certificate \
        --header 'Host: www.example.com' "https://127.0.0.1$1" 2>&1
}

header_value() {
    awk -v field="$1" 'tolower($1) == field { sub(/^[[:space:]]*[^:]+:[[:space:]]*/, ""); print }'
}

for path in /load.php /w/load.php; do
    headers=$(get_wiki_headers "$path?modules=without-policy")
    assert_equal "$(printf '%s\n' "$headers" | header_value content-type: | cut -d ';' -f 1)" 'application/javascript'
    assert_equal "$(printf '%s\n' "$headers" | header_value expires:)" ''
    assert_equal "$(printf '%s\n' "$headers" | header_value cache-control:)" ''

    headers=$(get_wiki_headers "$path?modules=with-policy")
    assert_equal "$(printf '%s\n' "$headers" | header_value expires:)" ''
    assert_equal "$(printf '%s\n' "$headers" | header_value cache-control:)" 'public, max-age=120'
done

static_headers=$(get_wiki_headers /resources/demo.js)
assert_equal "$(printf '%s\n' "$static_headers" | header_value cache-control:)" 'max-age=315360000'
printf 'MediaWiki ResourceLoader cache header checks passed.\n'

avif=$(get_wiki image/avif /images/demo.png)
webp=$(get_wiki image/webp /images/demo.png)
case "$avif" in *@avif) ;; *) printf 'Expected AVIF from the imgproxy route.\n' >&2; exit 1 ;; esac
case "$webp" in *@webp) ;; *) printf 'Expected WebP from the imgproxy route.\n' >&2; exit 1 ;; esac
assert_equal "$(get_wiki image/avif /images/demo.png)" "$avif"
assert_equal "$(get_wiki image/webp /images/fallback.png)" 'origin /images/fallback.png'

printf 'Nginx ACME, redirect, reverse proxy, image cache, and origin fallback checks passed.\n'
