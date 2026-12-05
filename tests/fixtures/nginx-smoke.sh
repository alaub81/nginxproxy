#!/bin/sh
set -eu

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
        --header "Host: ${3:-www.example.com}" --header "Accept: $1" "https://127.0.0.1$2"
}

ready=$(get_http acme.example.test /)
assert_equal "$(printf '%s\n' "$ready" | tail -n 1)" 'nginxproxy is ready'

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
    check_redirect "$host" '/?lang=en' 'https://www.example.com/wiki/Main_Page?lang=en'
done

assert_equal "$(get_wiki '*/*' /wiki/demo)" 'origin /wiki/demo'

get_wiki_headers() {
    busybox wget -S -O /dev/null -T 5 --no-check-certificate \
        --header 'Host: www.example.com' --header "Accept: ${2:-*/*}" "https://127.0.0.1$1" 2>&1
}

header_value() {
    awk -v field="$1" 'tolower($1) == field { sub(/^[[:space:]]*[^:]+:[[:space:]]*/, ""); print }'
}

wiki_headers=$(get_wiki_headers /wiki/demo)
printf '%s\n' "$wiki_headers" | header_value content-security-policy: | grep -Fq "default-src 'self';"
assert_equal "$(printf '%s\n' "$wiki_headers" | header_value content-security-policy-report-only:)" ''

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

image_source='/insecure/plain/http://127.0.0.1:8080/images/demo.png'
avif=$(get_wiki image/avif /images/demo.png)
webp=$(get_wiki image/webp /images/demo.png)
assert_equal "${avif#* }" "$image_source@avif"
assert_equal "${webp#* }" "$image_source@webp"
assert_equal "$(get_wiki image/avif /images/demo.png)" "$avif"
assert_equal "$(get_wiki image/webp /images/demo.png)" "$webp"

alias_avif=$(get_wiki image/avif /images/demo.png images.example.test)
assert_equal "${alias_avif#* }" "$image_source@avif"
if [ "$alias_avif" = "$avif" ]; then
    printf 'The two public hosts reused the same AVIF cache entry.\n' >&2
    exit 1
fi
assert_equal "$(get_wiki image/avif /images/demo.png images.example.test)" "$alias_avif"

assert_equal "$(get_wiki 'image/avif;q=0, image/webp' /images/demo.png)" "$webp"
png=$(get_wiki 'image/avif;q=0, image/webp;q=0.000, image/*' /images/demo.png)
assert_equal "${png#* }" "$image_source@png"
assert_equal "$(get_wiki 'image/*;q=0, image/png' /images/demo.png)" "$png"

check_not_acceptable() {
    if headers=$(get_wiki_headers "$1" "$2"); then
        printf 'Expected HTTP 406 for %s with Accept: %s\n' "$1" "$2" >&2
        exit 1
    fi
    printf '%s\n' "$headers" | grep -Eq 'HTTP/1\.[01] 406 '
}

check_not_acceptable /images/demo.png 'image/png;q=0, image/*'
check_not_acceptable /images/fallback.png 'image/webp, image/png;q=0'
check_not_acceptable /images/logo.svg 'image/svg+xml;q=0, */*'
assert_equal "$(get_wiki 'image/png;q=0, image/jpeg' /images/original.jpg)" 'origin /images/original.jpg'
assert_equal "$(get_wiki image/webp /images/fallback.png)" 'origin /images/fallback.png'
assert_equal "$(get_wiki image/webp /images/rejected.png)" 'origin /images/rejected.png'

versioned=$(get_wiki image/avif '/images/demo.png?v=01234567')
next_version=$(get_wiki image/avif '/images/demo.png?v=89ABCDEF')
assert_equal "${versioned#* }" "$image_source@avif"
assert_equal "${next_version#* }" "$image_source@avif"
if [ "$versioned" = "$next_version" ] || [ "$versioned" = "$avif" ]; then
    printf 'Different image URLs reused the same AVIF cache entry.\n' >&2
    exit 1
fi
assert_equal "$(get_wiki image/avif '/images/demo.png?v=01234567')" "$versioned"

check_image_headers() {
    headers=$(get_wiki_headers "$1" "$2")
    assert_equal "$(printf '%s\n' "$headers" | header_value cache-control:)" "$3"
    assert_equal "$(printf '%s\n' "$headers" | header_value expires:)" ''
    assert_equal "$(printf '%s\n' "$headers" | header_value vary:)" 'Accept'
    assert_equal "$(printf '%s\n' "$headers" | header_value x-imgproxy-fallback:)" "${4:-}"
}

short_cache='public, max-age=3600'
immutable_cache='public, max-age=2592000, immutable'
check_image_headers /images/demo.png image/avif "$short_cache"
check_image_headers '/images/demo.png?v=not-a-hash' image/avif "$short_cache"
check_image_headers '/images/demo.png?v=01234567' image/avif "$immutable_cache"
check_image_headers /images/logo.svg image/svg+xml "$short_cache"
check_image_headers '/images/logo.svg?v=01234567' image/svg+xml "$immutable_cache"
check_image_headers '/images/fallback.png?v=01234567' image/webp "$short_cache" 1
check_image_headers '/images/rejected.png?v=01234567' image/webp "$short_cache" 1

printf 'Nginx ACME, redirect, reverse proxy, image cache, and origin fallback checks passed.\n'
