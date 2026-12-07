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
[[ "$target_db" =~ ^restore_[a-z0-9_]+$ ]] || { echo "Use an isolated database named restore_<suffix>." >&2; exit 2; }
compose=(docker compose --env-file "$infra_dir/.env" -f "$infra_dir/compose.yml")
gzip -t "$dump_file"
gzip -dc "$dump_file" | "${compose[@]}" exec -T -e "RESTORE_DB=$target_db" mysql sh -ec '
  case "$RESTORE_DB" in "$ADMIN_DB_NAME"|"$CHAT_DB_NAME") echo "Refusing to overwrite an application database." >&2; exit 2;; esac
  MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -uroot "$RESTORE_DB"
'
echo "Restore completed into isolated database: $target_db"
