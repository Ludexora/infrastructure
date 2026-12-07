#!/usr/bin/env bash
set -Eeuo pipefail
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
infra_dir="$(cd "$script_dir/.." && pwd)"
set -a
source "$infra_dir/.env"
set +a
stamp="$(date -u +%Y%m%dT%H%M%SZ)"
backup_dir="$infra_dir/backups/$stamp"
mkdir -p "$backup_dir"
chmod 700 "$backup_dir"
compose=(docker compose --env-file "$infra_dir/.env" -f "$infra_dir/compose.yml" -f "$infra_dir/compose.prod.yml")
"${compose[@]}" exec -T -e MYSQL_PWD="$ADMIN_DB_PASSWORD" mysql mysqldump --single-transaction --routines --triggers -u"$ADMIN_DB_USER" "$ADMIN_DB_NAME" | gzip -9 > "$backup_dir/admin.sql.gz"
"${compose[@]}" exec -T -e MYSQL_PWD="$CHAT_DB_PASSWORD" mysql mysqldump --single-transaction --routines --triggers -u"$CHAT_DB_USER" "$CHAT_DB_NAME" | gzip -9 > "$backup_dir/chat.sql.gz"
docker run --rm -v ludexora_admin_storage:/data:ro -v "$backup_dir:/backup" alpine:3.21 tar -C /data -czf /backup/admin-storage.tar.gz .
docker run --rm -v ludexora_rag_indexes:/data:ro -v "$backup_dir:/backup" alpine:3.21 tar -C /data -czf /backup/rag-indexes.tar.gz .
cp "$infra_dir/compose.yml" "$infra_dir/compose.prod.yml" "$backup_dir/"
(cd "$backup_dir" && sha256sum ./* > SHA256SUMS && sha256sum -c SHA256SUMS)
if [[ -n "${BACKUP_S3_URI:-}" ]]; then
  tar -C "$infra_dir/backups" -czf "$infra_dir/backups/ludexora-$stamp.tar.gz" "$stamp"
  aws s3 cp "$infra_dir/backups/ludexora-$stamp.tar.gz" "$BACKUP_S3_URI/ludexora-$stamp.tar.gz" --sse AES256
fi
find "$infra_dir/backups" -mindepth 1 -maxdepth 1 -type d -mtime "+${BACKUP_RETENTION_DAYS:-30}" -exec rm -rf -- {} +
echo "Backup complete: $backup_dir"
