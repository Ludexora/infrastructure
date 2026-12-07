# Ludexora infrastructure

This directory intentionally sits outside the three application repositories. Keep it in a fourth private infrastructure repository or distribute a signed release archive to `/opt/ludexora/infrastructure`; do not copy conflicting Compose files into the app repositories.

## Local development

1. Copy `.env.example` to `.env`, replace every placeholder, and generate Laravel keys with `docker compose run --rm admin php artisan key:generate --show` and the equivalent `chat` command.
2. Start everything: `docker compose --env-file .env -f compose.yml -f compose.dev.yml up -d --build`.
3. Run controlled migrations: `docker compose --env-file .env -f compose.yml -f compose.dev.yml run --rm admin php artisan migrate` and then `chat`.
4. Open Chat at `http://localhost:8080` and Admin at `http://localhost:8081`.

Stop without deleting data using `docker compose --env-file .env -f compose.yml -f compose.dev.yml stop`. Never use `down -v`.

Run commands through Compose, for example `docker compose ... exec admin php artisan test`, `exec chat composer validate --strict`, `exec chat npm run build`, or `exec rag python -m pytest`. Rebuild one app with `docker compose ... build admin` followed by `up -d --no-deps admin`.

Permanent volumes are `ludexora_mysql_data`, `ludexora_admin_storage`, `ludexora_chat_storage`, `ludexora_rag_indexes`, and `ludexora_hf_cache`. Database data, PDFs, chat files, indexes, and downloaded models therefore survive container replacement. Build layers, containers, and source bind mounts are disposable.

Index commands are `scripts/indexes.sh statutes`, `caselaw`, `metadata`, and `readiness`. Rebuilds are administrative operations and should be run one at a time after a backup.

For production, read `docs/aws-ec2.md`. Deploy an individual immutable image with `scripts/deploy-service.sh admin <registry/image:sha>`. Re-running the command with a previous image tag is the rollback procedure. The script uses a shared server-side `flock`, backs up Laravel data before migrations, and never restarts MySQL or unrelated apps.
