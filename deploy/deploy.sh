#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
readonly DEPLOY_DIR=/home/mintcarp/siteandrey
if [[ $EUID -ne 0 ]]; then echo 'Run with sudo.' >&2; exit 1; fi
[[ "$(realpath "$(dirname "${BASH_SOURCE[0]}")")" == "$DEPLOY_DIR" ]] || { echo 'Unexpected script location.' >&2; exit 1; }
cd "$DEPLOY_DIR"
exec 9>/run/lock/andrey-portfolio-deploy.lock
flock -n 9 || { echo 'Another deployment is running.' >&2; exit 1; }
printf '%s Checking uploaded files\n' "$(date -Is)"
sha256sum --check SHA256SUMS --quiet
docker info >/dev/null
docker compose version >/dev/null
existing=$(docker ps -aq --filter label=com.docker.compose.project=andrey-portfolio)
if [[ -z "$existing" ]] && ss -H -ltn | awk '{print $4}' | grep -Eq ':(80|443)$'; then
    echo 'Port 80 or 443 is already in use; no services were changed.' >&2
    exit 1
fi
if [[ ! -s .env ]]; then
    printf '%s Pulling Caddy\n' "$(date -Is)"
    docker pull caddy:2-alpine
    image=$(docker image inspect caddy:2-alpine --format '{{index .RepoDigests 0}}')
    [[ "$image" == caddy@sha256:* ]] || { echo 'Image digest unavailable.' >&2; exit 1; }
    printf 'CADDY_IMAGE=%s\n' "$image" > .env
fi
image=$(sed -n 's/^CADDY_IMAGE=//p' .env)
[[ "$image" == caddy@sha256:* ]] || { echo 'Invalid pinned image.' >&2; exit 1; }
mkdir -p private
chmod 700 private
if [[ ! -s private/auth.caddy ]]; then
    read -r -s -p 'Site password for login andrey: ' site_password </dev/tty
    printf '\n'
    [[ -n "$site_password" ]] || { echo 'Empty password is not allowed.' >&2; exit 1; }
    password_hash=$(printf '%s' "$site_password" | docker run --rm -i "$image" caddy hash-password)
    unset site_password
    [[ "$password_hash" == '$2'* ]] || { echo 'Password hashing failed.' >&2; exit 1; }
    printf 'basic_auth {\n    andrey %s\n}\n' "$password_hash" > private/auth.caddy
    unset password_hash
    chmod 600 private/auth.caddy
fi
docker compose config --quiet
docker compose run --rm --no-deps web caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile
printf '%s Starting protected site\n' "$(date -Is)"
docker compose up -d
printf '\nSite: https://andreyagro.work.gd\nLogin: andrey\nHTTPS certificate issuance may take a few minutes.\n'
docker compose ps
