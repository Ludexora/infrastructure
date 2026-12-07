#!/usr/bin/env bash
set -Eeuo pipefail
if [[ $# -ne 2 ]]; then echo "Usage: $0 <admin|chat|rag> sha256:<digest>" >&2; exit 2; fi
service="$1"; digest="$2"
case "$service" in admin) image_var=ADMIN_IMAGE;; chat) image_var=CHAT_IMAGE;; rag) image_var=RAG_IMAGE;; *) echo "Invalid service" >&2; exit 2;; esac
[[ "$digest" =~ ^sha256:[a-f0-9]{64}$ ]] || { echo "Invalid image digest" >&2; exit 2; }
infra_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
exec 9>/var/lock/ludexora-deploy.lock
flock -w 120 9
umask 077
env_file="$infra_dir/.deploy-images.env"
touch "$env_file"
compose=(docker compose --env-file "$infra_dir/.env" --env-file "$env_file")
files=(-f "$infra_dir/compose.yml" -f "$infra_dir/compose.prod.yml")
previous=("${compose[@]}" "${files[@]}")
registry=$("${previous[@]}" config --environment | sed -n 's/^ECR_REGISTRY=//p')
[[ "$registry" =~ ^[0-9]{12}\.dkr\.ecr\.ap-southeast-2\.amazonaws\.com$ ]] || {
  echo "Set ECR_REGISTRY to the approved Sydney ECR registry." >&2
  exit 2
}
if [[ -z $("${previous[@]}" ps --status running -q "$service") ]]; then
  echo "Bootstrap and validate the existing stack before dispatching updates." >&2
  exit 1
fi
candidate=$(mktemp "$infra_dir/.release.XXXXXX")
trap 'rm -f -- "$candidate"' EXIT
awk -F= -v key="$image_var" '$1 != key' "$env_file" > "$candidate"
printf '%s=%s/legal-%s@%s\n' "$image_var" "$registry" "$service" "$digest" >> "$candidate"
release=("${compose[@]}" --env-file "$candidate" "${files[@]}")

export DOCKER_CONFIG
DOCKER_CONFIG=$(mktemp -d)
trap 'rm -f -- "$candidate" "$DOCKER_CONFIG/config.json"; rmdir "$DOCKER_CONFIG"' EXIT
aws ecr get-login-password --region ap-southeast-2 | docker login --username AWS --password-stdin "$registry"
"${release[@]}" pull "$service"
if [[ "$service" == admin || "$service" == chat ]]; then
  "$infra_dir/scripts/backup.sh" --deploy-lock-held
  "${release[@]}" run --rm --no-deps "$service" php artisan migrate --force
fi

check_service() {
  local -a stack=("$@")
  case "$service" in
    rag) "${stack[@]}" exec -T rag python -c 'import urllib.request; urllib.request.urlopen("http://127.0.0.1:8000/health/ready", timeout=5)' ;;
    *) "${stack[@]}" exec -T -u www-data "$service" php artisan migrate:status --no-interaction ;;
  esac
}

if "${release[@]}" up -d --no-deps --pull never --wait --wait-timeout 300 "$service" &&
    check_service "${release[@]}" && mv "$candidate" "$env_file"; then
  echo "$service deployed and verified at $digest"
else
  echo "Release failed. Restoring the previous image. Any applied migrations remain in place." >&2
  if "${previous[@]}" up -d --no-deps --pull never --wait --wait-timeout 300 "$service" &&
      check_service "${previous[@]}"; then
    echo "Previous image is healthy." >&2
  else
    echo "Rollback verification failed. Inspect the stack before retrying." >&2
  fi
  exit 1
fi
