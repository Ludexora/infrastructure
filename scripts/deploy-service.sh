#!/usr/bin/env bash
set -Eeuo pipefail
if [[ $# -ne 2 ]]; then echo "Usage: $0 <admin|chat|rag> <immutable-image>" >&2; exit 2; fi
service="$1"; image="$2"
case "$service" in admin) image_var=ADMIN_IMAGE;; chat) image_var=CHAT_IMAGE;; rag) image_var=RAG_IMAGE;; *) echo "Invalid service" >&2; exit 2;; esac
[[ "$image" == *:* ]] || { echo "Image must include an immutable tag" >&2; exit 2; }
infra_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec 9>/var/lock/ludexora-deploy.lock
flock -w 1800 9
env_file="$infra_dir/.deploy-images.env"
touch "$env_file" && chmod 600 "$env_file"
grep -v "^${image_var}=" "$env_file" > "$env_file.tmp" || true
printf '%s=%s\n' "$image_var" "$image" >> "$env_file.tmp"
mv "$env_file.tmp" "$env_file"
compose=(docker compose --env-file "$infra_dir/.env" --env-file "$env_file" -f "$infra_dir/compose.yml" -f "$infra_dir/compose.prod.yml")
"${compose[@]}" pull "$service"
if [[ "$service" == admin || "$service" == chat ]]; then
  "$infra_dir/scripts/backup.sh"
  "${compose[@]}" run --rm --no-deps "$service" php artisan migrate --force
fi
"${compose[@]}" up -d --no-deps "$service"
"${compose[@]}" ps "$service"
