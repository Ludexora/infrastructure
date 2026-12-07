#!/usr/bin/env bash
set -Eeuo pipefail
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
infra_dir="$(cd "$script_dir/.." && pwd)"
if [[ ${1:-} != --deploy-lock-held ]]; then
  exec 9>/var/lock/ludexora-deploy.lock
  flock -w 120 9
fi
umask 077
compose=(docker compose --env-file "$infra_dir/.env" -f "$infra_dir/compose.yml")
settings=$("${compose[@]}" config --environment | sed -n '/^BACKUP_\(S3_URI\|RETENTION_DAYS\)=/p')
s3_uri=$(sed -n 's/^BACKUP_S3_URI=//p' <<< "$settings")
retention=$(sed -n 's/^BACKUP_RETENTION_DAYS=//p' <<< "$settings")
[[ "$s3_uri" == s3://?* && "$s3_uri" != s3://replace-me/* ]] || { echo "Set BACKUP_S3_URI." >&2; exit 2; }
[[ "$retention" =~ ^[0-9]+$ ]] || { echo "Set BACKUP_RETENTION_DAYS." >&2; exit 2; }
backup_dir=$(mktemp -d "$infra_dir/backups/.staging.XXXXXX")
trap 'rm -f -- "$backup_dir"/{admin.sql.gz,chat.sql.gz,admin_storage.tar.gz,chat_storage.tar.gz,rag_indexes.tar.gz,SHA256SUMS,bundle.tar}; rmdir "$backup_dir"' EXIT

"${compose[@]}" exec -T mysql sh -ec 'MYSQL_PWD="$ADMIN_DB_PASSWORD" mysqldump --single-transaction --no-tablespaces -u"$ADMIN_DB_USER" "$ADMIN_DB_NAME"' | gzip -1 > "$backup_dir/admin.sql.gz"
"${compose[@]}" exec -T mysql sh -ec 'MYSQL_PWD="$CHAT_DB_PASSWORD" mysqldump --single-transaction --no-tablespaces -u"$CHAT_DB_USER" "$CHAT_DB_NAME"' | gzip -1 > "$backup_dir/chat.sql.gz"
for volume in admin_storage chat_storage rag_indexes; do
  docker run --rm --network none --mount "type=volume,source=ludexora_$volume,target=/data,readonly" \
    alpine:3.21 tar -C /data -czf - . > "$backup_dir/$volume.tar.gz"
done
(
  cd "$backup_dir"
  sha256sum ./*.gz > SHA256SUMS
  sha256sum -c SHA256SUMS
  tar -cf bundle.tar ./*.gz SHA256SUMS
)
archive="ludexora-$(date -u +%Y%m%dT%H%M%SZ)-${backup_dir##*.}.tar"
aws s3 cp --only-show-errors "$backup_dir/bundle.tar" "${s3_uri%/}/$archive" --sse AES256
mv "$backup_dir/bundle.tar" "$infra_dir/backups/$archive"
find "$infra_dir/backups" -maxdepth 1 -type f -name 'ludexora-????????T??????Z-*.tar' -mtime "+$retention" -delete
echo "Backup uploaded: $archive"
