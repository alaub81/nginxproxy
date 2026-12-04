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

challenge=$(get_http acme.example.test /.well-known/acme-challenge/demo)
printf '%s\n' "$challenge" | grep -q '^HTTP/1.1 200 '
printf '%s\n' "$challenge" | grep -qi '^Cache-Control: no-store$'
assert_equal "$(printf '%s\n' "$challenge" | tail -n 1)" 'demo-challenge'
get_http acme.example.test /.well-known/acme-challenge/missing | grep '^HTTP/1.1 404 '

redirect=$(get_http stats.example.com /report)
printf '%s\n' "$redirect" | grep -q '^HTTP/1.1 301 '
printf '%s\n' "$redirect" | grep -qi '^Location: https://stats.example.com/report$'

assert_equal "$(get_wiki '*/*' /wiki/demo)" 'origin /wiki/demo'

avif=$(get_wiki image/avif /images/demo.png)
webp=$(get_wiki image/webp /images/demo.png)
case "$avif" in *@avif) ;; *) printf 'Expected AVIF from the imgproxy route.\n' >&2; exit 1 ;; esac
case "$webp" in *@webp) ;; *) printf 'Expected WebP from the imgproxy route.\n' >&2; exit 1 ;; esac
assert_equal "$(get_wiki image/avif /images/demo.png)" "$avif"
assert_equal "$(get_wiki image/webp /images/fallback.png)" 'origin /images/fallback.png'

printf 'Nginx ACME, redirect, reverse proxy, image cache, and origin fallback checks passed.\n'
