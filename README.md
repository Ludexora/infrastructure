# Ludexora infrastructure

This repository centralizes deployment for the three application repositories. Install the reviewed revision at `/opt/ludexora/infrastructure` and keep all production credentials on the server.

## Local development

1. Copy `.env.example` to `.env`, replace every placeholder, and generate Laravel keys with `docker compose run --rm admin php artisan key:generate --show` and the equivalent `chat` command.
2. Start everything: `docker compose --env-file .env -f compose.yml -f compose.dev.yml up -d --build`.
3. Run controlled migrations: `docker compose --env-file .env -f compose.yml -f compose.dev.yml run --rm admin php artisan migrate` and then `chat`.
4. Open Chat at `http://localhost:8080` and Admin at `http://localhost:8081`.

Stop without deleting data using `docker compose --env-file .env -f compose.yml -f compose.dev.yml stop`. Never use `down -v`.

Run commands through Compose, for example `docker compose ... exec admin php artisan test`, `exec chat composer validate --strict`, `exec chat npm run build`, or `exec rag python -m pytest`. Rebuild one app with `docker compose ... build admin` followed by `up -d --no-deps admin`.

Permanent volumes are `ludexora_mysql_data`, `ludexora_admin_storage`, `ludexora_chat_storage`, `ludexora_rag_indexes`, and `ludexora_hf_cache`. Database data, PDFs, chat files, indexes, and downloaded models therefore survive container replacement. Build layers, containers, and source bind mounts are disposable.

Index commands are `scripts/indexes.sh statutes`, `caselaw`, `metadata`, and `readiness`. Rebuilds are administrative operations and should be run one at a time after a backup. For local development set `LUDEXORA_LOCK_FILE=./.deploy-images.env.dev-lock` when rebuilding as a non-root user.

For production see [the EC2 runbook](docs/aws-ec2.md), [first production bootstrap](docs/bootstrap.md), and [CI/CD](docs/cicd.md). After bootstrap, dispatch the infrastructure workflow with a service and an approved ECR digest. Alternatively, run `scripts/deploy-service.sh admin sha256:<digest>` as root on EC2. For image rollback use the previously verified digest and check schema compatibility first.
