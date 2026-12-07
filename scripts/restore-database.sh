#!/usr/bin/env bash
set -Eeuo pipefail
if [[ "${CONFIRM_RESTORE:-}" != "YES" ]]; then
  echo "Refusing restore. Set CONFIRM_RESTORE=YES after verifying the target is an isolated restore database." >&2
  exit 2
fi
if [[ $# -ne 2 ]]; then echo "Usage: $0 <dump.sql.gz> <isolated-target-database>" >&2; exit 2; fi
dump_file="$1"; target_db="$2"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
infra_dir="$(cd "$script_dir/.." && pwd)"
source "$infra_dir/.env"
case "$target_db" in "$ADMIN_DB_NAME"|"$CHAT_DB_NAME") echo "Refusing to overwrite an application database." >&2; exit 2;; esac
gzip -t "$dump_file"
gzip -dc "$dump_file" | docker compose --env-file "$infra_dir/.env" -f "$infra_dir/compose.yml" exec -T -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql mysql -uroot "$target_db"
echo "Restore completed into isolated database: $target_db"
