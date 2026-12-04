# Updates, backup, and restore

Run commands in the deployment directory containing `compose.yml` and `.env`.
Keep the same Compose project identity, `PROJECT_NAME`, and volume names when
upgrading. See the [Compose settings](configuration.md#compose-selection).

## Apply changes and update images

Back up the deployment first. Review changes to the Compose files and examples
and apply relevant configuration changes to your local copies. Keep the existing
`.env`, GeoIP credentials, vhosts, and certificates. For migration from
`docker-compose.yml`, use the [local settings instructions](../README.md#local-settings-and-migration)
to update explicit file selection and retain your mounts.

Record the current Git commit and image digests if you need an exact rollback.
The following example updates the minimal deployment. Add the optional services
that are configured in your installation to the same `pull` and `up` commands.

```bash
git rev-parse --short HEAD
docker compose images
docker compose images -q | sort -u | while IFS= read -r image; do
    docker image inspect --format '{{.Id}} {{json .RepoDigests}}' "$image"
done
docker compose config --quiet
docker compose pull nginx certbot
docker compose up -d --wait nginx certbot
docker compose ps
docker compose exec -T nginx nginx -t
```

Compose recreates services when their image or configuration changes. For an edit
to a mounted Nginx configuration or a renewed certificate, validate the
configuration and reload the running proxy:

```bash
docker compose exec -T nginx nginx -t
docker compose exec -T nginx nginx -s reload
```

Verify a known application URL over HTTPS. If enabled, sign in to GoAccess and
confirm that the live connection works. Review Certbot logs for renewal results.
For a rollback, restore the previous Compose configuration and select the
previous image digests in the local override before recreating the affected
services. Restore the matching state if an update changed a persisted format.

## Backup

Keep the following in a protected backup.

| State | Where it lives | Why preserve it |
|---|---|---|
| Compose files, credentials, and site configuration | `compose.yml`, `compose.local.yml` if used, `.env`, `geoipupdate.env`, `domains.list`, and `data/` | File selection, vhosts, authentication, certificates, and renewal state. |
| Access logs | `nginx_logs` volume | Log history and GoAccess input. |
| GoAccess database | `goaccess_db` volume | Persisted dashboard statistics. |

Back up custom TLS bind mounts and additional files from `COMPOSE_FILE`
separately. The `nginx_cache` and `goaccess_www` volumes can be regenerated.
GeoIPUpdate can repopulate `geoip_db` using a valid MaxMind account.

Record which services are running, then stop the stack for a consistent copy of
certificates, logs, and databases. Use a host account with read access to the
certificate files. The archive contains credentials and private keys, so keep
the backup directory private.

```bash
umask 077
backup_dir=$(mktemp -d "$HOME/nginxproxy-backup.XXXXXX")
docker compose ps --status running --services > "$backup_dir/services.txt"
docker compose stop

set -- compose.yml .env geoipupdate.env domains.list data
if [ -f compose.local.yml ]; then
    set -- "$@" compose.local.yml
fi
tar -czf "$backup_dir/config.tar.gz" "$@"
docker compose run --rm --no-deps -T --entrypoint tar logrotate \
    -C /var/log/nginx -czf - . > "$backup_dir/nginx-logs.tar.gz"
```

If GoAccess is in use, also back up its database:

```bash
docker compose run --rm --no-deps -T --entrypoint tar goaccess \
    -C /srv/db -czf - . > "$backup_dir/goaccess-db.tar.gz"
```

Check that each command succeeded and that each archive can be listed with
`tar -tzf`. Start the services listed in `services.txt`, for example
`docker compose start nginx certbot` for the minimal stack.

## Restore

Use an empty deployment directory and empty named volumes. Keep the original
Compose project identity for a production restore. Rehearse on an isolated
Docker host with a separate Compose project and `PROJECT_NAME`, disposable
credentials, and test certificates.

Set `backup_dir` to the protected backup directory. Restore the files first,
including certificates and their symlinks. Check the original file modes and
restore any externally mounted files at the configured paths.

```bash
tar -xzf "$backup_dir/config.tar.gz"
docker compose config --quiet
docker compose run --rm --no-deps -T --entrypoint tar logrotate \
    -C /var/log/nginx -xzf - < "$backup_dir/nginx-logs.tar.gz"
```

If the backup includes GoAccess state, restore it with the original GoAccess
image or a compatible version:

```bash
docker compose run --rm --no-deps -T --entrypoint tar goaccess \
    -C /srv/db -xzf - < "$backup_dir/goaccess-db.tar.gz"
```

Start the services recorded in `services.txt`, using the image versions selected
for the restore. For a minimal installation:

```bash
docker compose up -d --wait nginx certbot
docker compose ps
docker compose exec -T nginx nginx -t
```

Verify certificate names and trusted HTTPS, then check the dashboard and live
WebSocket if used. Keep named volumes when stopping or removing the containers.

## Runtime permissions

| Service | Network and writable state |
|---|---|
| Nginx | Host networking provides ports 80/443 and loopback upstreams. The config, certificate directory, challenge webroot, and GoAccess report are read-only mounts. Nginx writes its logs and caches to named volumes. |
| imgproxy | Host networking reaches the configured host-loopback origin. The example uses a loopback imgproxy listener and an explicit source allowlist. |
| Certbot | The bridge network reaches the ACME server. Certbot writes certificate/account state, work files, challenges, and its renewal logs under `data/letsencrypt/`. |
| GoAccess | Nginx reaches the WebSocket via the example loopback port binding. GoAccess reads Nginx logs, GeoIP data, and TLS files read-only, and writes its database and report volumes. |
| GeoIPUpdate | The bridge network reaches MaxMind. The updater writes the shared GeoIP volume. |
| Logrotate | Rotates the shared Nginx logs. Its rule is mounted read-only. Package installation and cron setup at startup require writes to the container filesystem. |

Compose uses the users provided by the upstream images. The services rely on
their write paths for logs, databases, runtime files, and package setup.
Keep host environment files, private keys, and backups readable only by the
accounts that manage them. The Nginx workers need read access to the mounted
Basic Auth file. Review file access and runtime writes before adding a non-root
user or a read-only root filesystem in a deployment overlay.
