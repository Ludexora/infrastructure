#!/usr/bin/env bash
set -Eeuo pipefail

if [[ $# != 1 || ! $1 =~ ^(core|rag|origin)$ || $EUID != 0 ]]; then
  echo "Usage: sudo bash scripts/bootstrap.sh <core|rag|origin>" >&2
  exit 2
fi

infra_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
env_file="$infra_dir/.env"
registry=486128031901.dkr.ecr.ap-southeast-2.amazonaws.com
compose=(docker compose --env-file "$env_file" -f "$infra_dir/compose.yml" -f "$infra_dir/compose.prod.yml")
umask 077
exec 9>/var/lock/ludexora-deploy.lock
flock -w 120 9

if [[ ! -f "$env_file" || -L "$env_file" || $(stat -c '%u:%a' "$env_file") != 0:600 ||
      -s "$infra_dir/.deploy-images.env" ]]; then
  echo "Bootstrap requires a root-owned mode-600 .env and no saved update overrides." >&2
  exit 1
fi
"${compose[@]}" config --quiet
settings=$("${compose[@]}" config --environment)
setting() {
  sed -n "s/^${1}=//p" <<< "$settings"
}

if [[ $(setting ECR_REGISTRY) != "$registry" ||
      $(setting S3_BACKUP_BUCKET) != ludexora-production-backups-486128031901 ||
      $(setting ADMIN_DOMAIN) != admin.ludexora.live || $(setting ADMIN_APP_URL) != https://admin.ludexora.live ||
      $(setting CHAT_DOMAIN) != ludexora.live || $(setting CHAT_APP_URL) != https://ludexora.live ]]; then
  echo "Check the registry, backup bucket, domains and production application URLs." >&2
  exit 1
fi
for name in MYSQL_ROOT_PASSWORD ADMIN_DB_PASSWORD CHAT_DB_PASSWORD ADMIN_API_TOKEN RAG_INBOUND_TOKEN; do
  [[ $(setting "$name") =~ ^[a-fA-F0-9]{32,}$ ]] || { echo "$name must be at least 32 hex characters." >&2; exit 1; }
done
for name in ADMIN_APP_KEY CHAT_APP_KEY; do
  [[ $(setting "$name") =~ ^base64:[A-Za-z0-9+/]{43}=$ ]] || { echo "$name must be a Laravel key." >&2; exit 1; }
done

for service in admin chat rag; do
  image=$(setting "${service^^}_IMAGE")
  digest=${image#"$registry/legal-$service@sha256:"}
  if [[ $image != "$registry/legal-$service@sha256:$digest" || ! $digest =~ ^[a-f0-9]{64}$ ]]; then
    echo "Set ${service^^}_IMAGE to a published digest from the approved repository." >&2
    exit 1
  fi
  existing=$("${compose[@]}" ps --all --quiet "$service")
  if [[ -n "$existing" && $(docker inspect --format '{{.Config.Image}}' "$existing") != "$image" ]]; then
    echo "$service already exists with a different image. Use the update workflow." >&2
    exit 1
  fi
done

case "$1" in
  core)
    [[ -z $("${compose[@]}" ps --all --quiet nginx) ]] || { echo "Core bootstrap is for an unpublished stack." >&2; exit 1; }
    for volume in mysql_data admin_storage chat_storage rag_indexes hf_cache; do
      docker volume create "ludexora_$volume" >/dev/null
    done
    export DOCKER_CONFIG
    DOCKER_CONFIG=$(mktemp -d)
    trap 'rm -f -- "$DOCKER_CONFIG/config.json"; rmdir "$DOCKER_CONFIG"' EXIT
    aws ecr get-login-password --region ap-southeast-2 | docker login --username AWS --password-stdin "$registry"
    "${compose[@]}" pull
    "${compose[@]}" up -d --no-recreate --pull never --wait --wait-timeout 300 mysql
    for service in admin chat; do
      "${compose[@]}" run --rm --no-deps --pull never "$service" php artisan migrate --force --no-interaction
    done
    "${compose[@]}" up -d --no-recreate --pull never --wait --wait-timeout 180 admin chat
    ;;
  rag)
    "${compose[@]}" up -d --no-recreate --pull never --wait --wait-timeout 900 rag
    ;;
  origin)
    "$infra_dir/scripts/indexes.sh" readiness
    key="$infra_dir/tls/origin.key"
    if [[ ! -r "$infra_dir/tls/origin.pem" || ! -f "$key" || -L "$key" || $(stat -c '%u:%a' "$key") != 0:600 ]]; then
      echo "Install the origin certificate and a root-owned mode-600 origin.key." >&2
      exit 1
    fi
    "${compose[@]}" run --rm --no-deps --pull never nginx nginx -t
    "${compose[@]}" up -d --no-deps --no-recreate --pull never nginx
    ;;
esac
