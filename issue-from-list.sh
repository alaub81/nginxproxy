#!/usr/bin/env bash
# Use the running Compose Certbot service to issue one certificate per line.
# The first domain on a line is its certificate name.
set -euo pipefail

DOMAINS_FILE="${1:-domains.list}"
EMAIL="${CERTBOT_EMAIL:-}"
WEBROOT="/data/letsencrypt"
STAGING="${CERTBOT_STAGING:-true}"
DRYRUN="${CERTBOT_DRY_RUN:-true}"
CERTBOT_BIN="${CERTBOT_BIN:-docker compose exec -T certbot certbot}"
RELOAD="${RELOAD:-}"

if [[ ! -f "$DOMAINS_FILE" ]]; then
    printf 'Domain list not found: %s\n' "$DOMAINS_FILE" >&2
    exit 1
fi
if [[ -z "$EMAIL" ]]; then
    printf 'Set CERTBOT_EMAIL to your certificate registration email.\n' >&2
    exit 1
fi
if [[ ! "$STAGING" =~ ^(true|false)$ || ! "$DRYRUN" =~ ^(true|false)$ ]]; then
    printf 'CERTBOT_STAGING and CERTBOT_DRY_RUN must be true or false.\n' >&2
    exit 1
fi

read -r -a certbot_command <<<"$CERTBOT_BIN"
args_common=(--agree-tos --no-eff-email --webroot -w "$WEBROOT"
             --non-interactive --text --email "$EMAIL" --key-type ecdsa --expand)
if [[ "$STAGING" == true ]]; then
    args_common+=(--staging)
fi
if [[ "$DRYRUN" == true ]]; then
    args_common+=(--dry-run)
fi

attempted=0
failed=0
while IFS= read -r raw <&3 || [[ -n "$raw" ]]; do
    line="${raw%%#*}"
    line="${line//$'\r'/}"
    line="${line//,/ }"
    [[ "$line" =~ [^[:space:]] ]] || continue

    read -r -a domains <<<"$line"
    certificate="${domains[0]}"
    domain_args=()
    for domain in "${domains[@]}"; do
        domain_args+=(-d "$domain")
    done

    attempted=1
    printf 'Certificate %s (%s)\n' "$certificate" "${domains[*]}"
    if ! "${certbot_command[@]}" certonly --cert-name "$certificate" "${args_common[@]}" "${domain_args[@]}" </dev/null; then
        printf 'Certbot failed for %s.\n' "$certificate" >&2
        failed=1
    fi
done 3<"$DOMAINS_FILE"

if [[ "$attempted" == 0 ]]; then
    printf 'No domains found in %s.\n' "$DOMAINS_FILE" >&2
    exit 1
fi
if [[ "$failed" == 1 ]]; then
    exit 1
fi
if [[ -n "$RELOAD" ]]; then
    sh -c "$RELOAD"
fi
