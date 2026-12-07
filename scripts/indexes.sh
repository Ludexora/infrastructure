#!/usr/bin/env bash
set -Eeuo pipefail
infra_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
compose=(docker compose --env-file "$infra_dir/.env" -f "$infra_dir/compose.yml")
case "${1:-}" in
  readiness) "${compose[@]}" exec -T rag python -c "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:8000/health/ready').read().decode())";;
  statutes) path=/vectordb/rebuild-statutes;;
  caselaw) path=/vectordb/rebuild-caselaws;;
  metadata) path=/vectordb/rebuild-act-metadata;;
  *) echo "Usage: $0 readiness|statutes|caselaw|metadata" >&2; exit 2;;
esac
if [[ -n "${path:-}" ]]; then
  # Serialize production rebuilds with deployments and backups.
  lock=${LUDEXORA_LOCK_FILE:-/var/lock/ludexora-deploy.lock}
  exec 9>"$lock"
  flock -w 60 9
  "${compose[@]}" exec -T -e INDEX_ACTION="$path" rag python -c "import os,urllib.request; req=urllib.request.Request('http://127.0.0.1:8000'+os.environ['INDEX_ACTION'], method='POST', headers={'Authorization':'Bearer '+os.environ['RAG_INBOUND_TOKEN']}); print(urllib.request.urlopen(req, timeout=1800).read().decode())"
fi
